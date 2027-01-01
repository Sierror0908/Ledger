part of 'main.dart';

class _Payments extends ChangeNotifier {
  bool granted = false,
      notificationConnected = false,
      screenGranted = false,
      screenEnabled = false,
      canReadPictures = false,
      configured = false,
      open = false,
      busy = false,
      again = false,
      waiting = false,
      full = false,
      legacy = false,
      shopsExpanded = false,
      picking = false,
      readFailed = false,
      syncPending = false,
      configFailed = false;
  List<PaymentReceipt> rows = [];
  String recent = '';
  DateTime? recentAt;
  final purchases = <String, Entry>{};
  final cards = <String, String>{};
  final edits = <String, PaymentReceipt>{};
  final conflicts = <String>{};
  final possibleTransfers = <String>{};
  final otherSources = <String>{};
  // A pending write is local feedback, not a change to every control.
  final operation = ValueNotifier<String?>(null);
  Json? displayed;
  Completer<void>? reading;
  @override
  void dispose() {
    operation.dispose();
    super.dispose();
  }

  PaymentReceipt selected(PaymentReceipt row) =>
      (edits[row.id] ?? row).forAccount(cards[row.id]);
  final choices = <String, Category>{};
  void update() => notifyListeners();
  static String nonce() {
    final rng = math.Random.secure();
    return List.generate(
      16,
      (_) => rng.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }
}

extension _PaymentActions on _OverviewState {
  // Font, keyboard or lifecycle changes can rebuild this route even without
  // a payment notification. Show a coherent configuration until read-back.
  Json get _paymentOptions => payments.displayed ?? book.options;
  bool get _hasAutoSource =>
      _paymentOptions['payment.wx'] == true ||
      _paymentOptions['payment.ali'] == true;
  List<String> get _selectedShops {
    final saved = _paymentOptions['payment.shopApps'];
    return saved is List
        ? PaymentReceipt.shoppingApps.keys.where(saved.contains).toList()
        : const [];
  }

  bool get _shoppingOn =>
      _paymentOptions['payment.shop'] == true && _selectedShops.isNotEmpty;
  bool get _hasReviewSource =>
      _paymentOptions['payment.union'] == true || _shoppingOn;
  bool get _hasPaymentSource => _hasAutoSource || _hasReviewSource;
  bool get _paymentNotifications =>
      !payments.legacy && _paymentOptions['payment.notifications'] == true;
  bool get _paymentScreen =>
      !payments.legacy && _paymentOptions['payment.screen'] == true;
  Json get _autoScope => payments.legacy
      ? {}
      : PaymentReceipt.automaticScope(book, _paymentOptions);
  Json get _autoChoices =>
      PaymentReceipt.automaticScope(book, _paymentOptions, approvedOnly: false);
  bool get _paymentAutomatic => _autoScope.isNotEmpty;
  bool get _partialAutomatic =>
      _hasReviewSource ||
      _autoChoices.length > _autoScope.length ||
      PaymentReceipt.automaticSources.any(
        (id) =>
            _paymentOptions['payment.$id'] == true &&
            !_autoScope.containsKey(id),
      );
  bool get _autoLive =>
      _screenLive && _autoScope['screen'] == true ||
      _notificationsLive && _autoScope['notifications'] == true;
  // System permission alone does not mean Android has bound the service.
  // A previously captured receipt still follows the review rules below.
  bool get _notificationsLive =>
      _paymentNotifications &&
      payments.granted &&
      payments.notificationConnected;
  bool get _screenLive => _paymentScreen && payments.screenGranted;
  bool get _captureLive =>
      _hasPaymentSource &&
      payments.configured &&
      !payments.configFailed &&
      !payments.readFailed &&
      (_notificationsLive || _screenLive);
  bool get _hasPaymentAccount => PaymentReceipt.automaticSources.any(
    (id) =>
        _paymentOptions['payment.$id'] == true &&
        book.activeAccounts.any(
          (a) =>
              a.id == _paymentOptions['payment.$id.account'] &&
              PaymentReceipt.usable(a),
        ),
  );
  String get _paymentScope => book.options['payment.scope'] as String? ?? '';
  bool get _paymentsAllowed =>
      paymentCaptureEnabled &&
      !book.demo &&
      widget.library != null &&
      identical(widget.library?.book, book);

  Future<void> refreshPayments({bool force = false}) async {
    // A native callback may arrive while the payment app is still visible.
    // Leave it queued until resume so feedback and review stay accessible.
    final background = switch (WidgetsBinding.instance.lifecycleState) {
      AppLifecycleState.inactive ||
      AppLifecycleState.hidden ||
      AppLifecycleState.paused => true,
      _ => false,
    };
    if (!mounted ||
        !_paymentsAllowed ||
        (!force && (_paymentScope.isEmpty || background))) {
      return;
    }
    final state = payments;
    if (state.busy) {
      state.again = true;
      return;
    }
    // A callback from paymentConfig is already covered by this read.
    state.again = false;
    final done = state.reading = Completer<void>();
    state.busy = true;
    final original = book;
    final scope = _paymentScope;
    try {
      final data = await device.invokeMapMethod<String, dynamic>(
        'paymentRead',
        scope,
      );
      state.displayed = null;
      if (!mounted ||
          !identical(book, original) ||
          !_paymentsAllowed ||
          scope != _paymentScope) {
        return;
      }
      if (data == null || data['rows'] is! String) {
        state.readFailed = true;
        return;
      }
      state.granted = data['granted'] == true;
      // Older platform bridges only reported the system permission.
      state.notificationConnected =
          data['notificationConnected'] as bool? ?? state.granted;
      state.screenGranted = data['screenGranted'] == true;
      state.screenEnabled =
          state.screenGranted || data['screenEnabled'] == true;
      state.canReadPictures = data['canReadPictures'] == true;
      state.configured =
          data['configured'] == true &&
          (data['grant'] == null ||
              data['grant'] == book.options['payment.grant']);
      state.full = data['full'] == true;
      final wasLegacy = state.legacy;
      state.legacy =
          data['legacy'] == true ||
          _hasPaymentSource && book.options['payment.reviewedV2'] != true;
      final previous = (state.recent, state.recentAt);
      state.recent = data['recent'] as String? ?? '';
      final recentAt = data['recentAt'];
      state.recentAt = recentAt is int && recentAt > 0
          ? DateTime.fromMillisecondsSinceEpoch(recentAt)
          : null;
      final wasWaiting = state.waiting;
      state.waiting = data['waiting'] == true;
      // Only a queue explicitly bound to this ledger may be consumed. A
      // changed consent nonce blocks automation but keeps old rows reviewable.
      final raw = scope.isNotEmpty && data['configured'] == true
          ? jsonDecode(data['rows'] as String) as List
          : const [];
      final details = state.rows.where((r) => r.detail).toList();
      final incoming = [
        ...details,
        ...raw.map(PaymentReceipt.read).whereType<PaymentReceipt>(),
      ];
      state.readFailed = false;
      final amounts = <String, Set<int>>{};
      final transfers = incoming.where((r) => r.outgoing).toList();
      final transferOrders = {
        for (final transfer in transfers)
          if (transfer.orderId.isNotEmpty)
            (transfer.source, transfer.orderId, transfer.fen),
      };
      state.possibleTransfers.clear();
      state.otherSources.clear();
      final manual = incoming
          .where(
            (r) =>
                (r.source == 'shop' || r.source == 'union') &&
                !r.processed(book),
          )
          .toList();
      for (final row in incoming) {
        if (row.orderId.isNotEmpty) {
          (amounts['${row.source}:${row.orderId}'] ??= <int>{}).add(row.fen);
        }
        if (row.held(book) || transfers.any(row.nearOutgoing)) {
          state.possibleTransfers.add(row.id);
        }
        if (!row.processed(book)) {
          for (final other in manual) {
            if (row.overlapsChannel(other)) {
              state.otherSources.addAll([row.id, other.id]);
            }
          }
        }
      }
      state.conflicts.clear();
      int added = 0;
      for (final row in incoming) {
        if ((amounts['${row.source}:${row.orderId}']?.length ?? 0) > 1) {
          state.conflicts.add(row.id);
          continue;
        }
        if (!row.processed(book) &&
            !state.legacy &&
            !row.detail &&
            !details.any(row.overlapsDetail) &&
            !transferOrders.contains((row.source, row.orderId, row.fen)) &&
            !state.possibleTransfers.contains(row.id) &&
            !state.otherSources.contains(row.id) &&
            (row.screen ? state.screenGranted : state.granted) &&
            state.configured &&
            !state.configFailed &&
            !diskIssue &&
            !state.cards.containsKey(row.id) &&
            !state.edits.containsKey(row.id) &&
            !state.choices.containsKey(row.id) &&
            row.canPost(book)) {
          try {
            row.post(book);
            added++;
          } on FormatException {
            // The unposted row remains in the review inbox.
          }
        }
      }
      final consumed = <String>{};
      final pending = <PaymentReceipt>[];
      final queued = <String>{};
      final presented = <(String, String, int)>{};
      for (final row in incoming) {
        if (row.processed(book)) {
          if (!row.detail) consumed.add(row.id);
        } else if (queued.add(row.id)) {
          final order = (row.source, row.orderId, row.fen);
          if (row.orderId.isNotEmpty) {
            // Present a single review for an identical order. The transfer
            // interpretation always wins over an apparent merchant payment.
            if (transferOrders.contains(order) && !row.outgoing) continue;
            if (!presented.add(order)) continue;
          }
          pending.add(row);
        }
      }
      final oldIds = state.rows.map((r) => r.id).toSet();
      state.rows = pending;
      final ids = pending.map((p) => p.id).toSet();
      state.choices.removeWhere((k, _) => !ids.contains(k));
      state.cards.removeWhere((k, _) => !ids.contains(k));
      state.edits.removeWhere((k, _) => !ids.contains(k));
      state.purchases.removeWhere((k, _) => !ids.contains(k));
      if (added > 0) {
        ledgerRevision.value = book.revision;
        change(() {}, local: true);
      }
      if (consumed.isNotEmpty) {
        if (!await _saveReceipts(original, scope, consumed.toList())) return;
      }
      if (!mounted || !identical(book, original)) return;
      if (!diskIssue) state.syncPending = false;
      if (!hidden) {
        if (!state.open && !force && ids.difference(oldIds).isNotEmpty) {
          tell(
            pending.length == 1 && pending.single.outgoing
                ? '转出待核对'
                : '支付 · ${pending.length} 笔待确认',
            action: _openPaymentInbox,
            label: '核对',
          );
        } else if (added > 0) {
          notice('已记入 $added 笔');
        } else if (state.open || force) {
          // The status, recovery action and review count are already visible.
          return;
        } else if (state.legacy && !wasLegacy && _hasPaymentSource) {
          tell(
            context.english ? 'Capture paused after upgrade' : '升级后识别已暂停',
            action: paymentPage,
            label: context.english ? 'Set up' : '去设置',
          );
        } else if (state.waiting && !wasWaiting) {
          notice(
            context.english
                ? 'Awaiting collection. Not posted.'
                : '转账待对方收款，暂未入账',
          );
        } else if (_missedPayment &&
            previous != (state.recent, state.recentAt)) {
          tell(
            _recentPayment(context),
            action: () => _pickPaymentDetails(context),
            label: context.english ? 'Add screenshot' : '截图补记',
          );
        }
      }
    } on Exception {
      state.readFailed = true;
    } finally {
      state.displayed = null;
      state.reading = null;
      done.complete();
      state.busy = false;
      if (mounted) {
        if (state.again) {
          unawaited(refreshPayments(force: state.open));
        } else {
          state.update();
        }
      }
    }
  }

  Future<void> _accessSettings(bool screen) async {
    try {
      if (await device.invokeMethod<bool>(
            screen ? 'paymentScreenSettings' : 'paymentSettings',
          ) ==
          true) {
        return;
      }
    } on Exception {
      // Some Android distributions don't expose a dedicated settings activity.
    }
    if (mounted) {
      notice(
        screen
            ? (context.english
                  ? 'Manage Ledger in Accessibility settings.'
                  : '请在系统无障碍设置中管理「Ledger · 支付成功页」')
            : (context.english
                  ? 'Manage notification access in system settings.'
                  : '请在系统设置中管理 Ledger 的通知使用权'),
      );
    }
  }

  Future<void> _paymentSetting(
    String key,
    dynamic value, {
    String? indicator,
  }) async {
    final original = book;
    // Returning from an account editor or Android can coincide with a read.
    // Wait for that snapshot before evaluating grants instead of losing the tap.
    while (payments.reading != null && payments.operation.value == null) {
      await payments.reading!.future;
      if (!mounted || !identical(original, book)) return;
    }
    if (payments.busy || !_paymentsAllowed) return;
    final opts = book.options;
    final en = context.english;
    final screen = key == 'payment.screen';
    final channel = screen || key == 'payment.notifications';
    final before = _selectedShops;
    final choosing = key == 'payment.shopApps';
    final revoke =
        value == false ||
        choosing && before.any((id) => !(value as List<String>).contains(id));
    if (value == true && (channel || key == 'payment.pictures')) {
      final disclosure = switch (key) {
        'payment.screen' =>
          en
              ? 'Accessibility can read your screen. Ledger checks payment results in selected apps on this device and extracts the merchant, amount and order digest. It never controls the screen or saves transfer recipients. Some banks may show a warning.'
              : '无障碍服务可读取屏幕。Ledger 只在本机识别所选应用的付款结果，提取商家、金额和订单摘要。不保存转账收款人，不操作屏幕。部分银行可能提示风险。',
        'payment.pictures' =>
          en
              ? 'Only for dedicated WeChat Pay and Alipay results. If the amount is unreadable, capture just that window and process it on this device. The image is discarded. Review before posting.'
              : '仅限微信支付、支付宝的独立成功页。读不到金额时，仅截取该窗口在本机识别。不保存原图，结果需核对后入账。',
        _ =>
          en
              ? 'Android grants access to all notifications. Ledger only processes payment alerts from selected apps on this device. It keeps the time, merchant, amount and order digest and discards the original messages.'
              : '通知使用权可读取所有通知。Ledger 只在本机处理所选应用的支付回执，保留时间、商家、金额和订单摘要，不保存通知原文。',
      };
      final instruction = switch (key) {
        'payment.screen' when !payments.screenEnabled =>
          en
              ? 'Enable Ledger · Payment results in Accessibility.'
              : '请在无障碍设置中开启「Ledger · 支付成功页」。',
        'payment.notifications' when !payments.granted =>
          en
              ? 'Allow notification access for Ledger in system settings.'
              : '请在系统设置中允许 Ledger 读取通知。',
        _ => '',
      };
      final approved = await archiveConfirm(
        switch (key) {
          'payment.screen' => en ? 'Read payment results?' : '识别成功页？',
          'payment.pictures' => en ? 'Use image fallback?' : '图片补识别？',
          _ => en ? 'Read payment notifications?' : '识别支付通知？',
        },
        instruction.isEmpty ? disclosure : '$disclosure\n\n$instruction',
        en ? 'Agree and enable' : '同意并开启',
      );
      if (!approved ||
          !mounted ||
          !identical(original, book) ||
          payments.busy ||
          !_paymentsAllowed) {
        return;
      }
    }
    final approvedScope = key == 'payment.auto' && value == true
        ? _autoChoices
        : _autoScope;
    if (key == 'payment.auto' && value == true) {
      if (!_captureLive || approvedScope.isEmpty || diskIssue) {
        return;
      }
      final methods = [
        if (approvedScope['notifications'] == true) en ? 'notifications' : '通知',
        if (approvedScope['screen'] == true) en ? 'result pages' : '成功页',
      ].join(en ? ' and ' : '和');
      final links = [
        if (approvedScope['wx'] != null)
          '${en ? "WeChat Pay" : "微信支付"} → ${book.card(approvedScope['wx'])!.name}',
        if (approvedScope['ali'] != null)
          '${en ? "Alipay" : "支付宝"} → ${book.card(approvedScope['ali'])!.name}',
      ].join('\n');
      final approved = await archiveConfirm(
        en ? 'Post expenses automatically?' : '自动入账？',
        en
            ? 'On return, only clear CNY purchases from $methods will post.\n$links'
            : '回到账本时，仅自动记入$methods中明确的人民币消费。\n$links',
        en ? 'Enable' : '开启',
      );
      if (!approved ||
          !mounted ||
          !identical(original, book) ||
          payments.busy ||
          !_paymentsAllowed ||
          !_captureLive ||
          !_hasPaymentAccount ||
          diskIssue) {
        return;
      }
    }
    final fields = {
      key,
      'payment.scope',
      'payment.grant',
      'payment.reviewedV2',
      'payment.notifications',
      'payment.screen',
      'payment.pictures',
      'payment.auto',
      'payment.autoScope',
      'payment.shop',
    };
    final previous = Map<String, dynamic>.of(opts);
    final legacy = payments.legacy;
    void restore() {
      for (final k in fields) {
        if (previous.containsKey(k)) {
          opts[k] = previous[k];
        } else {
          opts.remove(k);
        }
      }
      payments.legacy = legacy;
    }

    payments.busy = true;
    payments.operation.value = indicator ?? key;
    var saved = false;
    try {
      opts['payment.scope'] ??= _Payments.nonce();
      opts['payment.grant'] = _Payments.nonce();
      if (payments.legacy ||
          opts['payment.reviewedV2'] != true ||
          !payments.configured && _hasPaymentSource ||
          payments.configFailed) {
        for (final method in ['notifications', 'screen', 'pictures', 'auto']) {
          opts['payment.$method'] = false;
        }
        payments.legacy = false;
      }
      opts['payment.reviewedV2'] = true;
      opts['payment.notifications'] ??= _paymentNotifications;
      opts[key] = value;
      if (choosing) {
        opts['payment.shop'] =
            _selectedShops.isNotEmpty &&
            (before.isEmpty || opts['payment.shop'] == true);
      }
      if (!_hasAutoSource || screen && value == false) {
        opts['payment.pictures'] = false;
      }
      // Always rotate the nonce above. Previously queued receipts must remain
      // reviewable even when their wallet is newly approved for automation.
      opts['payment.autoScope'] = approvedScope;
      final retained = _autoScope;
      opts['payment.autoScope'] = retained;
      opts['payment.auto'] = retained.isNotEmpty;
      final config = {
        'reviewedV2': true,
        'scope': _paymentScope,
        'grant': opts['payment.grant'],
        'wx': opts['payment.wx'] == true,
        'ali': opts['payment.ali'] == true,
        'union': opts['payment.union'] == true,
        'shop': _shoppingOn,
        'shopApps': _shoppingOn ? _selectedShops : const <String>[],
        'notifications': _paymentNotifications,
        'screen': _paymentScreen,
        'pictures': opts['payment.pictures'] == true,
      };
      payments.displayed = previous;
      // Disable an input before attempting a disk write. Never enable it
      // until the new settings and consent nonce have been saved.
      if (revoke) {
        await device.invokeMethod<void>('paymentConfig', config);
      }
      saved = await persist();
      if (!mounted || !identical(original, book)) return;
      // A successful revoke must stay off even if the local write failed.
      // Never let a later retry silently grant a failed expansion of access.
      if (!saved) {
        if (!revoke) restore();
        return;
      }
      if (!revoke) {
        await device.invokeMethod<void>('paymentConfig', config);
      }
      payments.configFailed = false;
      if (mounted &&
          channel &&
          value == true &&
          !(screen ? payments.screenEnabled : payments.granted)) {
        await _accessSettings(screen);
      }
    } on Exception {
      if (!mounted || !identical(original, book)) return;
      restore();
      payments.configFailed = true;
      if (saved) await persist();
      if (mounted && !payments.open) {
        notice(
          en ? 'Settings did not sync. Reconnect Ledger.' : '设置未同步，请重新绑定本机',
        );
      }
    } finally {
      payments.busy = false;
      if (mounted) await refreshPayments(force: true);
      payments.displayed = null;
      if (mounted) payments.operation.value = null;
    }
  }

  // Never acknowledge a notification until the matching entry (or ignore
  // marker) is on disk. A later read retries acknowledgement by id.
  Future<bool> _saveReceipts(
    LedgerBook origin,
    String scope,
    List<String> ids,
  ) async {
    final ok = await persist();
    if (!mounted || !identical(book, origin) || _paymentScope != scope) {
      return false;
    }
    // Do not report an empty inbox as complete while either step is pending.
    if (!ok) {
      payments.syncPending = true;
      return false;
    }
    try {
      if (ids.isNotEmpty) {
        await device.invokeMethod<void>('paymentConsume', {
          'scope': scope,
          'ids': ids,
        });
      }
      payments.syncPending = false;
      return true;
    } on Exception {
      payments.syncPending = true;
      return false;
    }
  }

  Future<void> reviewPayment(
    PaymentReceipt row,
    bool accept, {
    String? destination,
  }) async {
    if (payments.busy || !_paymentsAllowed || hidden || diskIssue) return;
    final original = book;
    final version = book.revision;
    final selected = payments.selected(row);
    final category = payments.choices[row.id];
    final purchase = payments.purchases[row.id];
    final en = context.english;
    if (accept && selected.refund && purchase == null) return;
    if (accept && selected.postedOrder(book)) {
      notice(en ? 'Order already recorded.' : '同一订单已记入，请核对原单');
      return;
    }
    if (accept &&
        selected.outgoing &&
        destination == null &&
        category == null) {
      notice('请选择这笔转出的支出分类');
      return;
    }
    final similar = selected.match(book);
    if (accept && similar != null) {
      final keep = await reviewMatch(selected.candidate(book), similar);
      if (keep == null) return;
      accept = keep;
    } else if (accept &&
        (selected.orderConflict(book) || payments.conflicts.contains(row.id)) &&
        !await archiveConfirm(
          en ? 'Conflicting order amounts' : '同一订单的金额不同',
          en
              ? 'Check this amount. Only one entry can be recorded per order.'
              : '请核对金额，同一订单只可记入一次。',
          en ? 'Record this one' : '仍然记入',
        )) {
      return;
    } else if (accept &&
        selected.pendingBill(book) != null &&
        !await archiveConfirm('可能是本期扣款', '确认这是另一笔支出？', '仍然记入')) {
      return;
    }
    if (!mounted || !identical(original, book) || hidden) return;
    if (accept && destination != null) {
      final source = selected.account(book);
      if (destination == source ||
          !PaymentReceipt.usable(book.card(source)) ||
          !PaymentReceipt.usable(book.card(destination))) {
        notice(en ? 'Choose two different CNY accounts.' : '请选择不同的人民币转出和转入账户');
        return;
      }
      if (!await archiveConfirm(
        en ? 'Transfer between your accounts?' : '本人账户互转？',
        '${book.nameOf(source)} → ${book.nameOf(destination)}\n${cash(selected.fen, 'CNY')}',
        en ? 'Record transfer' : '确认互转',
      )) {
        return;
      }
    } else if (accept && selected.refund) {
      if (!await archiveConfirm(
        en ? 'Refund this purchase?' : '冲减原消费？',
        '${purchase!.title} → ${book.nameOf(selected.account(book))}\n${cash(selected.fen, 'CNY')}',
        en ? 'Record refund' : '确认退款',
      )) {
        return;
      }
    } else if (accept &&
        (selected.outgoing || payments.possibleTransfers.contains(row.id)) &&
        !await archiveConfirm(
          context.english ? 'Record an expense?' : '记为支出？',
          context.english
              ? 'Record ${cash(selected.fen, 'CNY')} only for a purchase. Ignore repayments, transfers between your accounts and duplicates.'
              : '转出 ${cash(selected.fen, 'CNY')}。本人账户互转、还款或已记过的交易请取消并忽略。',
          context.english ? 'Record expense' : '记为支出',
        )) {
      return;
    }
    if (book.revision != version) {
      if (mounted) notice('账本已更新，请重新核对');
      return;
    }
    if (!mounted ||
        !identical(original, book) ||
        payments.busy ||
        diskIssue ||
        hidden ||
        row.processed(book) ||
        !payments.rows.any((item) => item.id == row.id) ||
        !_paymentsAllowed) {
      return;
    }
    payments.busy = true;
    payments.update();
    try {
      if (accept) {
        if (destination != null) {
          selected.postTransfer(book, destination, observedFen: row.fen);
        } else if (selected.refund) {
          selected.postRefund(book, purchase!, observedFen: row.fen);
        } else {
          selected.post(
            book,
            selected: category,
            asExpense: selected.outgoing,
            observedFen: row.fen,
          );
        }
        ledgerRevision.value = book.revision;
        change(() {}, local: true);
      } else {
        row.mark(book);
      }
      // A second delivery without an order number is not reliable enough to
      // discard. Keep it manual even after the transfer leaves the queue.
      if (row.outgoing) {
        for (final other in payments.rows) {
          if (other.nearOutgoing(row)) other.keepForReview(book);
        }
      }
      await _saveReceipts(original, _paymentScope, [if (!row.detail) row.id]);
    } on FormatException catch (e) {
      if (mounted && !hidden) notice(e.message);
    } finally {
      payments.busy = false;
      if (mounted) await refreshPayments(force: true);
    }
  }

  String? _paymentIssue(BuildContext ctx) {
    final en = ctx.english;
    if (payments.syncPending && diskIssue) {
      return widget.library?.failedStage == WriteStage.backup
          ? (en ? 'Retry the backup to finish.' : '请重试备份后再核对')
          : (en ? 'Not saved. Retry above.' : '未保存，请点上方重试');
    }
    if (payments.readFailed) {
      return en
          ? 'Unable to read payments. Refresh to retry.'
          : '暂时无法读取支付记录，请刷新';
    }
    if (payments.syncPending) {
      return en ? 'Saved. Refresh the review inbox.' : '已保存，请刷新待确认支付';
    }
    return null;
  }

  Future<void> paymentPage() async {
    if (!paymentCaptureEnabled) return;
    payments.open = true;
    unawaited(refreshPayments(force: true));
    try {
      await surface<void>(
        (_) => ListenableBuilder(
          listenable: Listenable.merge([payments, widget.writeStatus]),
          builder: (ctx, _) => paymentBody(ctx),
        ),
        routeName: 'notifications',
      );
    } finally {
      payments.open = false;
      payments.shopsExpanded = false;
    }
  }

  Widget _paymentHelp(BuildContext ctx) {
    final en = ctx.english;
    return TextButton.icon(
      key: const Key('payment-help'),
      style: TextButton.styleFrom(
        foregroundColor: ctx.secondary,
        padding: const EdgeInsets.symmetric(horizontal: 4),
        minimumSize: const Size(48, 48),
      ),
      iconAlignment: IconAlignment.end,
      icon: const Icon(Icons.info_outline_rounded, size: 16),
      label: Text(
        en ? 'Beta' : '测试中',
        semanticsLabel: en ? 'Beta. Payment capture help' : '测试中，查看识别说明',
        key: const Key('payment-beta'),
        style: type(13, weight: semibold, color: ctx.secondary),
      ),
      onPressed: () => _showPageHelp(SettingPage.payments.title, [
        (
          en ? 'Missed a payment?' : '漏记了怎么办？',
          en
              ? 'Check pending payments and recent entries. Add a screenshot if needed. Ledger reads it on this device and discards unsaved drafts when you leave review.'
              : '先查待确认支付和最近流水。点「截图补记」选图，仅在本机识别，退出核对时丢弃未保存的草稿。',
        ),
        (
          en ? 'Why review UnionPay?' : '云闪付为什么要核对？',
          en
              ? 'A receipt may omit the card charged. Check the payment account and amount. If a store reports the same payment, keep only one entry.'
              : '回执不一定能看出实际扣款卡。请核对账户和金额，购物应用也报了同一笔时只记一次。',
        ),
        (
          en ? 'Transfers' : '转账',
          en
              ? 'Pending transfers are not posted. Confirm outgoing transfers only if they were purchases.'
              : '待对方收款时不入账。转出后需要核对，只有实际消费才记为支出。',
        ),
        (
          en ? 'Automatic posting' : '自动入账',
          en
              ? 'Only approved WeChat Pay and Alipay accounts and capture methods can post clear CNY purchases. New links and queued payments need review.'
              : '只记入已确认账户和识别方式下的微信、支付宝人民币消费。新绑定的账户、新开启的识别方式和原有待确认支付仍需核对。',
        ),
      ]),
    );
  }

  Widget paymentBody(BuildContext ctx) {
    final p = payments;
    final on = _hasPaymentSource;
    final authorized = _captureLive && !diskIssue;
    final hasCard = _hasPaymentAccount;
    final activeScope = _autoScope;
    final canExtend =
        activeScope.isNotEmpty && _autoChoices.length > activeScope.length;
    final autoCaption = [
      if (activeScope.containsKey('wx')) ctx.english ? 'WeChat Pay' : '微信支付',
      if (activeScope.containsKey('ali')) ctx.english ? 'Alipay' : '支付宝',
      if (_paymentScreen && !activeScope.containsKey('screen'))
        ctx.english ? 'Notifications only' : '仅通知',
      if (_paymentNotifications && !activeScope.containsKey('notifications'))
        ctx.english ? 'Results only' : '仅成功页',
    ].join(' · ');
    final onlySource = PaymentReceipt.automaticSources
        .where((id) => _paymentOptions['payment.$id'] == true)
        .singleOrNull;
    final shops = _selectedShops;
    final en = ctx.english;
    final accounts = book.activeAccounts.where(PaymentReceipt.usable).toList();
    Future<void> choose(String source) async {
      if (p.operation.value != null) return;
      final original = book;
      final value = await settlementCard(
        book.options['payment.$source.account'] as String? ?? '',
        allowNew: true,
      );
      if (mounted &&
          ctx.mounted &&
          identical(original, book) &&
          book.options['payment.$source'] == true &&
          value != null &&
          (value.isEmpty || PaymentReceipt.usable(book.card(value))) &&
          value != book.options['payment.$source.account']) {
        await _paymentSetting('payment.$source.account', value);
      }
    }

    Widget note(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(8, 7, 8, 12),
      child: Text(text, style: type(14, height: 1.5, color: ctx.secondary)),
    );
    final duration = reduce || MediaQuery.disableAnimationsOf(ctx)
        ? Duration.zero
        : const Duration(milliseconds: 180);
    Widget resize(String section, Widget child) => AnimatedSize(
      key: ValueKey('payment-group-$section'),
      alignment: Alignment.topCenter,
      duration: duration,
      curve: Curves.easeOutCubic,
      child: child,
    );
    // Keep the contents in place as a group closes. Removing them first
    // would leave a blank panel above the following settings during collapse.
    Widget expand(bool open, List<Widget> rows) =>
        TweenAnimationBuilder<double>(
          tween: Tween(end: open ? 1 : 0),
          duration: duration,
          curve: Curves.easeOutCubic,
          child: Column(
            children: [
              for (final row in rows) ...[
                if (ctx.classic)
                  Divider(
                    height: .5,
                    thickness: .5,
                    indent: 50,
                    color: ctx.text.withValues(alpha: .10),
                  )
                else
                  _rule(ctx, indent: 14),
                row,
              ],
            ],
          ),
          builder: (_, amount, child) => amount == 0
              ? const SizedBox.shrink()
              : ClipRect(
                  child: Align(
                    alignment: Alignment.topCenter,
                    heightFactor: amount,
                    child: IgnorePointer(ignoring: !open, child: child),
                  ),
                ),
        );
    Widget source(String id, String name, {bool shopping = false}) {
      final key = 'payment.$id';
      final enabled = shopping
          ? shops.contains(id)
          : _paymentOptions[key] == true;
      final account = _paymentOptions['$key.account'] as String? ?? '';
      final brand = id == 'waimai' || id == 'eleme'
          ? null
          : brandForTitle(name);
      final cache = brandStore;
      final fallback = switch (id) {
        'wx' => Icons.chat_bubble_outline_rounded,
        'ali' => Icons.account_balance_wallet_outlined,
        'union' => Icons.credit_card_rounded,
        'jd' => Icons.local_shipping_outlined,
        'meituan' => Icons.storefront_outlined,
        'pdd' => Icons.groups_outlined,
        'taobao' => Icons.shopping_cart_outlined,
        'waimai' || 'eleme' => Icons.delivery_dining_rounded,
        _ => Icons.shopping_bag_outlined,
      };
      // Keep the alternate name and the review limit together at large text sizes.
      final separate =
          MediaQuery.sizeOf(ctx).width <
          175 + MediaQuery.textScalerOf(ctx).scale(16.1) * (en ? 11 : 10);
      final (title, detail) = switch (id) {
        'eleme' when separate => (name, en ? 'Ele.me' : '原饿了么'),
        'eleme' => (en ? 'Taobao Flash (Ele.me)' : '淘宝闪购（原饿了么）', ''),
        'union' when separate => (name, en ? 'Review only' : '逐笔核对'),
        'union' => (en ? 'UnionPay · Review' : '云闪付 · 逐笔核对', ''),
        _ => (name, ''),
      };
      Future<void> toggle() => shopping
          ? _paymentSetting('payment.shopApps', [
              ...shops.where((s) => s != id),
              if (!enabled) id,
            ], indicator: 'notice-$id')
          : _paymentSetting(key, !enabled, indicator: 'notice-$id');
      final control = _ServiceRow(
        title,
        toggle,
        detail: detail,
        key: Key('notice-$id'),
        icon: fallback,
        leading: _paymentProgress(
          ctx,
          'notice-$id',
          cache == null || brand == null
              ? _SettingsGlyph(fallback, ctx.text)
              : ValueListenableBuilder(
                  valueListenable: cache.slot(brand),
                  child: _SettingsGlyph(fallback, ctx.text),
                  builder: (_, bytes, glyph) => bytes == null
                      ? glyph!
                      : BrandTile(bytes, 24, brand: brand, fallback: glyph),
                ),
        ),
        on: enabled,
      );
      if (shopping) return control;
      return Column(
        key: ValueKey('payment-group-$id'),
        children: [
          control,
          expand(enabled, [
            Padding(
              padding: const EdgeInsets.only(left: 34),
              child: _ServiceRow(
                ctx.english ? 'Default account' : '默认付款账户',
                () => choose(id),
                key: Key('payment-account-$id'),
                value: account.isEmpty
                    ? '未绑定'
                    : accounts
                              .where((a) => a.id == account)
                              .firstOrNull
                              ?.name ??
                          '请重选',
              ),
            ),
          ]),
        ],
      );
    }

    return Scaffold(
      // Only the account editor above this route owns the keyboard.
      resizeToAvoidBottomInset: false,
      backgroundColor: ctx.sheet,
      body: SafeArea(
        maintainBottomViewPadding: true,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
              child: Row(
                children: [
                  ActionIcon(
                    Icons.arrow_back_rounded,
                    '返回',
                    () => Navigator.pop(ctx),
                    fill: ctx.surface,
                    raised: true,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 9,
                      children: [
                        Text(
                          ctx.uiLabel(SettingPage.payments.title),
                          style: type(21, weight: strong, color: ctx.text),
                        ),
                        if (_paymentsAllowed) _paymentHelp(ctx),
                      ],
                    ),
                  ),
                  if (_paymentsAllowed)
                    ActionIcon(
                      Icons.refresh_rounded,
                      '刷新',
                      () async {
                        if (p.busy) return;
                        p.operation.value = 'refresh';
                        try {
                          await refreshPayments(force: true);
                        } finally {
                          if (mounted) p.operation.value = null;
                        }
                      },
                      glyph: _paymentProgress(
                        ctx,
                        null,
                        Icon(Icons.refresh_rounded, size: 23, color: ctx.text),
                      ),
                    ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                key: const PageStorageKey('payment-settings-list'),
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
                children: [
                  if (!_paymentsAllowed) ...[
                    _Section([
                      _ServiceRow(
                        '使用个人账本',
                        () => switchBook(
                          afterSwitch: (home) => home.paymentPage(),
                        ),
                        key: const Key('payment-personal'),
                        detail: ctx.english
                            ? 'Switch to set up payment capture.'
                            : '切换后可设置支付识别',
                        icon: Icons.person_outline_rounded,
                      ),
                    ]),
                  ] else ...[
                    resize('status', _paymentHeader(ctx)),
                    if (!hidden && p.rows.isNotEmpty)
                      _Section([
                        _ServiceRow(
                          '待确认支付',
                          _openPaymentInbox,
                          key: const Key('payment-inbox'),
                          icon: Icons.inbox_outlined,
                          value: ctx.english
                              ? '${p.rows.length}'
                              : '${p.rows.length} 笔',
                        ),
                      ]),
                    if (!hidden && p.waiting)
                      note(
                        ctx.english
                            ? 'Transfer awaiting collection. Nothing posted.'
                            : '转账待对方收款，暂未入账',
                      ),
                    if (!hidden && p.full)
                      note(
                        ctx.english
                            ? 'Inbox full. Check recent bills.'
                            : '待确认已满，请核对最近的账单',
                      ),
                    KeyedSubtree(
                      key: const ValueKey('payment-channels'),
                      child: _Section.preferences([
                        source('wx', '微信支付'),
                        source('ali', '支付宝'),
                        source('union', '云闪付'),
                      ], title: en ? 'Payment apps' : '支付渠道'),
                    ),
                    KeyedSubtree(
                      key: const ValueKey('payment-group-apps'),
                      child: _Section.preferences([
                        Column(
                          children: [
                            _ServiceRow(
                              en ? 'Choose apps' : '选择应用',
                              () {
                                if (p.operation.value != null) return;
                                p.shopsExpanded = !p.shopsExpanded;
                                p.update();
                              },
                              key: const Key('payment-shops'),
                              icon: Icons.shopping_bag_outlined,
                              value: shops.isEmpty
                                  ? (en ? 'None' : '未选择')
                                  : !_shoppingOn
                                  ? (en ? 'Paused' : '已暂停')
                                  : (en
                                        ? '${shops.length} selected'
                                        : '已选 ${shops.length} 个'),
                              chevron: false,
                              trailing: Icon(
                                p.shopsExpanded
                                    ? Icons.expand_less_rounded
                                    : Icons.expand_more_rounded,
                                color: ctx.secondary,
                              ),
                            ),
                            expand(p.shopsExpanded, [
                              for (final e
                                  in PaymentReceipt.shoppingApps.entries)
                                Padding(
                                  padding: const EdgeInsets.only(left: 20),
                                  child: source(e.key, e.value, shopping: true),
                                ),
                            ]),
                            expand(shops.isNotEmpty, [
                              _ServiceRow(
                                en ? 'Capture selected apps' : '识别所选应用',
                                () => _paymentSetting(
                                  'payment.shop',
                                  !_shoppingOn,
                                ),
                                key: const Key('notice-shop'),
                                on: _shoppingOn,
                                icon: Icons.checklist_rounded,
                              ),
                            ]),
                          ],
                        ),
                      ], title: en ? 'Shopping apps · Review' : '购物应用 · 逐笔核对'),
                    ),
                    if (on ||
                        p.granted ||
                        p.screenEnabled ||
                        _paymentScreen ||
                        _paymentNotifications)
                      resize(
                        'methods',
                        _Section.preferences([
                          ..._paymentMethod(ctx, screen: false),
                          ..._paymentMethod(ctx, screen: true),
                          if (_hasAutoSource &&
                              _paymentScreen &&
                              (p.screenGranted ||
                                  _paymentOptions['payment.pictures'] ==
                                      true) &&
                              p.canReadPictures)
                            _ServiceRow(
                              ctx.english ? 'Image fallback' : '图片补识别',
                              () => _paymentSetting(
                                'payment.pictures',
                                book.options['payment.pictures'] != true,
                              ),
                              key: const Key('payment-pictures'),
                              icon: Icons.image_outlined,
                              on: _paymentOptions['payment.pictures'] == true,
                              detail: p.screenGranted
                                  ? ''
                                  : ctx.english
                                  ? 'Paused'
                                  : '已暂停',
                            ),
                        ], title: ctx.english ? 'Capture' : '识别方式'),
                      ),
                    if (_hasAutoSource && (authorized || _paymentAutomatic))
                      _Section.preferences(
                        [
                          if (!hasCard &&
                              !_paymentAutomatic &&
                              onlySource != null)
                            _ServiceRow(
                              '自动入账',
                              () => choose(onlySource),
                              key: const Key('payment-auto'),
                              value: ctx.english ? 'Link account' : '绑定付款账户',
                            )
                          else
                            _ServiceRow(
                              _paymentAutomatic && _partialAutomatic
                                  ? (en
                                        ? 'Automatic · $autoCaption'
                                        : '自动入账 · $autoCaption')
                                  : '自动入账',
                              !(authorized && hasCard || _paymentAutomatic)
                                  ? null
                                  : () => _paymentSetting(
                                      'payment.auto',
                                      !_paymentAutomatic,
                                    ),
                              key: const Key('payment-auto'),
                              on: _paymentAutomatic,
                              detail: !hasCard
                                  ? (ctx.english
                                        ? 'Assign a default account first.'
                                        : '请先绑定默认付款账户')
                                  : !authorized ||
                                        _paymentAutomatic && !_autoLive
                                  ? (ctx.english ? 'Paused' : '已暂停')
                                  : '',
                            ),
                          if (canExtend && authorized)
                            _ServiceRow(
                              en ? 'Extend automatic posting' : '扩大自动入账范围',
                              () => _paymentSetting('payment.auto', true),
                              key: const Key('payment-auto-extend'),
                            ),
                        ],
                        title: _hasReviewSource && !_paymentAutomatic
                            ? (en ? 'WeChat Pay and Alipay only' : '仅微信支付和支付宝')
                            : null,
                      ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _paymentMethod(BuildContext ctx, {required bool screen}) {
    final p = payments;
    final enabled = screen ? _paymentScreen : _paymentNotifications;
    final granted = screen ? p.screenEnabled : p.granted;
    final connected = screen ? p.screenGranted : p.notificationConnected;
    final key = screen ? 'payment.screen' : 'payment.notifications';
    final en = ctx.english;
    final access = screen
        ? (en ? 'Accessibility' : '无障碍服务')
        : (en ? 'Notification access' : '通知使用权');
    return [
      _ServiceRow(
        screen
            ? (en ? 'Payment result' : '支付成功页')
            : (en ? 'Notifications' : '支付通知'),
        !_hasPaymentSource && !enabled
            ? null
            : () => _paymentSetting(key, !enabled),
        key: Key(key),
        icon: screen
            ? Icons.fact_check_outlined
            : Icons.notifications_none_rounded,
        on: enabled,
      ),
      if (enabled != granted || enabled && !connected)
        Padding(
          padding: const EdgeInsets.only(left: 34),
          child: _ServiceRow(
            access,
            () => _accessSettings(screen),
            key: Key('$key.access'),
            value: !granted
                ? (en ? 'Allow' : '去授权')
                : !enabled
                ? (en ? 'Revoke' : '可撤销')
                : (en ? 'Reconnect' : '未连接，重新开启'),
          ),
        ),
    ];
  }

  Widget _paymentProgress(BuildContext ctx, String? source, Widget child) =>
      ValueListenableBuilder<String?>(
        valueListenable: payments.operation,
        child: child,
        builder: (_, operation, child) {
          if (operation == null ||
              (source == null
                  ? operation.startsWith('notice-')
                  : operation != source)) {
            return child!;
          }
          return SizedBox.square(
            dimension: source == null ? 23 : 24,
            child: CircularProgressIndicator(
              key: Key('payment-progress-$operation'),
              semanticsLabel: operation == 'refresh'
                  ? (ctx.english ? 'Refreshing' : '刷新中')
                  : (ctx.english ? 'Saving' : '保存中'),
              strokeWidth: 2,
              color: ctx.link,
            ),
          );
        },
      );

  Future<void> _openPaymentInbox() {
    if (!paymentCaptureEnabled || book.demo) return Future<void>.value();
    return surface<void>(
      (_) => ListenableBuilder(
        listenable: Listenable.merge([payments, widget.writeStatus]),
        builder: (ctx, _) => watchPrivacy((ctx) {
          final rows = payments.rows;
          final issue = _paymentIssue(ctx);
          return Scaffold(
            backgroundColor: ctx.sheet,
            body: SafeArea(
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
                    child: Row(
                      children: [
                        ActionIcon(
                          Icons.arrow_back_rounded,
                          '返回',
                          () => Navigator.pop(ctx),
                          fill: ctx.surface,
                          raised: true,
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Text(
                            ctx.uiLabel('待确认支付'),
                            style: type(21, weight: strong, color: ctx.text),
                          ),
                        ),
                        if (issue != null && !diskIssue && !hidden)
                          ActionIcon(
                            Icons.refresh_rounded,
                            '刷新',
                            () => refreshPayments(force: true),
                          ),
                      ],
                    ),
                  ),
                  if (issue != null && !hidden && rows.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                      child: Text(issue, style: type(14, color: ctx.text)),
                    ),
                  if (hidden || rows.isEmpty)
                    Expanded(
                      child: Center(
                        child: Text(
                          hidden
                              ? ctx.uiLabel('金额已隐藏')
                              : issue ??
                                    (ctx.english ? 'All caught up' : '已全部处理'),
                          textAlign: TextAlign.center,
                          style: type(16, color: ctx.secondary),
                        ),
                      ),
                    )
                  else
                    Expanded(
                      child: ListView.builder(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        itemCount: rows.length,
                        itemBuilder: (_, i) => _paymentReviewCard(ctx, rows[i]),
                      ),
                    ),
                ],
              ),
            ),
          );
        }),
      ),
      routeName: 'payment-inbox',
    );
  }

  Widget _paymentReviewCard(BuildContext ctx, PaymentReceipt row) {
    final p = payments;
    final value = p.selected(row);
    if (value.imageDraft) return _partialPaymentCard(ctx, row);
    final id = row.id;
    final en = ctx.english;
    final posted = value.postedOrder(book);
    final refundAccount = PaymentReceipt.usable(book.card(value.account(book)));
    final warning = posted
        ? '同一订单已记入，请核对原单'
        : value.refund && !refundAccount
        ? '请选择到账账户'
        : !value.validAccount(book)
        ? '请重选付款账户'
        : p.conflicts.contains(id)
        ? '同一订单的金额不同'
        : p.possibleTransfers.contains(id)
        ? '可能是同一笔转出，请核对两次识别结果'
        : p.otherSources.contains(id) && value.match(book) == null
        ? '其他来源也有同额付款，请核对'
        : value.refund && value.match(book) == null
        ? (p.purchases.containsKey(id) ? null : '请选择原消费')
        : value.reviewReason(book);
    final reason = warning == '转出待核对，尚未入账'
        ? p.choices.containsKey(id)
              ? null
              : '记为支出前请选择分类'
        : warning;
    final epoch = privacyEpoch.value;
    final origin = book;
    bool current() =>
        mounted &&
        ctx.mounted &&
        identical(origin, book) &&
        _paymentsAllowed &&
        epoch == privacyEpoch.value &&
        !hidden &&
        !p.busy &&
        p.rows.any((item) => item.id == id);
    Future<void> correct({required bool amount}) async {
      final fen = amount
          ? await amountPanel(
              value.outgoing
                  ? (en ? 'Sent' : '转出金额')
                  : value.refund
                  ? '退款金额'
                  : '实付金额',
              initial: value.fen,
            )
          : value.fen;
      if (fen == null || fen <= 0 || !current()) return;
      final name = amount
          ? value.name
          : await input('商家', initial: value.name, max: 40);
      if (name == null || !current()) return;
      p.edits[id] = value.edited(name: name, fen: fen);
      p.purchases.remove(id);
      p.update();
    }

    Future<void> editDate() async {
      final pick = await chooseDay(value.day, value.clock);
      if (pick == null || !current()) return;
      if (pick.$1 > 0) {
        notice(en ? 'Choose today or earlier.' : '请选择今天或更早的日期');
        return;
      }
      final date = dateAt(pick.$1);
      final clock = pick.$2.split(':').map(int.parse).toList();
      final time = DateTime(
        date.year,
        date.month,
        date.day,
        clock.first,
        clock.last,
      );
      p.edits[id] = value.edited(name: value.name, fen: value.fen, time: time);
      p.purchases.remove(id);
      p.update();
    }

    final source = ctx.uiLabel(value.platform);
    final method = value.detail
        ? (en ? 'Screenshot' : '截图补记')
        : ctx.uiLabel(value.screen ? '支付成功页' : '支付通知');
    final date =
        '${en ? ctx.ticketDate(value.time) : stamp(value.time)} ${value.clock}';
    final amount = value.outgoing
        ? (en ? 'Sent' : '转出金额')
        : value.refund
        ? ctx.uiLabel('退款金额')
        : ctx.uiLabel('实付金额');
    return KeyedSubtree(
      key: Key('review-$id'),
      child: _Section([
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Text(
            value.source.isEmpty ? method : '$source · $method',
            style: type(16, color: ctx.text, weight: semibold),
          ),
        ),
        _PaymentAmountRow(
          amount,
          cash(value.fen, 'CNY'),
          p.busy ? null : () => correct(amount: true),
          key: Key('amount-$id'),
        ),
        _ServiceRow(
          en ? 'Date and time' : '日期与时间',
          p.busy ? null : editDate,
          key: Key('date-$id'),
          value: date,
        ),
        if (!value.outgoing && !value.refund)
          _ServiceRow(
            '商家',
            p.busy ? null : () => correct(amount: false),
            key: Key('merchant-$id'),
            value: value.name.isEmpty
                ? (ctx.english ? 'Add merchant' : '补充商家')
                : value.name,
          ),
        _ServiceRow(
          value.refund
              ? '收款账户'
              : value.outgoing
              ? (en ? 'From account' : '转出账户')
              : p.cards.containsKey(id)
              ? '账户 · 仅本次'
              : '付款账户',
          p.busy
              ? null
              : () async {
                  final chosen = await settlementCard(
                    value.account(book),
                    allowNew: true,
                  );
                  if (chosen == null || !current()) return;
                  if (chosen == row.account(book)) {
                    p.cards.remove(id);
                  } else {
                    p.cards[id] = chosen;
                  }
                  p.update();
                },
          key: Key('once-$id'),
          value: value.account(book).isEmpty
              ? '未绑定'
              : book.nameOf(value.account(book)),
        ),
        if (value.refund)
          _ServiceRow(
            en ? 'Original purchase' : '原消费',
            p.busy
                ? null
                : () async {
                    final purchase = await _refundPurchase(value);
                    if (purchase == null || !current()) return;
                    p.purchases[id] = purchase;
                    p.update();
                  },
            key: Key('purchase-$id'),
            value: p.purchases[id]?.title ?? '请选择',
          )
        else
          _ServiceRow(
            '支出分类',
            p.busy
                ? null
                : () async {
                    final cat = await pickPostingCategory(
                      (p.choices[id] ?? value.category(book))?.id ?? '',
                    );
                    final item = cat == null ? null : book.category(cat);
                    if (!current() || item == null) return;
                    p.choices[id] = item;
                    p.update();
                  },
            value: (p.choices[id] ?? value.category(book))?.name ?? '请选择',
            key: Key('category-$id'),
          ),
        if (value.outgoing && !posted)
          _ServiceRow(
            en ? 'Transfer to my account' : '转入本人账户',
            p.busy || diskIssue
                ? null
                : () async {
                    final destination = await settlementCard(
                      '',
                      allowNew: true,
                    );
                    if (destination == null ||
                        destination.isEmpty ||
                        !current()) {
                      return;
                    }
                    await reviewPayment(row, true, destination: destination);
                  },
            key: Key('transfer-$id'),
            icon: Icons.swap_horiz_rounded,
          ),
        if (reason != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Text(
              !en
                  ? reason
                  : reason == '记为支出前请选择分类'
                  ? 'Choose a category to record this as an expense.'
                  : _englishPaymentReason(reason),
              style: type(
                16,
                height: 1.35,
                weight: semibold,
                color: ctx.dark
                    ? const Color(0xffffce85)
                    : const Color(0xff78420b),
              ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
          child: Wrap(
            alignment: WrapAlignment.end,
            spacing: 10,
            runSpacing: 6,
            children: [
              _Button(
                '忽略',
                p.busy || diskIssue ? null : () => reviewPayment(row, false),
                key: Key('ignore-$id'),
              ),
              _Button(
                value.outgoing
                    ? (en ? 'Record expense' : '记为支出')
                    : value.refund
                    ? '登记退款'
                    : '确认记入',
                p.busy ||
                        diskIssue ||
                        posted ||
                        (value.refund &&
                            (!p.purchases.containsKey(id) || !refundAccount)) ||
                        (value.outgoing && !p.choices.containsKey(id))
                    ? null
                    : () => reviewPayment(row, true),
                primary: true,
                key: Key('confirm-$id'),
              ),
            ],
          ),
        ),
      ]),
    );
  }
}

class _PaymentAmountRow extends StatelessWidget {
  const _PaymentAmountRow(this.title, this.amount, this.tap, {super.key});
  final String title, amount;
  final VoidCallback? tap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    enabled: tap != null,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: tap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 13, 18, 10),
        child: Row(
          children: [
            Expanded(
              child: OverflowBar(
                alignment: MainAxisAlignment.spaceBetween,
                spacing: 8,
                overflowSpacing: 4,
                children: [
                  Text(
                    title,
                    style: type(16, color: context.text, weight: semibold),
                  ),
                  Text(
                    amount,
                    style: type(24, color: context.text, weight: strong),
                  ),
                ],
              ),
            ),
            if (tap != null) ...[
              const SizedBox(width: 4),
              Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: context.secondary,
              ),
            ],
          ],
        ),
      ),
    ),
  );
}
