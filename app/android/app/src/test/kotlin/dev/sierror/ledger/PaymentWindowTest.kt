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
}
