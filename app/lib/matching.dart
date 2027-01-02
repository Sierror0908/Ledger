part of 'book.dart';

/// Similarity asks for review. Only a known source can suppress a replay.
class ReceiptMatch {
  const ReceiptMatch(this.entry, this.reason);
  final Entry entry;
  final String reason;
  static int minute(String time) {
    final t = time.split(':');
    return (int.tryParse(t.first) ?? 0) * 60 + (int.tryParse(t.last) ?? 0);
  }

  static final _suffix = RegExp(r'[\(（][^\)）]*[\)）]$');
  static final _channel = RegExp(r'^(?:微信支付|支付宝|财付通|云闪付)[-－—·*：:]+');
  static final _space = RegExp(r'\s+');
  static String merchant(String title) => title
      .replaceAll(_space, '')
      .replaceFirst(_channel, '')
      .replaceFirst(_suffix, '')
      .toLowerCase();
  // In a statement a returned payment may still be labelled as income.
  // Match the original cash direction, independently of report grouping.
  static Flow _direction(Entry row) => row.isRefund ? Flow.income : row.flow;
  static String _name(Entry row) =>
      merchant(row.incomeLabels?.title ?? row.title);
  static bool _unnamed(Entry row) =>
      row.title == row.subtype ||
      row.title == row.kind.label ||
      row.title == '微信支付' ||
      row.title == '云闪付' ||
      row.title == '支付宝';
  static Iterable<int> _days(int day) => [day, day - 1, day + 1];

  static const _near = 10;
  static int _clock(Entry e) => e.day * 1440 + minute(e.time);
  static bool _differentAccounts(Entry a, Entry b) =>
      a.account.isNotEmpty && b.account.isNotEmpty && a.account != b.account;

  // Look up this occurrence, not the original start date of the plan.
  // A foreign price settled in CNY is only a forecast until confirmation.
  // Never compare native minor units or a reporting valuation to a CNY debit.
  static Entry? pendingBill(LedgerBook book, Entry row) {
    if (book.plans.isEmpty || _direction(row) != Flow.expense) return null;
    final name = _name(row), clock = _clock(row);
    Entry? nearby;
    for (final plan in book.billPlans) {
      if (plan.paused || plan.intent != Flow.expense) continue;
      if (plan.settleCny
          ? row.unit != 'CNY'
          : plan.unit != row.unit || plan.raw != row.raw) {
        continue;
      }
      final same = name.isNotEmpty && name == _name(plan);
      if (!same &&
          (plan.settleCny ||
              row.account.isEmpty ||
              row.account != plan.account)) {
        continue;
      }
      for (final due in book.occurrences(plan, row.day - 1, row.day + 1)) {
        final close = !row.dateOnly && (_clock(due) - clock).abs() <= _near;
        if (same && row.day == due.day && !_differentAccounts(row, due)) {
          return due;
        }
        if (close) nearby ??= due;
      }
    }
    return nearby;
  }

  static ReceiptMatch? find(
    LedgerBook book,
    Entry row, {
    bool cautious = false,
    Iterable<Entry>? candidates,
    PaymentReceipt? payment,
    bool statement = false,
  }) {
    if (!row.counts) return null;
    final clock = _clock(row), name = _name(row), direction = _direction(row);
    ReceiptMatch? best;
    int bestScore = 0;
    for (final item in candidates ?? _days(row.day).expand(book.postedOn)) {
      if (payment?.outgoing == true &&
          item.flow == Flow.transfer &&
          item.unit == row.unit &&
          item.raw.abs() == row.raw.abs() &&
          (item.dateOnly
              ? item.day == row.day
              : (_clock(item) - clock).abs() <= _near) &&
          !_differentAccounts(item, row)) {
        return ReceiptMatch(item, '已有同额账户转账');
      }
      if (!item.counts ||
          _direction(item) != direction ||
          item.unit != row.unit ||
          item.raw.abs() != row.raw.abs() ||
          payment?._distinctOrder(book, item) == true) {
        continue;
      }
      final unknownTime = row.dateOnly || item.dateOnly;
      // Missing clock information is never evidence of midnight proximity.
      // Two manual entries on the same day can be intentional repeats.
      if (unknownTime &&
          (row.day != item.day ||
              !cautious && !statement && !PaymentReceipt.posted(book, item))) {
        continue;
      }
      final gap = unknownTime ? 0 : (clock - _clock(item)).abs();
      // A manual "record again" can intentionally copy a paid bill. Only
      // broaden the time window when reconciling an external receipt.
      final bill = item.occurrence.isNotEmpty && item.day == row.day;
      final external = cautious || PaymentReceipt.posted(book, item);
      if (!external && gap > 2) continue;
      if (gap > _near && !bill) continue;
      final same =
          name.isNotEmpty &&
          (name == merchant(item.title) ||
              (item.incomeLabels != null && name == _name(item)));
      final different = _differentAccounts(item, row);
      if (unknownTime) {
        // A receipt can name the shop while a date-only manual entry
        // only names the category. Never auto-debit this ambiguity.
        if (!same &&
            (!external || different && !_unnamed(item) && !_unnamed(row))) {
          continue;
        }
        best ??= ReceiptMatch(item, '同日 · 同额');
        continue;
      }
      // Receipts and manual records may label one purchase differently.
      // A category chosen for an amount-only manual posting isn't evidence
      // of a different merchant, even if the default account disagrees.
      if (!same) {
        final weak = gap <= 3 && payment?._weakDelivery(book, item) == true;
        final cross =
            gap <= _near && payment?._crossDelivery(book, item) == true;
        if (!weak &&
            !cross &&
            (!external ||
                gap > 2 ||
                different && !_unnamed(item) && !_unnamed(row))) {
          continue;
        }
      }
      if (different && gap > _near) continue;
      // Prefer a matching merchant and account over the first row in the
      // day's reverse chronological order. Break ties by time distance.
      final sameAccount = row.account.isNotEmpty && row.account == item.account;
      final accountRank = different ? 0 : (sameAccount ? 2 : 1);
      final score = ((same ? 3 : 0) + accountRank) * 1440 - gap;
      if (best != null && score <= bestScore) continue;
      bestScore = score;
      String reason() {
        if (different) return '账户不同';
        if (item.isRefund) return '已登记退款';
        if (bill) return '本期已扣款';
        if (!same) return '时间相近 · 同额';
        return gap == 0 ? '同一时间 · 同额' : '同商家 · 相隔 $gap 分钟';
      }

      best = ReceiptMatch(item, reason());
    }
    return best;
  }
}

/// Batch imports reuse the same comparison rules as a single receipt, but
/// narrow candidates once instead of repeatedly reading every row on a day.
class ReceiptIndex {
  final _rows = <(int, int, Flow, String), Entries>{};
  final _days = <(int, int, Flow, String), Entries>{};
  int _slot(Entry e) => ReceiptMatch._clock(e) ~/ ReceiptMatch._near;
  void add(Entry item, {bool sameBatch = false}) {
    if (!item.counts) return;
    final direction = ReceiptMatch._direction(item), raw = item.raw.abs();
    if (!sameBatch) {
      (_days[(item.day, raw, direction, item.unit)] ??= []).add(item);
    }
    if (!item.dateOnly) {
      (_rows[(_slot(item), raw, direction, item.unit)] ??= []).add(item);
    }
  }

  ReceiptMatch? match(LedgerBook book, Entry row) {
    final direction = ReceiptMatch._direction(row), raw = row.raw.abs();
    final sameDay = _days[(row.day, raw, direction, row.unit)];
    if (row.dateOnly) {
      if (sameDay == null) return null;
      return ReceiptMatch.find(book, row, candidates: sameDay, statement: true);
    }
    final slot = _slot(row);
    Iterable<Entry> nearby() sync* {
      for (var i = slot - 1; i <= slot + 1; i++) {
        yield* _rows[(i, raw, direction, row.unit)] ?? const <Entry>[];
      }
    }

    final match = ReceiptMatch.find(book, row, candidates: nearby());
    if (match != null || sameDay == null) return match;
    return ReceiptMatch.find(
          book,
          row,
          candidates: sameDay.where((e) => e.dateOnly),
          statement: true,
        ) ??
        ReceiptMatch.find(
          book,
          row,
          candidates: sameDay.where((e) => e.occurrence.isNotEmpty),
          cautious: true,
        );
  }
}
