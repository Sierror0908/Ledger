package dev.sierror.ledger

fun checkPaymentParser() {
    val wx = PaymentParser.WX
    val ali = PaymentParser.ALI
    fun parse(value: String) = PaymentParser.parse(wx,"微信支付",value)
    val a = checkNotNull(parse("你已向小满食堂支付12.80元"))
    check(a.merchant == "小满食堂" && a.fen == 1280L && a.source == "wx" && a.confident)
    check(PaymentParser.parse(wx,"微信支付","你已向小满食堂支付12.80元",message=true) == null)
    check(parse("向商户支付12元")?.confident == false)
    check(parse("你已向A支付12元支付12元")==null)
    val b = checkNotNull(PaymentParser.parse(ali,"支付宝","支付成功￥18.09，商家：面包店"))
    check(b.fen == 1809L && b.confident && b.merchant=="面包店")
    check(parse("支付成功：¥0.01")?.confident == false)
    check(PaymentParser.parse(ali,"支付成功","¥9.90\n收款方：地铁")?.fen==990L)
    check(PaymentParser.parse("other","微信支付","你已向A支付2元")==null)
    check(PaymentParser.parse(wx,"张三","你已向A支付2元")==null)
    for (text in listOf("退款12元","支付0元","消费成功-6元","待支付：12元","微信转账10元","支付1.001元",
        "支付成功123456","支付成功21元 余额100元","你已向对方付款10元，返现5元","支付成功:1,200.00元",
        "支付成功，请验证","你已向A支付12元，验证码123456","支付失败：12.00元","你已向A支付12港元",
        "您已向A支付1元，商户：B","支付成功10000000元","付款给 xx 10元","你已向123456789付款12.00元")) {
        check(parse(text)==null) { "Should reject $text" }
    }
    check(PaymentParser.id("a",10,a)==PaymentParser.id("a",10,a))
    check(PaymentParser.id("a",10,a)!=PaymentParser.id("b",10,a))
    check(PaymentResults.supports(wx,"com.tencent.mm.plugin.wallet.ui.WalletOrderInfoUI"))
    check(!PaymentResults.supports(wx,"com.tencent.mm.ui.chatting.ChattingUI"))
    check(!PaymentResults.supports(ali,"ChatActivity"))
    check(!PaymentResults.supports("other","WalletPayUI"))
    check(PaymentResults.supports(wx, "com.tencent.mm.plugin.remittance.ui.RemittanceResultNewUI"))
    check(!PaymentResults.supports(wx, "RemittanceUI"))
    check(!PaymentResults.supports(wx, "RemittanceDetailUI"))
    check(!PaymentResults.supports(wx, "RemittanceResultNewUIChat"))
    check(!PaymentResults.supports(ali, "RemittanceResultUI"))
    val outgoing = ParsedPayment("wx", "", 1980L, false, outgoing = true)
    check(parse("你已向小明转账19.80元") == outgoing)
    check(parse("您已成功向小明转账￥19.80") == outgoing)
    check(PaymentParser.parse(ali,"支付宝","您向小明转账成功19.80元") == outgoing.copy(source="ali"))
    check(PaymentParser.parse(wx,"微信支付","你已向小明转账19.80元",message=true) == null)
    check(PaymentParser.parse(wx,"好友","你已向小明转账19.80元") == null)
    val transfer = listOf("转账成功","￥19.80","转账给","小明","完成")
    check(PaymentResults.parse(wx, transfer)?.row == outgoing)
    check(PaymentResults.parse(wx, listOf("你已转账给小明","￥19.80","完成"))?.row == outgoing)
    check(PaymentResults.parse(wx, listOf("转账成功","收款人：小明","转账金额","¥","19.80","完成"))?.row == outgoing)
    check(PaymentResults.event(wx, listOf("支付成功","¥19.80","收款方","小明","完成"), remittance=true)
        == PaymentResult(outgoing))
    check(PaymentResults.parse(wx, listOf("转账成功","¥19.80","完成")) == null)
    for (status in listOf("待对方确认收款","等待对方收款","对方未领取","对方尚未收钱","等待对方确认")) {
        check(PaymentResults.parse(wx, listOf("支付成功","￥19.80","收款方：小明",status,"完成")) == null)
        check(PaymentResults.event(wx,transfer + status) === WaitingForCollection)
        check(PaymentResults.parse(wx, transfer + status) == null)
        check(PaymentParser.event(wx,"微信支付","你已向小明转账19.80元，$status",false) === WaitingForCollection)
        check(parse("你已向小明转账19.80元，$status")==null)
    }
    for (s in listOf("收到小明转账19.80元", "小明向你转账19.80元", "你已向本人转账19.80元",
        "你已向自己转账19.80元","你已向信用卡还款转账19.80元","你已向小明转账19.80美元",
        "您向小明转账19.80元","你已向小明转账19.80元，待确认","您已向小明转账19.80元，给你转账1元",
        "你已向小明转账0元","你已向小明转账-19.8元","您已向小明转账10086","你已向小明转账1,000元")) {
        check(PaymentParser.event(wx,"微信支付",s,false)==null) { "Reject $s" }
    }
    for (s in listOf("收款成功","到账","收钱","退款","退回","待确认","转给本人","还款","手续费","已撤回",
        "待付款","转账详情","交易详情","聊天记录","付款失败","转账给另一位","实付金额20元","¥20.00","验证码")) {
        check(PaymentResults.event(wx, transfer+s)==null) { "Reject transfer with $s" }
    }
    val page = listOf("支付成功","￥102.00","收款方","小满食堂","完成")
    val wxResult = checkNotNull(PaymentResults.parse(wx,page))
    check(wxResult.row == ParsedPayment("wx","小满食堂",10200L,true))
    val aliPage = listOf("完成","支付成功","¥10.90","面馆 ¥11.00","天天返活动红包 -¥0.10","支付有福利","¥200")
    val aliResult = checkNotNull(PaymentResults.parse(ali,aliPage))
    check(aliResult.row.fen == 1090L && !aliResult.row.confident)
    val id = "20270101000123456789123"
    val receipt = checkNotNull(PaymentResults.parse(wx, transfer + "交易单号：$id"))
    check(receipt.orderId.length == 32 && id !in receipt.orderId && receipt.row.merchant.isEmpty())
    check(PaymentParser.event(wx,"微信支付","你已向小明转账19.80元，交易单号：$id",false) == receipt)
    val explicit = listOf("支付成功","实付金额","¥","12.80","商家：小满食堂","交易单号：$id","返回商家")
    val result = checkNotNull(PaymentResults.parse(ali,explicit))
    check(result.row.fen == 1280L && result.row.confident && result.orderId.length == 32)
    check(result.orderId != PaymentResults.parse(wx,explicit)?.orderId && id !in result.orderId)
    check(PaymentResults.parse(wx,page.dropLast(1)) == null)
    check(PaymentResults.parse(wx,page.drop(1)) == null)
    check(PaymentResults.parse(wx,listOf("支付成功","领券","¥1.50","完成")) == null)
    for (s in listOf("实付金额 20元","收款方：另一家","支付成功","支付失败","账单详情","待付款",
        "退款","输入密码","验证码","汇率","收款成功","还款","转账","交易关闭")) {
        check(PaymentResults.parse(wx,page+s)==null) { "Ambiguous page: $s" }
    }
    // Adapted from the PR #4 result and merchant fixtures. A missing label
    // or a visually inferred shop always requires an in-app review.
    val coffee = listOf("支付成功", "瑞幸咖啡", "¥18.50", "完成", "交易单号", id)
    val detail = checkNotNull(PaymentResults.parse(wx, coffee))
    check(detail.row == ParsedPayment("wx","瑞幸咖啡",1850L,false))
    val notice = PaymentParser.event(wx,"微信支付","已支付¥18.50，收款方：瑞幸咖啡，交易单号：$id",false)
    check(notice == detail)
    check(PaymentResults.parse(wx, coffee + "交易单号：1111222233334444") == null)
    check(PaymentResults.parse(wx, coffee + "实付金额¥89.00") == null)
    check(PaymentResults.parse(wx, page + "¥89.00") == null)
    val shop = listOf("支付成功", "京东商城", "¥1,234.56", "支付方式", "储蓄卡", "完成")
    check(PaymentResults.parse(wx, shop)?.row?.fen == 123456L)
    val meal = listOf("支付成功", "付款给 麦当劳", "¥37.10", "优惠¥3.00", "完成")
    check(PaymentResults.parse(ali, meal)?.row == ParsedPayment("ali","麦当劳",3710L,false))
    check(PaymentResults.supports(wx, "WalletPaidOrderUI"))
    check(PaymentResults.supports(ali, "PaySuccessActivity"))
    for (pkg in listOf(ali,wx)) {
        for (activity in listOf("MMWebViewUI","XRiverActivity","BillDetailUI","ChatPayResultActivity","ReceiptUI")) {
            check(!PaymentResults.supports(pkg, activity))
        }
        for (reject in listOf("二维码收款","收款码","已收款","待付款","转入","聊天记录","按住说话","提现","退款中")) {
            check(PaymentResults.event(pkg, coffee + reject) == null)
        }
    }
    check(PaymentResults.event(wx, listOf("转账成功","转账给","顾客","¥19.80","对方已收款","完成")) ==
        PaymentResult(outgoing))
    checkPaymentWindowTiming()
    checkCheckoutReceipts()
    println("Payment notification and success page checks passed")
}

private fun checkPaymentWindowTiming() {
    // A merchant app returns after 150ms. At 24ms the result tree is
    // incomplete, the content change at 67ms brings the retry forward.
    val first = 24L + checkNotNull(ResultTiming.delay(0,0L,true))
    val quietRetry = first + checkNotNull(ResultTiming.delay(1,0L,false))
    val change = 67L
    val fastRetry = change + checkNotNull(ResultTiming.delay(1,change-first,true))
    check(first == 24L && fastRetry == 72L && fastRetry < quietRetry && quietRetry < 150L)
    val wx = PaymentParser.WX
    val short = listOf("支付成功","京东商城","¥","19.80","完成")
    fun read(at: Long) = when {
        at < change -> PaymentResults.parse(wx, short.take(2))
        at < 150L -> PaymentResults.parse(wx, short)
        else -> null
    }
    check(read(first) == null && read(fastRetry)?.row?.fen == 1980L && read(140L + 210L) == null)
    check(ResultTiming.delay(2,0L,false) == 250L)
    check(ResultTiming.delay(3,0L,false) == null)
    check(ResultTiming.delay(3,195L,true) == 1005L)
    check(ResultTiming.delay(4,1500L,true) == 0L)
    // After an in-progress read finishes the new visit still has zero
    // attempts. Its first check cannot inherit the old visit's throttling.
    check(ResultTiming.delay(0,3500L,false) == 0L)
}

private fun checkCheckoutReceipts() {
    val wx = PaymentParser.WX
    val ali = PaymentParser.ALI
    val unknown = "com.tencent.mm.plugin.wallet.ui.WalletPayResultFutureUI"
    check(PaymentResults.unsupportedResult(wx, unknown) && !PaymentResults.supports(wx, unknown))
    check(!PaymentResults.unsupportedResult(wx, "ChattingUI"))
    check(!PaymentResults.unsupportedResult("com.jingdong.app.mall", unknown))
    for (name in listOf("WalletPayUI","WalletPayDeductUI","RemittanceUI","WalletCheckPwdUI","PaymentHistoryUI")) {
        check(!PaymentResults.supports(wx, name))
    }
    check(!PaymentResults.supports(ali, "MspContainerActivity"))
    check(PaymentResults.supports(wx, "com.tencent.mm.plugin.wallet.pay.ui.WalletPayResultUI"))
    check(PaymentResults.transferPage(wx, "com.tencent.mm.plugin.remittance.ui.RemittanceResultNewUIV2"))
    for (page in listOf(
        "支付成功|￥|177.63|收款方|京东商城|3秒后返回京东",
        "支付成功|商家|京东商城|¥|177.63|返回商家",
        "付款成功|京东商城|¥|177.63|支付方式|零钱|自动返回商家",
        "支付成功，京东商城，￥177.63，完成",
        "支付成功￥177.63|京东商城|商品金额¥187.63|优惠¥10.00|完成",
        "支付成功|¥177.63|商户名称：京东商城|支付方式：银行卡(1234)|自动返回商家"
    )) {
        val result = checkNotNull(PaymentResults.parse(wx,page.split('|'))) { page }
        check(result.row.fen == 17763L && !result.row.outgoing)
    }
    val confirmed = listOf("支付成功","¥177.63","京东商城","完成")
    for (bad in listOf("支付未完成", "支付未成功", "已撤销", "已收款", "未扣款", "收到付款", "待收款",
        "待确认支付","付款失败","对方已退还","等待付款","已过期","¥0.01","退款","验证码")) {
        check(PaymentResults.event(wx, confirmed + bad) == null) { "Unsafe result $bad" }
    }
    for (bad in listOf("余额","原价","已优惠","已立减","补贴","零钱","手续费","折扣")) {
        check(PaymentResults.parse(wx, listOf("支付成功",bad,"¥12.00","完成")) == null)
    }
    for (bad in listOf("¥12,34","¥12，34","￥1234,567","¥12,3456.00","¥1,200.00,33")) {
        check(PaymentResults.parse(wx, listOf("支付成功",bad,"收款方：京东商城","完成")) == null)
    }
    for (bad in listOf("收钱成功","个人收款","已收到","收钱到账","已收金额","向你付款")) {
        check(PaymentResults.parse(wx, listOf("支付成功","¥1.23","收款方：京东商城",bad,"完成")) == null)
    }
    val transfer = listOf("已转账","转账金额","32.00元","完成")
    val sent = PaymentResult(ParsedPayment("wx","",3200L,false,true))
    check(PaymentResults.event(wx, transfer,true) == sent)
    check(PaymentResults.event(wx, listOf("转账成功","¥32.00","完成"),true) == sent)
    check(PaymentResults.event(wx, transfer,false) == null)
    check(PaymentResults.event(wx, listOf("支付成功","¥32.00","完成"),true) == null)
    for (bad in listOf("对方转给你","已撤回","收到转账","转入","已退款","转账未完成","对方已退回")) {
        check(PaymentResults.event(wx, transfer + bad,true) == null)
    }
    for (state in listOf("待对方收款","对方确认收钱前，可发起撤回","待收款","等待对方确认收款")) {
        check(PaymentResults.event(wx, transfer + state,true) === WaitingForCollection)
    }
    check(PaymentResults.event(wx, listOf("已转账，待对方确认收款","¥32.00","完成"),true) === WaitingForCollection)
    check(PaymentResults.event(wx, transfer + listOf("待收款","对方已收款"),true) == null)
    check(PaymentParser.event(wx,"微信支付","你已转账给小明￥32.00",false) == sent)
    for (text in listOf(
        "微信支付凭证\n付款金额：￥177.63\n收款方：京东商城\n支付方式：零钱\n查看账单详情",
        "支付成功\n商户名称：京东商城\n支付金额：177.63元",
        "京东商城\n付款金额\n¥177.63\n支付方式\n零钱"
    )) {
        check(PaymentParser.parse(wx,"微信支付",text) == ParsedPayment("wx","京东商城",17763L,false)) { text }
        check(PaymentParser.parse(wx,"微信支付",text,message=true) == null)
        check(PaymentParser.parse(wx,"联系人",text) == null)
        check(PaymentParser.parse(wx,"微信支付","$text\n余额：20元") == null)
    }
    for (bad in listOf("余额\n付款金额\n¥177.63\n支付方式\n零钱","支付成功\n商家：京东\n余额：¥12.00",
        "微信支付凭证\n收款方：京东商城\n支付金额：1.00元\n付款金额：2.00元",
        "支付成功\n商家：京东\n支付未完成","微信支付凭证\n支付金额：¥0.01\n收款方：待支付")) {
        check(PaymentParser.parse(wx,"微信支付",bad) == null)
    }
}
