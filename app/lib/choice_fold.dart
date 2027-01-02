part of 'main.dart';

const _foldCurve = _ControlMotion.foldCurve;

Duration _foldDuration(BuildContext ctx, bool reduce) =>
    _ControlMotion.of(ctx, _ControlMotion.fold, reduce: reduce);

/// The header owns disclosure. The grid always has all its columns, including
/// the first row. Editors with image actions keep those taps independent.
class _FoldHeading extends StatelessWidget {
  const _FoldHeading({
    required this.title,
    required this.heading,
    required this.toggleKey,
    required this.open,
    required this.duration,
    required this.toggle,
    this.actions = false,
  });

  final String title;
  final Widget heading;
  final Key toggleKey;
  final bool open, actions;
  final Duration duration;
  final VoidCallback? toggle;

  @override
  Widget build(BuildContext context) {
    final action = context.english
        ? (open ? 'Collapse' : 'Expand')
        : (open ? '收起' : '展开');
    final iconOnly =
        actions ||
        context.english && MediaQuery.textScalerOf(context).scale(14) > 20;
    final icon = AnimatedRotation(
      turns: open ? .5 : 0,
      duration: duration,
      curve: _foldCurve,
      child: Icon(
        Icons.expand_more_rounded,
        semanticLabel: iconOnly ? '$action $title' : null,
        size: iconOnly ? 26 : 22,
        color: context.link,
      ),
    );
    if (actions) {
      return Row(
        children: [
          Expanded(child: heading),
          if (toggle != null) ...[
            const SizedBox(width: 6),
            Semantics(
              button: true,
              expanded: open,
              child: IconButton(
                key: toggleKey,
                onPressed: toggle,
                icon: icon,
                constraints: const BoxConstraints.tightFor(
                  width: 48,
                  height: 48,
                ),
              ),
            ),
          ],
        ],
      );
    }
    return Semantics(
      header: true,
      button: toggle != null,
      expanded: toggle == null ? null : open,
      child: GestureDetector(
        key: toggle == null ? null : toggleKey,
        behavior: HitTestBehavior.opaque,
        onTap: toggle,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(
            children: [
              Expanded(child: heading),
              if (toggle != null) ...[
                const SizedBox(width: 10),
                if (!iconOnly)
                  Text(
                    action,
                    style: type(14, color: context.link, weight: semibold),
                  ),
                icon,
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Share the same reversible motion between box and sliver grids.
class _FoldReveal extends StatelessWidget {
  const _FoldReveal({
    required this.open,
    required this.duration,
    required this.builder,
    super.key,
  });

  final bool open;
  final Duration duration;
  final Widget Function(double) builder;

  @override
  Widget build(BuildContext context) {
    final end = open ? 1.0 : 0.0;
    if (duration == Duration.zero) return builder(end);
    return TweenAnimationBuilder<double>(
      tween: Tween(end: end),
      curve: _foldCurve,
      duration: duration,
      builder: (_, progress, _) => builder(progress),
    );
  }
}

Widget _foldRow(int columns, double gap, Widget Function(int) item) => Row(
  children: [
    for (int col = 0; col < columns; col++) ...[
      if (col > 0) SizedBox(width: gap),
      Expanded(child: item(col)),
    ],
  ],
);

/// A deep selection replaces only the final visible item while collapsed.
/// When closed, the other choices have no taps, semantics or image requests.
class _ChoiceFold extends StatefulWidget {
  const _ChoiceFold({
    required this.id,
    required this.title,
    required this.selectedIndex,
    required this.itemCount,
    required this.itemBuilder,
    required this.minItemWidth,
    this.actions,
    this.maxColumns,
    this.spacing = 8,
    this.reduce = false,
    super.key,
  }) : assert(itemCount >= 0),
       assert(selectedIndex >= -1 && selectedIndex < itemCount),
       assert(minItemWidth > 0),
       assert(spacing >= 0),
       assert(maxColumns == null || maxColumns > 0);

  final String id, title;
  final Widget? actions;
  final int selectedIndex, itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final double minItemWidth, spacing;
  final int? maxColumns;
  final bool reduce;

  @override
  State<_ChoiceFold> createState() => _ChoiceFoldState();
}

class _ChoiceFoldState extends State<_ChoiceFold> {
  bool open = false;

  @override
  Widget build(BuildContext context) {
    final count = widget.itemCount;
    if (count == 0) return const SizedBox.shrink();
    final gap = widget.spacing;
    final duration = _foldDuration(context, widget.reduce);
    return LayoutBuilder(
      builder: (ctx, box) {
        final max = math.min(count, widget.maxColumns ?? count);
        final slot = math.max(48.0, widget.minItemWidth) + gap;
        final columns = ((box.maxWidth + gap) / slot).floor().clamp(1, max);
        final folds = columns < count;
        final selected = widget.selectedIndex;
        final expanded = folds && open;

        Widget row(int start, {bool folded = false}) =>
            _foldRow(columns, gap, (col) {
              final i = folded && col == columns - 1 && selected >= columns
                  ? selected
                  : start + col;
              if (i >= count) return const SizedBox.shrink();
              return Semantics(
                key: ValueKey(i),
                selected: i == selected,
                button: true,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: widget.itemBuilder(ctx, i),
                ),
              );
            });

        // Build tiles once when revealed. Only the clip and height animate.
        Widget? first, rest;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _FoldHeading(
              title: widget.title,
              heading:
                  widget.actions ??
                  Padding(
                    padding: const EdgeInsets.only(left: 3),
                    child: Text(
                      widget.title,
                      style: type(13.5, color: ctx.secondary, weight: strong),
                    ),
                  ),
              actions: widget.actions != null,
              toggleKey: Key('${widget.id}-toggle'),
              open: expanded,
              duration: duration,
              toggle: folds ? () => setState(() => open = !open) : null,
            ),
            if (widget.actions != null) const SizedBox(height: 10),
            _FoldReveal(
              open: expanded,
              duration: duration,
              builder: (progress) {
                return Column(
                  children: [
                    if (progress == 0)
                      row(0, folded: true)
                    else ...[
                      first ??= row(0),
                      ClipRect(
                        child: Align(
                          alignment: Alignment.topCenter,
                          heightFactor: progress,
                          child: IgnorePointer(
                            ignoring: !expanded,
                            child: ExcludeFocus(
                              excluding: !expanded,
                              child: ExcludeSemantics(
                                excluding: !expanded,
                                child: rest ??= Column(
                                  children: [
                                    for (
                                      int i = columns;
                                      i < count;
                                      i += columns
                                    ) ...[SizedBox(height: gap), row(i)],
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                );
              },
            ),
          ],
        );
      },
    );
  }
}
