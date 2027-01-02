package dev.sierror.ledger

/** Only the payer's immediate result is eligible. History, requests and chat
 * bubbles are not receipts. Never persist page text or an actual order number. */
internal sealed interface PaymentEvent
internal data class PaymentResult(val row: ParsedPayment, val orderId: String = "") : PaymentEvent
// A status only. In particular, no amount or contact can enter the inbox.
internal object WaitingForCollection : PaymentEvent

/** Coalesce tree reads here, not window transitions in the system queue.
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
    private val success = setOf("支付成功", "付款成功", "支付完成", "付款完成",
        "扫码付款成功", "扫码支付成功", "订单支付成功", "订单付款成功", "消费成功", "交易成功",
        "付款已成功", "支付已成功")
    private val completed = setOf("完成", "返回商家", "返回商户", "返回商家应用", "返回应用", "返回商家服务",
        "返回商户应用", "返回京东", "返回京东商城", "回首页", "返回首页", "继续购物", "返回商家小程序")
    private val returnCountdown = Regex("""^(?:[1-9]秒后(?:自动)?|自动)返回(?:商家|商户|应用|京东)(?:应用)?$""")
    private val notFinal = Regex("""未完成|未成功|未扣款|未生效|未能|待扣款|待确认支付|等待付款|等待支付|无效|已关闭|已中止|已作废|已拒绝|已过期|付款中|扣款中|待付|待转账|未转账|未转出|不成功|确认支付|确认付款|立即支付|立即付款|请支付|继续付款|去付款|去支付|安全验证|信息验证|提交订单|订单详情|历史账单|全部账单|交易记录""")
    private val excluded = Regex("失败|待付款|未付款|待支付|未支付|支付中|处理中|交易关闭|取消|退款|退回|退还|撤销|撤回|收款成功|收款码|二维码收款|收款到账|到账|转入|收到|收款通知|已收取|还款|还信用卡|充值|提现|代付|账单详情|交易详情|转账详情|聊天记录|按住说话|密码|验证码|指纹|人脸|外币|美元|港币|港元|日元|韩元|汇率|[€$]|USD|JPY|HKD")
    private val label = Regex("""^(实付金额|实际支付金额|实际付款金额|实际支付|实际付款|实付款|实付|支付金额|付款金额|消费金额)[：:]?(.*)$""")
    private val unresolved = Regex("""请稍候|请稍等|待处理|待查询|待扣费|未扣费|未付清|未确认|未结算|查询中|支付结果未知|正在支付|正在付款|支付结果确认中|等待|(?:此次|本次)?(?:支付|付款)成功后""")
    private val payerCode = Regex("""^(?:付款方式[：:]?|支付方式[：:]?)?(?:扫(?:描)?(?:个人|商家|对方)?收款码(?:付款|支付)|向(?:个人|商家|对方)收款码付款)$""")
    private val money = Regex("""^(?:人民币)?([¥￥]?)((?:\d{1,3}(?:,\d{3}){1,2}|\d{1,7})(?:\.\d{1,2})?)(元?)$""")
    private val recipient = Regex("""^(?:收款方全称|收款方|收款人|商家名称|商户名称|商户全称|商户|商家|付款给|支付给)[：:]?(.*)$""")
    private val shopOrder = Regex("""^(?:订单号|订单编号|交易单号)[：:]?([0-9]{8,36})$""")
    private val order = Regex("""^(?:微信支付订单号|支付宝交易号|交易单号)[：:]?([0-9]{16,36})$""")
    private val orderLabel = Regex("""^(微信支付订单号|支付宝交易号|交易单号)[：:]?$""")
    fun orderNumber(line: String) = order.matchEntire(line)?.groupValues?.get(1)

    private fun amountFen(match: MatchResult): Long? {
        val value = match.groupValues[2].replace(",", "")
        if (value.substringBefore('.').length > 7) return null
        return value.toBigDecimal().movePointRight(2).longValueExact().takeIf { it > 0 }
    }
    private val invalidShop = Regex("""[¥￥<>@:/\\]|[0-9]{6,}|\p{C}|支付|收款|付款|消费|红包|优惠|折扣|立减|减免|返现|积分|账户|方式|完成|返回|账单|详情|余额|订单|广告|银行卡|会员|交易|金额|价格|原价|现价|零钱|待付|待收|手续费|补贴|领券|领取|奖励|节省|[0-9]元""")
    private val additionalMoney = Regex("""[¥￥]\d|\d元""")
    private val ad = Regex("""^(支付有礼|支付有福利|支付有优惠|支付后优惠|领优惠|为你推荐|推荐服务|广告)""")
    private val spaces = Regex("""\s+""")
    private val transfer = Regex("转账|转帐|转出|转给|转至|汇款|待确认|待收款|待收钱|待领取|未收款|未领取|未收钱|等对方|待对方|对方已收|对方确认收款|对方收款后")
    private val unsafe = Regex("本人|自己|我的|给我|向我|给你|给您|向你|向您|收到|转回|银行卡|零钱通|余额宝|提现|信用卡|还贷|贷款|还钱|借款|代还|红包|手续费|群聊|https?://")
    private val waiting = Regex("""(?:(?:请)?(?:等待|等|待)对方|对方(?:尚)?未)(?:确认|(?:确认)?(?:收款|收钱|领取|接收))|待收款|待收钱|待领取|(?:等待|待).{1,40}确认收[钱款]""")
    private val retractable = Regex("""^对方确认(?:收钱|收款)前[，,]?可(?:发起)?撤回[。]?$""")
    private val sent = Regex("""^(你|您)?(已(?:经)?(?:成功)?|成功)?向(.{1,40}?)(?:成功)?(?:转账|转出)(成功|了)?[：:]?(.*)$""")
    private val sentTo = Regex("""^((?:你|您)?已(?:经)?(?:成功)?(?:转账给|转给|转账至))(.{1,40}?)([¥￥]\d+(?:\.\d{1,2})?元?)$""")
    private val to = Regex("""^((?:你|您)?已(?:经)?(?:成功)?)?(转账给|转给|转账至|转至|收款方|收款人|收款账户|给)[：:]?(.*)$""")
    private val method = Regex("""^(?:付款方式|支付方式)[：:]?(?:零钱通?|余额宝?|花呗|银行卡|(?:[\p{IsHan}]{2,12}银行)?(?:储蓄卡|信用卡|借记卡))(?:[（(]\d{4}[）)])?$""")
    private val transferAmount = Regex("""^(?:转账金额|转出金额|实付金额|付款金额|支付金额|金额)[：:]?(.*)$""")
    private val resultTitles = setOf("转账成功","转出成功","微信转账成功","转账完成","已转账","已转出","已成功转账","转账已成功","已转账成功")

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
        if (lines.any { it.length > 160 || excluded.containsMatchIn(it) ||
                unsafe.containsMatchIn(it) && !method.matches(it) || notFinal.containsMatchIn(it) }) return null
        var transferEvidence = remittance
        var payerHeader = false
        var confirmed = false
        var recipientName: String? = null
        var pending = false
        var collected = false
        var amount: Long? = null
        var orderNumber: String? = null
        fun addRecipient(name: String): Boolean {
            if (name.length !in 1..40 || invalidShop.containsMatchIn(name.removeSuffix("收款人")) ||
                name == "收款人" || money.matches(name) || method.matches(name) ||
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
                line in completed || method.matches(line) ||
                    line in setOf("微信支付","支付宝","微信转账","微信支付凭证") -> continue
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
                    if (line.startsWith("给") && !payerHeader && lines.none { it in resultTitles }) return null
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
        if (!confirmed) return null
        if (pending) return if (!collected) WaitingForCollection else null
        if (!transferEvidence) return null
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
            PaymentParser.UNION -> (page in paymentResults || page == "UPPayResultActivity") &&
                (activity == page || activity.startsWith("$pkg."))
            in PaymentParser.SHOPS -> page in paymentResults && (activity == page || activity.startsWith("$pkg.")) ||
                PaymentParser.SHOPS[pkg] == "jd" && activity in jdResults
            else -> false
        }
    }

    // These are payment-specific result screens. A checkout container may
    // also show authentication or a pre-payment form and is handled separately.
    private val paymentResults = setOf("PayResultActivity", "PaymentResultActivity",
        "PaySuccessActivity", "PaymentSuccessActivity")
    private val jdResults = setOf("com.jd.lib.cashier.complete.view.CashierCompleteActivity",
        "com.jingdong.app.mall.bundle.cashierfinish.view.CashierUserContentCompleteActivity")
    private val wxResults = setOf("WalletOrderInfoUI", "WalletOrderInfoNewUI",
        "WalletOrderInfoOldUI", "WalletMixOrderInfoUI", "WalletPaidOrderUI",
        "WalletPayFinishUI", "WalletPayResultUI", "WalletPaySuccessUI",
        "WalletOrderInfoNewUIV2", "WalletOrderInfoNewV2UI", "WalletOrderInfoV2UI")
    private val aliResults = paymentResults + "MspResultActivity"
    private val aliContainers = setOf("com.alipay.android.msp.ui.views.MspContainerActivity",
        "com.alipay.android.app.flybird.ui.window.FlyBirdWindowActivity")
    private val wxContainers = setOf("com.tencent.mm.plugin.wallet.pay.ui.WalletPayUI",
        "com.tencent.mm.plugin.lite.ui.WxaLiteAppLiteUI",
        "com.tencent.mm.plugin.lite.ui.WxaLiteAppTransparentLiteUI")

    // Only the exact checkout components. Never opt into a general browser,
    // React host, shopping home, order detail or conversation by substring.
    fun isContainer(pkg: String, activity: String): Boolean = when (pkg) {
        PaymentParser.ALI -> activity in aliContainers
        PaymentParser.WX -> activity in wxContainers
        else -> when (PaymentParser.SHOPS[pkg]) {
            "taobao" -> activity in aliContainers
            "meituan", "waimai" -> activity == "com.meituan.android.hybridcashier.HybridCashierActivity"
            else -> false
        }
    }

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
    private val grouped = Regex("""(?<!\d)[，,]|[，,](?!\d)|[。；;]""")
    private val priceSuffix = Regex("""^\.\d{1,2}元?$""")
    private val integerPart = Regex("""^[¥￥]?\d{1,7}$""")
    private val decimal = Regex("""^\d{1,7}\.\d{2}$""")
    private val signedTransfer = Regex("""^[−-]([¥￥]?\d{1,7}\.\d{2}元?)$""")
    private val joinedResult = Regex("""^(扫码支付成功|扫码付款成功|支付成功|付款成功|支付完成|付款完成|转账成功|转账完成|转出成功)[：:]?([−-]?[￥¥]?\d[\d,.]*元?|[￥¥])?(完成|返回商家|返回商户|返回应用)?$""")
    private val inlineRecipient = Regex("""^(向.{1,40}?付款|付款给.{1,40}?|支付给.{1,40}?|收款人[：:]?.{1,40}?|转账给.{1,40}?)([￥¥]\d[\d,.]*元?)$""")
    private val joinedPayment = Regex("""^(支付成功|付款成功)([￥¥]\d[\d,.]*元?|\d[\d,.]*元)((?:付款给|支付给|收款人[：:]?)[^￥¥\d]{1,40}?)(完成|返回商家)?$""")
    private val paidTo = Regex("""^向(.{1,40}?)付款$""")
    private val secondary = Regex("""^(?:原价|商品金额|商品价格|订单金额|优惠金额|已优惠|商家优惠|商户优惠|平台优惠|优惠|立减|补贴|已立减|代金券|消费券|抵扣券|红包金额|节省金额)[：:]?$""")
    private val fieldBreak = Regex("""\s+(?=付款方式|支付方式|商家优惠|实际支付金额|实际付款金额|完成$|返回商家$)""")
    private val unresolvedSplit = setOf("支付中", "付款中", "交易中", "扣款中", "处理中", "待支付", "待付款", "收款成功")
    private val methodLabel = Regex("""^(?:付款方式|支付方式)[：:]?$""")
    private val partialStatus = setOf("扫码支付","扫码付款","支付","付款","转账","转出")
    private val forbiddenFragment = setOf("待","未","尚未","未能","不","请","确认","立即","取消","正在","等待")
    private val checkoutSpaces = Regex("""[\s\p{Z}\u200B\u200E\u200F\u2060\uFEFF]+""")
    private val brand = Regex("""^(?:支付宝|微信支付|支付结果[：:]|付款结果[：:])(?=(?:支付成功|付款成功|转账成功))""")
    private val award = Regex("""^(?:[¥￥]?\d{1,4}(?:\.\d{1,2})?元)?(?:优惠券|抵扣券|代金券|立减券)(?:已到账|到账|已领取|已发放)$""")
    private val reverseResult = Regex("""^([¥￥]\d[\d,.]*元?|\d[\d,.]*元)(支付成功|付款成功)(完成|返回商家)?$""")
    private val paymentName = Regex("""^(?:收款方|收款人|付款给|支付给)[：:]?(.*)$""")
    private val oneDigit = Regex("""^\d$""")

    // A checkout may expose individual glyphs as nodes. Join only these
    // exact headings. In particular, "成功" alone never signals a payment.
    private fun checkoutFields(input: List<String>): List<String> {
        val result = mutableListOf<String>()
        var i = 0
        while (i < input.size) {
            var field = input[i++].replaceFirst(brand, "")
            if (field.length == 1 && field[0] in "支付转" && i + 2 < input.size) {
                val header = field + input[i] + input[i+1] + input[i+2]
                if (header in success || header in resultTitles) {
                    field = header
                    i += 3
                }
            }
            val reverse = reverseResult.matchEntire(field)
            when {
                reverse != null -> result.addAll(reverse.groupValues.drop(1).filter(String::isNotEmpty))
                field.endsWith("按钮") && field.dropLast(2) in completed -> result.add(field.dropLast(2))
                award.matches(field) -> result.add("优惠券")
                else -> result.add(field)
            }
        }
        return result
    }

    // Rejoin only delimited pieces of a single field, never concatenate all
    // numbers on the page. Reject a broken suffix instead of booking its prefix.
    private fun normalized(nodes: List<String>, cashier: Boolean): List<String>? {
        if (nodes.size !in 1..128 || nodes.any { it.length > 320 }) return null
        val split = nodes.flatMap { it.lines() }.flatMap { it.trim().split(fieldBreak) }
            .map { it.replace(if (cashier) checkoutSpaces else spaces,"") }
            .flatMap { if (retractable.matches(it)) listOf("待对方收款") else it.split(grouped) }
            .filter { it.isNotEmpty() }
        if (split.size > 160) return null
        val raw = if (cashier) checkoutFields(split) else split
        val lines = mutableListOf<String>()
        var i = 0
        while (i < raw.size) {
            var line = raw[i++]
            val next = raw.getOrNull(i).orEmpty()
            if (line in forbiddenFragment || line in setOf("+","-","−") ||
                line in unresolvedSplit || line + next in unresolvedSplit ||
                line.endsWith("未") && (next in partialStatus || next in success ||
                    next in resultTitles || next == "成功" || next == "完成")) return null
            if (line in partialStatus && next in setOf("成功","完成")) line += raw[i++]
            if (methodLabel.matches(line) && method.matches(line + next)) line += raw[i++]
            if (orderLabel.matches(line)) {
                line += raw.getOrNull(i++) ?: return null
                if (orderNumber(line) == null) return null
            }
            val merged = joinedPayment.matchEntire(line)
            if (merged != null) {
                lines.addAll(merged.groupValues.drop(1).filter(String::isNotEmpty))
                continue
            }
            val inline = joinedResult.matchEntire(line)
            val recipientWithAmount = inlineRecipient.matchEntire(line)
            if (inline != null) {
                lines.add(inline.groupValues[1])
                if (inline.groupValues[2].isEmpty()) {
                    if (inline.groupValues[3].isNotEmpty()) lines.add(inline.groupValues[3])
                    continue
                }
                line = inline.groupValues[2]
            } else if (recipientWithAmount != null) {
                val target = recipientWithAmount.groupValues[1]
                lines.add(paidTo.matchEntire(target)?.let { "付款给" + it.groupValues[1] } ?: target)
                line = recipientWithAmount.groupValues[2]
            }
            if (line == "¥" || line == "￥") {
                line += raw.getOrNull(i++) ?: return null
                if (!money.matches(line) && !(line.endsWith('.') && integerPart.matches(line.dropLast(1)))) return null
            }
            if (line.endsWith('.') && integerPart.matches(line.dropLast(1))) {
                val fraction = raw.getOrNull(i++) ?: return null
                if (!priceSuffix.matches(".$fraction")) return null
                line += fraction
            }
            if (integerPart.matches(line) && raw.getOrNull(i)?.startsWith('.') == true) {
                var suffix = raw[i++]
                if (suffix == ".") {
                    val fraction = raw.getOrNull(i++) ?: return null
                    suffix += fraction
                    if (cashier && oneDigit.matches(fraction)) {
                        if (!oneDigit.matches(raw.getOrNull(i).orEmpty())) return null
                        suffix += raw[i++]
                    }
                }
                if (!priceSuffix.matches(suffix)) return null
                line += suffix
            }
            if (line.startsWith('.')) return null
            if (money.matches(line) && raw.getOrNull(i) == "元") line += raw[i++]
            paidTo.matchEntire(line)?.let { line = "付款给" + it.groupValues[1] }
            lines.add(if (returnCountdown.matches(line)) "返回商家" else line)
            if (inline != null && inline.groupValues[3].isNotEmpty()) lines.add(inline.groupValues[3])
        }
        return lines
    }

    // Parents can repeat the heading or heading + price of their children.
    // Only fold adjacent identical pairs, never combine separate receipts.
    private fun collapseDescriptions(lines: List<String>): List<String> {
        val half = lines.size / 2
        if (half >= 3 && lines.size % 2 == 0 && lines.take(half) == lines.drop(half))
            return lines.take(half)
        val result = mutableListOf<String>()
        var i = 0
        while (i < lines.size) {
            val line = lines[i++]
            if (line in success) {
                if (line == result.lastOrNull()) continue
                if (result.size >= 2 && line == result[result.size - 2] &&
                    money.matches(result.last()) && result.last() == lines.getOrNull(i)) {
                    i++
                    continue
                }
            }
            result.add(line)
        }
        return result
    }

    private fun unsafeResult(lines: List<String>) = lines.size > 128 || lines.any {
        it.length > 160 || excluded.containsMatchIn(it) && !payerCode.matches(it) ||
            unresolved.containsMatchIn(it) && !waiting.matches(it) ||
            notFinal.containsMatchIn(it) || "另付" in it || "另行支付" in it || "另外支付" in it
    }

    private fun hasPayerEvidence(lines: List<String>) = lines.indices.any { i ->
        val line = lines[i]
        val match = paymentName.matchEntire(line)
        val name = match?.groupValues?.get(1)?.ifEmpty { lines.getOrNull(i + 1).orEmpty() }.orEmpty()
        method.matches(line) || payerCode.matches(line) || (name.length in 1..40 &&
            !invalidShop.containsMatchIn(name) && !money.matches(name) && name !in setOf("我","你","您"))
    }

    // Accessibility traversal need not follow the visual header/price order.
    // Accept a standalone price only at a known boundary. Unknown headings
    // (a balance, reward or payment request) never make an amount eligible.
    private fun cashierPrice(lines: List<String>, i: Int): Boolean {
        val price = lines[i]
        if (!money.matches(price) || !(price.startsWith('¥') || price.startsWith('￥') ||
                price.endsWith("元") || decimal.matches(price))) return false
        val previous = lines.getOrNull(i - 1)
        val next = lines.getOrNull(i + 1).orEmpty()
        if (previous == null || previous in completed || previous == "支付宝" || previous == "微信支付")
            return next in success || method.matches(next) || paymentName.matches(next)
        if (method.matches(previous) || payerCode.matches(previous)) return true
        val separateName = lines.getOrNull(i - 2)?.let { paymentName.matchEntire(it) }
            ?.groupValues?.get(1) == ""
        val name = if (separateName) previous else paymentName.matchEntire(previous)?.groupValues?.get(1)
        return !name.isNullOrEmpty() && !invalidShop.containsMatchIn(name) && !money.matches(name)
    }

    fun fields(nodes: List<String>, remittance: Boolean = false, container: Boolean = false,
               wallet: Boolean = false): List<String>? {
        val raw = normalized(nodes, wallet) ?: return null
        val lines = if (container) collapseDescriptions(raw) else raw
        if (unsafeResult(lines)) return null
        val signed = container && lines.any { it in resultTitles } && lines.any { signedTransfer.matches(it) }
        val returned = container && "返回" in lines && lines.any { method.matches(it) || payerCode.matches(it) }
        // Some immediate wallet results omit the bottom button from the
        // accessible tree. A separate payment method or payee can corroborate
        // the heading only on a review-only cashier. Never use this for OCR.
        if (lines.none { it in completed } && !signed && !returned &&
            !(wallet && lines.any { it in success } && hasPayerEvidence(lines))) return null
        if (!remittance && !transferText(lines) &&
            (lines.count { it in success } != 1 || lines.any {
                ("收款" in it && !recipient.matches(it) && !payerCode.matches(it)) || "收钱" in it || "已收" in it ||
                "本人" in it || "自己" in it || "还贷" in it || "还钱" in it ||
                "给你" in it || "向你" in it || "给您" in it || "向您" in it ||
                "向我" in it || "给我" in it || "入账" in it })) return null
        return lines
    }

    fun parse(pkg: String, nodes: List<String>): PaymentResult? = event(pkg, nodes) as? PaymentResult

    // Only classify a rejected tree. Return a code, never any source fields.
    fun failure(nodes: List<String>, remittance: Boolean, container: Boolean): String {
        val lines = normalized(nodes, container) ?: return "incomplete"
        if (remittance || transferText(lines)) return "unverifiedTransfer"
        if (lines.none { it in success }) return "noSuccess"
        if (unsafeResult(lines)) return "incomplete"
        val totals = mutableSetOf<Long>()
        val receipt = lines.takeWhile { !ad.containsMatchIn(it) }
        for ((i,line) in receipt.withIndex()) {
            if (secondary.matches(receipt.getOrNull(i - 1).orEmpty())) continue
            val detail = label.matchEntire(line)
            val value = detail?.groupValues?.get(2)?.ifEmpty { receipt.getOrNull(i + 1).orEmpty() } ?: line
            val match = money.matchEntire(value) ?: continue
            if (detail != null || value.contains('¥') || value.contains('￥') || value.endsWith("元") ||
                decimal.matches(value)) amountFen(match)?.let(totals::add)
        }
        return when {
            totals.size > 1 -> "ambiguousAmount"
            totals.isEmpty() -> "missingAmount"
            else -> "incomplete"
        }
    }

    fun event(pkg: String, nodes: List<String>, remittance: Boolean = false, container: Boolean = false): PaymentEvent? {
        val source = PaymentParser.source(pkg) ?: return null
        val wallet = container && (source == "ali" || source == "wx")
        val data = fields(nodes, remittance, container, wallet) ?: return null
        if (remittance || transferText(data)) {
            if (source == "shop" || source == "union") return null
            // FlyBird can render a signed debit and a separate "给…" line
            // without a finish button. Require both a transfer and a payee.
            val signed = container && source == "ali" && data.any { it in resultTitles } &&
                data.count { signedTransfer.matches(it) } == 1
            if (!signed && data.none { it in completed }) return null
            val lines = if (!signed) data else data.map {
                signedTransfer.matchEntire(it)?.groupValues?.get(1)?.let { price ->
                    if (decimal.matches(price)) "¥$price" else price
                } ?: it
            }
            return outgoing(source, lines, remittance)
        }
        val lines = data.takeWhile { !ad.containsMatchIn(it) }
        if (lines.none { it in success } || data.drop(lines.size).any { label.matches(it) }) return null
        val amounts = mutableSetOf<Long>()
        val names = mutableSetOf<String>()
        val orders = mutableSetOf<String>()
        var labeled = false
        var inferred = container || source == "shop" || source == "union"
        var anchored = false
        val personal = lines.any { it.startsWith("收款人") || it.startsWith("给") || payerCode.matches(it) ||
            container && (it.startsWith("付款给") || it.startsWith("支付给")) }
        for ((i, line) in lines.withIndex()) {
            val next = lines.getOrNull(i + 1).orEmpty()
            val previous = lines.getOrNull(i - 1).orEmpty()
            if (secondary.matches(previous) && money.matches(line.removePrefix("-").removePrefix("−"))) {
                inferred = true
                continue
            }
            if (signedTransfer.matches(line) || line.startsWith("+") ||
                (line.startsWith("-") || line.startsWith("−")) && money.matches(line.drop(1))) return null
            val detail = label.matchEntire(line)
            // A second standalone currency value is not a discount label.
            // Never choose one of two contradictory settlement amounts.
            money.matchEntire(line)?.let { standalone ->
                if (standalone.groupValues[1].isNotEmpty() || standalone.groupValues[3].isNotEmpty() ||
                    decimal.matches(line)) {
                    amounts.add(amountFen(standalone) ?: return null)
                }
                if (money.matches(next) && next.all(Char::isDigit)) return null
            }
            var candidate = when {
                detail != null -> detail.groupValues[2].ifEmpty { next }
                line in success -> next
                else -> ""
            }
            // Some WeChat/Alipay receipts put the shop between the success
            // heading and the amount. Inferred layouts always require review.
            if (line in success && !money.matches(candidate) && next.length in 2..40 &&
                next !in completed && next != "更多" && next !in success && !payerCode.matches(next) &&
                !invalidShop.containsMatchIn(next) && !ad.containsMatchIn(next) &&
                !recipient.matches(next) && !label.matches(next) && !secondary.matches(next)) {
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
                if (invalidShop.containsMatchIn(name) || name.length !in 1..40) continue
                val following = lines.getOrNull(i + if (separateName) 3 else 2).orEmpty()
                if (money.matches(following)) {
                    candidate = following
                    inferred = true
                }
            }
            val match = money.matchEntire(candidate)
            if (match != null && (detail != null || match.groupValues[1].isNotEmpty() ||
                    match.groupValues[3].isNotEmpty() || container && decimal.matches(candidate))) {
                val fen = amountFen(match) ?: return null
                amounts.add(fen)
                anchored = true
                if (detail != null) labeled = true
            } else if (detail != null) return null
            // Promotional and balance fields may explain a different value;
            // they never identify the settlement and must not enable auto-post.
            if (detail == null && !money.matches(line) && additionalMoney.containsMatchIn(line)) {
                if ("实付" in line || "付款" in line || "支付" in line ||
                    "其他金额" in line || "交易金额" in line || "应付金额" in line || "另扣" in line) return null
                inferred = true
            }
            recipient.matchEntire(line)?.let { shop ->
                val name = shop.groupValues[1].ifEmpty { next }
                if (name in setOf("我", "您", "你")) return null
                if (name.length in 2..40 && !invalidShop.containsMatchIn(name)) names.add(name)
            }
            val number = if (source == "shop") {
                shopOrder.matchEntire(line)?.groupValues?.get(1) ?:
                    shopOrder.matchEntire(line + next)?.takeIf { line.lastOrNull()?.isDigit() != true }?.groupValues?.get(1)
            } else orderNumber(line)
            number?.let(orders::add)
        }
        if (!anchored && !(wallet && lines.indices.any { cashierPrice(lines,it) })) return null
        if ("交易成功" in lines && !labeled) return null
        if (source == "shop" && !labeled && orders.isEmpty()) return null
        val fen = amounts.singleOrNull() ?: return null
        if (orders.size > 1 || names.size > 1) return null
        val merchant = if (personal) "" else names.singleOrNull().orEmpty()
        val confident = !inferred && merchant.isNotEmpty() && (labeled || source == "wx") &&
            lines.any { it == "付款成功" || it == "支付成功" || it == "支付完成" || it == "付款完成" }
        val row = ParsedPayment(source,merchant,fen,confident, app = PaymentParser.SHOPS[pkg].orEmpty())
        val orderId = orders.singleOrNull()?.let { PaymentParser.orderDigest(pkg, it) }.orEmpty()
        return PaymentResult(row, orderId)
    }
}
