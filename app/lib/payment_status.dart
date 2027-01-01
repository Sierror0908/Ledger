part of 'main.dart';

// Keep the checklist, the settings summary and the recovery action in sync.
enum _CaptureState {
  demo,
  retry,
  upgrade,
  rebind,
  source,
  method,
  permission,
  disconnected,
  live,
}

extension _PaymentStatus on _OverviewState {
  _CaptureState get _captureState {
    final p = payments;
    if (!_paymentsAllowed) return _CaptureState.demo;
    if (p.readFailed || p.syncPending || diskIssue) return _CaptureState.retry;
    if (p.legacy && _hasPaymentSource) return _CaptureState.upgrade;
    if (p.configFailed || _hasPaymentSource && !p.configured) {
      return _CaptureState.rebind;
    }
    if (!_hasPaymentSource) return _CaptureState.source;
    if (!_paymentScreen && !_paymentNotifications) return _CaptureState.method;
    if (_captureLive) return _CaptureState.live;
    if (_paymentScreen && p.screenEnabled ||
        _paymentNotifications && p.granted) {
      return _CaptureState.disconnected;
    }
    return _CaptureState.permission;
  }

  String paymentStatus(BuildContext ctx) {
    final p = payments;
    final en = ctx.english;
    if (_paymentsAllowed && !hidden && p.rows.isNotEmpty) {
      return '${ctx.uiLabel('待确认')} ${p.rows.length}';
    }
    return switch (_captureState) {
      _CaptureState.demo => en ? 'Demo' : '示例账本',
      _CaptureState.retry => en ? 'Retry' : '待重试',
      _CaptureState.upgrade => en ? 'Resume' : '待重新开启',
      _CaptureState.rebind => en ? 'Reconnect' : '待绑定',
      _CaptureState.source => ctx.uiLabel('关闭'),
      _CaptureState.method => en ? 'Choose method' : '待选识别方式',
      _CaptureState.permission => en ? 'Needs access' : '待授权',
      _CaptureState.disconnected => en ? 'Connecting' : '等待连接',
      _CaptureState.live =>
        _hasPaymentAccount && _paymentAutomatic
            ? _hasReviewSource
                  ? (en ? 'Partly automatic' : '部分自动入账')
                  : (en ? 'Automatic' : '自动入账')
            : (en ? 'Review first' : '先核对'),
    };
  }

  bool get _missedPayment => const {
    'unreadable',
    'missingAmount',
    'ambiguousAmount',
    'unsupportedResult',
    'incomplete',
    'unverifiedNotification',
    'unverifiedTransfer',
  }.contains(payments.recent);

  String _recentPayment(BuildContext ctx) {
    final en = ctx.english;
    return switch (payments.recent) {
      'waiting' => en ? 'Awaiting collection' : '待对方收款',
      'transfer' => en ? 'Transfer detected' : '收到转出回执',
      'notification' => en ? 'Notification received' : '收到支付通知',
      'result' => en ? 'Payment detected' : '收到付款结果',
      'unverifiedTransfer' => en ? 'Transfer unclear' : '未确认转出',
      'unverifiedNotification' => en ? 'Unclear notification' : '通知未确认付款',
      'incomplete' => en ? 'Incomplete receipt' : '回执不完整',
      'noSuccess' => en ? 'Payment not confirmed' : '未确认付款成功',
      'missingAmount' => en ? 'Amount missing' : '未读到实付金额',
      'ambiguousAmount' => en ? 'Amount unclear' : '实付金额不明确',
      'unreadable' => en ? 'Unreadable result' : '未读到付款结果',
      'unsupportedResult' => en ? 'Unsupported page' : '暂不支持此页面',
      _ => en ? 'No recent receipt' : '暂无回执',
    };
  }

  Future<void> _paymentDiagnostics(BuildContext ctx) {
    final en = ctx.english;
    final at = payments.recentAt;
    final time = at == null ? '' : ' · ${two(at.hour)}:${two(at.minute)}';
    final hint = switch (payments.recent) {
      'noSuccess' =>
        en
            ? 'The checkout did not show a completed payment. Check the bill in the payment app.'
            : '可能仍在收银台，或页面已跳转。请先查账单，确认付款是否成功。',
      'missingAmount' =>
        en
            ? 'Payment succeeded but the amount could not be read. Check the settled amount before adding a screenshot.'
            : '页面显示付款成功，但没有读到实付金额。请核对账单后补记。',
      'ambiguousAmount' =>
        en
            ? 'The receipt did not identify a single amount paid. Check the actual debit before adding a screenshot.'
            : '无法确定哪一项是实付金额。请核对实际扣款后补记。',
      'unverifiedTransfer' =>
        en
            ? 'The result did not confirm the amount or direction. Check the settled bill before recording an expense or transfer.'
            : '未确认转出方向或金额。请核对已完成的账单，再记为支出或本人账户互转。',
      'unverifiedNotification' =>
        en
            ? 'The notification did not show a completed payment. Check the bill in the payment app.'
            : '这条通知没有明确的付款结果。请先核对支付应用里的账单。',
      'unsupportedResult' =>
        en
            ? 'Ledger could not read this page. Some third-party checkouts return to the store before a supported result appears.'
            : '这个页面不支持识别。部分购物应用付款后会直接跳回商家页面。',
      'unreadable' || 'incomplete' =>
        en
            ? 'The result closed or the amount was not readable. Check the bill in the payment app.'
            : '页面已关闭或付款信息不完整。请先核对支付应用里的账单。',
      'waiting' =>
        en
            ? 'Nothing posted. Check the bill when the recipient accepts.'
            : '尚未入账。对方收款后，请核对已完成的账单。',
      'notification' || 'result' || 'transfer' =>
        en
            ? 'Check pending payments and recent entries. Review transfers, UnionPay and shopping payments individually. Keep just one entry per payment.'
            : '请查看「待确认支付」和最近流水。转出、云闪付和购物应用需逐笔核对，同一笔付款只记一次。',
      _ =>
        en
            ? 'No receipt in the past hour. Some checkouts return to the store without a readable result. Ledger does not read chats.'
            : '近一小时没收到回执。付款后直接跳回商家、只在聊天里显示结果时，可能无法识别。',
    };
    return _showPageHelp(en ? 'Last detection' : '最近识别', [
      ('${_recentPayment(ctx)}$time', hint),
      if (_missedPayment || payments.recent.isEmpty)
        (
          en ? 'Missing a payment?' : '漏记了怎么办？',
          en
              ? 'Check pending payments and recent entries, then add a screenshot. You can fill in missing fields.'
              : '先查待确认支付和最近流水。若有漏记，点「截图补记」，缺少的信息可以手动补全。',
        ),
    ]);
  }

  Widget _paymentHeader(BuildContext ctx) {
    final p = payments;
    final en = ctx.english;
    final state = _captureState;
    final screen =
        _paymentScreen &&
        (p.screenEnabled || !p.granted || !_paymentNotifications);
    final channel = screen
        ? (en ? 'Payment result' : '支付成功页')
        : (en ? 'Notifications' : '支付通知');
    final ready = state == _CaptureState.live;
    final title = switch (state) {
      _CaptureState.demo => paymentStatus(ctx),
      _CaptureState.retry when p.readFailed && !diskIssue =>
        en ? 'Unable to read payments' : '暂时无法读取支付记录',
      _CaptureState.retry =>
        _paymentIssue(ctx) ?? (en ? 'Retry saving above' : '请先重试保存'),
      _CaptureState.rebind when p.configFailed =>
        en ? 'Settings did not sync' : '设置未同步',
      _CaptureState.rebind => en ? 'Ledger disconnected' : '账本未连接',
      _CaptureState.upgrade => en ? 'Paused after upgrade' : '升级后识别已暂停',
      _CaptureState.source => en ? 'Off' : '未开启',
      _CaptureState.method when p.screenEnabled || p.granted =>
        en ? 'Access granted, capture off' : '已授权，未启用',
      _CaptureState.method => en ? 'Capture off' : '待开启识别',
      _CaptureState.permission => en ? '$channel needs access' : '$channel未授权',
      _CaptureState.disconnected =>
        en ? '$channel disconnected' : '$channel未连接',
      _CaptureState.live when _notificationsLive && _screenLive =>
        en ? 'Both methods active' : '两种方式均已连接',
      _CaptureState.live when _screenLive =>
        en ? 'Payment result active' : '支付成功页已连接',
      _CaptureState.live => en ? 'Notifications active' : '支付通知已连接',
    };
    String? link;
    VoidCallback? go;
    switch (state) {
      case _CaptureState.retry when p.readFailed && !diskIssue:
        link = en ? 'Retry' : '重新读取';
        go = () => refreshPayments(force: true);
      case _CaptureState.rebind:
        link = en ? 'Reconnect' : '重新绑定本机';
        go = () => _paymentSetting('payment.auto', false);
      case _CaptureState.upgrade:
      case _CaptureState.method:
        if (p.screenEnabled || p.granted) {
          link = p.screenEnabled
              ? (en ? 'Enable payment result' : '开启支付成功页')
              : (en ? 'Enable notifications' : '开启支付通知');
          go = () => _paymentSetting(
            p.screenEnabled ? 'payment.screen' : 'payment.notifications',
            true,
          );
        } else if (p.legacy) {
          link = en ? 'Choose a method below' : '请重新选择识别方式';
        }
      case _CaptureState.permission:
      case _CaptureState.disconnected:
        link = state == _CaptureState.disconnected
            ? (en ? 'Re-enable in settings' : '在系统设置中重新开启')
            : (en ? 'Allow access' : '去系统授权');
        go = () => _accessSettings(screen);
      case _CaptureState.live:
        if (!hidden) {
          link = _recentPayment(ctx);
          go = () => _paymentDiagnostics(ctx);
        }
      default:
        break;
    }
    final status = Semantics(
      button: go != null,
      liveRegion: true,
      child: GestureDetector(
        key: ready && !hidden
            ? const Key('payment-recent')
            : const Key('payment-next'),
        behavior: HitTestBehavior.opaque,
        onTap: go,
        child: Container(
          constraints: const BoxConstraints(minHeight: 52),
          alignment: Alignment.centerLeft,
          child: Row(
            children: [
              Icon(
                ready
                    ? Icons.check_circle_rounded
                    : go != null || state == _CaptureState.retry
                    ? Icons.error_outline_rounded
                    : Icons.circle_outlined,
                color: ready
                    ? ctx.positive
                    : go != null || state == _CaptureState.retry
                    ? ctx.accent
                    : ctx.secondary,
                size: 19,
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      key: const Key('payment-status'),
                      style: type(
                        18,
                        weight: strong,
                        color: ctx.text,
                        height: 1.32,
                      ),
                    ),
                    if (link != null) ...[
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              link,
                              style: type(
                                15.5,
                                color: go == null ? ctx.secondary : ctx.link,
                                height: 1.35,
                              ),
                            ),
                          ),
                          if (go != null)
                            Icon(
                              Icons.chevron_right_rounded,
                              color: ctx.link,
                              size: 18,
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    final add = Tooltip(
      message: en
          ? 'Choose screenshots. Processed on this device.'
          : '选截图，仅本机识别',
      child: _Button(
        p.picking
            ? (en ? 'Reading…' : '识别中…')
            : (en ? 'Add screenshot' : '截图补记'),
        p.picking || diskIssue ? null : () => _pickPaymentDetails(ctx),
        key: const Key('payment-details'),
        icon: p.picking
            ? Icons.hourglass_top_rounded
            : Icons.add_photo_alternate_outlined,
        fg: ctx.link,
      ),
    );
    final compact =
        MediaQuery.sizeOf(ctx).width < (en ? 450 : 320) ||
        MediaQuery.textScalerOf(ctx).scale(16) > 19;
    return Padding(
      padding: const EdgeInsets.fromLTRB(7, 4, 0, 14),
      child: hidden
          ? status
          : compact
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [status, const SizedBox(height: 6), add],
            )
          : Row(
              children: [
                Expanded(child: status),
                const SizedBox(width: 8),
                add,
              ],
            ),
    );
  }
}
