package dev.sierror.ledger

/** Only the payer's immediate result is eligible. History, requests and chat
 * bubbles are not receipts. Never persist page text or an actual order number. */
internal sealed interface PaymentEvent
internal data class PaymentResult(val row: ParsedPayment, val orderId: String = "") : PaymentEvent
// A status only. In particular, no amount or contact can enter the inbox.
internal object WaitingForCollection : PaymentEvent

internal object PaymentResults {
    private val success = setOf("支付成功", "付款成功", "支付完成", "付款完成")
    private val completed = setOf("完成", "返回商家", "返回商户", "返回商家应用", "返回应用", "返回商家服务")
    private val excluded = Regex("失败|待付款|未付款|待支付|未支付|支付中|处理中|交易关闭|取消|退款|退回|退还|撤销|撤回|收款成功|收款码|二维码收款|收款到账|到账|转入|还款|还信用卡|充值|提现|代付|账单详情|交易详情|转账详情|聊天记录|按住说话|密码|验证码|指纹|人脸|外币|美元|港币|日元|韩元|汇率|[€$]|USD|JPY|HKD")
    private val label = Regex("""^(实付金额|实际支付|实际付款|实付款|实付|支付金额|付款金额)[：:]?(.*)$""")
    private val money = Regex("""^(?:人民币)?([¥￥]?)((?:\d{1,3}(?:,\d{3}){1,2}|\d{1,7})(?:\.\d{1,2})?)(元?)$""")
    private val recipient = Regex("""^(?:收款方全称|收款方|商家名称|商户名称|商户全称|商户|商家|付款给)[：:]?(.*)$""")
    private val order = Regex("""^(?:微信支付订单号|支付宝交易号|交易单号)[：:]?([0-9]{16,36})$""")
    private val orderLabel = Regex("""^(微信支付订单号|支付宝交易号|交易单号)[：:]?$""")
    fun orderNumber(line: String) = order.matchEntire(line)?.groupValues?.get(1)

    private fun amountFen(match: MatchResult): Long? {
        val value = match.groupValues[2].replace(",", "")
        if (value.substringBefore('.').length > 7) return null
        return value.toBigDecimal().movePointRight(2).longValueExact().takeIf { it > 0 }
    }
    private val invalidShop = Regex("""[¥￥<>@:/\\]|[0-9]{6,}|\p{C}|支付|收款|付款|消费|红包|优惠|折扣|返现|积分|账户|方式|完成|返回|账单|详情|余额|订单|广告|银行卡|会员|交易|金额""")
    private val ad = Regex("""^(支付有礼|支付有福利|支付有优惠|支付后优惠|领优惠|为你推荐|推荐服务|广告)""")
    private val spaces = Regex("""\s+""")
    private val transfer = Regex("转账|转出|转给|汇款|待确认|待收款|待领取|未收款|未领取|未收钱|等对方|待对方|对方已收")
    private val unsafe = Regex("本人|自己|我的|给我|向我|给你|给您|向你|向您|收到|转回|银行卡|零钱通|余额宝|提现|信用卡|还贷|贷款|还钱|借款|代还|红包|手续费|群聊|https?://")
    private val waiting = Regex("""(?:(?:请)?(?:等待|等|待)对方|对方(?:尚)?未)(?:确认|(?:确认)?(?:收款|收钱|领取|接收))""")
    private val sent = Regex("""^(你|您)?(已(?:经)?(?:成功)?|成功)?向(.{1,40}?)(?:转账|转出)(成功|了)?[：:]?(.*)$""")
    private val to = Regex("""^((?:你|您)?已(?:经)?(?:成功)?)?(转账给|转给|转账至|收款方|收款人|收款账户)[：:]?(.*)$""")
    private val transferAmount = Regex("""^(?:转账金额|转出金额|实付金额|付款金额|支付金额|金额)[：:]?(.*)$""")
    private val resultTitles = setOf("转账成功","转出成功","微信转账成功","转账完成","已转账","已转出")

    fun transferPage(pkg: String, activity: String) =
        pkg == PaymentParser.WX && activity.substringAfterLast('.') in
            setOf("RemittanceResultNewUI", "RemittanceResultUI")

    fun transferText(lines: List<String>) = lines.any { transfer.containsMatchIn(it) || waiting.matches(it) }

    // The beneficiary is used only to establish direction, never retained.
    // Only a closed set of payer-side fields is accepted. An unrecognized
    // line may be a cancellation, another amount or a second transaction.
    fun outgoing(source: String, fields: List<String>, remittance: Boolean = false): PaymentEvent? {
        if (fields.size !in 1..32) return null
        val lines = fields.map { it.replace(spaces, "") }
        if (lines.any { it.length > 160 || excluded.containsMatchIn(it) || unsafe.containsMatchIn(it) }) return null
        var transferEvidence = remittance
        var confirmed = false
        var recipientName: String? = null
        var pending = false
        var amount: Long? = null
        var orderNumber: String? = null
        fun addRecipient(name: String): Boolean {
            if (name.length !in 1..40 || invalidShop.containsMatchIn(name) ||
                transfer.containsMatchIn(name) || name in setOf("我","你","您","余额","零钱","好友") ||
                (recipientName != null && recipientName != name)) return false
            recipientName = name
            return true
        }
        var i = 0
        while (i < lines.size) {
            val line = lines[i++]
            val direct = sent.matchEntire(line)
            val target = to.matchEntire(line)
            val detail = transferAmount.matchEntire(line)
            val number = order.matchEntire(line)
            var value = line
            when {
                waiting.matches(line) -> {
                    transferEvidence = true
                    pending = true
                    continue
                }
                line in resultTitles -> { confirmed = true; transferEvidence = true; continue }
                line in success || line == "对方已收款" || line == "对方已收钱" -> { confirmed = true; continue }
                line in completed || line in setOf("微信支付","支付宝","微信转账") -> continue
                number != null -> {
                    if (orderNumber != null && orderNumber != number.groupValues[1]) return null
                    orderNumber = number.groupValues[1]
                    continue
                }
                direct != null -> {
                    val (_, prefix, name, suffix, rest) = direct.destructured
                    if (!addRecipient(name)) return null
                    transferEvidence = true
                    if (prefix.isNotEmpty() || suffix.isNotEmpty()) confirmed = true
                    if (rest.isEmpty()) continue
                    value = rest
                }
                target != null -> {
                    val (prefix, key, name) = target.destructured
                    if (key.startsWith("转")) {
                        transferEvidence = true
                        if (prefix.isNotEmpty()) confirmed = true
                    } else if (prefix.isNotEmpty()) return null
                    if (!addRecipient(name.ifEmpty { lines.getOrNull(i++).orEmpty() })) return null
                    continue
                }
                detail != null -> {
                    if (line.startsWith("转")) transferEvidence = true
                    value = detail.groupValues[1].ifEmpty { lines.getOrNull(i++).orEmpty() }
                }
            }
            if (value == "¥" || value == "￥") value += lines.getOrNull(i++).orEmpty()
            val match = money.matchEntire(value) ?: return null
            if (detail == null && match.groupValues[1].isEmpty() && match.groupValues[3].isEmpty() &&
                !value.startsWith("人民币")) return null
            val fen = amountFen(match) ?: return null
            if (amount != null && amount != fen) return null
            amount = fen
        }
        if (!transferEvidence || !confirmed || amount == null) return null
        if (pending) return WaitingForCollection
        if (recipientName == null) return null
        return PaymentResult(ParsedPayment(source, "", amount, false, outgoing = true),
            orderNumber?.let { PaymentParser.digest("$source|$it") }.orEmpty())
    }

    fun supports(pkg: String, activity: String): Boolean {
        val page = activity.substringAfterLast('.')
        // Do not inspect chat, web browsers, account history or number pads.
        return when (pkg) {
            PaymentParser.WX -> transferPage(pkg, activity) || page in wxResults
            PaymentParser.ALI -> page in aliResults
            else -> false
        }
    }

    // A shared WebView, wallet history or embedded checkout is not a result
    // window. Historical details are read only from user-selected images.
    private val wxResults = setOf("WalletOrderInfoUI", "WalletOrderInfoNewUI",
        "WalletOrderInfoOldUI", "WalletMixOrderInfoUI", "WalletPaidOrderUI",
        "WalletPayUI", "WalletPayDeductUI", "WalletPayFinishUI")
    private val aliResults = setOf("PayResultActivity", "PaymentResultActivity",
        "PaySuccessActivity", "MspResultActivity", "FlyBirdWindowActivity",
        "TransProcessPayActivity", "MspContainerActivity", "MspUniRenderActivity")

    fun fields(nodes: List<String>, remittance: Boolean = false): List<String>? {
        if (nodes.size !in 1..96) return null
        val raw = nodes.flatMap { it.lines() }.map { it.trim().replace(spaces,"") }
            .filter { it.isNotEmpty() }
        val lines = mutableListOf<String>()
        for (line in raw) {
            if (lines.isNotEmpty() && orderLabel.matches(lines.last())) {
                val joined = lines.removeAt(lines.lastIndex) + line
                if (orderNumber(joined) == null) return null
                lines.add(joined)
            } else lines.add(line)
        }
        if (lines.lastOrNull()?.let(orderLabel::matches) == true) return null
        if (lines.size > 112 || lines.any { it.length > 160 || excluded.containsMatchIn(it) }) return null
        if (lines.none { it in completed }) return null
        if (!remittance && !transferText(lines) &&
            (lines.count { it in success } != 1 || lines.any { "已收款" in it || "已收钱" in it ||
                "本人" in it || "自己" in it || "还贷" in it || "还钱" in it })) return null
        return lines
    }

    fun parse(pkg: String, nodes: List<String>): PaymentResult? = event(pkg, nodes) as? PaymentResult

    fun event(pkg: String, nodes: List<String>, remittance: Boolean = false): PaymentEvent? {
        val source = when(pkg) { PaymentParser.WX -> "wx"; PaymentParser.ALI -> "ali"; else -> return null }
        val data = fields(nodes, remittance) ?: return null
        if (remittance || transferText(data)) return outgoing(source, data, remittance)
        val lines = data.takeWhile { !ad.containsMatchIn(it) }
        val amounts = mutableSetOf<Long>()
        val names = mutableSetOf<String>()
        val orders = mutableSetOf<String>()
        var labeled = false
        var inferred = false
        var anchored = false
        for ((i, line) in lines.withIndex()) {
            val next = lines.getOrNull(i + 1).orEmpty()
            val nextMoney = if (next in setOf("¥", "￥")) next + lines.getOrNull(i + 2).orEmpty() else next
            val detail = label.matchEntire(line)
            // A second standalone currency value is not a discount label.
            // Never choose one of two contradictory settlement amounts.
            money.matchEntire(line)?.let { standalone ->
                if (standalone.groupValues[1].isNotEmpty() || standalone.groupValues[3].isNotEmpty()) {
                    amounts.add(amountFen(standalone) ?: return null)
                }
            }
            var candidate = when {
                detail != null -> detail.groupValues[2].ifEmpty { nextMoney }
                line in success -> nextMoney
                else -> ""
            }
            // Some WeChat/Alipay receipts put the shop between the success
            // heading and the amount. Inferred layouts always require review.
            if (line in success && !money.matches(candidate) && next.length in 2..40 &&
                !invalidShop.containsMatchIn(next) && !ad.containsMatchIn(next) &&
                !next.contains("领券") && !label.matches(next)) {
                val following = lines.getOrNull(i + 2).orEmpty()
                if (money.matches(following)) {
                    names.add(next)
                    candidate = following
                    inferred = true
                }
            }
            if (line in success && recipient.matches(next)) {
                val following = lines.getOrNull(i + 2).orEmpty()
                if (money.matches(following)) {
                    candidate = following
                    inferred = true
                }
            }
            val match = money.matchEntire(candidate)
            if (match != null && (detail != null || match.groupValues[1].isNotEmpty() || match.groupValues[3].isNotEmpty())) {
                val fen = amountFen(match) ?: return null
                amounts.add(fen)
                anchored = true
                if (detail != null) labeled = true
            } else if (detail != null) return null
            recipient.matchEntire(line)?.let { shop ->
                val name = shop.groupValues[1].ifEmpty { next }
                if (name.length in 2..40 && !invalidShop.containsMatchIn(name)) names.add(name)
            }
            orderNumber(line)?.let(orders::add)
        }
        if (!anchored) return null
        val fen = amounts.singleOrNull() ?: return null
        if (orders.size > 1 || names.size > 1) return null
        val merchant = names.singleOrNull().orEmpty()
        val confident = !inferred && merchant.isNotEmpty() && (labeled || source == "wx")
        val row = ParsedPayment(source,merchant,fen,confident)
        val orderId = orders.singleOrNull()?.let { PaymentParser.digest("$source|$it") }.orEmpty()
        return PaymentResult(row, orderId)
    }
}
