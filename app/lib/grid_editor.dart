part of 'main.dart';

class _GridHeading extends StatelessWidget {
  const _GridHeading(
    this.title,
    this.addKey,
    this.add, {
    this.filter,
    this.hint = true,
    this.showAdd = true,
  });
  final String title, addKey;
  final VoidCallback add;
  final Widget? filter;
  final bool hint, showAdd;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 6, 16, 14),
    child: Column(
      children: [
        Row(
          children: [
            ActionIcon(
              Icons.arrow_back_rounded,
              '返回',
              () => Navigator.pop(context),
              fill: context.surface,
              raised: true,
            ),
            Expanded(
              child: Semantics(
                header: true,
                hint: hint
                    ? (context.english ? 'Hold and drag to reorder' : '长按拖动排序')
                    : null,
                child: Text(
                  context.uiLabel(title),
                  textAlign: TextAlign.center,
                  style: type(20, weight: strong, color: context.text),
                ),
              ),
            ),
            if (showAdd)
              ActionIcon(
                Icons.add_rounded,
                context.english
                    ? 'Add · ${context.uiLabel(title)}'
                    : '添加$title',
                add,
                key: Key(addKey),
                fill: context.surface,
                raised: true,
              )
            else
              const SizedBox.square(dimension: 48),
          ],
        ),
        if (filter != null) ...[const SizedBox(height: 10), filter!],
      ],
    ),
  );
}

// Drag anywhere on a tile or use its accessibility actions to move one place.
class _ArrangeGrid<T extends Object> extends StatefulWidget {
  const _ArrangeGrid({
    super.key,
    this.header,
    this.footer,
    required this.items,
    required this.columns,
    required this.height,
    required this.cell,
    required this.reorder,
  });
  final Widget? header, footer;
  final List<T> items;
  final int columns;
  final double height;
  final Widget Function(BuildContext, int) cell;
  final void Function(int, int) reorder;
  @override
  State<_ArrangeGrid<T>> createState() => _ArrangeGridState<T>();
}

class _ArrangeGridState<T extends Object> extends State<_ArrangeGrid<T>> {
  EdgeDraggingAutoScroller? scroller;
  @override
  void dispose() {
    scroller?.stopAutoScroll();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomScrollView(
    slivers: [
      if (widget.header != null) SliverToBoxAdapter(child: widget.header),
      SliverPadding(
        padding: EdgeInsets.fromLTRB(
          14,
          4,
          14,
          widget.footer == null ? 28 : 14,
        ),
        sliver: SliverGrid.builder(
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: widget.columns,
            mainAxisExtent: widget.height,
            crossAxisSpacing: widget.columns == 2 ? 10 : 7,
            mainAxisSpacing: 10,
          ),
          itemCount: widget.items.length,
          itemBuilder: (ctx, i) {
            final data = widget.items[i];
            final cell = widget.cell(ctx, i);
            return Semantics(
              key: ObjectKey(data),
              onIncrease: i + 1 < widget.items.length
                  ? () => widget.reorder(i, i + 1)
                  : null,
              onDecrease: i > 0 ? () => widget.reorder(i, i - 1) : null,
              child: LayoutBuilder(
                builder: (ctx, box) => DragTarget<T>(
                  onWillAcceptWithDetails: (d) =>
                      !identical(d.data, data) && widget.items.contains(d.data),
                  onAcceptWithDetails: (d) {
                    final from = widget.items.indexOf(d.data),
                        to = widget.items.indexOf(data);
                    if (from >= 0 && to >= 0) widget.reorder(from, to);
                  },
                  builder: (ctx, active, _) => DecoratedBox(
                    position: DecorationPosition.foreground,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(18),
                      border: active.isEmpty
                          ? null
                          : Border.all(color: ctx.link, width: 2),
                    ),
                    child: LongPressDraggable<T>(
                      data: data,
                      maxSimultaneousDrags: 1,
                      onDragStarted: () => scroller = EdgeDraggingAutoScroller(
                        Scrollable.of(ctx),
                        velocityScalar: 9,
                      ),
                      onDragUpdate: (d) => scroller?.startAutoScrollIfNecessary(
                        Rect.fromCenter(
                          center: d.globalPosition,
                          width: 12,
                          height: 88,
                        ),
                      ),
                      onDragEnd: (_) => scroller?.stopAutoScroll(),
                      feedback: Material(
                        color: ctx.surface,
                        elevation: 5,
                        borderRadius: BorderRadius.circular(18),
                        child: SizedBox.fromSize(
                          size: box.biggest,
                          child: cell,
                        ),
                      ),
                      childWhenDragging: Opacity(opacity: .22, child: cell),
                      child: cell,
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
      if (widget.footer != null)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 28),
            child: widget.footer,
          ),
        ),
    ],
  );
}
