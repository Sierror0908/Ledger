part of 'main.dart';

/// Same view in the report and in its expanded date sheet. The draft is
/// local to this widget. A drag costs a few prefix sums and no list rebuild.
class _StudioWindow extends StatefulWidget {
  const _StudioWindow({
    super.key,
    required this.host,
    required this.choice,
    required this.reset,
    required this.revision,
    required this.changed,
    required this.open,
    required this.view,
    this.showFlow,
    this.comparison,
    this.preview,
    this.edge = 0,
  });
  final _OverviewState host;
  final _StudioPeriod choice, reset;
  final int revision, view, edge;
  final ValueChanged<_StudioPeriod> changed;
  final void Function(DaySpan? days, int? part)? preview;
  final VoidCallback open;
  final ValueChanged<int>? showFlow;
  final Widget? comparison;

  @override
  State<_StudioWindow> createState() => _StudioWindowState();
}

class _StudioWindowState extends State<_StudioWindow>
    with WidgetsBindingObserver, TickerProviderStateMixin {
  // Motion inside a single day belongs to the paper, not the ledger. Repaint
  // the strip directly at pointer frequency; only whole dates notify peers.
  // An integer day invalidates just the live readouts and handle positions.
  // Keep the surrounding date buttons, detectors and metric labels mounted.
  final dayChange = ValueNotifier(0);
  Widget duringDrag(WidgetBuilder builder) => ListenableBuilder(
    listenable: dayChange,
    builder: (context, _) => builder(context),
  );
  late final fine = AnimationController.unbounded(vsync: this);
  late final settle = AnimationController(
    vsync: this,
    value: 1,
    duration: const Duration(milliseconds: 236),
  );
  // Paint-only contact. No query or tactile event is permitted until the
  // horizontal gesture wins. The thumb follows even a sub-slop movement.
  final contact = ValueNotifier<({int part, double dx})?>(null);
  Offset? _press;
  late final motion = Listenable.merge([fine, settle, contact]);
  _StripStart? startFrame;
  final detents = TicketDetents();
  int binSize = 1;
  double get travel => Curves.easeOutCubic.transform(settle.value);
  double get startX => from + (part > 0 ? 0 : fine.value);
  double get endX => to + (part < 0 ? 0 : fine.value);
  Offset get trackEnds => _stripEnds(startX, endX, width);
  Offset get visibleEnds {
    final origin = startFrame;
    final here = trackEnds;
    return origin == null
        ? here
        : Offset.lerp(_stripEnds(origin.from, origin.to, width), here, travel)!;
  }

  void freeze() {
    if (settle.isCompleted || startFrame == null) return;
    // A reversal can grab the moving thumb before the belt recentres.
    final earlier = startFrame!.axis;
    final mix = travel;
    final begin = ui
        .lerpDouble(earlier.start.toDouble(), axis.start.toDouble(), mix)!
        .round();
    final stop = ui
        .lerpDouble(earlier.end.toDouble(), axis.end.toDouble(), mix)!
        .round();
    axis = DaySpan(math.min(begin, span.start), math.max(stop, span.end));
    settle.value = 1;
    startFrame = null;
  }

  _OverviewState get host => widget.host;
  DaySpan? draft;
  DaySpan get span => draft ?? widget.choice.days;
  late DaySpan axis = domain(span);
  late DaySpan originalAxis, original;
  late double initialX, latestX;
  double width = 0;
  int part = 0, edge = 0, extraDays = 0;
  int? mark;
  Timer? timer;
  int activeFingers = 0;
  bool locked = false;
  final labels = _DatePrint();
  bool? masked;
  var values = <int>[];
  Object? barKey;
  static const gutter = 17.0;
  double get step => (width - 2 * gutter) / axis.length;
  double xOf(int d) => gutter + (d - axis.start) * step;
  double get from => xOf(span.start);
  double get to => xOf(span.end + 1);
  Offset get stops => _stripEnds(from, to, width);
  // Never let handles exchange identities or cover the middle target.
  double get gripL => stops.dx;
  double get gripR => stops.dy;
  int dayAt(double dx) =>
      (axis.start + ((dx - gutter) / step).floor()).clamp(axis.start, axis.end);
  DaySpan domain(DaySpan d) {
    final pad = math.max(6, (d.length * .36).round());
    final n = math.min(d.length + pad * 2, lastDay - firstDay + 1);
    final a = (d.start - pad).clamp(firstDay, lastDay - n + 1);
    return DaySpan(a, a + n - 1);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    timer?.cancel();
    dayChange.dispose();
    contact.dispose();
    fine.dispose();
    settle.dispose();
    labels.clear();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) stop(true);
  }

  @override
  void didUpdateWidget(_StudioWindow old) {
    super.didUpdateWidget(old);
    if (widget.revision != old.revision ||
        old.choice != widget.choice ||
        old.view != widget.view) {
      releaseContact();
      timer?.cancel();
      edge = 0;
      draft = null;
      mark = null;
      detents.stop();
      fine.value = 0;
      axis = domain(span);
      if (host.reduce ||
          startFrame?.hidden != host.hidden ||
          widget.view != old.view) {
        startFrame = null;
        settle.value = 1;
      }
    }
  }

  void choose(_StudioPeriod value) {
    if (!mounted || !host.mounted || host.tab != 3 || value == widget.choice) {
      return;
    }
    host.tick();
    widget.changed(value);
  }

  void nudge(int part, int by) {
    if (draft != null) return;
    choose((days: span.adjust(part, by, firstDay, lastDay), preset: null));
  }

  int target(double x, Offset ends) => x < ends.dx + 18
      ? -1
      : x > ends.dy - 18
      ? 1
      : 0;

  void pressContact(Offset p) {
    if (host.tab != 3 || locked || draft != null || mark != null || p.dy > 60) {
      return;
    }
    final ends = visibleEnds;
    if (p.dx < ends.dx - 18 || p.dx > ends.dy + 18) return;
    _press = p;
    contact.value = (part: target(p.dx, ends), dx: 0);
  }

  void previewContact(Offset p) {
    final held = contact.value;
    if (held == null || _press == null) return;
    final d = p - _press!;
    if (d.dy.abs() > 3 && d.dy.abs() >= d.dx.abs()) {
      releaseContact();
    } else if (!host.reduce && settle.isCompleted) {
      contact.value = (part: held.part, dx: d.dx.clamp(-4.0, 4.0));
    }
  }

  void releaseContact() {
    _press = null;
    contact.value = null;
  }

  void start(double dx) {
    if (locked || draft != null || host.tab != 3) return;
    releaseContact();
    final ends = visibleEnds;
    freeze();
    originalAxis = axis;
    initialX = latestX = dx;
    extraDays = 0;
    part = target(dx, ends);
    original = span;
    detents.begin(0, byDay: true);
    host.tick();
    setState(() {
      draft = original;
      mark = null;
    });
    widget.preview?.call(original, part);
  }

  void move(double x) {
    if (draft == null || locked) return;
    if (!host.mounted || host.tab != 3) {
      stop(true);
      return;
    }
    latestX = x;
    final raw =
        (x - initialX) * originalAxis.length / (width - 2 * gutter) + extraDays;
    final lo = switch (part) {
      1 => original.start - original.end,
      _ => firstDay - original.start,
    };
    final hi = switch (part) {
      -1 => original.end - original.start,
      _ => lastDay - original.end,
    };
    final value = raw.clamp(lo.toDouble(), hi.toDouble());
    final delta = value.round();
    final next = original.adjust(part, delta, firstDay, lastDay);
    if (detents.moved(value, host._hapticClock.elapsedMicroseconds)) {
      host.tick();
    }
    if (next != draft) {
      final oldAxis = axis;
      if (next.length > axis.length) {
        axis = next;
      } else if (!axis.contains(next.start) || !axis.contains(next.end)) {
        axis = axis.adjust(
          0,
          next.start < axis.start
              ? next.start - axis.start
              : next.end - axis.end,
          firstDay,
          lastDay,
        );
      }
      draft = next;
      if (axis != oldAxis) {
        // The plotted bins and number of labels also changed.
        setState(() {});
      } else {
        dayChange.value++;
      }
      widget.preview?.call(next, part);
    }
    fine.value = ((value - delta) * step).clamp(
      part > 0 ? -step * .5 : math.min(0.0, gutter - from),
      part < 0 ? step * .5 : math.max(0.0, width - gutter - to),
    );
    final sign = x < gutter
        ? -1
        : x > width - gutter
        ? 1
        : 0;
    if (sign == edge) return;
    edge = sign;
    timer?.cancel();
    if (edge != 0) timer = Timer(const Duration(milliseconds: 295), scrollEdge);
  }

  void scrollEdge() {
    if (!mounted || edge == 0 || draft == null) return;
    final delta = math.max(1, originalAxis.length ~/ 71) * edge;
    if (span.adjust(part, delta, firstDay, lastDay) == span) return;
    extraDays += delta;
    move(latestX);
    if (edge != 0) timer = Timer(const Duration(milliseconds: 112), scrollEdge);
  }

  void stop(bool cancel) {
    if (!mounted) return;
    releaseContact();
    timer?.cancel();
    edge = 0;
    final value = draft;
    if (value == null && mark == null) return;
    if (value != null) {
      detents.stop();
      if (!cancel &&
          !host.reduce &&
          (value != original || fine.value.abs() > .1)) {
        startFrame = (
          from: startX,
          to: endX,
          axis: axis,
          values: values,
          bin: binSize,
          hidden: host.hidden,
        );
        settle.forward(from: 0);
      } else {
        startFrame = null;
        settle.value = 1;
      }
      fine.value = 0;
      axis = originalAxis;
      widget.preview?.call(null, cancel ? null : part);
    }
    setState(() {
      draft = null;
      mark = null;
    });
    if (value != null &&
        !cancel &&
        value != original &&
        host.mounted &&
        host.tab == 3) {
      widget.changed((days: value, preset: null));
    }
  }

  void hover(double dx) {
    releaseContact();
    if (host.hidden || locked) return;
    final n = dayAt(dx);
    if (mark != n) setState(() => mark = n);
  }

  void tap(double x) {
    if (locked || draft != null || !mounted || host.tab != 3) return;
    if (!settle.isCompleted) setState(freeze);
    if (x < gripL - 13 || x > gripR + 13) {
      final delta = dayAt(x) - (span.start + span.end) ~/ 2;
      nudge(0, delta);
    } else {
      widget.open();
    }
  }

  int amount(SpendingIndex ix, DaySpan d, int view) =>
      view == 2 ? ix.net(d) : ix.sum(d, view);

  PriceCoverage coverage(SpendingIndex ix, DaySpan d, int view) => ix.coverage(
    d,
    flow: switch (view) {
      0 => Flow.expense,
      1 => Flow.income,
      _ => null,
    },
  );
  String markText(SpendingIndex ix, int day) {
    final range = DaySpan(day, day);
    return coverage(
      ix,
      range,
      widget.view,
    ).describe(host.book.displayUnits(amount(ix, range, widget.view)));
  }

  Widget dates(BuildContext ctx, SpendingIndex ix) {
    final which = draft == null ? widget.edge : part;
    final d = mark;
    Widget shift(int dir) => ActionIcon(
      dir < 0 ? Icons.chevron_left_rounded : Icons.chevron_right_rounded,
      '${which == 0
          ? '区间'
          : which < 0
          ? '开始日'
          : '结束日'}${dir < 0 ? '前移' : '后移'}一天',
      () => nudge(which, dir),
      size: 22,
      extent: 48,
      fg: ctx.link,
      key: Key('g-step-$dir'),
    );
    return SizedBox(
      height: 48,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          shift(-1),
          Expanded(
            child: Semantics(
              button: true,
              child: GestureDetector(
                key: const Key('g-period-open'),
                behavior: HitTestBehavior.opaque,
                onTap: widget.open,
                child: duringDrag((ctx) {
                  final s = span;
                  final label = d == null || host.hidden
                      ? s.label
                      : '${shortDate(dateAt(d))}   ${markText(ix, d)}';
                  return Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Flexible(
                        child: fitText(
                          label,
                          type(
                            17.5,
                            weight: strong,
                            color: ctx.text,
                            spacing: -.25,
                          ),
                        ),
                      ),
                      const SizedBox(width: 7),
                      if (d == null) ...[
                        Container(
                          height: 24,
                          constraints: const BoxConstraints(maxWidth: 75),
                          padding: const EdgeInsets.symmetric(horizontal: 7),
                          decoration: BoxDecoration(
                            color: ctx.link.withValues(alpha: .08),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: fitText(
                            '${s.length} 天',
                            type(12, color: ctx.link, weight: semibold),
                          ),
                        ),
                        const SizedBox(width: 1),
                        Icon(
                          widget.showFlow == null
                              ? Icons.edit_outlined
                              : Icons.expand_more_rounded,
                          size: 16,
                          color: ctx.link,
                        ),
                      ],
                    ],
                  );
                }),
              ),
            ),
          ),
          shift(1),
        ],
      ),
    );
  }

  Widget track(BuildContext ctx, SpendingIndex ix, int textLimit) {
    final held = draft != null;
    final bin = math.max(1, (axis.length / math.min(92, width / 3.8)).ceil());
    final hidden = host.hidden;
    final key = (ix, axis, widget.view, hidden, bin);
    if (barKey != key) {
      values = <int>[];
      binSize = bin;
      if (!hidden) {
        for (var d = axis.start; d <= axis.end; d += bin) {
          values.add(
            amount(
              ix,
              DaySpan(d, math.min(axis.end, d + bin - 1)),
              widget.view,
            ),
          );
        }
      }
      barKey = key;
    }
    final tone = widget.view == 1 ? ctx.positive : ctx.link;
    Widget handle(double center, int which) {
      final start = which < 0;
      final value = start ? span.start : span.end;
      String next(int by) {
        final s = span.adjust(which, by, firstDay, lastDay);
        return stamp(dateAt(start ? s.start : s.end));
      }

      return Positioned(
        left: center - 15,
        top: 3,
        height: 51,
        width: 30,
        child: Semantics(
          key: Key(start ? 'g-left-handle' : 'g-right-handle'),
          slider: true,
          label: start ? '开始日' : '结束日',
          value: stamp(dateAt(value)),
          increasedValue: next(1),
          decreasedValue: next(-1),
          onIncrease: () => nudge(which, 1),
          onDecrease: () => nudge(which, -1),
          child: const SizedBox.expand(),
        ),
      );
    }

    final settings = MediaQuery.of(ctx);
    return MediaQuery(
      data: settings.copyWith(
        gestureSettings: const DeviceGestureSettings(touchSlop: 4),
      ),
      child: Listener(
        onPointerDown: (e) {
          if (++activeFingers > 1) {
            locked = true;
            stop(true);
          } else {
            pressContact(e.localPosition);
          }
        },
        onPointerMove: (e) => previewContact(e.localPosition),
        onPointerUp: (_) {
          releaseContact();
          activeFingers = math.max(0, activeFingers - 1);
          if (activeFingers == 0) locked = false;
        },
        onPointerCancel: (_) {
          activeFingers = math.max(0, activeFingers - 1);
          locked = activeFingers > 0;
          stop(true);
        },
        child: RawGestureDetector(
          excludeFromSemantics: true,
          gestures: <Type, GestureRecognizerFactory>{
            _DateDrag: GestureRecognizerFactoryWithHandlers<_DateDrag>(
              _DateDrag.new,
              (g) {
                g.gestureSettings = const DeviceGestureSettings(touchSlop: 4);
                g.dragStartBehavior = DragStartBehavior.down;
                g.onStart = (e) => start(e.localPosition.dx);
                g.onUpdate = (e) => move(e.localPosition.dx);
                g.onEnd = (_) => stop(false);
                g.onCancel = () => stop(true);
              },
            ),
          },
          child: GestureDetector(
            key: const Key('g-scrubber'),
            behavior: HitTestBehavior.opaque,
            onTapUp: (e) => tap(e.localPosition.dx),
            onDoubleTap: () => choose(widget.reset),
            onLongPressStart: (e) => hover(e.localPosition.dx),
            onLongPressMoveUpdate: (e) => hover(e.localPosition.dx),
            onLongPressEnd: (_) => stop(true),
            onLongPressCancel: () {
              if (mark != null) stop(true);
            },
            excludeFromSemantics: true,
            child: SizedBox(
              height: 79,
              child: RepaintBoundary(
                child: duringDrag(
                  (ctx) => Stack(
                    fit: StackFit.expand,
                    children: [
                      CustomPaint(
                        painter: _StudioStrip(
                          ink: _DateInk(ctx, labels, hidden, host.book.base),
                          tone: tone,
                          axis: axis,
                          bin: bin,
                          values: values,
                          motion: motion,
                          contact: contact,
                          fine: fine,
                          settle: settle,
                          origin: startFrame,

                          from: from,
                          to: to,
                          held: held,
                          part: held ? part : widget.edge,
                          at: mark == null ? null : xOf(mark!) + step * .5,
                          ticks: textLimit,
                        ),
                      ),
                      Positioned(
                        left: gripL + 15,
                        top: 3,
                        width: gripR - gripL - 30,
                        height: 51,
                        child: Semantics(
                          key: const Key('g-move-handle'),
                          slider: true,
                          label: '平移区间',
                          value: '${span.label}，共 ${span.length} 天',
                          increasedValue:
                              '${span.adjust(0, 1, firstDay, lastDay).label}，共 ${span.length} 天',
                          decreasedValue:
                              '${span.adjust(0, -1, firstDay, lastDay).label}，共 ${span.length} 天',
                          onIncrease: () => nudge(0, 1),
                          onDecrease: () => nudge(0, -1),
                          onTap: widget.open,
                          child: const SizedBox.expand(),
                        ),
                      ),
                      handle(gripL, -1),
                      handle(gripR, 1),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget metrics(BuildContext ctx, SpendingIndex ix) {
    final active = widget.view;
    final titles = _flowNames;
    final scale = MediaQuery.textScalerOf(ctx).scale(14) / 14;
    Widget metric(int i) {
      final selected = i == active;
      final color = !selected
          ? ctx.text
          : i == 1
          ? ctx.positive
          : ctx.link;
      return Expanded(
        child: Semantics(
          button: true,
          selected: selected,
          child: GestureDetector(
            key: Key('g-value-$i'),
            behavior: HitTestBehavior.opaque,
            onTap: () => widget.showFlow?.call(i),
            child: AnimatedContainer(
              duration: Duration(
                milliseconds: host.reduce || draft != null ? 0 : 170,
              ),
              curve: Curves.easeOut,
              margin: const EdgeInsets.symmetric(horizontal: 2),
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 9),
              decoration: BoxDecoration(
                color: selected
                    ? color.withValues(alpha: ctx.dark ? .16 : .075)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Column(
                children: [
                  SizedBox(
                    height: 19 * scale.clamp(1.0, 1.44),
                    child: fitText(
                      titles[i],
                      type(
                        12.7,
                        color: selected ? color : ctx.secondary,
                        weight: selected ? strong : semibold,
                      ),
                    ),
                  ),
                  const SizedBox(height: 2),
                  SizedBox(
                    height: 25 * scale.clamp(1.0, 1.36),
                    child: duringDrag((ctx) {
                      final value = amount(ix, span, i);
                      if (!host.hidden) {
                        final prices = coverage(ix, span, i);
                        if (!prices.exact) {
                          return fitText(
                            prices.describe(host.book.displayUnits(value)),
                            type(17.5, color: color, weight: strong),
                          );
                        }
                      }
                      return Amount(
                        value,
                        unit: host.book.base,
                        size: 19.8,
                        color: color,
                        hidden: host.hidden,
                        sign: value < 0 ? '−' : '',
                      );
                    }),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(top: 7),
      child: Row(children: [for (int i = 0; i < 3; i++) metric(i)]),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (masked != host.hidden) {
      labels.clear();
      masked = host.hidden;
    }
    final ix = host.stats.forBook(host.book);
    return LayoutBuilder(
      builder: (ctx, box) {
        width = box.maxWidth;
        final ticks = width < 300 || axis.length >= 145 ? 3 : 5;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            dates(ctx, ix),
            track(ctx, ix, ticks),
            if (widget.showFlow != null) metrics(ctx, ix),
            if (widget.comparison != null)
              SizedBox(
                height: 45,
                child: draft == null
                    ? widget.comparison
                    : duringDrag(
                        (ctx) => Center(
                          child: fitText(
                            '${part == 0
                                ? '平移区间'
                                : part < 0
                                ? '开始日'
                                : '结束日'}   ${span.label}',
                            type(13.2, color: ctx.secondary),
                          ),
                        ),
                      ),
              ),
          ],
        );
      },
    );
  }
}

typedef _StripStart = ({
  double from,
  double to,
  DaySpan axis,
  List<int> values,
  int bin,
  bool hidden,
});
Offset _stripEnds(double from, double to, double width) {
  final extra = math.max(0.0, (72 - to + from) * .5);
  return Offset(
    (from - extra).clamp(11.0, width - 83.0),
    (to + extra).clamp(83.0, width - 11.0),
  );
}

class _StudioStrip extends CustomPainter {
  _StudioStrip({
    required this.ink,
    required this.tone,
    required this.axis,
    required this.bin,
    required this.values,
    required this.origin,
    required this.fine,
    required this.settle,
    required Listenable motion,
    required this.contact,
    required this.from,
    required this.to,
    required this.held,
    required this.part,
    required this.at,
    required this.ticks,
  }) : super(repaint: motion);
  final _DateInk ink;
  final Color tone;
  final DaySpan axis;
  final List<int> values;
  final _StripStart? origin;
  final Animation<double> fine, settle;
  final ValueNotifier<({int part, double dx})?> contact;
  final double from, to;
  final double? at;
  final bool held;
  final int part, bin, ticks;
  String stampAt(int day) {
    final date = dateAt(day);
    if (axis.length > 880) return '${date.year}年';
    if (axis.length > 144) return '${two(date.year % 100)}.${two(date.month)}';
    return '${date.month}/${date.day}';
  }

  @override
  void paint(Canvas c, Size size) {
    const pad = _StudioWindowState.gutter;
    final pen = Paint();
    final start = origin;
    final t = (start == null || start.hidden != ink.hidden)
        ? 1.0
        : Curves.easeOutCubic.transform(settle.value);
    final fingertip = contact.value;
    final active = held || fingertip != null;
    final which = held ? part : fingertip?.part ?? part;
    final offset = held ? fine.value : fingertip?.dx ?? 0.0;
    final x1 = this.from + (which <= 0 ? offset : 0);
    final x2 = this.to + (which >= 0 ? offset : 0);
    final from = t == 1 ? x1 : ui.lerpDouble(start!.from, x1, t)!;
    final to = t == 1 ? x2 : ui.lerpDouble(start!.to, x2, t)!;
    final ends = _stripEnds(from, to, size.width);
    final left = ends.dx, right = ends.dy;
    final area = RRect.fromRectAndRadius(
      Rect.fromLTRB(left - 7, 3, right + 7, 54),
      const Radius.circular(11),
    );
    c.drawRRect(
      area,
      pen..color = tone.withValues(alpha: active ? .155 : .087),
    );
    // The solid band marks the actual dates even when the hit regions
    // have separated on a very short selection.
    if (to - from < 71) {
      c.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(from, 6, to, 51),
          const Radius.circular(6),
        ),
        pen..color = tone.withValues(alpha: .09),
      );
    }
    // Map both strips onto one changing date scale. Bars for the same
    // days move together even when their peak or bin width changes.
    final available = size.width - 2 * pad;
    final a0 = t == 1
        ? axis.start.toDouble()
        : ui.lerpDouble(
            start!.axis.start.toDouble(),
            axis.start.toDouble(),
            t,
          )!;
    final displayed = t == 1
        ? axis.length.toDouble()
        : ui.lerpDouble(
            start!.axis.length.toDouble(),
            axis.length.toDouble(),
            t,
          )!;
    final pixel = available / displayed;
    void bars(DaySpan range, List<int> values, int bin, double alpha) {
      if (alpha <= 0 || values.isEmpty) return;
      final peak = values.fold<int>(1, (m, n) => math.max(m, n.abs()));
      final signed = values.any((v) => v < 0);
      final zero = signed ? 28.5 : 48.5;
      final bar = pixel * bin;
      final w = (bar * .62).clamp(1.45, 10.5);
      final dim = ink.muted.withValues(alpha: (ink.dark ? .43 : .27) * alpha);
      final base = tone.withValues(alpha: alpha),
          debit = ink.coral.withValues(alpha: alpha),
          credit = ink.green.withValues(alpha: alpha);
      if (signed) {
        c.drawLine(
          Offset(pad, zero),
          Offset(size.width - pad, zero),
          pen
            ..color = dim
            ..strokeWidth = .7,
        );
      }
      for (int i = 0; i < values.length; i++) {
        final v = values[i], neg = v < 0;
        final start = pad + (range.start - a0) * pixel + i * bar,
            stop = math.min(start + bar, pad + (range.end + 1 - a0) * pixel);
        if (start > size.width - pad || stop < pad || stop <= start) continue;
        final x = (start + stop) * .5,
            bh = v == 0
                ? 1.5
                : 2 + (signed ? 17 : 37) * math.sqrt(v.abs() / peak);
        final inside = x >= from && x < to;
        pen.color = v == 0
            ? dim
            : !inside
            ? dim
            : neg
            ? debit
            : signed
            ? credit
            : base;
        final bw = math.min(w, stop - start);
        c.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x - bw / 2, neg ? zero : zero - bh, bw, bh),
            Radius.circular(bw * .41),
          ),
          pen,
        );
      }
    }

    final dim = ink.muted.withValues(alpha: ink.dark ? .43 : .27);
    if (ink.hidden) {
      for (double x = pad + 4; x < size.width - pad; x += 7.5) {
        c.drawCircle(
          Offset(x, 30),
          1.35,
          pen..color = x >= from && x < to ? tone : dim,
        );
      }
    } else {
      if (t < 1) {
        c.save();
        c.clipRect(Rect.fromLTRB(pad, 0, size.width - pad, 57));
        bars(start!.axis, start.values, start.bin, 1 - t);
      }
      bars(axis, values, bin, t);
      if (t < 1) c.restore();
    }
    c.drawRRect(
      area,
      pen
        ..style = PaintingStyle.stroke
        ..strokeWidth = active ? 1.65 : 1.15
        ..color = tone.withValues(alpha: active ? .85 : .49),
    );
    pen.style = PaintingStyle.fill;
    void thumb(double x, int dir) {
      final hot = active && (which == 0 || which == dir);
      final body = RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(x, 28.5),
          width: hot ? 18 : 15,
          height: hot ? 55 : 51,
        ),
        const Radius.circular(8),
      );
      final color = ink.dark ? Color.lerp(tone, Colors.white, .28)! : tone;
      c.drawRRect(body, pen..color = color);
      c.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(x, 28.5), width: 2.8, height: 17),
          const Radius.circular(2),
        ),
        pen..color = ink.dark ? ink.quiet : Colors.white,
      );
    }

    thumb(left, -1);
    thumb(right, 1);
    if (at case final double x) {
      c.drawLine(
        Offset(x, 2),
        Offset(x, 55),
        pen
          ..color = ink.text
          ..strokeWidth = 1.5,
      );
      c.drawCircle(Offset(x, 2), 3, pen);
    }
    for (int i = 0; i < ticks; i++) {
      final t = i / (ticks - 1);
      final d = (a0 + (displayed - 1) * t).round();
      final pos = Offset(4 + (size.width - 8) * t, 69);
      ink.label(
        c,
        stampAt(d),
        pos,
        11.6,
        ink.muted,
        width: size.width / (ticks + 1),
        align: i == 0
            ? Alignment.centerLeft
            : i == ticks - 1
            ? Alignment.centerRight
            : Alignment.center,
      );
    }
  }

  @override
  bool shouldRepaint(_StudioStrip old) => true;
}
