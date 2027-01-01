part of 'main.dart';

extension _PaymentTools on _OverviewState {
  String _recentPayment(BuildContext ctx) {
    final en = ctx.english;
    return switch (payments.recent) {
      'waiting' => en ? 'Awaiting collection' : '待对方收款',
      'transfer' => en ? 'Outgoing transfer' : '收到转出回执',
      'notification' => en ? 'Notification' : '收到支付通知',
      'result' => en ? 'Payment result' : '收到付款结果',
      'unverifiedTransfer' => en ? 'Transfer unclear' : '转出未确认',
      'incomplete' => en ? 'Incomplete result' : '回执不完整',
      _ => en ? 'No receipt yet' : '暂未收到回执',
    };
  }

  Future<void> _paymentDiagnostics(BuildContext ctx) async {
    final en = ctx.english;
    final at = payments.recentAt;
    final time = at == null ? '' : ' · ${two(at.hour)}:${two(at.minute)}';
    await _showPageHelp(en ? 'Last detection' : '最近识别', [
      (
        '${_recentPayment(ctx)}$time',
        switch (payments.recent) {
          'unverifiedTransfer' =>
            en
                ? 'The transfer result did not show a confirmed outgoing payment and amount. Nothing was posted.'
                : '转账结果中未能确认转出方向或金额，未入账。',
          'incomplete' =>
            en
                ? 'A completed receipt was missing readable fields. Check your bill and add a screenshot.'
                : '支付结果缺少可读金额或关键信息。请核对原账单，选择详情截图补记。',
          'waiting' =>
            en
                ? 'Nothing posted. Check the settled bill after collection.'
                : '尚未入账。对方收款后，请核对已完成的账单。',
          'notification' || 'result' || 'transfer' =>
            en
                ? 'Detection alone does not post a payment. Check pending payments and recent entries.'
                : '收到回执后，请在待确认支付和最近流水中查看处理结果。',
          _ =>
            en
                ? 'Check the selected apps and capture methods. This status resets when settings change or the service restarts.'
                : '请检查支付应用和识别方式。更改设置或进程重启会重置此状态。',
        },
      ),
      (
        en ? 'Why did WeChat not trigger?' : '微信转账为什么没触发？',
        en
            ? 'Only explicit payment receipts and supported result pages are read. Chat messages, QR collections, protected pages and transfers awaiting collection do not post.'
            : '仅识别明确的支付回执和受支持的结果页。聊天消息、二维码收款、受保护页面和待对方收款的转账不会入账。',
      ),
      (
        en ? 'Add a missing payment' : '如何补记？',
        en
            ? 'Choose Add from bill details. Select a settled bill screenshot showing the signed amount, status and date. Review before saving.'
            : '点「账单补记」，选择含收支符号、交易状态和完整日期的已完成账单截图，核对后再记入。',
      ),
    ]);
  }

  Future<void> _pickPaymentDetails(BuildContext page) async {
    final p = payments, origin = book;
    final scope = _paymentScope;
    bool active() =>
        mounted &&
        page.mounted &&
        identical(origin, book) &&
        _paymentsAllowed &&
        scope == _paymentScope &&
        !hidden &&
        !diskIssue;
    if (!active() || p.picking || p.busy) return;
    final en = page.english;
    final source = await serviceSheet<String>(
      (ctx) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 14),
            child: Text(
              en ? 'Add from bill details' : '账单补记',
              style: type(21, weight: strong, color: ctx.text),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
            child: Text(
              en
                  ? 'Choose up to 12 screenshots from one app. Include the signed amount, status and date. Images are read locally. Unsaved drafts close with review.'
                  : '选择同一应用的账单详情截图，最多 12 张。请保留收支符号、状态和完整日期。仅在本机识别，退出核对后丢弃未保存的草稿。',
              style: type(15, height: 1.5, color: ctx.secondary),
            ),
          ),
          for (final (key, title) in [('wx', '微信支付'), ('ali', '支付宝')])
            _ServiceRow(
              title,
              () => Navigator.pop(ctx, key),
              key: Key('detail-$key'),
              icon: Icons.photo_library_outlined,
            ),
        ],
      ),
    );
    if (source == null || !active() || p.busy) return;
    p.busy = p.picking = true;
    p.update();
    final drafts = <PaymentReceipt>[];
    var unreadableRefund = false;
    var skipped = 0;
    try {
      final images = await device.invokeListMethod<String>('pickReceipts');
      if (!active() || images == null || images.isEmpty) return;
      if (images.length > 12) throw PlatformException(code: 'receipt-limit');
      for (final text in images) {
        final draft = PaymentDetail.parse(source, text, id: _Payments.nonce());
        if (draft != null) {
          drafts.add(draft);
        } else {
          if (text.contains('退款')) unreadableRefund = true;
          skipped++;
        }
      }
      p.rows = [...drafts, ...p.rows];
    } on Exception catch (e) {
      if (active()) {
        notice(
          e is PlatformException && e.code == 'receipt-limit'
              ? (en ? 'Choose up to 12 screenshots.' : '一次最多选择 12 张')
              : (en ? 'Could not read the screenshots.' : '图片读取失败，请重新选择'),
        );
      }
      return;
    } finally {
      p.picking = p.busy = false;
      if (mounted) {
        p.update();
        await refreshPayments(force: true);
      }
    }
    try {
      if (!active() || p.readFailed) return;
      if (unreadableRefund) {
        notice(
          en
              ? 'Check the refund ID and date or record the refund on the original purchase.'
              : '请保留退款单号和到账日期，或在原消费中登记退款',
        );
      }
      if (drafts.isEmpty) {
        if (unreadableRefund) return;
        notice(
          en
              ? 'No settled bill found. Include the signed amount, status and date.'
              : '未识别到已完成的账单，请保留收支符号、状态和完整日期',
        );
        return;
      }
      if (drafts.every((r) => r.processed(book))) {
        notice(en ? 'These bills have already been reviewed.' : '这些账单已处理');
        return;
      }
      if (skipped > 0 && !unreadableRefund) {
        notice(
          en
              ? '$skipped screenshots could not be read.'
              : '$skipped 张未识别，请检查原图',
        );
      }
      await _openPaymentInbox();
    } finally {
      // Drafts share the inbox presentation and posting rules. They are
      // session-only and never go to the native queue or online cleanup.
      if (mounted && identical(origin, book) && p.rows.any((r) => r.detail)) {
        p.rows.removeWhere((r) => r.detail);
        p.update();
        await refreshPayments(force: true);
      }
    }
  }

  Future<Entry?> _refundPurchase(PaymentReceipt row) {
    final eligible = row.purchases(book).toList();
    return serviceSheet<Entry>(
      (ctx) => watchPrivacy(
        (ctx) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              ctx.english ? 'Original purchase' : '原消费',
              style: type(19, weight: strong),
            ),
            if (hidden || eligible.isEmpty)
              Padding(
                padding: const EdgeInsets.all(22),
                child: Text(
                  hidden
                      ? ctx.uiLabel('金额已隐藏')
                      : ctx.english
                      ? 'No eligible purchase for this refund.'
                      : '没有符合金额和日期的可退消费',
                ),
              )
            else
              SizedBox(
                height: MediaQuery.sizeOf(ctx).height * .5,
                child: ListView.builder(
                  primary: false,
                  itemCount: eligible.length,
                  itemBuilder: (ctx, i) {
                    final item = eligible[i];
                    return _ServiceRow(
                      item.title,
                      () => Navigator.pop(ctx, item),
                      detail:
                          '${stamp(dateAt(item.day))} ${item.time} · ${_refundAccount(ctx, item.account)}',
                      value: visibleCash(item.raw, item.unit),
                      key: Key('refund-purchase-${item.id}'),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }

  String _englishPaymentReason(String reason) => switch (reason) {
    '请选择到账账户' => 'Choose the account credited.',
    '请选择原消费' => 'Choose the original purchase.',
    '同一订单已记入，请核对原单' => 'Order already posted. Check the original entry.',
    '请重选付款账户' => 'Choose another payment account.',
    '同一订单的金额不同' => 'Conflicting amounts for one order.',
    '可能是同一笔转出，请核对两次识别结果' || '可能是同一笔转出，请核对' => 'Check for a duplicate transfer.',
    '转出待核对，尚未入账' => 'Review this transfer before posting.',
    '选择原消费，按实际到账账户冲减支出' =>
      'Select the original purchase and the account credited.',
    '请核对账单日期、商家和金额' => 'Check the date, merchant and amount.',
    '可能是本期扣款' => 'This may be a scheduled charge.',
    '未绑定付款账户' => 'No linked payment account.',
    '请核对支付日期' => 'Check the payment date.',
    '请确认支出分类' => 'Review the expense category.',
    '请核对商家和金额' || '请核对商家' => 'Check the merchant and amount.',
    _ => 'Possibly recorded already. Review before posting.',
  };
}
