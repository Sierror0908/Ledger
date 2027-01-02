part of 'book.dart';

class PaymentReceipt {
  const PaymentReceipt(
    this.id,
    this.source,
    this.time,
    this.name,
    this.fen,
    this.strict,
    this.grant, {
    this.app = '',
    this.observedTime,
    this.once,
    this.screen = false,
    this.outgoing = false,
    this.orderId = '',
    this.detail = false,
    this.refund = false,
    this.purchaseOrder = '',
    this.scan,
    this.staged,
  });
  static const automaticSources = {'wx', 'ali'};
  static const shoppingApps = {
    'jd': '京东',
    'meituan': '美团',
    'waimai': '美团外卖',
    'pdd': '拼多多',
    'taobao': '淘宝',
    'eleme': '淘宝闪购',
  };
  final String app;
  // Only the ledger entry uses the corrected time. The other channel may
  // still report the original timestamp, including after a second edit.
  final DateTime? observedTime;
  // Never deserialize these session-only fields from a live receipt.
  final ReceiptScan? scan;
  final Entry? staged;
  bool get imageDraft => detail && (scan != null || staged != null || fen <= 0);
  // The composer returns an unposted entry. Keep its note and budget choice
  // intact through duplicate review, and use the reviewed time for matching.
  PaymentReceipt reviewedImage(Entry entry) {
    if (!imageDraft ||
        outgoing ||
        refund ||
        !entry.counts ||
        entry.unit != 'CNY' ||
        entry.day > 0 ||
        entry.raw <= 0) {
      throw const FormatException('请核对人民币收支');
    }
    return PaymentReceipt(
      id,
      source,
      dateAt(entry.day).add(Duration(minutes: ReceiptMatch.minute(entry.time))),
      entry.title,
      entry.raw,
      false,
      '',
      orderId: orderId,
      detail: true,
      scan: scan,
      staged: entry,
    );
  }

  PaymentReceipt confirmedOutgoing(DateTime date, int amount) {
    if (!imageDraft ||
        !outgoing ||
        refund ||
        dayOffset(date) > 0 ||
        amount <= 0 ||
        amount > maxUnits) {
      throw const FormatException('请核对转出金额和时间');
    }
    return PaymentReceipt(
      id,
      source,
      date,
      '',
      amount,
      false,
      '',
      orderId: orderId,
      detail: true,
      outgoing: true,
      observedTime: observedTime ?? time,
    );
  }

  String get platform => switch (source) {
    'wx' => '微信支付',
    'ali' => '支付宝',
    'union' => '云闪付',
    'shop' => shoppingApps[app] ?? '购物应用',
    _ => '截图',
  };
  final String? once;
  PaymentReceipt forAccount(String? id) => PaymentReceipt(
    this.id,
    source,
    time,
    name,
    fen,
    strict,
    grant,
    app: app,
    observedTime: observedTime,
    once: id,
    screen: screen,
    outgoing: outgoing,
    orderId: orderId,
    detail: detail,
    refund: refund,
    purchaseOrder: purchaseOrder,
    scan: scan,
    staged: staged,
  );
  PaymentReceipt edited({
    required String name,
    required int fen,
    DateTime? time,
  }) => PaymentReceipt(
    id,
    source,
    time ?? this.time,
    outgoing ? '' : name.trim(),
    fen,
    false,
    grant,
    app: app,
    observedTime: observedTime ?? this.time,
    once: once,
    screen: screen,
    outgoing: outgoing,
    orderId: orderId,
    detail: detail,
    refund: refund,
    purchaseOrder: purchaseOrder,
    scan: scan,
    staged: staged,
  );
  final String id, source, name, grant, orderId, purchaseOrder;
  final DateTime time;
  final int fen;
  final bool strict, screen, outgoing, detail, refund;
  String get label => outgoing
      ? switch (source) {
          'wx' => '微信转账',
          'ali' => '支付宝转账',
          'union' => '云闪付转账',
          _ => '转账',
        }
      : platform;
  int get day => dayOffset(time);
  String get clock => '${two(time.hour)}:${two(time.minute)}';

  static final _digest = RegExp(r'^[a-f0-9]{32}$');

  static PaymentReceipt? read(dynamic row) {
    if (row is! Json) return null;
    final id = row['id'],
        source = row['source'],
        app = row['app'] ?? '',
        ms = row['time'],
        name = row['name'],
        fen = row['fen'],
        grant = row['grant'],
        screen = row['screen'] ?? false,
        outgoing = row['outgoing'] ?? false,
        order = row['orderId'] ?? '';
    if (id is! String ||
        !_digest.hasMatch(id) ||
        source is! String ||
        !const {'wx', 'ali', 'union', 'shop'}.contains(source) ||
        app is! String ||
        (source == 'shop'
            ? !shoppingApps.containsKey(app) || outgoing == true
            : app.isNotEmpty) ||
        screen is! bool ||
        outgoing is! bool ||
        order is! String ||
        order.isNotEmpty && !_digest.hasMatch(order) ||
        ms is! int ||
        ms <= 0 ||
        ms > 7258118400000 ||
        name is! String ||
        name.length > 40 ||
        fen is! int ||
        fen <= 0 ||
        fen > maxUnits ||
        grant is! String) {
      return null;
    }
    return PaymentReceipt(
      id,
      source,
      DateTime.fromMillisecondsSinceEpoch(ms),
      outgoing ? '' : name.trim(),
      fen,
      automaticSources.contains(source) && !outgoing && row['strict'] == true,
      grant,
      app: app,
      screen: screen,
      outgoing: outgoing,
      orderId: order,
    );
  }

  Entry candidate(LedgerBook b) =>
      staged ??
      Entry(
        day,
        clock,
        name.isEmpty ? label : name,
        fen,
        Kind.market,
        account: account(b),
        flow: refund || scan?.draft.income == true ? Flow.income : Flow.expense,
      );
  ReceiptMatch? match(LedgerBook b) {
    final row = candidate(b);
    final found = ReceiptMatch.find(b, row, cautious: true, payment: this);
    // Reopening a cropped screenshot later seeds a new clock in the editor.
    // With no printed clock, use a same-day hint, never a replay decision.
    if (found != null || !imageDraft || scan?.hasTime == true || fen <= 0) {
      return found;
    }
    for (final item in b.postedOn(day)) {
      if (item.counts &&
          item.unit == row.unit &&
          item.raw == row.raw &&
          ReceiptMatch._direction(item) == ReceiptMatch._direction(row) &&
          !_distinctOrder(b, item)) {
        return ReceiptMatch(item, '同日 · 同额');
      }
    }
    return null;
  }

  Entry? pendingBill(LedgerBook book) => outgoing || refund
      ? null
      : ReceiptMatch.pendingBill(book, candidate(book));

  bool possibleDuplicate(LedgerBook book) =>
      _knownAmounts(book).isNotEmpty ||
      match(book) != null ||
      pendingBill(book) != null;

  String get accountKey => 'payment.$source.account';
  String account(LedgerBook book) =>
      staged?.account ??
      once ??
      (refund || imageDraft || source.isEmpty || source == 'shop'
          ? ''
          : book.options[accountKey] as String? ?? '');
  static bool usable(Account? a) =>
      a != null && !a.archived && a.unit == 'CNY' && !a.type.receivableOrDebt;
  bool validAccount(LedgerBook b) =>
      account(b).isEmpty || usable(b.card(account(b)));
  bool orderConflict(LedgerBook b) {
    final known = _knownAmounts(b);
    return known.isNotEmpty && !known.contains(fen);
  }

  bool _nearTime(int ms) => (time.millisecondsSinceEpoch - ms).abs() <= 120000;

  bool _nearObservation(Map row, int minutes) {
    bool near(Object? ms) =>
        ms is int &&
        (time.millisecondsSinceEpoch - ms).abs() <= minutes * 60000;
    return near(row['time']) || near(row['observedTime']);
  }

  // A store order and the wallet that paid it have unrelated order numbers.
  // Hold close, equal payments for review without merging either receipt.
  String get _channel => source == 'shop' ? 'shop.$app' : source;
  bool _differentChannel(String other) =>
      _channel != other &&
      (source == 'union' ||
          source == 'shop' ||
          other == 'union' ||
          other.startsWith('shop.'));
  bool overlapsChannel(PaymentReceipt other) =>
      !refund &&
      !other.refund &&
      !outgoing &&
      !other.outgoing &&
      id != other.id &&
      _differentChannel(other._channel) &&
      fen == other.fen &&
      time.difference(other.time).abs() <=
          const Duration(minutes: ReceiptMatch._near);

  bool _crossDelivery(LedgerBook b, Entry e) {
    final prior = _postedOrder(b, e);
    return prior != null && _differentChannel(prior.split(':').first);
  }

  // A late wallet receipt can arrive after the store was dismissed or the
  // user corrected its amount. An observation is never proof of a replay.
  bool heldByChannel(LedgerBook b) {
    if (!automaticSources.contains(source)) return false;
    final recent = b.options['payment.recentSources'] as List? ?? const [];
    return recent.any(
      (r) =>
          r is Map &&
          (r['fen'] == fen || r['observed'] == fen) &&
          _nearObservation(r, ReceiptMatch._near),
    );
  }

  bool nearOutgoing(PaymentReceipt other) =>
      other.outgoing &&
      id != other.id &&
      (source == other.source || source.isEmpty || other.source.isEmpty) &&
      fen == other.fen &&
      (orderId.isEmpty || other.orderId.isEmpty) &&
      _nearTime(other.time.millisecondsSinceEpoch);

  // A late receipt may name a legal entity instead of the storefront and
  // assume a different default card. A weak collision only blocks automation.
  bool overlapsDetail(PaymentReceipt other) =>
      !refund &&
      !other.refund &&
      (source == other.source || source.isEmpty || other.source.isEmpty) &&
      (orderId.isNotEmpty && orderId == other.orderId ||
          (orderId.isEmpty || other.orderId.isEmpty) &&
              fen == other.fen &&
              (time.difference(other.time).abs() <=
                      const Duration(minutes: 3) ||
                  other.imageDraft && other.scan?.hasTime != true));

  bool _weakDelivery(LedgerBook b, Entry e) {
    final earlier = _postedOrder(b, e);
    return earlier != null &&
        (earlier.startsWith('$_channel:') ||
            earlier == ':' ||
            source.isEmpty) &&
        (orderId.isEmpty || earlier == '$_channel:' || earlier == ':');
  }

  bool held(LedgerBook b) {
    if ((b.options['payment.review'] as Map?)?[id] == true) return true;
    // A second channel can deliver after the transfer was dismissed and
    // removed from the queue. This is only a review hint, never a replay ID.
    final recent = b.options['payment.recentTransfers'] as List? ?? const [];
    return recent.any(
      (r) =>
          r is Map &&
          r['source'] == source &&
          (r['fen'] == fen || r['observed'] == fen) &&
          (orderId.isEmpty || r['hasOrder'] == false) &&
          _nearObservation(r, 2),
    );
  }

  void keepForReview(LedgerBook b) => _remember(b, 'payment.review', id, true);

  String? reviewReason(LedgerBook b) {
    if (orderConflict(b)) return '同一订单的金额不同';
    final similar = match(b);
    if (similar != null) return '可能已记过 · ${similar.reason}';
    if (refund) return '选择原消费，按实际到账账户冲减支出';
    if (outgoing) return '转出待核对，尚未入账';
    if (held(b)) return '可能是同一笔转出，请核对';
    if (heldByChannel(b)) return '其他来源也有同额付款，请核对';
    if (pendingBill(b) != null) return '可能是本期扣款';
    if (detail) {
      if (day > 0) return '请核对支付日期';
      if (!validAccount(b)) return '请重选付款账户';
      return name.trim().isEmpty ? '请核对商家' : null;
    }
    if (name.trim().isEmpty || name == label) return '请核对商家';
    if (!strict || fen <= 0 || fen > maxUnits) return '请核对商家和金额';
    if (day > 0 || day < -7) return '请核对支付日期';
    if (account(b).isEmpty) return '未绑定付款账户';
    if (!validAccount(b)) return '请重选付款账户';
    if (category(b) == null) return '请确认支出分类';
    return null;
  }

  // A grant covers exact wallet/account pairs and capture methods. Older
  // settings only had an on/off bit. Snapshot those links BEFORE the first
  // change, then only an explicit approval can add back a removed link.
  static Json automaticScope(
    LedgerBook b,
    Json options, {
    bool approvedOnly = true,
  }) {
    if (approvedOnly && options['payment.auto'] != true) return {};
    final scope = <String, dynamic>{
      for (final id in automaticSources)
        if (options['payment.$id'] == true &&
            options['payment.$id.account'] is String &&
            usable(b.card(options['payment.$id.account'])))
          id: options['payment.$id.account'],
      if (options['payment.screen'] == true) 'screen': true,
      if (options['payment.notifications'] == true ||
          !options.containsKey('payment.notifications') &&
              options['payment.reviewedV2'] != true)
        'notifications': true,
    };
    if (approvedOnly && options.containsKey('payment.autoScope')) {
      final saved = options['payment.autoScope'];
      if (saved is! Map) return {};
      scope.removeWhere((key, value) => saved[key] != value);
    }
    if (!automaticSources.any(scope.containsKey) ||
        scope['screen'] != true && scope['notifications'] != true) {
      return {};
    }
    return scope;
  }

  bool _authorized(LedgerBook b) {
    final scope = automaticScope(b, b.options);
    return scope[source] == account(b) &&
        scope[screen ? 'screen' : 'notifications'] == true;
  }

  bool canPost(LedgerBook b) =>
      automaticSources.contains(source) &&
      !outgoing &&
      !refund &&
      !detail &&
      once == null &&
      !b.demo &&
      grant.isNotEmpty &&
      b.options['payment.grant'] == grant &&
      _authorized(b) &&
      !processed(b) &&
      reviewReason(b) == null;

  // The queue identifies deliveries. Only the platform order digest can
  // identify one payment across notifications and result screens.
  // Local options are bounded and excluded from shared book exports.
  String get _order => '$_channel:$orderId';
  List _knownAmounts(LedgerBook b) => orderId.isEmpty
      ? const []
      : (b.options['payment.orders'] as Map?)?[_order] as List? ?? const [];
  bool processed(LedgerBook b) =>
      (b.options['payment.seen'] as List?)?.contains(id) == true ||
      _knownAmounts(b).contains(fen);

  static String? _postedOrder(LedgerBook b, Entry e) =>
      (b.options['payment.posted'] as Map?)?[e.id] as String?;
  static bool posted(LedgerBook b, Entry e) => _postedOrder(b, e) != null;
  bool postedOrder(LedgerBook b) =>
      orderId.isNotEmpty &&
      (b.options['payment.posted'] as Map?)?.containsValue(_order) == true;
  bool _distinctOrder(LedgerBook b, Entry e) {
    if (orderId.isEmpty) return false;
    final earlier = _postedOrder(b, e);
    return earlier != null &&
        earlier.startsWith('$_channel:') &&
        earlier != '$_channel:' &&
        earlier != _order;
  }

  static const _limit = 800;
  void _remember(LedgerBook b, String key, String ref, Object value) {
    final items = Map<String, dynamic>.from(b.options[key] as Map? ?? const {});
    items.remove(ref);
    items[ref] = value;
    if (items.length > _limit) items.remove(items.keys.first);
    b.options[key] = items;
  }

  void mark(LedgerBook b, {int? observedFen}) {
    final ids = [...(b.options['payment.seen'] as List? ?? const [])];
    if (ids.contains(id)) return;
    ids.add(id);
    b.options['payment.seen'] = ids.length > _limit
        ? ids.sublist(ids.length - _limit)
        : ids;
    if (outgoing ||
        (source == 'shop' || source == 'union') && !refund && !detail) {
      final key = outgoing
          ? 'payment.recentTransfers'
          : 'payment.recentSources';
      final recent = b.options[key] as List? ?? const [];
      b.options[key] = [
        {
          if (outgoing) 'source': source,
          'time': time.millisecondsSinceEpoch,
          if (observedTime != null && observedTime != time)
            'observedTime': observedTime!.millisecondsSinceEpoch,
          'fen': fen,
          if (observedFen != null && observedFen != fen)
            'observed': observedFen,
          if (outgoing) 'hasOrder': orderId.isNotEmpty,
        },
        ...recent.take(11),
      ];
    }
    if (orderId.isNotEmpty) {
      // Resolving a conflicting amount must not forget the earlier one.
      final amounts = {
        ..._knownAmounts(b),
        fen,
        if (observedFen != null && observedFen > 0) observedFen,
      }.toList();
      _remember(b, 'payment.orders', _order, amounts);
    }
  }

  // PR #4's merchant key normalization is for suggestions only. Exact
  // overrides and opt-outs win. Never use a similar name for deduplication.
  static final _separators = RegExp(r'[\s·•*()（）\[\]【】_\-]+');
  Category? merchantCategory(LedgerBook b) {
    if (outgoing || refund) return null;
    final exact = b.suggestMerchant(name);
    if (exact != null ||
        b.merchantRules.containsKey(name) ||
        b.merchants.containsKey(name)) {
      return exact;
    }
    final normalized = name.replaceAll(_separators, '');
    if (normalized.length < 2 || normalized == name) return null;
    return b.suggestMerchant(normalized);
  }

  Category? category(LedgerBook b) {
    if (outgoing || refund) return null;
    bool usable(Category c) =>
        !c.hidden &&
        !c.income &&
        (c.parent.isEmpty || b.category(c.parent)?.hidden == false);
    final known = merchantCategory(b);
    if (known != null && usable(known)) return known;
    for (final k in ['misc', 'other', 'market']) {
      final c = b.category(k);
      if (c != null && usable(c)) return c;
    }
    return b.categories.where(usable).firstOrNull;
  }

  Entry post(
    LedgerBook b, {
    Category? selected,
    bool asExpense = false,
    int? observedFen,
  }) {
    if (refund) throw const FormatException('请选择原消费');
    if (outgoing && (!asExpense || selected == null)) {
      throw const FormatException('请先确认转出用途和支出分类');
    }
    if (b.demo || processed(b) || postedOrder(b) || !validAccount(b)) {
      throw const FormatException('请重新核对账户和记录');
    }
    if (imageDraft) {
      final entry = staged;
      if (entry == null ||
          outgoing ||
          entry.unit != 'CNY' ||
          entry.raw != fen ||
          entry.day != day ||
          entry.time != clock) {
        throw const FormatException('请先补全截图信息');
      }
      final saved = b.postReceipts([entry]).single;
      _remember(b, 'payment.posted', saved.id, _order);
      mark(b, observedFen: observedFen);
      return saved;
    }
    final cat = selected ?? category(b);
    if (cat == null ||
        cat.hidden ||
        cat.income ||
        (cat.parent.isNotEmpty && b.category(cat.parent)?.hidden != false) ||
        !identical(b.category(cat.id), cat)) {
      throw const FormatException('请确认支出分类');
    }
    final e = b.postEntry(
      Entry(
        day,
        clock,
        name.isEmpty ? label : name,
        fen,
        cat.icon,
        categoryId: cat.id,
        subtype: cat.name,
        account: account(b),
      ),
    );
    if (selected != null && !outgoing) b.rememberMerchant(name, cat);
    _remember(b, 'payment.posted', e.id, _order);
    mark(b, observedFen: observedFen);
    return e;
  }

  Entry postTransfer(LedgerBook b, String destination, {int? observedFen}) {
    final from = account(b);
    if (!outgoing ||
        imageDraft ||
        refund ||
        b.demo ||
        processed(b) ||
        postedOrder(b) ||
        from == destination ||
        !usable(b.card(from)) ||
        !usable(b.card(destination))) {
      throw const FormatException('请重新核对转出和转入账户');
    }
    final e = b.transfer(from, destination, fen, day: day, time: clock);
    _remember(b, 'payment.posted', e.id, _order);
    mark(b, observedFen: observedFen);
    return e;
  }

  // Look up purchases only when the user opens the refund picker. A known
  // order narrows the choice. A name is only a sorting hint for manual review.
  Iterable<Entry> purchases(LedgerBook b) sync* {
    if (!refund) return;
    bool eligible(Entry e) {
      if (e.day > day ||
          !b.ordinaryPurchase(e) ||
          e.raw - b.refunded(e.id) < fen) {
        return false;
      }
      final earlier = _postedOrder(b, e);
      return earlier == null ||
          earlier == ':' ||
          earlier == '$source:' ||
          earlier == '$source:$purchaseOrder' ||
          purchaseOrder.isEmpty && earlier.startsWith('$source:');
    }

    if (purchaseOrder.isNotEmpty) {
      final posted = b.options['payment.posted'] as Map? ?? const {};
      for (final item in posted.entries) {
        if (item.value != '$source:$purchaseOrder') continue;
        final e = b.records[item.key];
        if (e != null && eligible(e)) yield e;
        return;
      }
    }
    final merchant = ReceiptMatch.merchant(name);
    final others = <Entry>[];
    for (final d in b._reverseDays) {
      if (d > day) continue;
      for (final e in b.postedOn(d).where(eligible)) {
        if (merchant.isNotEmpty && merchant == ReceiptMatch.merchant(e.title)) {
          yield e;
        } else {
          others.add(e);
        }
      }
    }
    yield* others;
  }

  Entry postRefund(LedgerBook b, Entry purchase, {int? observedFen}) {
    if (!refund ||
        !_digest.hasMatch(orderId) ||
        outgoing ||
        b.demo ||
        processed(b) ||
        postedOrder(b) ||
        once == null ||
        !usable(b.card(account(b))) ||
        !purchases(b).contains(purchase)) {
      throw const FormatException('请重新核对原单和到账账户');
    }
    final e = b.refund(
      purchase,
      fen,
      day: day,
      time: clock,
      account: account(b),
    );
    _remember(b, 'payment.posted', e.id, _order);
    mark(b, observedFen: observedFen);
    return e;
  }
}
