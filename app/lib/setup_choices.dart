part of 'main.dart';

enum _SetupGroup {
  ledger('记账', LucideIcons.book_open),
  period('账期', LucideIcons.calendar_range),
  capture('辅助记账', Icons.auto_awesome_outlined),
  services('提醒与服务', LucideIcons.globe);

  const _SetupGroup(this.title, this.icon);
  final String title;
  final IconData icon;
}

// Keep persisted names stable. Looking at a feature is not consent to use it.
enum _Setup {
  budget(_SetupGroup.ledger, '预算', LucideIcons.target),
  accounts(_SetupGroup.ledger, '账户管理', Icons.credit_card_rounded),
  week(_SetupGroup.period, '每周起始日', LucideIcons.calendar_range),
  month(_SetupGroup.period, '月报起始日', LucideIcons.calendar_days),
  payments.link(
    _SetupGroup.capture,
    SettingPage.payments,
    Icons.receipt_long_outlined,
  ),
  voice.link(_SetupGroup.capture, SettingPage.speech, LucideIcons.mic),
  receipt.link(_SetupGroup.capture, SettingPage.receipt, LucideIcons.image),
  api.link(_SetupGroup.services, SettingPage.assistant, LucideIcons.sparkles),
  reminders.link(_SetupGroup.services, SettingPage.reminders, LucideIcons.bell),
  network(_SetupGroup.services, '联网选项', LucideIcons.globe);

  const _Setup(this.group, this._label, this.icon) : page = null;
  const _Setup.link(this.group, this.page, this.icon) : _label = null;
  final SettingPage? page;
  static _Setup? forPage(SettingPage page) =>
      values.where((t) => t.page == page).firstOrNull;
  final _SetupGroup group;
  final String? _label;
  String get label => page?.title ?? _label!;
  final IconData icon;
  String get confirmed => 'setup.confirmed.$name';
  // Reviewing a default and skipping it both dismiss only the reminder.
  // Never use this flag to infer configuration, permissions or consent.
  String get skip => 'setup.skip.$name';
}

extension _SetupChoices on _OverviewState {
  static const _until = 'setup.resume';

  bool _configured(_Setup task) =>
      prefs[task.confirmed] == true ||
      switch (task) {
        _Setup.budget => book.budget > 0 || book.weekBudget > 0,
        _Setup.week => book.weekStart != 1,
        _Setup.month => book.statementDay != 1,
        _Setup.accounts => book.accounts.isNotEmpty,
        _Setup.payments =>
          _hasPaymentSource && (_paymentNotifications || _paymentScreen),
        _Setup.voice =>
          prefs['speechCleanup'] != null || prefs['speechProvider'] != null,
        _Setup.receipt => prefs.containsKey('receiptCleanup'),
        _Setup.api =>
          prefs.containsKey('respondOnline') &&
              (prefs['respondOnline'] == true || prefs.containsKey('provider')),
        _Setup.reminders => prefs.containsKey('bill.enabled'),
        // A welcome screen dismissed offline is also a decision. Offer the
        // old network sheet only to books that have never seen a choice.
        _Setup.network =>
          prefs['setup.network.seen'] == true ||
              prefs['brandAsked'] == true ||
              prefs.containsKey('autoBrand') ||
              Online.values.any((item) => prefs.containsKey(item.key)),
      };

  // The sample ledger must not affect the personal ledger's checklist.
  Iterable<_Setup> get _available => book.demo
      ? const []
      : _Setup.values.where((task) => task.page?.enabled ?? true);
  Iterable<_Setup> get _pending =>
      _available.where((s) => prefs[s.skip] != true && !_configured(s));

  // Reviewing and ignoring share the same reminder flag. Neither grants
  // permissions nor changes the underlying choices. Batch a whole group.
  void _setSetupSkipped(Iterable<_Setup> tasks, bool skipped) {
    if (!mounted) return;
    final changed = tasks
        .where((task) => (prefs[task.skip] == true) != skipped)
        .toList();
    if (changed.isEmpty) return;
    change(() {
      for (final task in changed) {
        prefs[task.skip] = skipped;
      }
    });
    unawaited(persist(settingsOnly: true));
  }

  // Muting removes the reminder everywhere without hiding the actual choices
  // from a user who opens Setup directly via Search.
  Iterable<_Setup> get _setupReminders =>
      _pauseLabel == null ? _pending : const [];

  String _value(BuildContext ctx, _Setup s) => switch (s) {
    _Setup.budget =>
      book.budget > 0 && book.weekBudget > 0
          ? '周、月'
          : book.weekBudget > 0
          ? '每周'
          : book.budget > 0
          ? '每月'
          : '未设置',
    _Setup.week => ctx.shortWeekday(book.weekStart),
    _Setup.month => ctx.dayNumber(book.statementDay),
    _Setup.accounts =>
      book.accounts.isEmpty ? '未设置' : ctx.itemCount(book.accounts.length),
    _Setup.payments => paymentStatus(ctx),
    _Setup.voice => speechModeLabel,
    _Setup.receipt => receiptModeLabel,
    _Setup.api =>
      online.enabled(Online.chat) && prefs['respondOnline'] == true
          ? '在线'
          : '本机',
    _Setup.reminders => _reminderLabel(ctx),
    _Setup.network => _NetworkDraft(this).offline ? '关闭' : '已开启',
  };

  String? get _pauseLabel {
    final value = prefs[_until];
    if (value == -1) return '不再提醒';
    if (value is int && value > DateTime.now().millisecondsSinceEpoch) {
      return '已暂缓';
    }
    return null;
  }

  Future<void> _openSetup(_Setup task) async {
    switch (task) {
      case _Setup.budget:
        await _classicBudget(weekly: weeklyFocus, focus: true);
      case _Setup.week:
      case _Setup.month:
        await setStart(week: task == _Setup.week);
      case _Setup.accounts:
        await accountsPage();
      case _Setup.payments ||
          _Setup.voice ||
          _Setup.receipt ||
          _Setup.api ||
          _Setup.reminders:
        await visitSetting(task.page!);
      case _Setup.network:
        await networkSetup();
    }
  }

  void _pauseSetup(int days) {
    setPreference(
      _until,
      days <= 0
          ? days
          : DateTime.now().add(Duration(days: days)).millisecondsSinceEpoch,
    );
  }
}
