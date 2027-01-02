import 'book.dart';
import 'services.dart';

enum SetupGroup {
  ledger('记账'),
  period('账期'),
  capture('辅助记账'),
  services('提醒与服务');

  const SetupGroup(this.title);
  final String title;
}

// Keep persisted names stable. Looking at a feature is not consent to use it.
enum SetupTask {
  budget(SetupGroup.ledger, '预算'),
  accounts(SetupGroup.ledger, '账户管理'),
  week(SetupGroup.period, '每周起始日'),
  month(SetupGroup.period, '月报起始日'),
  payments.link(SetupGroup.capture, SettingPage.payments),
  voice.link(SetupGroup.capture, SettingPage.speech),
  receipt.link(SetupGroup.capture, SettingPage.receipt),
  api.link(SetupGroup.services, SettingPage.assistant),
  reminders.link(SetupGroup.services, SettingPage.reminders),
  network(SetupGroup.services, '联网选项');

  const SetupTask(this.group, this._label) : page = null;
  const SetupTask.link(this.group, this.page) : _label = null;

  final SetupGroup group;
  final SettingPage? page;
  final String? _label;

  String get label => page?.title ?? _label!;
  bool get enabled => page?.enabled ?? true;
  String get confirmed => 'setup.confirmed.$name';

  // Reviewing a default and skipping it both dismiss only the reminder.
  // Never use this flag to infer configuration, permissions or consent.
  String get skip => 'setup.skip.$name';

  static SetupTask? forPage(SettingPage page) {
    for (final task in values) {
      if (task.page == page) return task;
    }
    return null;
  }
}

enum SetupPause {
  snoozed('已暂缓'),
  dismissed('不再提醒');

  const SetupPause(this.label);
  final String label;
}

/// Pure business rules for the setup checklist, pause window and prior
/// network-choice detection. Persisted keys and legacy defaults stay stable.
abstract final class SetupPolicy {
  static const resumeKey = 'setup.resume';
  static const networkSeenKey = 'setup.network.seen';
  static const brandAskedKey = 'brandAsked';
  static const autoBrandKey = 'autoBrand';

  // A welcome screen dismissed offline is also a decision. Offer the
  // old network sheet only to books that have never seen a choice.
  static bool hasNetworkDecision(Json prefs) =>
      prefs[networkSeenKey] == true ||
      prefs[brandAskedKey] == true ||
      prefs.containsKey(autoBrandKey) ||
      Online.values.any((item) => prefs.containsKey(item.key));

  static bool isSkipped(Json prefs, SetupTask task) => prefs[task.skip] == true;

  static bool isConfigured(
    SetupTask task,
    LedgerBook book,
    Json prefs, {
    bool paymentConfigured = false,
  }) =>
      prefs[task.confirmed] == true ||
      switch (task) {
        SetupTask.budget => book.budget > 0 || book.weekBudget > 0,
        SetupTask.week => book.weekStart != 1,
        SetupTask.month => book.statementDay != 1,
        SetupTask.accounts => book.accounts.isNotEmpty,
        SetupTask.payments => paymentConfigured,
        SetupTask.voice =>
          prefs['speechCleanup'] != null || prefs['speechProvider'] != null,
        SetupTask.receipt => prefs.containsKey('receiptCleanup'),
        SetupTask.api =>
          prefs.containsKey('respondOnline') &&
              (prefs['respondOnline'] == true || prefs.containsKey('provider')),
        SetupTask.reminders => prefs.containsKey('bill.enabled'),
        SetupTask.network => hasNetworkDecision(prefs),
      };

  // The sample ledger must not affect the personal ledger's checklist.
  static Iterable<SetupTask> available(LedgerBook book) => book.demo
      ? const <SetupTask>[]
      : SetupTask.values.where((task) => task.enabled);

  static Iterable<SetupTask> pending(
    LedgerBook book,
    Json prefs, {
    bool paymentConfigured = false,
  }) => available(book).where(
    (task) =>
        !isSkipped(prefs, task) &&
        !isConfigured(task, book, prefs, paymentConfigured: paymentConfigured),
  );

  static SetupPause? pauseState(Json prefs, {DateTime? now}) {
    final value = prefs[resumeKey];
    if (value == -1) return SetupPause.dismissed;
    if (value is int &&
        value > (now ?? DateTime.now()).millisecondsSinceEpoch) {
      return SetupPause.snoozed;
    }
    return null;
  }

  static String? pauseLabel(Json prefs, {DateTime? now}) =>
      pauseState(prefs, now: now)?.label;

  static int pauseUntil(int days, {DateTime? now}) => days <= 0
      ? days
      : (now ?? DateTime.now())
            .add(Duration(days: days))
            .millisecondsSinceEpoch;

  // Muting removes the reminder everywhere without hiding the actual choices
  // from a user who opens Setup directly via Search.
  static Iterable<SetupTask> reminders(
    LedgerBook book,
    Json prefs, {
    bool paymentConfigured = false,
    DateTime? now,
  }) => pauseState(prefs, now: now) == null
      ? pending(book, prefs, paymentConfigured: paymentConfigured)
      : const <SetupTask>[];

  static List<SetupTask> changedSkips(
    Json prefs,
    Iterable<SetupTask> tasks,
    bool skipped,
  ) {
    final seen = <SetupTask>{};
    return [
      for (final task in tasks)
        if (seen.add(task) && isSkipped(prefs, task) != skipped) task,
    ];
  }

  static String budgetLabel(LedgerBook book) =>
      book.budget > 0 && book.weekBudget > 0
      ? '周、月'
      : book.weekBudget > 0
      ? '每周'
      : book.budget > 0
      ? '每月'
      : '未设置';
}
