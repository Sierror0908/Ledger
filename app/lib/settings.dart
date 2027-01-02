part of 'main.dart';

extension _ClassicSettings on _OverviewState {
  Future<bool> _hasServiceKey() => savedKey(online.root);

  // A settings row and its search command always open the same page.
  (IconData, String, Future<void> Function()) _setting(
    SettingPage page,
  ) => switch (page) {
    SettingPage.setup => (LucideIcons.list_checks, 'setup-settings', setupPage),
    SettingPage.dateOnly => (
      Icons.calendar_today_outlined,
      'date-only-entries',
      _chooseEntryPrecision,
    ),
    SettingPage.book => (
      LucideIcons.layout_grid,
      'book-settings',
      manageCategories,
    ),
    SettingPage.merchants => (
      LucideIcons.store,
      'merchant-settings',
      () => merchantShortcuts(),
    ),
    SettingPage.templates => (
      LucideIcons.zap,
      'manage-quick-templates',
      templatesPage,
    ),
    SettingPage.recurring => (
      LucideIcons.repeat,
      'recurring-settings',
      plansPage,
    ),
    SettingPage.gestures => (
      Icons.touch_app_outlined,
      'gesture-settings',
      gestureSettings,
    ),
    SettingPage.budget => (
      LucideIcons.target,
      'budget-settings',
      budgetSettings,
    ),
    SettingPage.payments => (
      Icons.receipt_long_outlined,
      'payment-notices',
      paymentPage,
    ),
    SettingPage.cleanup => (
      LucideIcons.mic,
      'speech-settings',
      openCleanupSettings,
    ),
    SettingPage.speech => (
      LucideIcons.mic,
      'voice-settings',
      openSpeechSettings,
    ),
    SettingPage.receipt => (
      LucideIcons.image,
      'receipt-settings',
      receiptSettings,
    ),
    SettingPage.reminders => (
      LucideIcons.bell,
      'reminder-settings',
      reminderPage,
    ),
    SettingPage.rates => (
      LucideIcons.arrow_right_left,
      'rates-settings',
      ratesPage,
    ),
    SettingPage.data => (LucideIcons.hard_drive, 'backup-settings', backupPage),
    SettingPage.layout => (Icons.dashboard_outlined, 'layout', layoutPage),
    SettingPage.appearance => (
      LucideIcons.palette,
      'appearance',
      appearancePage,
    ),
    SettingPage.language => (LucideIcons.languages, 'language', chooseLanguage),
    SettingPage.lock => (LucideIcons.lock_keyhole, 'app-lock', gateSettings),
    SettingPage.network => (LucideIcons.globe, 'network-settings', onlinePage),
    SettingPage.assistant => (
      LucideIcons.sparkles,
      'settings-chat',
      assistantSettings,
    ),
    SettingPage.computer => (LucideIcons.laptop, 'phone-agent', phoneAgent),
    SettingPage.guide => (LucideIcons.circle_play, 'replay-tour', startTour),
    SettingPage.sample => (
      LucideIcons.book_copy,
      'sample-settings',
      sampleSettings,
    ),
    SettingPage.about => (LucideIcons.info, 'about-settings', aboutPage),
  };

  Future<bool> _savePreference(String name, dynamic value) async {
    if (!mounted) return false;
    final had = prefs.containsKey(name);
    final prior = prefs[name];
    final ledger = book;
    change(() => prefs[name] = value, local: true);
    final saving = persist(settingsOnly: true);
    final request = writeNumber;
    final ok = await saving;
    if (!mounted || !identical(book, ledger)) return false;
    if (ok ||
        request != writeNumber ||
        widget.library?.failedStage == WriteStage.backup) {
      return true;
    }
    change(() {
      if (had) {
        prefs[name] = prior;
      } else {
        prefs.remove(name);
      }
    }, local: true);
    notice(context.uiLabel('保存失败，请重试'));
    return false;
  }

  // Search and assistant links may open a choice, never flip a switch.
  Future<void> _chooseEntryPrecision() async {
    final selected = await choice<bool>(context.uiLabel('记账时间'), [
      (false, context.uiLabel('日期与时间')),
      (true, context.uiLabel('只记日期')),
    ], current: dateOnlyEntries);
    if (mounted && selected != null && selected != dateOnlyEntries) {
      await _savePreference('dateOnlyEntries', selected);
    }
  }

  // All entry points reuse the same destination. Visiting a preference
  // dismisses its suggestion, never turns on the feature.
  Future<void> visitSetting(SettingPage page) async {
    if (!page.enabled) return;
    final before = book;
    await _setting(page).$3();
    if (mounted && identical(book, before)) markSettingSeen(page);
  }

  void markSettingSeen(SettingPage page) {
    if (!mounted || book.demo) return;
    final task = _Setup.forPage(page);
    if (task != null && !_configured(task)) _setSetupSkipped([task], true);
  }

  Widget settingRow(
    SettingPage page,
    VoidCallback refresh, {
    String value = '',
    Widget? trailing,
  }) {
    final (icon, key, _) = _setting(page);
    return _ServiceRow(
      page.title,
      () async {
        await visitSetting(page);
        if (mounted) refresh();
      },
      key: Key(key),
      icon: icon,
      value: value,
      trailing: trailing,
    );
  }

  String get _layoutSummary =>
      customizedPageLayout() || customizedPageLayout(report: true) ? '自定义' : '';

  Future<void> classicSettings() async {
    Future<bool>? onlineReply() =>
        online.enabled(Online.chat) && prefs['respondOnline'] == true
        ? _hasServiceKey()
        : null;
    var api = onlineReply();
    var filter = '';
    bool? pendingDateOnly;
    VoidCallback? redrawDateOnly;
    await preferenceScreen('设置', (ctx, refresh) {
      Widget destination(SettingPage page) {
        Widget row({String value = '', Widget? trailing}) => settingRow(
          page,
          () {
            if (!mounted || !ctx.mounted) return;
            if (const {
              SettingPage.assistant,
              SettingPage.cleanup,
              SettingPage.speech,
              SettingPage.receipt,
              SettingPage.setup,
              SettingPage.network,
            }.contains(page)) {
              api = onlineReply();
            }
            refresh();
          },
          value: value,
          trailing: trailing,
        );
        switch (page) {
          case SettingPage.dateOnly:
            final (icon, key, _) = _setting(page);
            final helpLabel = ctx.english ? 'About Date only' : '只记日期说明';
            final helpText = ctx.english
                ? 'When on, new entries only pick a date without a time. Tap the date to add a time for one entry. Existing entries stay as they are.'
                : '开启后，记账只选日期，无需填写具体时间。需要时，点日期可为这一笔添加时间。已有流水不变。';
            final helpAction = Tooltip(
              message: helpLabel,
              excludeFromSemantics: true,
              child: IconButton(
                key: const Key('date-only-help'),
                constraints: const BoxConstraints.tightFor(
                  width: 48,
                  height: 48,
                ),
                icon: Icon(
                  Icons.info_outline_rounded,
                  size: 18,
                  color: ctx.secondary,
                  semanticLabel: helpLabel,
                ),
                onPressed: () => _showPageHelp(page.title, [
                  (ctx.english ? 'New manual entries' : '手动记账', helpText),
                ]),
              ),
            );
            return StatefulBuilder(
              builder: (rowCtx, redraw) {
                redrawDateOnly = () {
                  if (rowCtx.mounted) redraw(() {});
                };
                return _ServiceRow(
                  page.title,
                  () async {
                    if (pendingDateOnly != null ||
                        !mounted ||
                        !rowCtx.mounted) {
                      return;
                    }
                    final before = dateOnlyEntries;
                    pendingDateOnly = before;
                    redrawDateOnly?.call();
                    try {
                      await _savePreference('dateOnlyEntries', !before);
                    } finally {
                      pendingDateOnly = null;
                      redrawDateOnly?.call();
                    }
                  },
                  key: Key(key),
                  icon: icon,
                  on: pendingDateOnly ?? dateOnlyEntries,
                  busy: pendingDateOnly != null,
                  titleAction: helpAction,
                );
              },
            );
          case SettingPage.setup:
            final pending = _setupReminders.length;
            return pending == 0 ? row() : row(trailing: _PendingCount(pending));
          case SettingPage.payments:
            return ListenableBuilder(
              listenable: payments,
              builder: (_, _) => row(value: paymentStatus(ctx)),
            );
          case SettingPage.reminders:
            return reminderSummary((value) => row(value: value));
          case SettingPage.rates:
            return row(
              value: ctx.english
                  ? book.base
                  : currencies[book.base] ?? book.base,
            );
          case SettingPage.assistant:
            return FutureBuilder<bool>(
              future: api,
              builder: (_, key) =>
                  row(value: api != null && key.data == true ? '在线' : '本机'),
            );
          case SettingPage.layout:
            return row(value: _layoutSummary);
          case SettingPage.appearance:
            return row(value: _themeTitles[widget.mode.index]);
          case SettingPage.language:
            return row(value: prefs['language'] == 'en' ? 'English' : '简体中文');
          case SettingPage.lock:
            return row(
              value: lockDelay < 0
                  ? (ctx.english ? 'App lock off' : '应用锁已关')
                  : gateLabel(lockDelay),
            );
          case SettingPage.network:
            final access = _NetworkDraft(this).enabledCount;
            return row(
              value: access == 0
                  ? '关闭'
                  : ctx.english
                  ? '$access enabled'
                  : '已开启 $access 项',
            );
          case SettingPage.sample:
            return row(value: book.demo ? ctx.uiLabel('使用中') : '');
          case SettingPage.about:
            return row(
              value: switch (_pendingRelease) {
                final release? when _canRemind(release) =>
                  ctx.english
                      ? 'Update ${release.version}'
                      : '更新 · ${release.version}',
                _ => appVersion,
              },
            );
          default:
            return row();
        }
      }

      final sections = filteredSettings(
        filter,
        showSetup: _setupReminders.isNotEmpty,
        allowSetup: !book.demo,
        translate: ctx.uiLabel,
      );
      return [
        if (sections.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 42),
            child: emptyMessage(ctx.english ? 'No settings found' : '没有找到相关设置'),
          ),
        for (final (title, pages) in sections)
          _Section.preferences([
            for (final page in pages) destination(page),
          ], title: title.isEmpty ? null : title),
      ];
    }, onFilter: (value) => filter = value);
  }

  Future<void> _classicBudget({bool weekly = false, bool focus = false}) async {
    final ledger = book;
    final period = weekly ? BudgetCycle.week : BudgetCycle.month;
    final prior = period.limit(book);
    final n = await budgetInput(
      weekly ? '每周预算' : '每月预算',
      initial: prior == 0 ? null : prior,
      clear: true,
      cycle: focus ? period : null,
      onCycle: (next) => weekly = next == BudgetCycle.week,
    );
    if (n == null || !mounted || !identical(book, ledger)) return;
    final title = weekly ? '每周预算' : '每月预算';
    final selected = weekly ? BudgetCycle.week : BudgetCycle.month;
    final other = weekly ? BudgetCycle.month : BudgetCycle.week;
    final previous = selected.limit(book);
    final previousFocus = budgetCycle;
    mutate(() {
      if (!book.demo) prefs[_Setup.budget.confirmed] = true;
      if (n > 0 && (focus || focusLimit == 0)) {
        prefs[BudgetCycle.preference] = selected.name;
      } else if (n == 0 && budgetCycle == selected && other.limit(book) > 0) {
        prefs[BudgetCycle.preference] = other.name;
      }
      if (weekly) {
        book.weekBudget = n;
      } else {
        book.budget = n;
      }
    });
    notice(
      n == 0 ? '已关闭$title' : '$title ${hidden ? '••••' : book.showTotal(n)}',
      undo: n == 0 && previous > 0
          ? () {
              if (!mounted ||
                  !identical(book, ledger) ||
                  selected.limit(book) != 0) {
                return;
              }
              mutate(() {
                if (weekly) {
                  book.weekBudget = previous;
                } else {
                  book.budget = previous;
                }
                prefs[BudgetCycle.preference] = previousFocus.name;
              });
            }
          : null,
    );
  }

  Future<void> choosePlusAction() async {
    final voice = await serviceSheet<bool>(
      (ctx) => _Section([
        for (final voice in [false, true])
          _ChoiceItem(
            ctx.uiLabel(voice ? '语音记账' : '随手记'),
            '',
            holdVoice == voice,
            () => Navigator.pop(ctx, voice),
            mark: _SettingsGlyph(
              voice ? LucideIcons.mic : LucideIcons.zap,
              ctx.text,
            ),
          ),
      ]),
    );
    if (mounted && voice != null) {
      setPreference('holdVoice', voice);
    }
  }

  Future<void> gestureSettings() =>
      preferenceScreen(SettingPage.gestures.title, (ctx, refresh) {
        VoidCallback open(Future<void> Function() go) => () async {
          await go();
          refresh();
        };
        final favorite = _visibleCommand(prefs['favorite']);
        return [
          _Section.preferences([
            _ServiceRow(
              '长按加号',
              open(choosePlusAction),
              key: const Key('plus-hold-action'),
              value: holdVoice ? '语音记账' : '随手记',
              icon: Icons.touch_app_outlined,
            ),
            _ServiceRow(
              '长按搜索',
              open(chooseFavorite),
              icon: Icons.search_rounded,
              key: const Key('search-hold-action'),
              value: favorite.isEmpty
                  ? ctx.uiLabel('未设置')
                  : _pressLabel(favorite),
            ),
          ]),
          _Section.preferences([
            _lookRow(_Look.haptics, refresh),
            _lookRow(_Look.reduced, refresh),
          ]),
        ];
      });

  Future<void> budgetSettings() => preferenceScreen(SettingPage.budget.title, (
    ctx,
    refresh,
  ) {
    VoidCallback open(Future<void> Function() go) => () async {
      await go();
      refresh();
    };
    final segmentFont = MediaQuery.textScalerOf(ctx).scale(14);
    String budgetValue(int n) => n == 0
        ? '未设置'
        : hidden
        ? '••••'
        : book.showTotal(n, compact: true);
    return [
      _Section.preferences([
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
          child: OverflowBar(
            alignment: MainAxisAlignment.spaceBetween,
            overflowAlignment: OverflowBarAlignment.start,
            spacing: 12,
            overflowSpacing: 4,
            children: [
              Text(ctx.uiLabel('概览显示'), style: type(16, weight: strong)),
              SizedBox(
                width: math.max(142, segmentFont * (ctx.english ? 9 : 6) + 48),
                child: _Segments(
                  const ['周预算', '月预算'],
                  weeklyFocus ? 0 : 1,
                  (i) {
                    if ((i == 0) == weeklyFocus) return;
                    tick();
                    setPreference(
                      BudgetCycle.preference,
                      i == 0 ? 'week' : 'month',
                    );
                    refresh();
                  },
                  key: const Key('settings-budget-focus'),
                  touchHeight: 48,
                  height: segmentFont > 20 ? 48 : 36,
                  reduce: reduce,
                ),
              ),
            ],
          ),
        ),
        _ServiceRow(
          '每月预算',
          open(_classicBudget),
          icon: LucideIcons.target,
          value: budgetValue(book.budget),
          key: const Key('monthly-budget'),
        ),
        _ServiceRow(
          '每周预算',
          open(() => _classicBudget(weekly: true)),
          icon: LucideIcons.calendar_days,
          value: budgetValue(book.weekBudget),
          key: const Key('weekly-budget'),
        ),
        _ServiceRow(
          '分类预算',
          open(classicCategoryBudgets),
          icon: LucideIcons.chart_pie,
          value: book.caps.isEmpty ? '未设置' : ctx.itemCount(book.caps.length),
        ),
      ]),
      _Section.preferences([
        _ServiceRow(
          '每周起始日',
          open(() => setStart(week: true)),
          icon: LucideIcons.calendar_range,
          value: ctx.shortWeekday(book.weekStart),
        ),
        _ServiceRow(
          '月报起始日',
          open(() => setStart(week: false)),
          icon: LucideIcons.calendar_days,
          value: ctx.dayNumber(book.statementDay),
        ),
      ], title: '账期'),
    ];
  });

  String gateLabel(int value) => switch (value) {
    0 => '离开即锁',
    1 => '1 分钟后',
    5 => '5 分钟后',
    _ => '未开启',
  };
  Future<void> gateSettings() async {
    await readLockDelay();
    if (!mounted) return;
    int? pending;
    await preferenceScreen(SettingPage.lock.title, (ctx, refresh) {
      Future<void> apply(int next) async {
        if (!mounted || pending != null) return;
        if (next == lockDelay) return;
        pending = next;
        refresh();
        try {
          final result = await device.invokeMethod<int>('configureLock', next);
          if (result == null || !mounted) return;
          change(() => lockDelay = result, local: true);
          await device.invokeMethod<void>('privacy', hidden);
          await syncWidgets();
        } on PlatformException catch (e) {
          if (mounted) notice(e.message ?? '暂时无法设置应用锁');
        } on MissingPluginException {
          if (mounted) notice('当前设备不支持应用锁');
        } finally {
          pending = null;
          refresh();
        }
      }

      return [
        _Section.preferences([
          _lookRow(_Look.hidden, refresh, key: const Key('amount-private')),
          _lookRow(_Look.film, refresh, key: const Key('film-toggle')),
        ], title: '金额显示'),
        _Section(
          [
            for (final value in const [0, 1, 5])
              _PreferenceChoice(
                gateLabel(value),
                () => apply(value),
                value == lockDelay,
                busy: pending == value,
                key: Key('lock-delay-$value'),
              ),
            _PreferenceChoice(
              lockDelay >= 0
                  ? (ctx.english ? 'Turn off app lock' : '关闭应用锁')
                  : '未开启',
              () => apply(-1),
              lockDelay < 0,
              busy: pending == -1,
              key: const Key('lock-delay--1'),
            ),
          ],
          title: '应用锁',
          lineInset: 16,
          note: ctx.uiLabel('使用系统身份验证。开启后桌面隐藏金额，并禁止截屏。'),
        ),
      ];
    });
  }

  List<Widget> classicLooks(
    BuildContext ctx,
    VoidCallback refresh,
    ValueChanged<int> pick,
  ) {
    VoidCallback open(Future<void> Function() go) => () async {
      await go();
      refresh();
    };
    return [
      _Section([
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 5, 12, 17),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (int i = 0; i < 3; i++)
                Expanded(
                  child: _StyleChoice(
                    label: ctx.uiLabel(_themeTitles[i]),
                    active: widget.mode.index == i,
                    onTap: () => pick(i),
                    preview: _Miniature(theme: i, tall: true),
                  ),
                ),
            ],
          ),
        ),
        _ServiceRow(
          '控件样式',
          open(controlStyleSheet),
          icon: Icons.layers_outlined,
          value: dockStyle.label,
          key: const Key('control-style'),
        ),
        _lookRow(_Look.pool, refresh, key: const Key('calendar-pool-toggle')),
      ]),
    ];
  }
}
