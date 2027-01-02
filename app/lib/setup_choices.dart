part of 'main.dart';

typedef _SetupGroup = SetupGroup;
typedef _Setup = SetupTask;

extension _SetupGroupIcons on SetupGroup {
  IconData get icon => switch (this) {
    SetupGroup.ledger => LucideIcons.book_open,
    SetupGroup.period => LucideIcons.calendar_range,
    SetupGroup.capture => Icons.auto_awesome_outlined,
    SetupGroup.services => LucideIcons.globe,
  };
}

extension _SetupIcons on SetupTask {
  IconData get icon => switch (this) {
    SetupTask.budget => LucideIcons.target,
    SetupTask.accounts => Icons.credit_card_rounded,
    SetupTask.week => LucideIcons.calendar_range,
    SetupTask.month => LucideIcons.calendar_days,
    SetupTask.payments => Icons.receipt_long_outlined,
    SetupTask.voice => LucideIcons.mic,
    SetupTask.receipt => LucideIcons.image,
    SetupTask.api => LucideIcons.sparkles,
    SetupTask.reminders => LucideIcons.bell,
    SetupTask.network => LucideIcons.globe,
  };
}

extension _SetupChoices on _OverviewState {
  bool get _paymentSetupConfigured =>
      _hasPaymentSource && (_paymentNotifications || _paymentScreen);

  bool _configured(_Setup task) => SetupPolicy.isConfigured(
    task,
    book,
    prefs,
    paymentConfigured: _paymentSetupConfigured,
  );

  // The sample ledger must not affect the personal ledger's checklist.
  Iterable<_Setup> get _available => SetupPolicy.available(book);
  Iterable<_Setup> get _pending => SetupPolicy.pending(
    book,
    prefs,
    paymentConfigured: _paymentSetupConfigured,
  );

  // Reviewing and ignoring share the same reminder flag. Neither grants
  // permissions nor changes the underlying choices. Batch a whole group.
  void _setSetupSkipped(Iterable<_Setup> tasks, bool skipped) {
    if (!mounted) return;
    final changed = SetupPolicy.changedSkips(prefs, tasks, skipped);
    if (changed.isEmpty) return;
    change(() {
      for (final task in changed) {
        prefs[task.skip] = skipped;
      }
    }, local: tab == 0);
    unawaited(persist(settingsOnly: true, sync: false));
  }

  // Muting removes the reminder everywhere without hiding the actual choices
  // from a user who opens Setup directly via Search.
  Iterable<_Setup> get _setupReminders => SetupPolicy.reminders(
    book,
    prefs,
    paymentConfigured: _paymentSetupConfigured,
  );

  String _value(BuildContext ctx, _Setup s) => switch (s) {
    _Setup.budget => SetupPolicy.budgetLabel(book),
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

  String? get _pauseLabel => SetupPolicy.pauseLabel(prefs);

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
    if (!mounted) return;
    final next = SetupPolicy.pauseUntil(days);
    if (prefs[SetupPolicy.resumeKey] == next) {
      if (diskIssue) unawaited(persist(settingsOnly: true, sync: false));
      return;
    }
    change(() => prefs[SetupPolicy.resumeKey] = next, local: tab == 0);
    unawaited(persist(settingsOnly: true, sync: false));
  }
}
