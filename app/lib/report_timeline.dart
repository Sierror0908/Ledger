part of 'main.dart';

/// Actual postings only. Each sample keeps its own previous interval so
/// tapping the comparison always opens the same two sets of transactions.
typedef StatementSample = ({
  DaySpan bucket,
  DaySpan current,
  DaySpan? prior,
  int total,
  int previous,
  int delta,
});
typedef StatementShift = ({String name, int now, int before, int delta});

class StatementTrace {
  StatementTrace(this.statement, SpendingIndex allowance)
    : budgetIndex = allowance.forBook(statement.book);
  final ClassicStatement statement;
  final SpendingIndex budgetIndex;
  // A period has a fixed calendar width. Only days through today may
  // produce current samples. Future-dated rows stay in their booked report.
  late final int last = math.min(0, statement.span.end);
  late final bool hasActuals = statement.rows.any((e) => e.day <= last);
  late final List<StatementSample> points = _points();

  double fraction(int day) => _fraction(statement.span, day);
  static double _fraction(DaySpan span, int day) =>
      span.length == 1 ? .5 : (day - span.start) / (span.length - 1);

  int? nearest(double fraction) {
    if (points.isEmpty) return null;
    // The final bucket may be shorter than the regular step.
    final day = statement.span.start + fraction * (statement.span.length - 1);
    var lo = 0, hi = points.length - 1;
    while (lo < hi) {
      final m = (lo + hi) ~/ 2;
      if (day * 2 < points[m].bucket.end + points[m + 1].bucket.end) {
        hi = m;
      } else {
        lo = m + 1;
      }
    }
    return lo;
  }

  // The dashed comparison is the complete previous period. Keep it separate
  // from the same-elapsed-day totals used for deltas and category details.
  late final DaySpan? previousPeriod = statement.shifted(-1);
  late final List<({double fraction, int total})> guide = _guide();
  List<({double fraction, int total})> _guide() {
    final prior = previousPeriod;
    if (prior == null || prior.start > 0) return const [];
    final observed = DaySpan(prior.start, math.min(prior.end, 0));
    final r = statement;
    if (r.stats.coverage(observed, flow: r.flow).missing > 0) return const [];
    final rows = observed == r.previous
        ? r.before
        : r.stats.rows(observed, flow: r.flow);
    if (rows.isEmpty) return const [];
    final step = (prior.length / 92).ceil();
    return [
      for (int i = observed.start; i <= observed.end; i += step)
        _guidePoint(prior, math.min(i + step - 1, observed.end)),
    ];
  }

  ({double fraction, int total}) _guidePoint(DaySpan prior, int day) => (
    fraction: _fraction(prior, day),
    total: statement.stats.total(prior.start, day, statement.incoming ? 1 : 0),
  );

  late final int _step = (statement.span.length / 92).ceil();
  List<StatementSample> _points() {
    final r = statement, old = r.previous;
    final start = r.span.start;
    // One point per date for short periods. Bound work for long custom
    // selections, retaining every posting in a contiguous bucket.
    final list = <StatementSample>[];
    for (int first = start; first <= last; first += _step) {
      final end = math.min(first + _step - 1, last);
      final current = DaySpan(start, end);
      final prior = old == null
          ? null
          : DaySpan(
              old.start,
              end == last
                  ? old.end
                  : math.min(old.end, old.start + end - start),
            );
      list.add((
        bucket: DaySpan(first, end),
        current: current,
        prior: prior,
        total: r.stats.sum(current, r.incoming ? 1 : 0),
        previous: prior == null ? 0 : r.stats.sum(prior, r.incoming ? 1 : 0),
        delta: r.stats.change(current, prior, flow: r.flow).value,
      ));
    }
    return list;
  }

  late final bool canCompare =
      statement.previous != null &&
      statement.before.isNotEmpty &&
      statement.stats
              .coverage(statement.previous!, flow: statement.flow)
              .missing ==
          0 &&
      statement.stats.coverage(statement.span, flow: statement.flow).missing ==
          0;
  late final int? crossed = _firstOver();
  int? _firstOver() {
    final b = statement.budget;
    if (!b.enabled ||
        !b.over ||
        !budgetIndex.coverage(b.span, flow: Flow.expense).exact) {
      return null;
    }
    // Refunds make this non-monotonic. The budget cycle is at most 31 days.
    for (int day = b.span.start; day <= b.span.end; day++) {
      if (budgetIndex.total(b.span.start, day, 0) > b.limit) return day;
    }
    return null;
  }

  // Group once per statement revision. Advance chronologically through the
  // two sorted streams; dragging never scans the entire book per frame.
  late final List<StatementShift?> leaders = _leaders();
  List<StatementShift?> _leaders() {
    final r = statement;
    final groups = r.book.changes(
      r.rows,
      r.before,
      posted: true,
      includePreviousOnly: true,
    );
    final result = List<StatementShift?>.filled(points.length, null);
    if (!canCompare) return result;
    for (final group in groups) {
      final a = FenTotal(), b = FenTotal();
      int ai = group.rows.length, bi = group.before.length;
      for (int i = 0; i < points.length; i++) {
        final point = points[i];
        while (ai > 0 && group.rows[ai - 1].day <= point.current.end) {
          a.add(group.rows[--ai], reporting: r.book);
        }
        while (bi > 0 && group.before[bi - 1].day <= point.prior!.end) {
          b.add(group.before[--bi], reporting: r.book);
        }
        final delta = a.minus(b).value;
        if (delta.abs() > (result[i]?.delta.abs() ?? 0)) {
          result[i] = (
            name: group.label,
            now: a.value,
            before: b.value,
            delta: delta,
          );
        }
      }
    }
    return result;
  }
}

// The chart and its budget/change tiles can be far apart or independently
// recycled by the report list. Keep one cursor and one calculation per
// statement so moving the chart never rebuilds the rest of the report.
class _ReportCursor extends ValueNotifier<(int?, bool)> {
  _ReportCursor(this.trace, this.hidden, this.custom) : super((null, false));
  final StatementTrace trace;
  final bool hidden, custom;
}

class _ReportFocus extends StatefulWidget {
  const _ReportFocus(this.page, this.focus, {this.highlights = false});
  final _StatementPageState page;
  final _ReportCursor focus;
  final bool highlights;
  bool get hidden => focus.hidden;
  bool get custom => focus.custom;
  @override
  State<_ReportFocus> createState() => _ReportFocusState();
}

class _ReportFocusState extends State<_ReportFocus> {
  _StatementPageState get page => widget.page;
  StatementTrace get trace => widget.focus.trace;
  ClassicStatement get r => trace.statement;
  int? get cursor => widget.focus.value.$1;
  bool get difference => widget.focus.value.$2;

  void move(int? i) {
    if (i == cursor) return;
    page.host.tick();
    widget.focus.value = (i, difference);
  }

  void openDate(DaySpan span, {bool budget = false}) {
    page.detailSheet(span.label, () {
      final stats = budget ? page.host.budgetIndex : page.report.stats;
      final rows = stats.rows(span, flow: budget ? Flow.expense : r.flow);
      return rows..sort(
        (a, b) => (page.book.postedValue(b) ?? 0).abs().compareTo(
          (page.book.postedValue(a) ?? 0).abs(),
        ),
      );
    });
  }

  void showDifference(StatementSample point, StatementShift leader) {
    final flow = r.flow;
    Entries read(DaySpan span) =>
        page.report.stats
            .rows(span, flow: flow)
            .where((e) => page.book.rootLabel(e) == leader.name)
            .toList()
          ..sort(
            (a, b) => (page.book.postedValue(b) ?? 0).abs().compareTo(
              (page.book.postedValue(a) ?? 0).abs(),
            ),
          );
    page.sheet<void>((ctx) {
      final now = read(point.current), prior = read(point.prior!);
      final rows = [...now, ...prior];
      // The tap target displays the exact change, not this period's total.
      // Recompute it after a voucher edit without rounding each period first.
      final delta = FenTotal();
      for (final entry in now) {
        delta.add(entry, reporting: page.book);
      }
      for (final entry in prior) {
        delta.add(entry, reporting: page.book, subtract: true);
      }
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          page.sheetHead(leader.name, delta.value, change: true),
          Flexible(
            child: ListView.builder(
              shrinkWrap: true,
              padding: const EdgeInsets.only(bottom: 24),
              itemCount: rows.length + 2,
              itemBuilder: (ctx, i) {
                if (i == 0 || i == now.length + 1) {
                  final start = i == 0;
                  final label = (start ? point.current : point.prior!).label;
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(22, 10, 22, 8),
                    child: page.text(
                      '$label · ${start ? now.length : prior.length} 笔  ${page.money(page.book.postedTotal(start ? now : prior))}',
                      14,
                      color: page.quiet,
                    ),
                  );
                }
                return page.host.voucher(
                  rows[i - (i <= now.length ? 1 : 2)],
                  page: 3,
                );
              },
            ),
          ),
        ],
      );
    }, subdued: true);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.focus,
    builder: (_, _) => _content(),
  );

  Widget _content() {
    final active =
        !widget.hidden &&
        trace.hasActuals &&
        r.stats.coverage(r.span, flow: r.flow).missing == 0;
    final full = trace.points.length - 1;
    final i = active ? cursor ?? full : null;
    final p = i == null ? null : trace.points[i];
    final inspecting = cursor != null && p != null;
    final canDelta = active && trace.canCompare;
    final showDelta = canDelta && difference;
    if (widget.highlights) {
      final budget =
          !widget.custom &&
          !r.incoming &&
          (r.period == Period.month || r.period == Period.week);
      final leader = canDelta ? trace.leaders[i!] : null;
      if (!budget && leader == null) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (budget) Expanded(child: budgetTile(inspecting ? p : null)),
            if (budget && leader != null) const SizedBox(width: 10),
            if (leader != null) Expanded(child: changeTile(p!, leader)),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        page.summary(
          inspecting ? p : null,
          focused: inspecting && (i != full || r.rows.first.day > 0),
          delta: showDelta,
          selector: canDelta
              ? _StatementChoice(
                  context.english
                      ? const ['Total', 'Change']
                      : const ['累计', '差额'],
                  showDelta ? 1 : 0,
                  (n) {
                    page.host.tick();
                    widget.focus.value = (cursor, n == 1);
                  },
                  width: 132,
                  reduce: page.still,
                  tag: 'measure',
                )
              : null,
          graph: widget.hidden ? null : chart(i, showDelta),
        ),
        if (p != null)
          page._reportResize(
            200,
            cursor == null ? const SizedBox.shrink() : focusedRow(p),
          ),
      ],
    );
  }

  Widget chart(int? i, bool delta) {
    final pts = trace.points;
    final limit = widget.custom ? null : r.traceBudget;
    final showLimit = limit != null && !delta;
    String describe(int j) {
      final p = pts[j];
      return '${p.bucket.label}，${delta ? '差额' : '累计'}${page.money(delta ? p.delta : p.total)}';
    }

    final en = context.english;
    final hasGuide = !delta && trace.guide.isNotEmpty;
    final guideLabel = widget.custom
        ? (en ? 'Previous' : '上期')
        : switch (r.period) {
            Period.week => en ? 'Last week' : '上周',
            Period.month when r.regularMonth => en ? 'Last month' : '上月',
            Period.year => en ? 'Last year' : '去年',
            _ => en ? 'Previous' : '上期',
          };
    final blank = i == null && !hasGuide && !showLimit;
    final empty = r.span.start > 0
        ? (en ? 'Upcoming' : '本期尚未开始')
        : trace.hasActuals
        ? (en ? 'Add missing rates to see the trend' : '补全汇率后可查看趋势')
        : en
        ? (r.incoming ? 'No income yet' : 'No spending yet')
        : '暂无${r.direction}';
    return LayoutBuilder(
      builder: (ctx, box) {
        final size = Size(box.maxWidth, 148);
        void inspect(Offset pos) =>
            move(trace.nearest((pos.dx - 20) / (size.width - 40)));
        final canAdvance = i != null && i + 1 < pts.length;
        final canGoBack = i != null && i > 0;
        return Semantics(
          slider: i != null,
          excludeSemantics: true,
          label: [
            '${r.direction}时间线',
            r.span.label,
            if (hasGuide) en ? '$guideLabel, dashed' : '$guideLabel · 虚线',
            if (showLimit) '预算 ${page.money(limit)}',
          ].join('，'),
          value: i == null ? empty : describe(i),
          onTap: i == null ? null : () => openDate(pts[i].bucket),
          onIncrease: canAdvance ? () => move(i + 1) : null,
          onDecrease: canGoBack ? () => move(i - 1) : null,
          increasedValue: canAdvance ? describe(i + 1) : null,
          decreasedValue: canGoBack ? describe(i - 1) : null,
          child: GestureDetector(
            key: const Key('report-trace'),
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            onTapUp: i == null ? null : (d) => inspect(d.localPosition),
            onHorizontalDragStart: i == null
                ? null
                : (d) => inspect(d.localPosition),
            onHorizontalDragUpdate: i == null
                ? null
                : (d) => inspect(d.localPosition),
            onLongPressStart: i == null
                ? null
                : (d) => inspect(d.localPosition),
            onLongPressMoveUpdate: i == null
                ? null
                : (d) => inspect(d.localPosition),
            child: Stack(
              children: [
                RepaintBoundary(
                  child: TweenAnimationBuilder<double>(
                    tween: Tween<double>(end: delta ? 1 : 0),
                    duration: Duration(milliseconds: page.still ? 0 : 320),
                    curve: Curves.easeInOutCubic,
                    builder: (ctx, v, _) => CustomPaint(
                      size: size,
                      painter: _TracePainter(
                        trace,
                        i,
                        v,
                        page.quiet,
                        ctx.link,
                        ctx.surface,
                        limit,
                        page.budgetInk,
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  top: blank ? 46 : 1,
                  height: blank ? 25 : 17,
                  child: FittedBox(
                    alignment: blank ? Alignment.center : Alignment.centerLeft,
                    fit: BoxFit.scaleDown,
                    child: Row(
                      children: [
                        if (i == null)
                          Text(
                            empty,
                            key: const Key('report-trace-empty'),
                            style: type(blank ? 14 : 12, color: page.quiet),
                          ),
                        if (hasGuide) ...[
                          if (i == null) const SizedBox(width: 12),
                          CustomPaint(
                            size: const Size(17, 1),
                            painter: _StatementRule(page.quiet),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            guideLabel,
                            key: const Key('report-trace-guide'),
                            style: type(12, color: page.quiet),
                          ),
                        ],
                        if (showLimit) ...[
                          if (i == null || hasGuide) const SizedBox(width: 12),
                          KeyedSubtree(
                            key: const Key('report-trace-budget'),
                            child: page.legend(
                              '预算 ${page.money(limit)}',
                              page.budgetInk,
                              rule: true,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget focusedRow(StatementSample p) {
    final rows = r.stats.rows(p.bucket, flow: r.flow);
    final value = r.stats.sum(p.bucket, r.incoming ? 1 : 0);
    final e = rows.isEmpty
        ? null
        : rows.reduce(
            (a, b) =>
                (r.book.postedValue(a) ?? 0).abs() >=
                    (r.book.postedValue(b) ?? 0).abs()
                ? a
                : b,
          );
    return page.paper(
      Row(
        children: [
          Expanded(
            child: page.action(
              SizedBox(
                height: 54,
                child: Row(
                  children: [
                    if (e != null)
                      _EntryIcon(r.book, e, size: 35)
                    else
                      page.iconFrame(Icons.calendar_today_outlined, page.quiet),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          page.text(
                            '${p.bucket.label} · ${rows.length} 笔',
                            14,
                            weight: semibold,
                          ),
                          if (e != null) ...[
                            const SizedBox(height: 3),
                            page.text(
                              rows.length > 1 ? '最大一笔 · ${e.title}' : e.title,
                              12.5,
                              color: page.quiet,
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: page.text(
                          rows.length > 1
                              ? '合计 ${page.money(value)}'
                              : page.money(value),
                          15,
                          weight: strong,
                          end: true,
                        ),
                      ),
                    ),
                    page.next(),
                  ],
                ),
              ),
              () => openDate(p.bucket),
              key: 'report-date-detail',
            ),
          ),
          ActionIcon(
            Icons.close_rounded,
            '取消选择',
            () => move(null),
            key: const Key('report-trace-end'),
            size: 20,
          ),
        ],
      ),
      pad: const EdgeInsets.fromLTRB(14, 5, 8, 5),
      gap: 12,
    );
  }

  Widget tile({
    required String id,
    required IconData icon,
    required String label,
    required String amount,
    required Color tone,
    required Widget child,
    required VoidCallback tap,
  }) {
    return page.action(
      Container(
        height:
            130 +
            math.max(0.0, MediaQuery.textScalerOf(context).scale(33) - 36),
        padding: const EdgeInsets.fromLTRB(14, 9, 12, 2),
        decoration: BoxDecoration(
          color: context.surface,
          borderRadius: BorderRadius.circular(22),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(icon, size: 17, color: tone),
                const SizedBox(width: 6),
                Expanded(child: page.text(label, 13.5, weight: semibold)),
                page.next(),
              ],
            ),
            const SizedBox(height: 7),
            SizedBox(height: 27, child: page.text(amount, 19, weight: strong)),
            const SizedBox(height: 5),
            Expanded(child: child),
          ],
        ),
      ),
      tap,
      key: id,
    );
  }

  Widget budgetTile(StatementSample? p) {
    final weekly = r.period == Period.week;
    final b = r.budget;
    final follows = b.span == r.span;
    final span = follows && p != null ? p.current : b.span;
    final spent = trace.budgetIndex.sum(span, 0);
    final prices = trace.budgetIndex.coverage(span, flow: Flow.expense);
    final over = spent > b.limit;
    final crossing = widget.hidden || !b.enabled || !over || !prices.exact
        ? null
        : trace.crossed;
    final tone = over && b.enabled && !widget.hidden
        ? page.orange
        : context.link;
    final title = weekly
        ? '每周预算'
        : !follows
        ? '${dateAt(span.start).month}月预算'
        : '月预算';
    final amount = widget.hidden
        ? '••••'
        : !b.enabled
        ? '设置预算'
        : prices.missing > 0
        ? '待折合'
        : '${over ? '超出' : '剩余'} ${prices.describe(page.money((spent - b.limit).abs()))}';
    void edit() => page.setBudget(weekly: weekly);
    return tile(
      id: 'classic-budget',
      icon: Icons.account_balance_wallet_outlined,
      label:
          b.enabled &&
              !weekly &&
              !widget.hidden &&
              (r.traceBudget == null || difference)
          ? '$title  ${page.money(b.limit)}'
          : title,
      amount: amount,
      tone: tone,
      tap: !b.enabled
          ? edit
          : () => page.sheet<void>(
              (ctx) => SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (crossing != null && !page.hidden)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
                        child: page.more(
                          '${shortDate(dateAt(crossing))} 首次超支',
                          () => openDate(
                            DaySpan(crossing, crossing),
                            budget: true,
                          ),
                          key: 'report-crossing',
                        ),
                      ),
                    if (weekly)
                      Padding(
                        padding: const EdgeInsets.all(20),
                        child: page.budgetProgress(weekly: true),
                      )
                    else
                      page.monthlyBudget(),
                  ],
                ),
              ),
            ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (b.enabled && prices.missing == 0)
            page.track(math.max(0, spent) / b.limit, tone, 7),
          if (!weekly)
            SizedBox(
              height: 48,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: page.action(
                      Row(
                        children: [
                          Expanded(
                            child: page.text(
                              '分类预算',
                              12.5,
                              color: context.link,
                              weight: semibold,
                            ),
                          ),
                          if (crossing == null)
                            Icon(
                              Icons.chevron_right_rounded,
                              color: context.link,
                              size: 15,
                            ),
                        ],
                      ),
                      page.host.classicCategoryBudgets,
                      key: 'classic-cap-list',
                    ),
                  ),
                  if (crossing != null) const SizedBox(width: 10),
                  if (crossing != null)
                    Expanded(
                      child: page.action(
                        page.text(
                          '${dateAt(crossing).day}日超支',
                          11.5,
                          color: tone,
                          end: true,
                        ),
                        () =>
                            openDate(DaySpan(crossing, crossing), budget: true),
                        key: 'report-crossing-date',
                      ),
                    ),
                ],
              ),
            )
          else if (b.enabled)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: page.text(
                !widget.hidden &&
                        b.perDay != null &&
                        !b.over &&
                        prices.exact &&
                        (p == null || p == trace.points.lastOrNull)
                    ? '每天可用 ${page.money(b.perDay!)}'
                    : page.money(b.limit),
                12.5,
                color: page.quiet,
              ),
            ),
        ],
      ),
    );
  }

  Widget changeTile(StatementSample point, StatementShift leader) {
    final up = leader.delta > 0;
    final max = math.max(1, math.max(leader.now.abs(), leader.before.abs()));
    Widget line(int value, bool current) => SizedBox(
      height: 20,
      child: Row(
        children: [
          page.text(current ? '本期' : '上期', 11.5, color: page.quiet),
          const SizedBox(width: 8),
          Expanded(
            child: page.track(
              value.abs() / max,
              current ? context.link : page.quiet.withValues(alpha: .65),
              6,
            ),
          ),
        ],
      ),
    );
    return tile(
      id: 'report-largest-change',
      icon: up ? Icons.trending_up_rounded : Icons.trending_down_rounded,
      label: '变化最大 · ${leader.name}',
      amount: '${up ? '+' : '−'}${page.money(leader.delta.abs())}',
      tone: context.link,
      tap: () => showDifference(point, leader),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [line(leader.now, true), line(leader.before, false)],
      ),
    );
  }
}

/// Dashes distinguish a budget from the solid actuals and the short gray
/// comparison marks. A thin halo keeps the rule visible over filled bars.
class _BudgetRule extends CustomPainter {
  const _BudgetRule(this.ink, this.paper, {this.aboveBase, this.footer = 0});
  final Color ink, paper;
  final double? aboveBase;
  final double footer;

  void draw(Canvas c, double left, double right, double y) {
    final path = Path();
    for (var x = left; x < right; x += 10) {
      path
        ..moveTo(x, y)
        ..lineTo(math.min(x + 6, right), y);
    }
    final brush = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 3.2
      ..color = paper.withValues(alpha: .84);
    c.drawPath(path, brush);
    c.drawPath(
      path,
      brush
        ..strokeWidth = 1.65
        ..color = ink,
    );
  }

  @override
  void paint(Canvas c, Size s) {
    draw(
      c,
      1,
      s.width - 1,
      aboveBase == null ? s.height / 2 : s.height - footer - aboveBase!,
    );
  }

  @override
  bool shouldRepaint(_BudgetRule old) =>
      old.aboveBase != aboveBase ||
      old.footer != footer ||
      old.ink != ink ||
      old.paper != paper;
}

class _TracePainter extends CustomPainter {
  _TracePainter(
    this.trace,
    this.at,
    this.phase,
    this.quiet,
    this.tone,
    this.paper,
    this.limit,
    this.budgetInk,
  );
  final StatementTrace trace;
  final int? at;
  final double phase;
  final Color quiet, tone, paper, budgetInk;
  final int? limit;
  @override
  void paint(Canvas c, Size s) {
    final selected = at;
    final pts = selected == null ? const <StatementSample>[] : trace.points;
    final guide = trace.guide;
    const left = 20.0;
    final top = limit == null && guide.isEmpty ? 23.0 : 30.0 - 7 * phase;
    final bottom = s.height - 31;
    double x(double fraction) => left + (s.width - 2 * left) * fraction;
    double currentX(int index) => x(trace.fraction(pts[index].bucket.end));
    double high = (limit ?? 0) * (1 - phase), low = 0;
    final values = <double>[];
    for (final p in pts) {
      final v = p.total + (p.delta - p.total) * phase;
      high = math.max(high, v);
      low = math.min(low, v);
      values.add(v);
    }
    for (final p in guide) {
      final amount = p.total * (1 - phase);
      high = math.max(high, amount);
      low = math.min(low, amount);
    }
    double y(num n) =>
        bottom - (n - low) / math.max(1, high - low) * (bottom - top);
    Path line(int length, double Function(int) dx, double Function(int) dy) {
      final path = Path()..moveTo(dx(0), dy(0));
      for (int i = 1; i < length; i++) {
        final step = (dx(i) - dx(i - 1)) * .37;
        path.cubicTo(
          dx(i - 1) + step,
          dy(i - 1),
          dx(i) - step,
          dy(i),
          dx(i),
          dy(i),
        );
      }
      return path;
    }

    final axis = Paint()
      ..color = quiet.withValues(alpha: .33)
      ..strokeWidth = 1;
    for (double dx = left; dx < s.width - left; dx += 6) {
      c.drawLine(Offset(dx, y(0)), Offset(dx + 2, y(0)), axis);
    }
    if (guide.isNotEmpty && phase < 1) {
      final guidePath = line(
        guide.length,
        (i) => x(guide[i].fraction),
        (i) => y(guide[i].total * (1 - phase)),
      );
      final paint = Paint()
        ..color = quiet.withValues(alpha: .65 * (1 - phase))
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.45;
      if (guide.length == 1) {
        c.drawCircle(
          Offset(x(guide.first.fraction), y(guide.first.total * (1 - phase))),
          2.5,
          paint,
        );
      }
      for (final metric in guidePath.computeMetrics()) {
        for (double n = 0; n < metric.length; n += 8) {
          c.drawPath(metric.extractPath(n, n + 4), paint);
        }
      }
    }
    if (selected != null && pts.length > 1) {
      final path = line(pts.length, currentX, (i) => y(values[i]));
      final area = Path.from(path)
        ..lineTo(currentX(pts.length - 1), y(0))
        ..lineTo(currentX(0), y(0))
        ..close();
      final pigment = Paint()
        ..shader = ui.Gradient.linear(Offset(0, top), Offset(0, bottom), [
          tone.withValues(alpha: .32),
          tone.withValues(alpha: .028),
        ]);
      final stroke = Paint()
        ..color = tone
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.8
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      void draw() {
        c.drawPath(area, pigment);
        c.drawPath(path, stroke);
      }

      if (selected < pts.length - 1) {
        c.save();
        c.clipRect(Rect.fromLTRB(currentX(selected), 0, s.width, s.height));
        pigment.shader = ui.Gradient.linear(Offset.zero, Offset(0, bottom), [
          tone.withValues(alpha: .09),
          tone.withValues(alpha: .01),
        ]);
        stroke.color = tone.withValues(alpha: .24);
        draw();
        c.restore();
        c.save();
        c.clipRect(Rect.fromLTRB(0, 0, currentX(selected), s.height));
        pigment.shader = ui.Gradient.linear(Offset(0, top), Offset(0, bottom), [
          tone.withValues(alpha: .32),
          tone.withValues(alpha: .028),
        ]);
        stroke.color = tone;
        draw();
        c.restore();
      } else {
        draw();
      }
    }
    void label(
      String value,
      double center,
      double yy,
      Color ink, {
      bool selected = false,
    }) {
      final text = TextPainter(
        text: TextSpan(
          text: value,
          style: type(
            11.5,
            color: ink,
            weight: selected ? strong : FontWeight.w500,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final w = text.width + 10;
      final mid = center.clamp(w / 2, s.width - w / 2);
      if (selected) {
        c.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(center: Offset(mid, yy), width: w, height: 22),
            const Radius.circular(10),
          ),
          Paint()..color = tone,
        );
      }
      text.paint(c, Offset(mid - text.width / 2, yy - text.height / 2));
      text.dispose();
    }

    if (limit != null && phase == 0) {
      _BudgetRule(budgetInk, paper).draw(c, left, s.width - left, y(limit!));
    }
    if (selected != null) {
      final focus = Offset(currentX(selected), y(values[selected]));
      c.drawLine(
        focus,
        Offset(focus.dx, bottom + 6),
        Paint()
          ..color = tone.withValues(alpha: .65)
          ..strokeWidth = 1.1,
      );
      c.drawCircle(focus, 10, Paint()..color = tone.withValues(alpha: .15));
      c.drawCircle(focus, 5.9, Paint()..color = paper);
      c.drawCircle(focus, 4, Paint()..color = tone);
    }

    final r = trace.statement;
    final span = r.span;
    String stamp(int day) {
      final date = dateAt(day);
      if (span.length > 366) return '${date.year}/${date.month}';
      if (r.start.month != r.end.month || r.start.year != r.end.year) {
        return '${date.month}/${date.day}';
      }
      return '${date.day}日';
    }

    final chosen = selected == null ? null : pts[selected].bucket.end;
    final focusX = chosen == null ? null : x(trace.fraction(chosen));
    final gap = span.length > 366 ? 65.0 : 45.0;
    // Both endpoints stay visible when the current marker is only a day
    // away from a boundary. Keep the marker at its true date on the curve.
    final showPill =
        chosen != null &&
        (chosen == span.start ||
            chosen == span.end ||
            (focusX! - left > gap && s.width - left - focusX > gap));
    final ticks = math.min(
      span.length,
      math.min(5, ((s.width - 2 * left) / gap).floor() + 1),
    );
    for (int k = 0; k < ticks; k++) {
      final day = ticks == 1
          ? span.start
          : span.start + (k * (span.length - 1) / (ticks - 1)).round();
      final xx = x(trace.fraction(day));
      if (!showPill || (xx - focusX!).abs() >= gap) {
        label(stamp(day), xx, s.height - 12, quiet);
      }
    }
    if (showPill) {
      label(stamp(chosen), focusX!, s.height - 12, paper, selected: true);
    }
  }

  @override
  bool shouldRepaint(_TracePainter old) =>
      old.trace != trace ||
      old.at != at ||
      old.phase != phase ||
      old.quiet != quiet ||
      old.tone != tone ||
      old.paper != paper ||
      old.limit != limit ||
      old.budgetInk != budgetInk;
}
