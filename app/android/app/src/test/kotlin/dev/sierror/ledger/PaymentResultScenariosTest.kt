package dev.sierror.ledger

/** Synthetic visible fields only. Exercise the same window routing as the service. */
fun checkPaymentResultScenarios() {
    val ali = PaymentParser.ALI
    val wx = PaymentParser.WX
    val union = PaymentParser.UNION
    val msp = "com.alipay.android.msp.ui.views.MspContainerActivity"
    val flyBird = "com.alipay.android.app.flybird.ui.window.FlyBirdWindowActivity"
    val jd = "com.jingdong.app.mall"
    val taobao = "com.taobao.taobao"
    val meituan = "com.sankuai.meituan"
    fun visit(pkg: String, page: String, body: String): PaymentEvent? {
        return PaymentWindow.open(pkg, 7, page)?.parse(body.split('|'))
    }
    val cent = PaymentResult(ParsedPayment("ali", "", 1, false))
    val transfer = PaymentResult(ParsedPayment("ali", "", 1, false, outgoing = true))
    for (window in listOf(msp, flyBird)) {
        check(PaymentResults.isContainer(ali, window) && !PaymentResults.supports(ali, window))
        for (body in listOf(
            "支付成功|¥0.01|完成", "付款成功|￥0.01|收款人：小明|完成",
            "支付成功|付款给小明|¥|0|.01|完成", "支付成功|收款人|小明|0.01|返回商家",
            "支付成功 ￥0.01 付款给小明 完成",
            "扫码付款成功￥0.01完成", "付款|成功|￥|0|.|01|元|完成",
            "付款成功|向小明付款￥0.01|完成", "支付成功|0.01|元|支付方式|余额|完成",
            "支付成功|实付金额|￥0.01|商品金额|￥10.00|优惠|￥9.99|完成"
        )) check(visit(ali,window,body) == cent) { body }
        for (body in listOf(
            "转账成功|￥0.01|收款人：小明|完成", "转账成功|给小明|-0.01",
            "转账成功|转账给小明|￥0.01|付款方式：余额|完成",
            "转账成功|转账给小明￥0.01|支付方式|储蓄卡(1234)|完成",
            "您已向小明转账0.01元|完成"
        )) check(visit(ali,window,body) == transfer) { body }
        for (bad in listOf(
            "支付成功|领取15元优惠券|完成", "支付成功|原价|￥12.00|完成",
            "支付成功|商品价格|¥12.00|完成", "支付成功|¥12.00|另付3元|完成",
            "支付成功|¥12.00|收款人：我|完成",
            "支付成功|¥0.01|另外支付2元|完成", "支付成功|¥0.01|¥5.00|完成",
            "转账成功|-0.01", "转账成功|给您|-0.01", "支付成功|-0.01|完成",
            "支付成功|¥12|.345|完成", "支付成功|¥12|34|完成", "支付成功|0元|完成",
            "支付成功|¥0.01", "提交成功|￥0.01|完成", "交易成功|￥0.01|完成",
            "未|付款成功|¥0.01|完成", "转账成功|转账给本人|¥0.01|完成",
            "小明向您付款|￥0.01|完成", "收款成功|¥0.01|完成"
        )) check(visit(ali,window,bad) == null) { bad }
        for (bad in listOf("待支付","待付款","未付款","确认付款","付款中","立即支付","支付密码",
            "输入验证码","安全验证","已撤回","退款","转入","账单详情","收款成功","失败",
            "订单详情","请确认支付","充值成功","已收款","提现","已关闭","给你付款")) {
            check(visit(ali,window,"支付成功|¥0.01|完成|$bad") == null) { bad }
        }
    }
    check(visit(ali,flyBird,"转账成功|-123.45|给测试收款人") ==
        PaymentResult(ParsedPayment("ali", "", 12345, false, outgoing = true)))
    check(visit(ali,msp,"转账成功|¥0.01|转账给小明|待对方收款|完成") === WaitingForCollection)
    for (body in listOf(
        "支付宝支付成功 0.01 元|付款给|小明|完成",
        "支|付|成|功|¥|0|.|0|1|完成按钮",
        "支付结果：支付成功|￥0.01|付款给小明|优惠券已到账|完成",
        "收款人：小明|￥0.01|支付成功|完成",
        "收款人|小明|支付成功|付款方式|余额|￥0.01|完成",
        "支付成功|付款给|小明|支付方式：余额宝|¥0.01",
        "支付成功|付款方式|余额|收款人：小明|0.01",
        "¥0.01|支付成功|完成", "¥0.01付款成功|完成",
        "¥0.01|收款人：小明|付款成功|完成",
        "完成|￥0.01|支付成功|支付方式：余额",
        "支付成功|¥0.01|完成|支付成功|¥0.01|完成",
        "支付成功|¥\u00a00.01|完成", "支付宝支付成功|¥\u200b0.01|完成"
    )) check(visit(ali,msp,body) == cent) { body }
    for (bad in listOf(
        "成功|¥0.01|收款人：小明|完成", "付款给小明|¥0.01|请确认支付|完成",
        "资金到账|¥0.01|支付成功|完成", "支付成功|收款人：小明|余额|¥99.00",
        "支付成功|付款方式|余额|立减|￥18.00", "支付成功|领取奖励|¥0.01|完成",
        "支付成功|代金券|¥10.00|完成", "支付成功|更多|¥12.00|完成",
        "支付成功|付款给小明|¥0.01|待支付", "支付成功|付款给小明|¥0.01|支付宝收款成功",
        "支付成功|¥0.01|完成|支付成功|¥9.00|完成",
        "付款成功|¥0.01|收款人：本人", "支付宝支付成功后|¥0.01|完成",
        "¥0.01|支付成功|完成|密码", "¥0.01|支付成功|完成|交易详情",
        "支付成功|¥|0|.|1|完成", "支付宝支付成功|收款人：小明|¥0.01|另付2元"
    )) check(visit(ali,msp,bad) == null) { bad }
    // No missing-button fallback in stores, dedicated pages or image recognition.
    for ((pkg,window) in listOf(taobao to msp, ali to "PayResultActivity", union to "PayResultActivity"))
        check(visit(pkg,window,"支付成功|实付金额|¥0.01|支付方式：余额") == null)
    val promo = "支付成功|面馆|¥12.34|返回商家|领取15元优惠券|领取最高88元奖励"
    check(visit(ali,msp,promo) == PaymentResult(ParsedPayment("ali","面馆",1234,false)))
    for (window in listOf("com.tencent.mm.plugin.lite.ui.WxaLiteAppLiteUI",
        "com.tencent.mm.plugin.lite.ui.WxaLiteAppTransparentLiteUI",
        "com.tencent.mm.plugin.wallet.pay.ui.WalletPayUI")) {
        check(PaymentResults.isContainer(wx,window) && !PaymentResults.supports(wx,window))
        check(visit(wx,window,"支付成功|实付金额|¥0.01|商户：面馆|返回商家") ==
            PaymentResult(ParsedPayment("wx","面馆",1,false)))
        check(visit(wx,window,"支付成功|¥0.01|收款成功|完成") == null)
        check(visit(wx,window,"支付成功|¥0.01|待小明确认收款|完成") === WaitingForCollection)
    }
    val purchase = "支付成功|实付款|¥12.34|订单金额|¥22.34|优惠|¥10.00|订单号|1234567890|完成"
    for ((pkg, window) in listOf(
        jd to "com.jd.lib.cashier.complete.view.CashierCompleteActivity",
        jd to "com.jingdong.app.mall.bundle.cashierfinish.view.CashierUserContentCompleteActivity",
        meituan to "com.meituan.android.hybridcashier.HybridCashierActivity",
        taobao to msp
    )) {
        val result = visit(pkg,window,purchase) as PaymentResult
        check(result.row == ParsedPayment("shop","",1234,false,app = PaymentParser.SHOPS.getValue(pkg)))
        check(result.orderId == PaymentParser.orderDigest(pkg,"1234567890"))
        for (bad in listOf("提交订单|实付款|¥12.34|完成","支付成功|商品价格|¥12.34|完成",
            "支付成功|¥12.34|完成", "转账成功|转账给小明|¥12.34|完成", "$purchase|待付款"))
            check(visit(pkg,window,bad) == null) { bad }
    }
    check(visit(union,"PayResultActivity","支付成功|¥6.00|商户：地铁|完成") ==
        PaymentResult(ParsedPayment("union","地铁",600,false)))
    for ((pkg, window) in listOf(
        union to "com.unionpay.activity.react.UPActivityReactNative",
        union to "another.app.PayResultActivity", jd to "another.app.PayResultActivity",
        wx to "com.tencent.mm.framework.app.UIPageFragmentActivity", wx to "ChattingUI",
        ali to "com.example.MspContainerActivity", ali to "PayResultActivityHistory",
        "com.example.other" to "PayResultActivity", meituan to "WMMPActivity",
        jd to "com.jd.lib.cart.ShoppingCartNewActivity", taobao to "TBMainActivity",
        meituan to msp, jd to "com.meituan.android.hybridcashier.HybridCashierActivity",
        "me.ele" to "me.ele.component.pops2.TransparentAppWebActivity"
    )) check(visit(pkg,window,purchase) == null) { window }
    for ((pkg, activity) in listOf(ali to msp, ali to flyBird,
        wx to "com.tencent.mm.plugin.lite.ui.WxaLiteAppLiteUI")) {
        val page = checkNotNull(PaymentWindow.open(pkg, 9, activity))
        fun parse(body: String) = page.parse(body.split('|'))
        for (body in listOf(
            "支付成功|¥12.34|支付方式|余额|商家优惠|-¥1.00|更多|完成",
            "支付成功|¥12.34|支付方式|余额|商家优惠|¥1.00|完成",
            "支付成功 ¥12.34 支付方式 余额 商家优惠 −¥1.00 完成",
            "支付成功|实际支付金额|¥12.34|优惠|¥1.00|完成",
            "支付成功|实际付款金额：12.34元|订单金额|¥22.34|商家优惠|−10.00元|完成",
            "支付成功|收款人：李|¥|12.|34|更多|完成",
            "支付成功|¥12.34|扫个人收款码付款|付款给小明|完成",
            "付款成功|¥12.34|付款方式：扫描收款码支付|完成",
            "支付成功|¥12.34|支付方式|余额|更多|返回",
            "支付成功|支付成功|¥12.34|完成",
            "支付成功¥12.34|支付成功|¥12.34|完成",
            "支付成功|¥12.34|支付有福利|最高返88元|完成"
        )) {
            val row = (parse(body) as? PaymentResult)?.row
            check(row != null && row.fen == 1234L && !row.outgoing && !row.confident) { body }
        }
        for (extra in listOf(
            "等待银行确认", "支付结果待查询", "暂未扣费", "等待商户确认", "支付结果未知",
            "此次支付成功后", "此次支付成功后领取优惠券|待付款", "实际支付金额|¥10.00",
            "支付|中", "当前状态：未|付款", "支付未|成功", "应付金额¥36.00", "订单详情", "个人收款码", "收款码",
            "对方向您扫码付款", "已收款", "实际支付金额0.00元", "其他金额¥13.00",
            "支付成功|¥14.34", "支付有福利|实际支付金额|¥2.00"
        )) {
            check(parse("支付成功|¥12.34|完成|$extra") == null) { extra }
            check(parse("$extra|支付成功|¥12.34|完成") == null) { extra }
        }
        for (bad in listOf("支付成功|¥12.34|更多", "支付成功|¥12.34|返回",
            "支付成功|商家优惠|¥12.34|完成", "支付成功|¥12.|345|完成",
            "支付成功|¥12|.3|4|完成", "扫个人收款码付款|¥12.34|完成",
            "收款码|收款成功|¥12.34|完成", "当前状态：未|支付成功|¥12.34|完成",
            "此次支付成功后|¥12.34|完成")) {
            check(parse(bad) == null) { bad }
        }
    }
    println("Payment result and checkout routing checks passed")
}
