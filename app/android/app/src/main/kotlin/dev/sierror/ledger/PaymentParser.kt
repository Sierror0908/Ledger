package dev.sierror.ledger

import java.security.MessageDigest

internal data class ParsedPayment(
    val source: String, val merchant: String, val fen: Long, val confident: Boolean,
    val outgoing: Boolean = false
)

/** Pure parsing. Only exact local payment receipts are eligible for automation. */
internal object PaymentParser {
    const val WX = "com.tencent.mm"
    const val ALI = "com.eg.android.AlipayGphone"
    private val reject = Regex("验证码|校验码|动态码|收款|收钱|退款|退回|撤销|还款|转账|转出|转入|红包|到账|失败|取消|待支付|待付款|提醒|申请|充值|入账|代付|优惠券|积分|抽奖|群聊|外币|美元|港币|港元|日元|[€$]|点击链接|https?://")
    private val amount = Regex("""(?:[¥￥]\s*|人民币\s*)?([0-9]{1,7}(?:\.[0-9]{1,2})?)\s*元?""")
    private val paid = Regex("""^(?:你|您)?(?:已)?(?:成功)?(?:支付成功|付款成功|消费成功|支付|付款|消费)(?:金额)?\s*[:：]?\s*(.+)$""")
    private val target = Regex("""^(?:你|您)?(?:已)?(?:向|在)(.{1,40}?)(?:成功)?(?:支付|付款|消费)(?:了|成功)?\s*[:：]?\s*(.+)$""")
    private val shop = Regex("""^(?:商户名称|商户全称|商家名称|收款方|商家|商户|对方|交易对象)[:：]\s*(.{1,40})$""")
    private val forbiddenName = Regex("""[¥￥<>@:/\\]|[0-9]{7,}|\p{C}""")
    private val wxTitles = setOf("微信支付","微信支付凭证")
    private val aliTitles = setOf("支付宝","支付宝支付","支付成功","付款成功","付款通知","消费通知")

    fun receiptTitle(pkg: String, title: String) = title.length <= 80 && when (pkg) {
        WX -> title.trim() in wxTitles
        ALI -> title.trim() in aliTitles
        else -> false
    }

    fun parse(pkg: String, title: String, body: String, message: Boolean = false): ParsedPayment? =
        (event(pkg, title, body, message) as? PaymentResult)?.row

    fun event(pkg: String, title: String, body: String, message: Boolean): PaymentEvent? {
        val source = when (pkg) { WX -> "wx"; ALI -> "ali"; else -> return null }
        if (title.length > 80 || body.length > 400) return null
        val head = title.trim()
        val text = body.trim()
        if (!receiptTitle(pkg, head)) return null
        val lines = text.split(Regex("[\\n，,；;。]")).map { it.trim() }.filter { it.isNotEmpty() }.toMutableList()
        if (PaymentResults.transferText(lines)) {
            // A conversation can use the payment service's display name.
            if (message) return null
            return PaymentResults.outgoing(source, lines)
        }
        if (reject.containsMatchIn((head + text).replace("收款方：", "").replace("收款方:", ""))) return null
        val number = lines.lastOrNull()?.let(PaymentResults::orderNumber)
        if (number != null) lines.removeAt(lines.lastIndex)
        if (lines.size !in 1..2) return null
        val first = lines.first()
        val to = target.matchEntire(first)
        val value = to?.groupValues?.get(2) ?: paid.matchEntire(first)?.groupValues?.get(1)
            ?: if (head in setOf("支付成功","付款成功")) first else return null
        if (!value.contains('元') && !value.contains('¥') && !value.contains('￥') && !value.startsWith("人民币")) return null
        val numeric = amount.matchEntire(value)?.groupValues?.get(1) ?: return null
        val fen = numeric.toBigDecimal().movePointRight(2).longValueExact()
        if (fen <= 0) return null
        val merchant = when {
            lines.size == 2 && to == null -> shop.matchEntire(lines.last())?.groupValues?.get(1) ?: return null
            lines.size == 2 -> return null
            else -> to?.groupValues?.get(1).orEmpty().trim()
        }
        if (forbiddenName.containsMatchIn(merchant)) return null
        if (merchant.contains(Regex("""(?:支付|付款|消费|余额|金额|返现|优惠|折扣|本人|自己|还贷|还钱|[0-9]元)"""))) return null
        val confident = !message && merchant.isNotBlank() &&
            ((to != null && (first.contains("已") || first.contains("了"))) ||
                first.contains("成功") || head.endsWith("成功"))
        return PaymentResult(ParsedPayment(source,merchant,fen,confident),
            number?.let { digest("$source|$it") }.orEmpty())
    }

    fun id(key: String, posted: Long, row: ParsedPayment): String {
        // Retain the delivery identity of notifications already consumed by 1.1.2.
        val summary = if (row.outgoing) "outgoing|${row.source}|${row.fen}"
            else "ParsedPayment(source=${row.source}, merchant=${row.merchant}, fen=${row.fen}, confident=${row.confident})"
        return digest("$key|$posted|$summary")
    }

    fun digest(value: String): String =
        MessageDigest.getInstance("SHA-256").digest(value.toByteArray())
            .take(16).joinToString("") { "%02x".format(it) }
}
