package dev.sierror.ledger

import java.security.MessageDigest

internal data class ParsedPayment(
    val source: String, val merchant: String, val fen: Long, val confident: Boolean,
    val outgoing: Boolean = false, val app: String = ""
)

/** Pure parsing. Only exact local payment receipts are eligible for automation. */
internal object PaymentParser {
    const val WX = "com.tencent.mm"
    const val ALI = "com.eg.android.AlipayGphone"
    const val UNION = "com.unionpay"
    val SHOPS = mapOf(
        "com.jingdong.app.mall" to "jd",
        "com.sankuai.meituan" to "meituan",
        "com.sankuai.meituan.takeoutnew" to "waimai",
        "com.xunmeng.pinduoduo" to "pdd",
        "com.taobao.taobao" to "taobao",
        "me.ele" to "eleme"
    )

    fun source(pkg: String): String? = when (pkg) {
        WX -> "wx"
        ALI -> "ali"
        UNION -> "union"
        in SHOPS -> "shop"
        else -> null
    }

    // A top-level shopping switch never opts a user into a new app.
    fun selected(pkg: String, shopApps: Set<String>, enabled: (String) -> Boolean): Boolean {
        val key = source(pkg) ?: return false
        return enabled(key) && (key != "shop" || SHOPS.getValue(pkg) in shopApps)
    }

    fun orderDigest(pkg: String, number: String): String {
        val key = source(pkg) ?: return ""
        val namespace = SHOPS[pkg]?.let { "shop|$it" } ?: key
        return digest("$namespace|$number")
    }
    private val reject = Regex("验证码|校验码|动态码|收款|收到|收钱|退款|退回|退还|撤销|还款|转账|转出|转入|红包|到账|失败|取消|待支付|待付款|未支付|未付款|未完成|未成功|等待付款|提醒|申请|充值|入账|代付|优惠券|积分|抽奖|群聊|外币|美元|港币|港元|日元|[€$]|点击链接|https?://")
    private val amount = Regex("""(?:[¥￥]\s*|人民币\s*)?([0-9]{1,7}(?:\.[0-9]{1,2})?)\s*元?""")
    private val paid = Regex("""^(?:你|您)?(?:已)?(?:成功)?(?:支付成功|付款成功|消费成功|支付|付款|消费)(?:金额)?\s*[:：]?\s*(.+)$""")
    private val target = Regex("""^(?:你|您)?(?:已)?(?:向|在)(.{1,40}?)(?:成功)?(?:支付|付款|消费)(?:了|成功)?\s*[:：]?\s*(.+)$""")
    private val shop = Regex("""^(?:商户名称|商户全称|商家名称|收款方全称|收款方|商家|商户|对方|交易对象)[:：]\s*(.{1,40})$""")
    private val noticeLabel = Regex("""^(?:实付金额|实际支付|实际付款|支付金额|付款金额|实付)[:：]\s*(.+)$""")
    private val confirmation = setOf("支付成功", "付款成功", "支付完成", "付款完成")
    private val wxVoucher = Regex("""^(?:微信支付凭证|【微信支付凭证】|\[微信支付凭证])(?:[：:]\s*|\s+|$)""")
    private val method = Regex("""^(?:支付方式|付款方式)[:：]\s*(?:零钱|零钱通|余额|余额宝|银行卡|储蓄卡|信用卡)$""")
    private val recipientLabel = Regex("""收款方(?:全称)?[：:]""")
    private val forbiddenName = Regex("""[¥￥<>@:/\\]|[0-9]{7,}|\p{C}""")
    private val wxTitles = setOf("微信支付","微信支付凭证")
    private val aliTitles = setOf("支付宝","支付宝支付","支付成功","付款成功","付款通知","消费通知","交易提醒")
    private val transferTitles = setOf("转账成功","转出成功","转账完成","已转账","转账通知","转账已成功","已转账成功","已成功转账","已转出")
    private val unionTitles = setOf("云闪付","云闪付支付","消费通知","消费提醒","消费成功","交易提醒","付款通知")
    private val shopTitles = mapOf(
        "jd" to setOf("京东支付","京东付款通知"),
        "meituan" to setOf("美团支付"),
        "waimai" to setOf("美团支付","美团外卖支付"),
        "pdd" to setOf("拼多多支付","多多支付"),
        "taobao" to setOf("淘宝支付"),
        "eleme" to setOf("淘宝闪购支付","饿了么支付")
    )
    // A bare app title is not evidence of a receipt. Only the exact
    // payer-side forms below are eligible, never the general field parser.
    private val storeTitles = mapOf(
        "jd" to setOf("京东"), "pdd" to setOf("拼多多","【拼多多】"), "taobao" to setOf("淘宝")
    )
    fun storeTitle(pkg: String, title: String) =
        SHOPS[pkg]?.let { title.trim() in storeTitles[it].orEmpty() } == true
    private val orderPaid = Regex("""^(?:(?:您|你)的)?订单(?:已)?(?:支付|付款)(?:成功|完成)$""")
    private val aliExpense = Regex("""^(?:你|您)有一笔([0-9]{1,7}(?:\.[0-9]{1,2})?元)的支出(?:[，,。](?:点此查看详情|点击领取[0-9]{1,5}个支付宝积分|点击领[0-9]{1,3}元顺风车券|付款给([^，,。]{2,40})[，,]点击查看详情))?。?$""")
    private val wxInline = Regex("""^付款金额[：:\s]+(\S+)\s+收款方[：:]\s*(\S{2,40})$""")

    fun receiptTitle(pkg: String, title: String) = title.length <= 80 && when (pkg) {
        WX -> title.trim() in wxTitles || title.trim() in transferTitles || title.trim() == "微信转账成功"
        ALI -> title.trim() in aliTitles || title.trim() in transferTitles
        UNION -> title.trim() in unionTitles || title.trim() in confirmation
        else -> SHOPS[pkg]?.let { app ->
            title.trim() in confirmation || orderPaid.matches(title.trim()) ||
                title.trim() in shopTitles.getValue(app) || storeTitle(pkg, title)
        } == true
    }

    fun parse(pkg: String, title: String, body: String, message: Boolean = false): ParsedPayment? =
        (event(pkg, title, body, message) as? PaymentResult)?.row

    fun event(pkg: String, title: String, body: String, message: Boolean): PaymentEvent? {
        val source = source(pkg) ?: return null
        if (message || title.length > 80 || body.length > 400) return null
        val head = title.trim()
        val text = body.trim()
        if (!receiptTitle(pkg, head)) return null
        // A scan-to-pay notification can append an unrelated coupon amount.
        // Only accept the complete expense sentence and known call-to-action.
        if (pkg == ALI && head == "交易提醒") {
            val (price, payee) = aliExpense.matchEntire(text)?.destructured ?: return null
            if (payee.isNotEmpty() && !validStore(payee)) return null
            // A personal QR payment can put a contact's name here.
            return review(pkg, price)
        }
        val voucher = pkg == WX && (head == "微信支付凭证" || wxVoucher.containsMatchIn(text))
        val clean = if (voucher) text.replaceFirst(wxVoucher, "") else text
        if (voucher) {
            if (head !in wxTitles) return null
            wxInline.matchEntire(clean)?.let { return review(pkg, it.groupValues[1], it.groupValues[2]) }
        }
        if (pkg == UNION || pkg in SHOPS) {
            compactReceipt(pkg, head, text)?.let { return it }
            if (storeTitle(pkg, head)) return null
        }
        val lines = clean.split(Regex("[\\n，,；;。]")).map { it.trim() }.filter { it.isNotEmpty() }.toMutableList()
        if (pkg == UNION || pkg in SHOPS) return channelReceipt(pkg, head, lines)
        if (head in transferTitles || head == "微信转账成功") {
            // A generic notification title is not proof of a completed transfer.
            if (head != "转账通知") lines.add(0,head)
            return PaymentResults.outgoing(source, lines)
        }
        if (PaymentResults.transferText(lines)) {
            return PaymentResults.outgoing(source, lines)
        }
        if (reject.containsMatchIn((head + text).replace(recipientLabel,""))) return null
        if (voucher && lines.lastOrNull() == "查看账单详情") lines.removeAt(lines.lastIndex)
        val number = lines.lastOrNull()?.let(PaymentResults::orderNumber)
        if (number != null) lines.removeAt(lines.lastIndex)
        // Only complete, known voucher layouts. No arbitrary currency
        // search or ignoring unknown fields. New forms always need review.
        var review = voucher
        val heading = lines.firstOrNull() in confirmation
        if (heading) {
            lines.removeAt(0)
            review = true
        }
        if (pkg == WX && lines.size == 5 && lines[1] in setOf("支付金额","付款金额","实付金额") &&
            method.matches(lines[3] + "：" + lines[4]) && lines[0].length in 2..40 &&
            !lines[0].contains(Regex("详情|账单|订单|待|确认|领取|立减|原价|零钱|交易|通知|转入|收取|折扣|补贴"))) {
            val merchant = lines[0]
            val price = lines[2]
            if (!amount.matches(price)) return null
            lines.clear()
            lines.add("付款金额：$price")
            lines.add("商户：$merchant")
            review = true
        }
        if (heading || voucher || head in confirmation) {
            if (lines.lastOrNull()?.let(method::matches) == true) {
                lines.removeAt(lines.lastIndex)
                review = true
            }
            if (lines.size == 2 && shop.matches(lines.first())) {
                lines.reverse()
                review = true
            }
            val first = lines.firstOrNull() ?: return null
            val value = noticeLabel.matchEntire(first)?.groupValues?.get(1) ?: first
            if (amount.matches(value) && (heading || value != first)) {
                lines[0] = "支付成功$value"
                review = true
            }
        }
        if (lines.size !in 1..2) return null
        val first = lines.first()
        val to = target.matchEntire(first)
        val value = to?.groupValues?.get(2) ?: paid.matchEntire(first)?.groupValues?.get(1)
            ?: if (head in setOf("支付成功","付款成功")) first else return null
        val fen = paymentFen(value) ?: return null
        val merchant = when {
            lines.size == 2 && to == null -> shop.matchEntire(lines.last())?.groupValues?.get(1) ?: return null
            lines.size == 2 -> return null
            else -> to?.groupValues?.get(1).orEmpty().trim()
        }
        if (forbiddenName.containsMatchIn(merchant)) return null
        if (merchant.contains(Regex("""(?:支付|付款|消费|余额|金额|返现|优惠|折扣|本人|自己|还贷|还钱|[0-9]元)"""))) return null
        val confident = !review && merchant.isNotBlank() &&
            ((to != null && (first.contains("已") || first.contains("了"))) ||
                first.contains("成功") || head.endsWith("成功"))
        return PaymentResult(ParsedPayment(source,merchant,fen,confident),
            number?.let { digest("$source|$it") }.orEmpty())
    }

    private val shopOrder = Regex("""^(?:订单号|订单编号|交易单号)[：:]?\s*([0-9]{8,36})$""")
    private val channelPaid = Regex("""^(?:(?:(?:您|你)的)?订单(?:已)?)?(?:支付|付款|消费)(?:成功|完成)\s*[：:]?\s*(.*)$""")
    private val settled = Regex("""^(?:您|你)?已(?:成功)?(?:支付|付款|消费)(?:了)?\s*[：:]?\s*(.+)$""")
    private val channelLabel = Regex("""^(?:实付金额|实际支付|实际付款|支付金额|付款金额|消费金额|实付)\s*[：:]?\s*(.+)$""")
    private val invalidMerchant = Regex("""[0-9]{6,}|支付|付款|消费|金额|账户|余额|银行卡|尾号|订单|积分|会员|券|返现|优惠|折扣|红包|领取|立减|补贴|广告|推荐|推广|促销|满\d+减|原价|预授权|详情|本人|自己|给你|给您|[0-9]元""")
    private val storeName = Regex("""[\u3400-\u9FFFA-Za-z0-9·()（）-]{2,40}""")
    private fun validStore(name: String) = storeName.matches(name) && !reject.containsMatchIn(name) &&
        !invalidMerchant.containsMatchIn(name)

    private fun paymentFen(value: String): Long? {
        if (!(value.endsWith("元") || value.startsWith('¥') ||
                value.startsWith('￥') || value.startsWith("人民币"))) return null
        val numeric = amount.matchEntire(value)?.groupValues?.get(1) ?: return null
        return numeric.toBigDecimal().movePointRight(2).longValueExact().takeIf { it > 0 }
    }

    private fun review(pkg: String, price: String, merchant: String = ""): PaymentResult? {
        if (merchant.isNotEmpty() && !validStore(merchant)) return null
        val row = ParsedPayment(source(pkg) ?: return null, merchant, paymentFen(price) ?: return null,
            false, app = SHOPS[pkg].orEmpty())
        return PaymentResult(row)
    }

    private val customerPaid = Regex("""^(?:您|你)的订单已(?:支付|付款)(?:成功)?[，,]\s*(?:金额|实付)[：:]?\s*(\S+?)。?$""")
    private val deferredPaid = Regex("""^(?:您|你)的先用后付订单已扣款[，,]\s*金额[：:]?\s*(\S+?)。?$""")
    private val unionPaid = Regex("""^(?:您|你)于(?:0?[1-9]|1[0-2])月(?:0?[1-9]|[12]\d|3[01])日支付了(\S+?)[，,]\s*商户[：:]?\s*(\S{2,40}?)。?$""")
    private val merchantPaid = Regex("""^(?:支付|付款)成功\s+(商家|店铺|商户)[：:]\s*(\S{2,40})\s+(\S+?)。?$""")

    private fun compactReceipt(pkg: String, title: String, text: String): PaymentResult? {
        val app = SHOPS[pkg]
        if (app == "jd" || app == "pdd") {
            val body = if (app == "pdd") text.removePrefix("【拼多多】") else text
            val receipt = customerPaid.matchEntire(body)
                ?: if (app == "pdd") deferredPaid.matchEntire(body) else null
            return receipt?.let { review(pkg, it.groupValues[1]) }
        }
        if (pkg == UNION && title == "云闪付") {
            unionPaid.matchEntire(text)?.let { return review(pkg, it.groupValues[1], it.groupValues[2]) }
        }
        val (label, name, price) = merchantPaid.matchEntire(text)?.destructured ?: return null
        val expected = when {
            pkg == UNION -> "商户"
            app == "taobao" -> "店铺"
            app == "meituan" || app == "waimai" -> "商家"
            else -> return null
        }
        return if (label == expected) review(pkg, price, name) else null
    }

    // These sources can suggest a purchase but never identify the funding
    // account. Every field must be understood, even after the paid amount.
    private fun channelReceipt(pkg: String, title: String, lines: List<String>): PaymentResult? {
        val app = SHOPS[pkg].orEmpty()
        var orderEvidence = orderPaid.matches(title)
        var success = title in confirmation || title == "消费成功" || orderEvidence
        var order: String? = null
        var merchant: String? = null
        var fen: Long? = null
        if (lines.size !in 1..5) return null
        for (line in lines) {
            if (reject.containsMatchIn(line.replace(recipientLabel, ""))) return null
            val number = if (app.isNotEmpty()) shopOrder.matchEntire(line)?.groupValues?.get(1)
                else PaymentResults.orderNumber(line)
            if (number != null) {
                if (order != null) return null
                order = orderDigest(pkg, number)
                orderEvidence = true
                continue
            }
            val named = shop.matchEntire(line)
            val direct = target.matchEntire(line)
            val name = named?.groupValues?.get(1) ?: direct?.groupValues?.get(1)
            if (name != null) {
                if (merchant != null || name.isBlank() || forbiddenName.containsMatchIn(name) ||
                    invalidMerchant.containsMatchIn(name)) return null
                merchant = name.trim()
                if (named != null) continue
            }
            val paidLine = channelPaid.matchEntire(line)
            val already = settled.matchEntire(line)
            val value = when {
                paidLine != null -> {
                    success = true
                    if ("订单" in line) orderEvidence = true
                    if (paidLine.groupValues[1].isEmpty()) continue
                    paidLine.groupValues[1]
                }
                already != null -> {
                    success = true
                    already.groupValues[1]
                }
                direct != null -> {
                    if (line.startsWith("已") || line.startsWith("您已") || line.startsWith("你已")) success = true
                    direct.groupValues[2]
                }
                else -> channelLabel.matchEntire(line)?.groupValues?.get(1) ?: line
            }
            if (fen != null) return null
            fen = paymentFen(value) ?: return null
        }
        if (!success || fen == null || fen <= 0 || app.isNotEmpty() && !orderEvidence) return null
        val row = ParsedPayment(source(pkg) ?: return null, merchant.orEmpty(), fen, false, app = app)
        return PaymentResult(row, order.orEmpty())
    }

    fun id(key: String, posted: Long, row: ParsedPayment, orderId: String = ""): String {
        // Retain the delivery identity of notifications already consumed by 1.1.2.
        val summary = if (row.outgoing) "outgoing|${row.source}|${row.fen}"
            else if (row.source == "shop" || row.source == "union")
                "${row.source}|${row.app}|${row.merchant}|${row.fen}|$orderId"
            else "ParsedPayment(source=${row.source}, merchant=${row.merchant}, fen=${row.fen}, confident=${row.confident})"
        return digest("$key|$posted|$summary")
    }

    fun digest(value: String): String =
        MessageDigest.getInstance("SHA-256").digest(value.toByteArray())
            .take(16).joinToString("") { "%02x".format(it) }
}
