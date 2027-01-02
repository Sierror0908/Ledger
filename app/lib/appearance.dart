part of 'main.dart';

class _PreferenceFilter extends StatefulWidget {
  const _PreferenceFilter(this.onChanged);
  final ValueChanged<String> onChanged;

  @override
  State<_PreferenceFilter> createState() => _PreferenceFilterState();
}

class _PreferenceFilterState extends State<_PreferenceFilter> {
  final field = TextEditingController();
  final focus = FocusNode();

  @override
  void dispose() {
    field.dispose();
    focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
    key: const Key('settings-filter'),
    controller: field,
    focusNode: focus,
    autofocus: true,
    autocorrect: false,
    enableIMEPersonalizedLearning: false,
    hintLocales: context.writingLocales,
    style: type(17, color: context.text),
    decoration: InputDecoration(
      hintText: context.english ? 'Search settings' : '搜索设置',
      hintStyle: type(17, color: context.secondary),
      border: InputBorder.none,
      suffixIcon: field.text.isEmpty
          ? null
          : IconButton(
              key: const Key('settings-filter-clear'),
              tooltip: context.english ? 'Clear' : '清空',
              icon: Icon(
                Icons.cancel_rounded,
                size: 20,
                color: context.secondary,
              ),
              onPressed: () {
                field.clear();
                widget.onChanged('');
                focus.requestFocus();
              },
            ),
    ),
    textInputAction: TextInputAction.search,
    onChanged: widget.onChanged,
  );
}

const _themeTitles = ['跟随系统', '浅色', '深色'];

// Display order is independent of the IDs persisted by older versions.
enum _Finish {
  plain(0, '简约'),
  glass(1, '液态玻璃'),
  meadow(2, '青野'),
  frost(3, '霜露'),
  wheat(4, '金穗');

  const _Finish(this.id, this.label);
  final int id;
  final String label;
  bool get textured => this == meadow || this == frost || this == wheat;

  static const core = [plain, glass];
  static _Finish resolve(
    Object? stored, {
    required bool studio,
    required bool classic,
  }) {
    if (stored is int) {
      for (final item in (studio ? core : values)) {
        if (item.id == stored) return item;
      }
    }
    return classic && !studio && _referenceSurface ? meadow : plain;
  }
}

enum _Look {
  pool('日历水池', LucideIcons.waves_horizontal),
  hidden('隐藏金额', Icons.visibility_off_outlined),
  film('卡片保护膜', Icons.sticky_note_2_outlined),
  haptics('震动反馈', Icons.vibration_rounded),
  reduced('减弱动效', Icons.motion_photos_off_outlined);

  const _Look(this.title, this.icon);
  final String title;
  final IconData icon;
}

class _PreferenceCommits {
  static const _unset = Object();
  Object? _owner;
  Object? _committed = _unset;
  int _pending = 0;
  int _latest = 0;
  int _committedToken = 0;

  int begin(Json prefs, String key, Object? next, {Object? owner}) {
    if (_pending == 0 || !identical(_owner, owner)) {
      _owner = owner;
      _committed = prefs.containsKey(key) ? prefs[key] : _unset;
      _committedToken = _latest;
    }
    _pending++;
    final token = ++_latest;
    prefs[key] = next;
    return token;
  }

  bool finish(
    Json prefs,
    String key,
    int token,
    Object? written, {
    required bool committed,
    required bool active,
    required bool latestWrite,
  }) {
    _pending--;
    if (!active) return false;
    if (committed) {
      if (token > _committedToken) {
        _committedToken = token;
        _committed = written;
      }
      return false;
    }
    if (token != _latest || !latestWrite) return false;
    if (identical(_committed, _unset)) {
      prefs.remove(key);
    } else {
      prefs[key] = _committed;
    }
    return true;
  }
}

extension _AppearancePanel on _OverviewState {
  // Feedback is read at gesture time. Changing it does not change any cached
  // page, account mask or device privacy flag.
  Future<void> _toggleFeedback() async {
    if (!mounted) return;
    final ledger = book;
    final next = !haptics;
    final token = _hapticsWrites.begin(prefs, 'haptics', next, owner: ledger);
    haptics = next;
    if (!next) detents.stop();
    final saving = _persistStage(settingsOnly: true, sync: false);
    final request = writeNumber;
    final failure = await saving;
    if (_hapticsWrites.finish(
      prefs,
      'haptics',
      token,
      next,
      committed: failure == null || failure == WriteStage.backup,
      active: mounted && identical(book, ledger),
      latestWrite: request == writeNumber,
    )) {
      haptics = prefs['haptics'] != false;
      if (!haptics) detents.stop();
    }
  }

  Widget _feedbackControl(Widget Function(VoidCallback) row) =>
      ValueListenableBuilder<bool>(
        valueListenable: _hapticsState,
        builder: (_, _, _) => row(() => unawaited(_toggleFeedback())),
      );

  Widget _lookRow(_Look option, VoidCallback refresh, {Key? key}) {
    Widget row([VoidCallback? feedback]) => _ServiceRow(
      option.title,
      () {
        switch (option) {
          case _Look.pool:
            toggleCalendarPool();
          case _Look.film:
            unveiled.clear();
            setPreference('film', !cardFilm);
          case _Look.hidden:
            tick();
            change(() => hidden = !hidden);
          case _Look.haptics:
            tick();
            feedback!();
            return;
          case _Look.reduced:
            tick();
            change(() => reduced = !reduced);
        }
        refresh();
      },
      key: key,
      icon: option.icon,
      on: switch (option) {
        _Look.pool => calendarPool,
        _Look.film => cardFilm,
        _Look.hidden => hidden,
        _Look.haptics => haptics,
        _Look.reduced => reduced,
      },
    );
    return option == _Look.haptics ? _feedbackControl(row) : row();
  }

  bool get dockLabels => prefs['dockLabels'] as bool? ?? (classic && !studio);
  bool get cardFilm => prefs['film'] == true;
  _Finish get dockStyle =>
      _Finish.resolve(prefs['dock'], studio: studio, classic: classic);

  void favorite() {
    tick();
    final name = _visibleCommand(prefs['favorite']);
    if (name.isNotEmpty) {
      runCommand(name);
    } else {
      chooseFavorite();
    }
  }

  // Use command IDs from previous Ledger versions as persisted values.
  // The search result list and the nine direct actions have different labels.
  static const _pressTargets = [
    ('记支出', '记一笔支出'),
    ('记收入', '记一笔收入'),
    ('转账', '账户之间转账'),
    ('随手记', '随手记'),
    ('游戏充值', '游戏充值'),
    ('周期账单', '周期账单'),
    ('欠款', '欠款'),
    ('问助手', '问助手'),
    ('全部设置', '设置'),
  ];

  String _pressLabel(String target) =>
      _pressTargets.where((t) => t.$1 == target).firstOrNull?.$2 ??
      _commandTitle(target);

  Future<String?> _directActions() {
    final active = _visibleCommand(prefs['favorite']);
    final available = {
      for (final section in commands.values)
        for (final item in section) item.title: item,
    };
    return receiptPanel<String>((ctx) {
      void choose(String name) {
        if (ModalRoute.of(ctx)?.isCurrent != true) return;
        tick();
        Navigator.pop(ctx, name);
      }

      return SingleChildScrollView(
        key: const Key('direct-actions'),
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _ReceiptGrip(dismissible: true),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
              child: Text(
                ctx.uiLabel('长按搜索'),
                style: type(20, weight: strong, spacing: -.45),
              ),
            ),
            for (final (key, title) in _pressTargets)
              _ChoiceItem(
                ctx.uiLabel(title),
                '',
                active == key,
                () => choose(key),
                key: Key('direct-$key'),
                mark: _SettingsGlyph(available[key]!.icon, ctx.text),
              ),
            if (active.isNotEmpty)
              _ServiceRow(
                '不指定',
                () => choose(''),
                icon: Icons.block_rounded,
                chevron: false,
                key: const Key('direct-clear'),
              ),
          ],
        ),
      );
    });
  }

  Future<void> chooseFavorite() async {
    final selected = classic
        ? await _directActions()
        : await panel<String>(
            '长按搜索直达',
            (ctx) => Column(
              children: [
                _Section([
                  _Option(
                    '不指定',
                    () => Navigator.pop(ctx, ''),
                    icon: Icons.block_rounded,
                  ),
                ]),
                for (final section in commands.entries)
                  _Section([
                    for (final command in section.value)
                      _Option(
                        command.title,
                        () => Navigator.pop(ctx, command.title),
                        icon: command.icon,
                        value: prefs['favorite'] == command.title ? '已选' : '',
                      ),
                  ], title: section.key),
              ],
            ),
          );
    if (mounted && selected != null) setPreference('favorite', selected);
  }

  // Keep consequences and permission prompts in the task itself. Use this
  // sheet only for optional explanations shared by a whole screen.
  Future<void> _showPageHelp(String title, List<(String, String)> topics) =>
      serviceSheet<void>(
        (ctx) => Padding(
          padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              serviceTitle(ctx.uiLabel(title)),
              for (final (heading, description) in topics) ...[
                const SizedBox(height: 13),
                Text(
                  ctx.uiLabel(heading),
                  style: type(16, weight: semibold, color: ctx.text),
                ),
                const SizedBox(height: 5),
                Text(
                  ctx.uiLabel(description),
                  style: type(14.5, color: ctx.secondary, height: 1.45),
                ),
              ],
            ],
          ),
        ),
      );

  /// A single navigation stack with a pinned heading. Intermediate screens
  /// keep their scroll offsets while a subordinate preference is edited.
  Future<void> preferenceScreen(
    String title,
    List<Widget> Function(BuildContext, VoidCallback) entries, {
    bool root = false,
    ValueChanged<String>? onFilter,
    List<(String, String)> help = const [],
  }) async {
    var filtering = false;
    var filterText = '';
    await surface<void>(
      (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          void refresh() {
            if (ctx.mounted) setLocal(() {});
          }

          void find(String text) {
            filterText = text;
            onFilter?.call(text);
            refresh();
          }

          void closeFilter() {
            filtering = false;
            find('');
          }

          return _ControlStyle(
            glass: false,
            reduce: reduced || MediaQuery.disableAnimationsOf(ctx),
            power: powerSave,
            child: PopScope(
              canPop: !filtering,
              onPopInvokedWithResult: (didPop, _) {
                if (!didPop && filtering) closeFilter();
              },
              child: AnnotatedRegion<SystemUiOverlayStyle>(
                value: ctx.dark
                    ? SystemUiOverlayStyle.light
                    : SystemUiOverlayStyle.dark,
                child: Scaffold(
                  backgroundColor: ctx.sheet,
                  body: SafeArea(
                    bottom: false,
                    child: Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(15, 8, 15, 12),
                          child: Row(
                            children: [
                              ActionIcon(
                                root && !filtering
                                    ? Icons.close_rounded
                                    : Icons.arrow_back_rounded,
                                root && !filtering ? '关闭' : '返回',
                                filtering
                                    ? closeFilter
                                    : () => Navigator.pop(ctx),
                                fill: ctx.surface,
                                raised: true,
                                size: 21,
                              ),
                              const SizedBox(width: 13),
                              Expanded(
                                child: filtering
                                    ? _PreferenceFilter(find)
                                    : fitText(
                                        ctx.uiLabel(title),
                                        type(
                                          classic ? 21.5 : 23,
                                          weight: FontWeight.w800,
                                          spacing: -.4,
                                        ),
                                        alignment: Alignment.centerLeft,
                                      ),
                              ),
                              if (onFilter != null && !filtering)
                                IconButton(
                                  key: const Key('settings-find'),
                                  tooltip: ctx.english
                                      ? 'Search settings'
                                      : '搜索设置',
                                  onPressed: () =>
                                      setLocal(() => filtering = true),
                                  constraints: const BoxConstraints(
                                    minWidth: 48,
                                    minHeight: 48,
                                  ),
                                  icon: Icon(
                                    Icons.search_rounded,
                                    color: ctx.text,
                                  ),
                                ),
                              if (help.isNotEmpty)
                                IconButton(
                                  key: const Key('page-help'),
                                  tooltip: ctx.english
                                      ? 'About ${ctx.uiLabel(title)}'
                                      : '$title说明',
                                  onPressed: () => _showPageHelp(title, help),
                                  constraints: const BoxConstraints(
                                    minHeight: 48,
                                    minWidth: 48,
                                  ),
                                  icon: Icon(
                                    Icons.info_outline_rounded,
                                    size: 22,
                                    color: ctx.secondary,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        Expanded(
                          child: SingleChildScrollView(
                            key: onFilter == null
                                ? null
                                : filtering && filterText.isNotEmpty
                                ? ValueKey('settings-results-$filterText')
                                : const PageStorageKey('settings-list'),
                            padding: EdgeInsets.fromLTRB(
                              classic ? 16 : 17,
                              classic ? 10 : 6,
                              classic ? 16 : 17,
                              28 + MediaQuery.paddingOf(ctx).bottom,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: entries(ctx, refresh),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
      routeName: 'preferences',
    );
  }

  Future<void> settings() => classic
      ? classicSettings()
      : preferenceScreen('设置', (ctx, refresh) {
          VoidCallback open(Future<void> Function() go) => () async {
            await go();
            refresh();
          };
          final network = _NetworkDraft(this).enabledCount;
          return [
            _Section([
              _Option(
                book.demo ? '示例账本' : '个人账本',
                switchBook,
                value: book.demo ? '开始记账' : '切换',
                icon: Icons.auto_stories_outlined,
              ),
              _Option('记账', open(bookSettings), icon: Icons.menu_book_rounded),
              _Option(
                '语音整理',
                open(openSpeechSettings),
                value: speechModeLabel,
                icon: Icons.mic_none_rounded,
              ),
              _Option(
                '图片整理',
                open(receiptSettings),
                value: receiptModeLabel,
                icon: Icons.image_outlined,
                key: const Key('receipt-settings'),
              ),
              _Option(
                '账单提醒',
                open(reminderPage),
                value: _reminderLabel(ctx),
                icon: Icons.notifications_none_rounded,
              ),
              _Option(
                '外观',
                open(appearancePage),
                icon: Icons.palette_outlined,
                value: _themeTitles[widget.mode.index],
                key: const Key('appearance'),
              ),
            ]),
            _Section([
              _Option(
                '联网',
                open(onlinePage),
                value: network == 0 ? '全部关闭' : '已开 $network 项',
                icon: Icons.language_rounded,
              ),
              _Option(
                '助手设置',
                open(assistantSettings),
                icon: Icons.smart_toy_outlined,
              ),
              _Option(
                '汇率与币价',
                open(ratesPage),
                icon: Icons.currency_exchange_rounded,
                value: book.base,
              ),
            ]),
            _Section([
              _Option('桌面组件', open(widgetPage), icon: Icons.widgets_outlined),
              _Option(
                '数据与备份',
                open(backupPage),
                icon: Icons.inventory_2_outlined,
              ),
              _Option(
                '关于 Ledger',
                open(aboutPage),
                value: appVersion,
                icon: Icons.info_outline_rounded,
              ),
            ]),
            _Button(
              '问助手',
              assistantPage,
              icon: Icons.forum_outlined,
              fill: true,
            ),
          ];
        }, root: true);

  Future<void> bookSettings() => preferenceScreen('记账', (ctx, refresh) {
    VoidCallback open(Future<void> Function() go) => () async {
      await go();
      refresh();
    };
    return [
      _Section([
        _Option(
          '每月预算',
          open(budgetPage),
          icon: Icons.sell_outlined,
          value: book.budget == 0
              ? '未设置'
              : hidden
              ? '••••'
              : book.showTotal(book.budget, compact: true),
        ),
        _Option(
          '分类预算',
          open(classic ? classicCategoryBudgets : budgetPage),
          icon: Icons.donut_small_rounded,
          value: '${book.caps.length} 项',
        ),
        _Option(
          '每周预算',
          open(() => budgetPage(weekly: true)),
          icon: Icons.view_week_outlined,
          value: book.weekBudget == 0
              ? '未设置'
              : hidden
              ? '••••'
              : book.showTotal(book.weekBudget, compact: true),
        ),
      ], title: '预算'),
      _Section([
        _Option(
          '账户管理',
          open(accountsPage),
          value: '${book.usable.length} 个',
          icon: Icons.credit_card_rounded,
        ),
        _Option('分类管理', open(manageCategories), icon: Icons.grid_view_rounded),
        _Option('随手记', open(templatesPage), icon: Icons.bolt_rounded),
        _Option(
          '游戏消费',
          () => servicePicker(game: true),
          icon: Icons.sports_esports_outlined,
        ),
      ], title: '日常'),
      _Section([
        _Option('欠款与借出', open(debtPage), icon: Icons.balance_rounded),
      ], title: '往来'),
    ];
  });

  Future<void> appearancePage() => preferenceScreen('外观', (ctx, refresh) {
    void toggle(VoidCallback fn) {
      change(fn);
      refresh();
    }

    void pick(int i) {
      setPreference('theme', ThemeMode.values[i].name);
      widget.changeMode(ThemeMode.values[i]);
      refresh();
    }

    if (classic) return classicLooks(ctx, refresh, pick);

    return [
      _Section([
        Padding(
          padding: const EdgeInsets.fromLTRB(9, 14, 9, 13),
          child: Row(
            children: [
              for (int i = 0; i < 3; i++)
                Expanded(
                  child: _StyleChoice(
                    label: _themeTitles[i],
                    active: widget.mode.index == i,
                    onTap: () => pick(i),
                    preview: _Miniature(theme: i),
                  ),
                ),
            ],
          ),
        ),
      ], title: '深色模式'),
      _Section([
        _Option(
          SettingPage.layout.title,
          () async {
            await layoutPage();
            refresh();
          },
          key: const Key('layout'),
          icon: Icons.dashboard_customize_outlined,
          value: dockStyle.label,
        ),
        _Option(
          '隐藏金额',
          () => toggle(() => hidden = !hidden),
          flag: hidden,
          icon: Icons.visibility_off_outlined,
        ),
        _Option(
          '卡片保护膜',
          () {
            unveiled.clear();
            setPreference('film', !cardFilm);
            refresh();
          },
          flag: cardFilm,
          icon: Icons.layers_outlined,
          key: const Key('film-toggle'),
        ),
      ]),
      _Section([
        _Option(
          '减弱动效',
          () => toggle(() => reduced = !reduced),
          flag: reduced,
          icon: Icons.motion_photos_off_outlined,
        ),
        _feedbackControl(
          (tap) => _Option(
            '触感反馈',
            tap,
            flag: haptics,
            icon: Icons.vibration_rounded,
          ),
        ),
      ]),
    ];
  });

  Future<void> controlStyleSheet() {
    var selected = tab;
    return serviceSheet<void>(
      (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => _ControlStyle(
          glass: false,
          reduce: reduced || MediaQuery.disableAnimationsOf(ctx),
          power: powerSave,
          child: _controlChoices(
            ctx,
            selected,
            (i) => setLocal(() => selected = i),
            (key, value) {
              if (prefs[key] == value) return;
              tick();
              setPreference(key, value);
              setLocal(() {});
            },
          ),
        ),
      ),
    );
  }

  Widget _controlChoices(
    BuildContext ctx,
    int selected,
    ValueChanged<int> select,
    void Function(String, dynamic) apply,
  ) => _Section([
    Container(
      margin: const EdgeInsets.fromLTRB(10, 12, 10, 3),
      decoration: BoxDecoration(
        // A sloping band gives both finishes the same backdrop. Its edge
        // remains visible through the lens when you move the selector.
        gradient: LinearGradient(
          begin: const Alignment(-1, -.48),
          end: const Alignment(1, .48),
          stops: const [0, .28, .285, .68, .685, 1],
          colors: ctx.dark
              ? const [
                  Color(0xff18354d),
                  Color(0xff204d67),
                  Color(0xff596898),
                  Color(0xff796696),
                  Color(0xff472f4d),
                  Color(0xff42293c),
                ]
              : const [
                  Color(0xffd1e7fc),
                  Color(0xffbedff6),
                  Color(0xff82b6ec),
                  Color(0xffa6b0e8),
                  Color(0xffe2dafa),
                  Color(0xfffae5dd),
                ],
        ),
        borderRadius: BorderRadius.circular(18),
      ),
      child: MediaQuery.removePadding(
        context: ctx,
        removeBottom: true,
        child: _Dock(
          key: ValueKey('preview-${dockStyle.id}'),
          style: dockStyle,
          centered: classic,
          index: selected,
          labels: dockLabels,
          preview: true,
          reduce: _ControlMotion.reduced(
            ctx,
            reduce || powerSave.value != false,
          ),
          tick: tick,
          choose: (i) {
            if (i != 2) select(i);
          },
          onSearch: chooseFavorite,
          onHold: chooseFavorite,
        ),
      ),
    ),
    Padding(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final i in (studio ? _Finish.core : _Finish.values))
            Expanded(
              child: _StyleChoice(
                label: i.label,
                active: dockStyle == i,
                compact: true,
                onTap: () => apply('dock', i.id),
                preview: _ControlSample(i),
              ),
            ),
        ],
      ),
    ),
    _Option(
      '图标下显示文字',
      () => apply('dockLabels', !dockLabels),
      flag: dockLabels,
      icon: Icons.short_text_rounded,
    ),
  ], title: '控件样式');

  Future<void> layoutPage() async {
    var selected = tab;
    await preferenceScreen(SettingPage.layout.title, (ctx, refresh) {
      void apply(String key, dynamic value) {
        setPreference(key, value);
        refresh();
      }

      final summary = prefs['summaryFirst'] == true;
      final tag = prefs['tag'] != false;
      return [
        _Section([
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 12, 10, 14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (int i = 0; i < 2; i++)
                  Expanded(
                    child: _StyleChoice(
                      label: ctx.uiLabel(i == 0 ? '小票' : '汇总'),
                      active: summary == (i == 1),
                      onTap: () => apply('summaryFirst', i == 1),
                      preview: _Miniature(
                        theme: ctx.dark ? 2 : 1,
                        summary: i == 1,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ], title: classic ? '打开时先看' : '打开概览时先看'),
        if (classic)
          _Section.preferences([
            for (final report in [false, true])
              _ServiceRow(
                report ? '报告' : '概览',
                () async {
                  await editPageLayout(report: report);
                  refresh();
                },
                key: Key(report ? 'layout-report' : 'layout-overview'),
                icon: report ? LucideIcons.chart_pie : Icons.dashboard_outlined,
                value: customizedPageLayout(report: report) ? '自定义' : '默认',
              ),
          ], title: '编辑布局'),
        _Section.preferences([
          for (int i = 0; i < 2; i++)
            if (classic)
              _ServiceRow(
                i == 0 ? '左边小卡' : '右边小卡',
                () async {
                  await pickIndicator(i);
                  refresh();
                },
                value: indicatorType(i) == _Indicator.due
                    ? (ctx.english ? 'Upcoming bills' : '近期账单')
                    : indicatorType(i).title,
                icon: indicatorType(i).icon,
              )
            else
              _Option(
                i == 0 ? '左边小卡' : '右边小卡',
                () async {
                  await pickIndicator(i);
                  refresh();
                },
                value: indicatorType(i).title,
                icon: indicatorType(i).icon,
              ),
          if (classic)
            _ServiceRow(
              '今日价签',
              () => apply('tag', !tag),
              icon: Icons.sell_outlined,
              on: tag,
            )
          else
            _Option(
              '预算吊牌',
              () => apply('tag', !tag),
              icon: Icons.sell_outlined,
              flag: tag,
            ),
          if (tag && (studio || !classic))
            Padding(
              padding: const EdgeInsets.fromLTRB(13, 4, 13, 13),
              child: _Segments(
                ['本月剩余', '每天可用'],
                prefs['tagDaily'] == true ? 1 : 0,
                (i) => apply('tagDaily', i == 1),
              ),
            ),
        ], title: '概览'),
        if (!classic)
          _controlChoices(ctx, selected, (i) {
            selected = i;
            refresh();
          }, apply),
        if (classic)
          _Section.preferences([
            _ServiceRow(
              '建议',
              () async {
                await manageInsights();
                refresh();
              },
              icon: LucideIcons.lightbulb,
              value:
                  prefs['insights'] == false ||
                      mutedIdeas.length == InsightKind.values.length
                  ? ctx.uiLabel('关闭')
                  : mutedIdeas.isEmpty
                  ? ''
                  : ctx.uiLabel('自定义'),
              key: const Key('insights-toggle'),
            ),
            _ServiceRow('桌面组件', widgetPage, icon: LucideIcons.panels_top_left),
          ], title: '内容'),

        if (!classic)
          _Section([
            _Option(
              '长按搜索直达',
              () async {
                await chooseFavorite();
                refresh();
              },
              value: _visibleCommand(prefs['favorite']).isEmpty
                  ? '未指定'
                  : prefs['favorite'] as String,
              icon: Icons.touch_app_outlined,
            ),
          ]),
      ];
    });
  }
}

// The two primary swatches use flat ink. Only the live preview above
// them needs a backdrop read, even during the style change animation.
class _ControlSample extends StatelessWidget {
  const _ControlSample(this.style);
  final _Finish style;
  @override
  Widget build(BuildContext context) {
    final dark = context.dark;
    return SizedBox.square(
      dimension: 33,
      child: style.textured
          ? _DockSurface(style, child: const SizedBox.expand())
          : style == _Finish.glass
          ? CustomPaint(
              foregroundPainter: _GlassRim(dark, radius: 16.5),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: dark
                        ? const [
                            Color(0xff80b4de),
                            Color(0xff33416c),
                            Color(0xff858ac4),
                          ]
                        : const [
                            Color(0xffd0f2ff),
                            Color(0xff79adeb),
                            Color(0xffe8d4fb),
                          ],
                  ),
                ),
              ),
            )
          : DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: dark ? const Color(0xff383840) : const Color(0xffe9eaf0),
              ),
            ),
    );
  }
}

class _StyleChoice extends StatelessWidget {
  const _StyleChoice({
    required this.label,
    required this.active,
    required this.preview,
    required this.onTap,
    this.compact = false,
  });
  final String label;
  final bool active, compact;
  final Widget preview;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: active,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: compact ? 1 : 4),
        child: Column(
          children: [
            AnimatedContainer(
              duration: _ControlMotion.of(context, _ControlMotion.choice),
              curve: _ControlMotion.curve,
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(compact ? 99 : 19),
                border: Border.all(
                  color: active ? context.text : Colors.transparent,
                  width: 1.7,
                ),
              ),
              child: preview,
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                // On large text the border still shows selection. Give the
                // full width to the title rather than shrinking it to 18 dp.
                if (context.classic &&
                    !compact &&
                    MediaQuery.textScalerOf(context).scale(13.5) <= 15) ...[
                  Icon(
                    active ? Icons.check_circle_rounded : Icons.circle_outlined,
                    size: 19,
                    color: active ? context.text : context.secondary,
                  ),
                  const SizedBox(width: 5),
                ],
                Flexible(
                  child: Text(
                    context.uiLabel(label),
                    textAlign: TextAlign.center,
                    style: type(
                      compact ? 12 : 13.5,
                      weight: active ? strong : FontWeight.w500,
                      color: active ? context.text : context.secondary,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

class _Miniature extends StatelessWidget {
  const _Miniature({
    required this.theme,
    this.summary = false,
    this.tall = false,
  });
  final int theme;
  final bool summary, tall;
  @override
  Widget build(BuildContext context) => AspectRatio(
    aspectRatio: tall ? .81 : 1.15,
    child: ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: CustomPaint(painter: _PageSample(theme, summary)),
    ),
  );
}

class _PageSample extends CustomPainter {
  _PageSample(this.mode, this.summary);
  final int mode;
  final bool summary;
  @override
  void paint(Canvas c, Size size) {
    c.scale(size.width / 115, size.height / 100);
    const frame = Rect.fromLTWH(0, 0, 115, 100);
    void page(bool night) {
      final ink = night ? nightInk : const Color(0xff403840);
      final base = night ? const Color(0xff1c1b1f) : const Color(0xfff3f1ef);
      final page = night ? const Color(0xff343137) : paper;
      final p = Paint();
      void box(
        double x,
        double y,
        double w,
        double h,
        Color color, [
        double r = 3,
      ]) {
        c.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x, y, w, h),
            Radius.circular(r),
          ),
          p..color = color,
        );
      }

      c.drawRect(
        frame,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: night
                ? const [
                    Color(0xff29232c),
                    Color(0xff5c3b37),
                    Color(0xff1c1a24),
                  ]
                : const [
                    Color(0xffedd8bb),
                    Color(0xffc99e8d),
                    Color(0xff35303a),
                  ],
          ).createShader(frame),
      );
      box(8, 9, 21, 4, ink);
      if (!summary) {
        for (final i in [-2, 2, -1, 1, 0]) {
          c.save();
          c.translate(57.5, 68);
          c.rotate(i * .153);
          c.translate(-57.5, -68);
          box(
            36,
            15 + i.abs() * 2,
            43,
            52,
            mix(page, const Color(0xffa19894), i.abs() * .27),
            6,
          );
          c.restore();
        }
        box(50.5, 21, 14, 14, const Color(0xffaf6947), 5);
        box(46, 39, 23, 3, ink);
        for (int i = 0; i < 9; i++) {
          box(37 + i * 4.5, 47, 2.7, .75, ink.withValues(alpha: .25));
        }
        box(49, 54, 17, 4, ink);
        for (int i = 0; i < 21; i++) {
          box(
            2.5 + i * 5.5,
            72,
            1,
            i % 5 == 0 ? 7 : 3,
            i == 10 ? vermilion : Colors.white60,
          );
        }
        box(0, 84, 115, 44, base, 11);
        box(49, 89, 17, 2, ink.withValues(alpha: .32));
      } else {
        box(0, 14, 115, 111, base, 13);
        box(49, 18, 17, 2, ink.withValues(alpha: .32));
        box(8, 27, 36, 5, ink);
        box(83, 27, 23, 4, jade);
        box(8, 38, 99, 9, ink.withValues(alpha: .08), 4);
        box(8, 38, 57, 9, jade.withValues(alpha: .44), 4);
        for (int i = 0; i < 2; i++) {
          box(8 + i * 51, 52, 48, 19, page, 4);
          box(13 + i * 51, 57, 17, 2, ink.withValues(alpha: .5));
          box(13 + i * 51, 62, 26, 4, ink);
          box(8, 76 + i * 14, 99, 12, page);
          box(12, 79 + i * 14, 6, 6, const Color(0xffbf7555));
          box(23, 81 + i * 14, 28, 2.5, ink.withValues(alpha: .65));
          box(87, 81 + i * 14, 14, 2.5, ink);
        }
      }
    }

    page(mode == 2);
    if (mode == 0) {
      c.save();
      c.clipPath(
        Path()
          ..moveTo(70, 0)
          ..lineTo(115, 0)
          ..lineTo(115, 100)
          ..lineTo(40, 100)
          ..close(),
      );
      page(true);
      c.restore();
    }
  }

  @override
  bool shouldRepaint(_PageSample old) =>
      old.mode != mode || old.summary != summary;
}
