package dev.sierror.ledger

/** Only the payer's immediate result is eligible. History, requests and chat
 * bubbles are not receipts. Never persist page text or an actual order number. */
internal sealed interface PaymentEvent
internal data class PaymentResult(val row: ParsedPayment, val orderId: String = "") : PaymentEvent
// A status only. In particular, no amount or contact can enter the inbox.
internal object WaitingForCollection : PaymentEvent

/** The system already coalesces accessibility events (24ms in both XMLs).
 * Visit the result immediately, then retry a partially populated tree twice.
 * A change may bring a retry forward but cannot start an endless timer. */
internal object ResultTiming {
    fun delay(attempts: Int, elapsed: Long, changed: Boolean): Long? {
        val interval = when {
            attempts == 0 -> 0L
            attempts >= 3 -> if (changed) 1200L else return null
            changed -> 48L
            attempts == 1 -> 100L
            else -> 250L
        }
        return (interval - elapsed).coerceAtLeast(0L)
    }
}

internal object PaymentResults {
    private val success = setOf("支付成功", "付款成功", "支付完成", "付款完成")
    private val completed = setOf("完成", "返回商家", "返回商户", "返回商家应用", "返回应用", "返回商家服务",
        "返回商户应用", "返回京东", "返回京东商城")
    private val returnCountdown = Regex("""^(?:[1-9]秒后(?:自动)?|自动)返回(?:商家|商户|应用|京东)(?:应用)?$""")
    private val notFinal = Regex("""未完成|未成功|未扣款|未生效|尚未支付|待扣款|待确认支付|等待付款|等待支付|无效|已关闭|已中止|已作废|已拒绝|已过期""")
    private val excluded = Regex("失败|待付款|未付款|待支付|未支付|支付中|处理中|交易关闭|取消|退款|退回|退还|撤销|撤回|收款成功|收款码|二维码收款|收款到账|到账|转入|收到|收款通知|已收取|还款|还信用卡|充值|提现|代付|账单详情|交易详情|转账详情|聊天记录|按住说话|密码|验证码|指纹|人脸|外币|美元|港币|港元|日元|韩元|汇率|[€$]|USD|JPY|HKD")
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
    private val invalidShop = Regex("""[¥￥<>@:/\\]|[0-9]{6,}|\p{C}|支付|收款|付款|消费|红包|优惠|折扣|立减|减免|返现|积分|账户|方式|完成|返回|账单|详情|余额|订单|广告|银行卡|会员|交易|金额|原价|现价|零钱|待付|待收|手续费|补贴|领券|节省|[0-9]元""")
    private val additionalMoney = Regex("""[¥￥]\d|\d元""")
    private val ad = Regex("""^(支付有礼|支付有福利|支付有优惠|支付后优惠|领优惠|为你推荐|推荐服务|广告)""")
    private val spaces = Regex("""\s+""")
    private val transfer = Regex("转账|转帐|转出|转给|转至|汇款|待确认|待收款|待收钱|待领取|未收款|未领取|未收钱|等对方|待对方|对方已收|对方确认收款|对方收款后")
    private val unsafe = Regex("本人|自己|我的|给我|向我|给你|给您|向你|向您|收到|转回|银行卡|零钱通|余额宝|提现|信用卡|还贷|贷款|还钱|借款|代还|红包|手续费|群聊|https?://")
    private val waiting = Regex("""(?:(?:请)?(?:等待|等|待)对方|对方(?:尚)?未)(?:确认|(?:确认)?(?:收款|收钱|领取|接收))|待收款|待收钱|待领取""")
    private val retractable = Regex("""^对方确认(?:收钱|收款)前[，,]?可(?:发起)?撤回[。]?$""")
    private val sent = Regex("""^(你|您)?(已(?:经)?(?:成功)?|成功)?向(.{1,40}?)(?:成功)?(?:转账|转出)(成功|了)?[：:]?(.*)$""")
    private val sentTo = Regex("""^((?:你|您)?已(?:经)?(?:成功)?(?:转账给|转给|转账至))(.{1,40}?)([¥￥]\d+(?:\.\d{1,2})?元?)$""")
    private val to = Regex("""^((?:你|您)?已(?:经)?(?:成功)?)?(转账给|转给|转账至|收款方|收款人|收款账户)[：:]?(.*)$""")
    private val transferAmount = Regex("""^(?:转账金额|转出金额|实付金额|付款金额|支付金额|金额)[：:]?(.*)$""")
    private val resultTitles = setOf("转账成功","转出成功","微信转账成功","转账完成","已转账","已转出","已成功转账")

    private val transferResults = setOf("RemittanceResultNewUI", "RemittanceResultUI",
        "RemittanceResultNewV2UI", "RemittanceResultV2UI", "RemittanceResultNewUIV2")
    fun transferPage(pkg: String, activity: String) =
        pkg == PaymentParser.WX && activity.substringAfterLast('.') in transferResults

    fun transferText(lines: List<String>) = lines.any { transfer.containsMatchIn(it) || waiting.matches(it) }

    // The beneficiary is used only to establish direction, never retained.
    // Only a closed set of payer-side fields is accepted. An unrecognized
    // line may be a cancellation, another amount or a second transaction.
    fun outgoing(source: String, fields: List<String>, remittance: Boolean = false): PaymentEvent? {
        if (fields.size !in 1..32) return null
        val lines = fields.map { it.replace(spaces, "") }
        if (lines.any { it.length > 160 || excluded.containsMatchIn(it) || unsafe.containsMatchIn(it) ||
                notFinal.containsMatchIn(it) }) return null
        var transferEvidence = remittance
        var payerHeader = false
        var confirmed = false
        var recipientName: String? = null
        var pending = false
        var collected = false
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
            val inline = sentTo.matchEntire(line)
            val target = to.matchEntire(line)
            val detail = transferAmount.matchEntire(line)
            val number = order.matchEntire(line)
            var value = line
            when {
                waiting.matches(line) -> {
                    pending = true
                    continue
                }
                line in resultTitles -> { confirmed = true; transferEvidence = true; payerHeader = true; continue }
                line in success -> { confirmed = true; continue }
                line == "对方已收款" || line == "对方已收钱" -> { confirmed = true; collected = true; continue }
                line in completed || line in setOf("微信支付","支付宝","微信转账","微信支付凭证") -> continue
                number != null -> {
                    if (orderNumber != null && orderNumber != number.groupValues[1]) return null
                    orderNumber = number.groupValues[1]
                    continue
                }
                inline != null -> {
                    if (!addRecipient(inline.groupValues[2])) return null
                    transferEvidence = true
                    confirmed = true
                    value = inline.groupValues[3]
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
        if (!transferEvidence || !confirmed) return null
        if (pending) return if (!collected) WaitingForCollection else null
        if (amount == null || recipientName == null && !(remittance && payerHeader)) return null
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
        "WalletPayFinishUI", "WalletPayResultUI", "WalletPaySuccessUI",
        "WalletOrderInfoNewUIV2", "WalletOrderInfoNewV2UI", "WalletOrderInfoV2UI")
    private val aliResults = setOf("PayResultActivity", "PaymentResultActivity",
        "PaySuccessActivity", "MspResultActivity", "PaymentSuccessActivity")

    // An unknown result activity can explain a miss without permitting a
    // tree read. Never pass the activity or package name to diagnostics.
    private val unknownWx = Regex("""(?:WalletPayResult|WalletOrderInfo|WalletPaySuccess|RemittanceResult)[A-Za-z0-9]{0,20}UI(?:V\d+)?""")
    private val unknownAli = Regex("""(?:PayResult|PaymentResult|MspResult|PaySuccess|PaymentSuccess)[A-Za-z0-9]{0,20}Activity""")
    fun unsupportedResult(pkg: String, activity: String): Boolean {
        if (supports(pkg, activity)) return false
        val page = activity.substringAfterLast('.')
        return when (pkg) {
            PaymentParser.WX -> unknownWx.matches(page)
            PaymentParser.ALI -> unknownAli.matches(page)
            else -> false
        }
    }

    // Never split a comma between digits. The money grammar validates
    // grouping and rejects a malformed price instead of keeping its prefix.
    private val grouped = Regex("""(?<!\d)[，,]|[，,](?!\d)|。""")
    private val priceSuffix = Regex("""^\.\d+$""")
    private val successAmount = Regex("""^(支付成功|付款成功|支付完成|付款完成)[：:]?([￥¥]\d[\d,.]*元?|\d[\d,.]*元)$""")
    fun fields(nodes: List<String>, remittance: Boolean = false): List<String>? {
        if (nodes.size !in 1..96) return null
        val raw = nodes.flatMap { it.lines() }.map { it.trim().replace(spaces,"") }
            .flatMap { if (retractable.matches(it)) listOf("待对方收款") else it.split(grouped) }
            .filter { it.isNotEmpty() }
        val lines = mutableListOf<String>()
        for (line in raw) {
            val inline = successAmount.matchEntire(line)
            if (priceSuffix.matches(line)) return null
            if (lines.lastOrNull() in setOf("¥", "￥")) {
                val joined = lines.removeAt(lines.lastIndex) + line
                if (!money.matches(joined)) return null
                lines.add(joined)
            } else if (lines.isNotEmpty() && orderLabel.matches(lines.last())) {
                val joined = lines.removeAt(lines.lastIndex) + line
                if (orderNumber(joined) == null) return null
                lines.add(joined)
            } else if (inline != null) {
                lines.add(inline.groupValues[1])
                lines.add(inline.groupValues[2])
            } else if (returnCountdown.matches(line)) {
                lines.add("返回商家")
            } else lines.add(line)
        }
        if (lines.lastOrNull()?.let(orderLabel::matches) == true || lines.lastOrNull() in setOf("¥","￥")) return null
        if (lines.size > 112 || lines.any { it.length > 160 || excluded.containsMatchIn(it) ||
                notFinal.containsMatchIn(it) }) return null
        if (lines.none { it in completed }) return null
        if (!remittance && !transferText(lines) &&
            (lines.count { it in success } != 1 || lines.any {
                ("收款" in it && !recipient.matches(it)) || "收钱" in it || "已收" in it ||
                "本人" in it || "自己" in it || "还贷" in it || "还钱" in it || "给你" in it || "向你" in it })) return null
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
            val detail = label.matchEntire(line)
            // A second standalone currency value is not a discount label.
            // Never choose one of two contradictory settlement amounts.
            money.matchEntire(line)?.let { standalone ->
                if (standalone.groupValues[1].isNotEmpty() || standalone.groupValues[3].isNotEmpty()) {
                    amounts.add(amountFen(standalone) ?: return null)
                }
            }
            var candidate = when {
                detail != null -> detail.groupValues[2].ifEmpty { next }
                line in success -> next
                else -> ""
            }
            // Some WeChat/Alipay receipts put the shop between the success
            // heading and the amount. Inferred layouts always require review.
            if (line in success && !money.matches(candidate) && next.length in 2..40 &&
                !invalidShop.containsMatchIn(next) && !ad.containsMatchIn(next) &&
                !recipient.matches(next) && !label.matches(next)) {
                val following = lines.getOrNull(i + 2).orEmpty()
                if (money.matches(following)) {
                    names.add(next)
                    candidate = following
                    inferred = true
                }
            }
            val target = recipient.matchEntire(next)
            if (line in success && target != null) {
                val separateName = target.groupValues[1].isEmpty()
                val name = if (separateName) lines.getOrNull(i + 2).orEmpty() else target.groupValues[1]
                if (invalidShop.containsMatchIn(name) || name.length !in 2..40) continue
                val following = lines.getOrNull(i + if (separateName) 3 else 2).orEmpty()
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
            // Promotional and balance fields may explain a different value;
            // they never identify the settlement and must not enable auto-post.
            if (detail == null && !money.matches(line) && additionalMoney.containsMatchIn(line)) {
                if ("实付" in line || "付款" in line || "支付" in line) return null
                inferred = true
            }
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
