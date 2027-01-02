part of 'main.dart';

// Names are persisted in device preferences, independent of ledger data,
// template activation, indicator choices and the current reporting period.
enum _PageBlock {
  budget('预算', 'Budget'),
  quick('随手记', 'Quick entry'),
  metrics('指标小卡', 'Highlights'),
  bills('周期账单', 'Recurring bills'),
  recent('最近记账', 'Recent entries'),
  highlights('预算与变化', 'Budget and changes'),
  trend('收支趋势', 'Income and spending'),
  breakdown('分类与商户', 'Categories and merchants'),
  currencies('币种', 'Currencies'),
  transfers('转账与还款', 'Transfers and repayments'),
  fixed('固定支出', 'Fixed expenses'),
  ideas('建议', 'Suggestions');

  const _PageBlock(this.zh, this.en);
  final String zh, en;
}

class _PageLayout {
  static const home = [
    _PageBlock.budget,
    _PageBlock.quick,
    _PageBlock.metrics,
    _PageBlock.bills,
    _PageBlock.recent,
    _PageBlock.ideas,
  ];
  static const report = [
    _PageBlock.highlights,
    _PageBlock.trend,
    _PageBlock.breakdown,
    _PageBlock.currencies,
    _PageBlock.transfers,
    _PageBlock.fixed,
    _PageBlock.ideas,
  ];

  _PageLayout(this.defaults, Object? saved) {
    final values = {for (final item in defaults) item.name: item};
    Iterable<_PageBlock> read(String key) sync* {
      if (saved is! Map || saved[key] is! List) return;
      for (final id in saved[key] as List) {
        if (values[id] case final item?) yield item;
      }
    }

    // Keep temporarily unavailable items in place. A newly introduced item
    // appears once even if an older layout didn't know about it.
    order = {...read('order'), ...defaults}.toList();
    hidden = read('hidden').toSet();
  }

  final List<_PageBlock> defaults;
  late final List<_PageBlock> order;
  late final Set<_PageBlock> hidden;
  List<_PageBlock> get visible =>
      order.where((e) => !hidden.contains(e)).toList();
  bool get customized => hidden.isNotEmpty || !listEquals(order, defaults);
  Json encode() => {
    'order': order.map((e) => e.name).toList(),
    'hidden': hidden.map((e) => e.name).toList(),
  };

  void reset() {
    order
      ..clear()
      ..addAll(defaults);
    hidden.clear();
  }

  void move(int from, int to) {
    final shown = visible;
    final slots = shown.map(order.indexOf).toList();
    shown.insert(to, shown.removeAt(from));
    for (final (i, slot) in slots.indexed) {
      order[slot] = shown[i];
    }
  }
}

extension _PageLayoutControls on _OverviewState {
  _PageLayout _pageLayout(bool report) => _PageLayout(
    report ? _PageLayout.report : _PageLayout.home,
    prefs[report ? 'layout.report' : 'layout.home'],
  );

  bool customizedPageLayout({bool report = false}) =>
      _pageLayout(report).customized;

  Future<void> editPageLayout({bool report = false}) async {
    final draft = _pageLayout(report);
    final saved = await receiptPanel<bool>(
      (_) => _LayoutEditor(this, draft, report),
    );
    if (!mounted || saved != true) return;
    final key = report ? 'layout.report' : 'layout.home';
    if (draft.customized) {
      setPreference(key, draft.encode());
    } else if (prefs.containsKey(key)) {
      change(() => prefs.remove(key));
      await persist(settingsOnly: true);
    }
  }

  Widget _layoutButton({bool report = false}) => Center(
    child: TextButton.icon(
      key: Key(report ? 'layout-edit-report' : 'layout-edit-home'),
      onPressed: () => editPageLayout(report: report),
      icon: const Icon(Icons.tune_rounded, size: 17),
      label: Text(context.english ? 'Edit layout' : '编辑布局'),
      style: TextButton.styleFrom(
        foregroundColor: context.secondary,
        minimumSize: const Size(48, 48),
        textStyle: type(14, weight: semibold),
      ),
    ),
  );

  // A nested long press (template editing, metric selection or chart
  // inspection) wins the gesture arena before this fallback.
  Widget _layoutSection(_PageBlock id, Widget child, {bool report = false}) =>
      GestureDetector(
        key: Key('layout-${report ? 'report' : 'home'}-${id.name}'),
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onLongPress: () {
          tick();
          editPageLayout(report: report);
        },
        child: child,
      );
}

class _LayoutEditor extends StatefulWidget {
  const _LayoutEditor(this.host, this.layout, this.report);
  final _OverviewState host;
  final _PageLayout layout;
  final bool report;

  @override
  State<_LayoutEditor> createState() => _LayoutEditorState();
}

class _LayoutEditorState extends State<_LayoutEditor> {
  _PageLayout get layout => widget.layout;
  bool get en => context.english;

  // Flutter sends onReorderItem after the landing animation. Done or a
  // visibility change can arrive before then, so remember the drop at lift.
  int _dragFrom = 0;
  (int, int)? _landing;

  void _finishDrop() {
    final landing = _landing;
    if (landing != null) {
      _landing = null;
      layout.move(landing.$1, landing.$2);
    }
  }

  void update(VoidCallback edit) {
    widget.host.tick();
    setState(() {
      _finishDrop();
      edit();
    });
  }

  Widget _row(_PageBlock item, {int? index}) {
    final shown = index != null;
    final label = en ? item.en : item.zh;
    final action = shown ? (en ? 'Hide' : '隐藏') : (en ? 'Add' : '添加');
    final tone = shown ? context.secondary : context.link;
    return Material(
      key: ValueKey(item),
      color: context.surface,
      borderRadius: BorderRadius.circular(14),
      child: Row(
        children: [
          IconButton(
            key: Key('layout-${shown ? 'hide' : 'add'}-${item.name}'),
            tooltip: '$action $label',
            constraints: const BoxConstraints(minWidth: 48, minHeight: 52),
            icon: Icon(
              shown
                  ? Icons.remove_circle_outline_rounded
                  : Icons.add_circle_outline_rounded,
              size: 22,
              color: tone,
            ),
            onPressed: () => update(() {
              if (shown) {
                layout.hidden.add(item);
              } else {
                layout.hidden.remove(item);
              }
            }),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                label,
                style: type(16, weight: semibold, color: context.text),
              ),
            ),
          ),
          if (shown)
            ReorderableDragStartListener(
              key: Key('layout-drag-${item.name}'),
              index: index,
              // The drag listener defers hit testing to its child. Include
              // the whole touch target around the smaller visible icon.
              child: ColoredBox(
                color: Colors.transparent,
                child: SizedBox.square(
                  dimension: 48,
                  child: Icon(
                    Icons.drag_handle_rounded,
                    color: context.secondary,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget caption(String title) => Padding(
    padding: const EdgeInsets.fromLTRB(13, 14, 12, 5),
    child: Text(
      title,
      style: type(13, weight: semibold, color: context.secondary),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final shown = layout.visible;
    final compact =
        MediaQuery.textScalerOf(context).scale(21) * 12 >
        MediaQuery.sizeOf(context).width - 108;
    final title = en
        ? (widget.report ? 'Report' : 'Overview')
        : (widget.report ? '报告布局' : '概览布局');
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const _ReceiptGrip(dismissible: true),
        Padding(
          padding: const EdgeInsets.only(left: 23, right: 12),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  en && !compact ? '$title layout' : title,
                  style: type(en && compact ? 18 : 21, weight: strong),
                ),
              ),
              TextButton(
                key: const Key('layout-done'),
                onPressed: () {
                  _finishDrop();
                  Navigator.pop(context, true);
                },
                child: Text(
                  en ? 'Done' : '完成',
                  style: type(16, weight: strong, color: context.link),
                ),
              ),
            ],
          ),
        ),
        Flexible(
          // Reserve both section headings even before the first hide. The
          // title and Done stay put while only the list scrolls on small screens.
          child: SizedBox(
            height: layout.defaults.length * 52.0 + 166,
            child: ReorderableListView.builder(
              padding: const EdgeInsets.fromLTRB(11, 0, 11, 12),
              buildDefaultDragHandles: false,
              onReorderStart: (from) {
                _dragFrom = from;
                widget.host.press();
              },
              onReorderEnd: (slot) {
                // End reports an insertion slot before removing the source.
                final to = slot > _dragFrom ? slot - 1 : slot;
                _landing = _dragFrom == to ? null : (_dragFrom, to);
              },
              proxyDecorator: (child, _, animation) => widget.host.reduce
                  ? child
                  : AnimatedBuilder(
                      animation: animation,
                      child: child,
                      builder: (ctx, child) => Material(
                        color: ctx.surface,
                        elevation: 4 * animation.value,
                        shadowColor: Colors.black.withValues(alpha: .35),
                        borderRadius: BorderRadius.circular(14),
                        child: child,
                      ),
                    ),
              onReorderItem: (from, to) {
                _landing = null;
                if (from != to && ModalRoute.isCurrentOf(context) == true) {
                  update(() => layout.move(from, to));
                }
              },
              itemCount: shown.length,
              itemBuilder: (_, i) => _row(shown[i], index: i),
              header: shown.isEmpty ? null : caption(en ? 'Shown' : '已显示'),
              footer: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (layout.hidden.isNotEmpty) ...[
                    caption(en ? 'Hidden' : '已隐藏'),
                    for (final item in layout.order)
                      if (layout.hidden.contains(item)) _row(item),
                  ],
                  if (widget.report || layout.hidden.contains(_PageBlock.quick))
                    Padding(
                      padding: const EdgeInsets.fromLTRB(13, 10, 13, 6),
                      child: Text(
                        widget.report
                            ? (en
                                  ? 'Sections appear when data is available.'
                                  : '有对应数据时才显示。')
                            : (en ? 'Templates are kept.' : '隐藏后保留模板'),
                        style: type(13, color: context.secondary),
                      ),
                    ),
                  TextButton(
                    key: const Key('layout-reset'),
                    onPressed: layout.customized
                        ? () => update(layout.reset)
                        : null,
                    child: Text(en ? 'Restore defaults' : '恢复默认'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
