package dev.sierror.ledger

/** Simulated event boundaries, with the same policy that opens a native read. */
fun checkPaymentWindow() {
    val ali = PaymentParser.ALI
    val cashier = "com.alipay.android.msp.ui.views.MspContainerActivity"
    val page = checkNotNull(PaymentWindow.open(ali, 7, cashier))
    check(page.container && !page.remittance)
    check(PaymentWindow.open(ali, -1, cashier) == null)
    check(PaymentWindow.open("other.app", 7, cashier) == null)
    check(PaymentWindow.open(ali, 7, "com.alipay.mobile.web.WebViewActivity") == null)
    check(page.isChild(ali, 7, "android.widget.FrameLayout"))
    check(page.isChild(ali, 7, "com.alipay.android.msp.ResultView"))
    check(!page.isChild(ali, 8, "android.widget.FrameLayout"))
    check(!page.isChild(PaymentParser.WX, 7, "android.widget.FrameLayout"))
    check(!page.isChild(ali, 7, "android.webkit.WebView"))
    check(!page.isChild(ali, 7, "com.alipay.LoginActivity"))

    val fields = PaymentNodeBuffer()
    repeat(29) { depth -> check(fields.enter(depth, 1)) }
    check(fields.add(null, "支付成功"))
    check(fields.add("￥0.01", "￥0.01"))
    check(fields.add("收款人：小明", null))
    check(fields.add("完成", null))
    val result = page.parse(checkNotNull(fields.finish())) as? PaymentResult
    check(result != null && result.row.fen == 1L && !result.row.confident)
    val missingAmount = listOf("支付成功", "完成")
    check(!page.mayReadImage(missingAmount))
    for (text in listOf("请输入支付密码", "支付中", "请确认付款", "支付失败", "收款成功", "交易关闭")) {
        check(page.parse(listOf(text, "￥0.01", "完成")) == null) { text }
    }
    val resultPage = checkNotNull(PaymentWindow.open(ali, 8, "PayResultActivity"))
    check(resultPage.mayReadImage(missingAmount))
    check(!resultPage.mayReadImage(missingAmount + "支付密码"))
    check(!resultPage.mayReadImage(listOf("转账成功", "完成")))
    check(!fields.enter(41, 0))
    check(!fields.enter(1, 97))
    check(!fields.add("A".repeat(321), null))
    val exhausted = PaymentNodeBuffer()
    repeat(320) { check(exhausted.enter(0, 0)) }
    check(!exhausted.enter(0, 0))
    checkSharedCashier(page)
}

private fun checkSharedCashier(page: PaymentWindow) {
    val cycle = PaymentReads(page.container)
    var elapsed = 0L
    val times = mutableListOf<Long>()
    while (cycle.attempts < 10) {
        val delay = cycle.delay(0L, changed = cycle.attempts == 0) ?: break
        elapsed += delay
        times.add(elapsed)
        cycle.begin()
    }
    check(times == listOf(0L, 100L, 280L, 560L, 1000L, 1700L))
    check(cycle.delay(3000L, changed = false) == null)
    // A later content event starts another bounded burst in the same cashier.
    check(cycle.delay(3000L, changed = true) == 0L)
    cycle.begin()
    check(cycle.delay(25L, changed = false) == 75L)
    val details = PaymentNodeBuffer()
    check(details.add(" ", null, "支付宝支付成功"))
    check(details.add(null, "收款人：小明"))
    check(details.add("付款方式", null))
    check(details.add("余额", null))
    check(details.add(null, "¥"))
    check(details.add("0", "0"))
    check(details.add(".", null))
    check(details.add("0", null))
    check(details.add("1", null))
    val result = page.parse(checkNotNull(details.finish())) as PaymentResult
    check(result.row == ParsedPayment("ali", "", 1L, false))
    val next = page.copy(id = 15)
    val a = result.copy(orderId = PaymentParser.orderDigest(page.pkg, "1200000000000001"))
    val b = result.copy(orderId = PaymentParser.orderDigest(page.pkg, "1200000000000002"))
    check(page.deliveryId(a, 10) == next.deliveryId(a, 20))
    check(page.deliveryId(a, 10) != next.deliveryId(b, 20))
    check(page.deliveryId(a, 10) != next.deliveryId(a.copy(row = a.row.copy(fen = 2)), 20))
    check(page.deliveryId(a, 10) != next.deliveryId(a.copy(row = a.row.copy(outgoing = true)), 20))
    check(page.deliveryId(result, 10) != next.deliveryId(result, 20))
    check(page.failure(null) == "unreadable")
    check(page.failure(listOf("付款方式","余额","¥0.01")) == "noSuccess")
    check(page.failure(listOf("支付成功","完成","领取15元优惠券")) == "missingAmount")
    check(page.failure(listOf("支付成功","¥0.01","实付金额：¥9.00","完成")) == "ambiguousAmount")
    check(page.failure(listOf("转账成功","¥0.01","完成")) == "unverifiedTransfer")
    check(page.failure(listOf("支付成功","¥0.01","待付款","完成")) == "incomplete")
    val failed = PaymentFailure()
    failed.observe("noSuccess")
    check(failed.pending() == "noSuccess")
    failed.observe("missingAmount")
    failed.observe("unreadable")
    check(failed.pending() == "missingAmount")
    failed.observe("missingAmount")
    check(failed.pending() == null)
    failed.observe("ambiguousAmount")
    check(failed.pending() == "ambiguousAmount")
    check(failed.pending() == null)
}
