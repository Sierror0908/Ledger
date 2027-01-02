import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/main.dart'
    show BrandCache, Overview, device, ledgerLocales;
import 'package:ledger/services.dart';
import 'package:ledger/setup_policy.dart';
import 'package:ledger/storage.dart';
import 'package:material_ui/material_ui.dart' hide Flow;

import 'bills_test.dart' show by, hit, pop;

class _SetupLibrary extends Library {
  _SetupLibrary({Json? initialPrefs}) : super(Directory('.')) {
    sample = LedgerBook.blank(demo: true);
    personal = LedgerBook.blank();
    demo = false;
    preferences['summaryFirst'] = true;
    preferences['pool'] = false;
    if (initialPrefs != null) preferences.addAll(initialPrefs);
  }

  final writes = <bool>[];
  final queue = <Completer<bool>>[];
  WriteStage? nextFailure;
  bool throwNext = false;

  Completer<bool> enqueue() {
    final wait = Completer<bool>();
    queue.add(wait);
    return wait;
  }

  @override
  Future<bool> save({bool prefsOnly = false}) {
    writes.add(prefsOnly);
    if (throwNext) {
      throwNext = false;
      return Future<bool>.error(const FileSystemException('disk full'));
    }
    final wait = queue.isNotEmpty ? queue.removeAt(0) : null;
    final failure = nextFailure;
    nextFailure = null;
    if (wait != null) {
      return wait.future.then((ok) {
        failed = !ok;
        failedStage = ok ? null : failure;
        return ok;
      });
    }
    if (failure != null) {
      failed = true;
      failedStage = failure;
      return Future.value(false);
    }
    failed = false;
    failedStage = null;
    return Future.value(true);
  }
}

class _PlatformCalls {
  final privacy = <bool>[];
  final widgets = <Object?>[];
  final reminders = <Object?>[];

  void clearSyncs() {
    widgets.clear();
    reminders.clear();
  }
}

Widget? _cachedTabChild(WidgetTester t, int index) {
  final tab = find.byKey(ValueKey('classic-tab-$index'), skipOffstage: false);
  final slide = find
      .descendant(
        of: tab,
        skipOffstage: false,
        matching: find.byType(SlideTransition, skipOffstage: false),
      )
      .first;
  return t.widget<SlideTransition>(slide).child;
}

Json _onlyPending(Set<SetupTask> active) => {
  for (final task in SetupTask.values)
    if (!active.contains(task)) task.skip: true,
};

Future<(_SetupLibrary, _PlatformCalls, ValueNotifier<WriteStage?>)> _bootSetup(
  WidgetTester t, {
  Json? initialPrefs,
  bool withAccount = false,
}) async {
  final store = _SetupLibrary(initialPrefs: initialPrefs);
  if (withAccount) {
    store.personal.accounts.add(Account('card', '储蓄卡', 10000));
    store.personal.add(
      Entry(0, '09:30', '早餐', 1800, Kind.food, account: 'card'),
    );
  }
  final calls = _PlatformCalls();
  final status = ValueNotifier<WriteStage?>(null);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(device, (call) async {
    switch (call.method) {
      case 'privacy':
        calls.privacy.add(call.arguments as bool);
      case 'syncWidgets':
        calls.widgets.add(call.arguments);
      case 'reminders':
        calls.reminders.add(call.arguments);
      case 'serviceToken':
      case 'semanticReady':
        return false;
    }
    return null;
  });

  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(380, 810);
  t.platformDispatcher.textScaleFactorTestValue = 1;
  final cache = BrandCache(
    store.preferences,
    () async => null,
    () async => false,
  );
  addTearDown(() {
    messenger.setMockMethodCallHandler(device, null);
    status.dispose();
    cache.dispose();
    t.view.reset();
    t.platformDispatcher.clearAllTestValues();
  });

  await t.pumpWidget(
    MaterialApp(
      locale: ledgerLocales.first,
      supportedLocales: ledgerLocales,
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      key: UniqueKey(),
      theme: ThemeData.light(),
      home: Overview(
        library: store,
        writeStatus: status,
        brands: cache,
        classic: true,
        restart: () {},
        mode: ThemeMode.system,
        changeMode: (_) {},
      ),
    ),
  );
  await t.pumpAndSettle();
  return (store, calls, status);
}

void main() {
  setUp(() => setBookDay(sampleDay));

  group('SetupPolicy pure rules', () {
    test('task catalog preserves order, groups, SettingPage links, labels and persisted keys', () {
      expect(SetupGroup.values.map((g) => (g.name, g.title)).toList(), const [
        ('ledger', '记账'),
        ('period', '账期'),
        ('capture', '辅助记账'),
        ('services', '提醒与服务'),
      ]);

      expect(SetupTask.values, const [
        SetupTask.budget,
        SetupTask.accounts,
        SetupTask.week,
        SetupTask.month,
        SetupTask.payments,
        SetupTask.voice,
        SetupTask.receipt,
        SetupTask.api,
        SetupTask.reminders,
        SetupTask.network,
      ]);

      expect(SetupTask.values.map((t) => t.group).toList(), const [
        SetupGroup.ledger,
        SetupGroup.ledger,
        SetupGroup.period,
        SetupGroup.period,
        SetupGroup.capture,
        SetupGroup.capture,
        SetupGroup.capture,
        SetupGroup.services,
        SetupGroup.services,
        SetupGroup.services,
      ]);

      expect(SetupTask.budget.label, '预算');
      expect(SetupTask.accounts.label, '账户管理');
      expect(SetupTask.week.label, '每周起始日');
      expect(SetupTask.month.label, '月报起始日');
      expect(SetupTask.payments.label, SettingPage.payments.title);
      expect(SetupTask.voice.label, SettingPage.speech.title);
      expect(SetupTask.receipt.label, SettingPage.receipt.title);
      expect(SetupTask.api.label, SettingPage.assistant.title);
      expect(SetupTask.reminders.label, SettingPage.reminders.title);
      expect(SetupTask.network.label, '联网选项');

      expect(SetupTask.forPage(SettingPage.payments), SetupTask.payments);
      expect(SetupTask.forPage(SettingPage.speech), SetupTask.voice);
      expect(SetupTask.forPage(SettingPage.receipt), SetupTask.receipt);
      expect(SetupTask.forPage(SettingPage.assistant), SetupTask.api);
      expect(SetupTask.forPage(SettingPage.reminders), SetupTask.reminders);
      expect(SetupTask.forPage(SettingPage.setup), isNull);
      expect(SetupTask.forPage(SettingPage.network), isNull);

      for (final task in SetupTask.values) {
        expect(task.confirmed, 'setup.confirmed.${task.name}');
        expect(task.skip, 'setup.skip.${task.name}');
        expect(task.enabled, task.page?.enabled ?? true);
      }
      expect(SetupTask.payments.enabled, paymentCaptureEnabled);
      expect(SetupPolicy.resumeKey, 'setup.resume');
      expect(SetupPolicy.networkSeenKey, 'setup.network.seen');
    });

    test('demo book yields no tasks while personal book lists enabled tasks in order', () {
      final demo = LedgerBook.blank(demo: true);
      final personal = LedgerBook.blank();
      final prefs = <String, dynamic>{};

      expect(SetupPolicy.available(demo), isEmpty);
      expect(SetupPolicy.pending(demo, prefs), isEmpty);
      expect(SetupPolicy.reminders(demo, prefs), isEmpty);

      final expected = [
        SetupTask.budget,
        SetupTask.accounts,
        SetupTask.week,
        SetupTask.month,
        if (paymentCaptureEnabled) SetupTask.payments,
        SetupTask.voice,
        SetupTask.receipt,
        SetupTask.api,
        SetupTask.reminders,
        SetupTask.network,
      ];
      expect(SetupPolicy.available(personal).toList(), expected);
      expect(SetupPolicy.pending(personal, prefs).toList(), expected);
      expect(SetupPolicy.reminders(personal, prefs).toList(), expected);
      expect(prefs, isEmpty);
    });

    test('configured rules match book fields, preference keys, payment flag and confirmations', () {
      final blank = LedgerBook.blank();
      for (final task in SetupTask.values) {
        expect(
          SetupPolicy.isConfigured(task, blank, const {}),
          isFalse,
          reason: task.name,
        );
        expect(
          SetupPolicy.isConfigured(task, blank, {task.confirmed: true}),
          isTrue,
          reason: task.confirmed,
        );
        expect(
          SetupPolicy.isConfigured(task, blank, {task.confirmed: false}),
          isFalse,
          reason: '${task.confirmed}=false',
        );
      }

      // Budget & budgetLabel
      expect(SetupPolicy.budgetLabel(blank), '未设置');
      final monthly = LedgerBook.blank()..budget = 120000;
      expect(
        SetupPolicy.isConfigured(SetupTask.budget, monthly, const {}),
        isTrue,
      );
      expect(SetupPolicy.budgetLabel(monthly), '每月');
      final weekly = LedgerBook.blank()..weekBudget = 30000;
      expect(
        SetupPolicy.isConfigured(SetupTask.budget, weekly, const {}),
        isTrue,
      );
      expect(SetupPolicy.budgetLabel(weekly), '每周');
      final both = LedgerBook.blank()
        ..budget = 120000
        ..weekBudget = 30000;
      expect(SetupPolicy.budgetLabel(both), '周、月');

      // Accounts, week start, statement day
      final withAccount = LedgerBook.blank()
        ..accounts.add(Account('wallet', '现金', 5000));
      expect(
        SetupPolicy.isConfigured(SetupTask.accounts, withAccount, const {}),
        isTrue,
      );
      final sundayWeek = LedgerBook.blank()..weekStart = 7;
      expect(
        SetupPolicy.isConfigured(SetupTask.week, sundayWeek, const {}),
        isTrue,
      );
      final midMonth = LedgerBook.blank()..statementDay = 15;
      expect(
        SetupPolicy.isConfigured(SetupTask.month, midMonth, const {}),
        isTrue,
      );

      // Payments depends on runtime flag or explicit confirmation
      expect(
        SetupPolicy.isConfigured(
          SetupTask.payments,
          blank,
          const {},
          paymentConfigured: true,
        ),
        isTrue,
      );

      // Voice requires non-null speechCleanup or speechProvider
      expect(
        SetupPolicy.isConfigured(SetupTask.voice, blank, {
          'speechCleanup': null,
          'speechProvider': null,
        }),
        isFalse,
      );
      expect(
        SetupPolicy.isConfigured(SetupTask.voice, blank, {'speechCleanup': ''}),
        isTrue,
      );
      expect(
        SetupPolicy.isConfigured(SetupTask.voice, blank, {
          'speechProvider': '',
        }),
        isTrue,
      );

      // Receipt and reminders check key presence even when disabled/null
      expect(
        SetupPolicy.isConfigured(SetupTask.receipt, blank, {
          'receiptCleanup': null,
        }),
        isTrue,
      );
      expect(
        SetupPolicy.isConfigured(SetupTask.receipt, blank, {
          'receiptCleanup': 'basic',
        }),
        isTrue,
      );
      expect(
        SetupPolicy.isConfigured(SetupTask.reminders, blank, {
          'bill.enabled': false,
        }),
        isTrue,
      );

      // API requires respondOnline key with either true or provider key
      expect(
        SetupPolicy.isConfigured(SetupTask.api, blank, {
          'provider': 'deepseek',
        }),
        isFalse,
      );
      expect(
        SetupPolicy.isConfigured(SetupTask.api, blank, {
          'respondOnline': false,
        }),
        isFalse,
      );
      expect(
        SetupPolicy.isConfigured(SetupTask.api, blank, {'respondOnline': true}),
        isTrue,
      );
      expect(
        SetupPolicy.isConfigured(SetupTask.api, blank, {
          'respondOnline': false,
          'provider': 'deepseek',
        }),
        isTrue,
      );
    });

    test('first-install and prior network decisions cover seen, brandAsked, autoBrand and Online keys', () {
      final blank = LedgerBook.blank();
      expect(SetupPolicy.hasNetworkDecision(const {}), isFalse);
      expect(
        SetupPolicy.hasNetworkDecision({'setup.network.seen': false}),
        isFalse,
      );
      expect(SetupPolicy.hasNetworkDecision({'brandAsked': false}), isFalse);

      for (final prefs in [
        {'setup.network.seen': true},
        {'brandAsked': true},
        {'autoBrand': false},
        {'autoBrand': true},
        for (final item in Online.values) {item.key: false},
      ]) {
        expect(SetupPolicy.hasNetworkDecision(prefs), isTrue, reason: '$prefs');
        expect(
          SetupPolicy.isConfigured(SetupTask.network, blank, prefs),
          isTrue,
          reason: '$prefs',
        );
      }

      // Legacy confirmed key still satisfies isConfigured for network
      expect(
        SetupPolicy.isConfigured(SetupTask.network, blank, {
          'setup.confirmed.network': true,
        }),
        isTrue,
      );
    });

    test('pause window handles 7-day snooze, exact expiration boundary, permanent dismiss and malformed values', () {
      final now = DateTime(2026, 12, 29, 10, 0);
      final book = LedgerBook.blank();
      final prefs = <String, dynamic>{
        'setup.skip.theme': true,
        'setup.skip.budget': true,
      };

      final sevenDays = SetupPolicy.pauseUntil(7, now: now);
      expect(
        sevenDays,
        now.add(const Duration(days: 7)).millisecondsSinceEpoch,
      );
      prefs[SetupPolicy.resumeKey] = sevenDays;

      expect(SetupPolicy.pauseState(prefs, now: now), SetupPause.snoozed);
      expect(SetupPolicy.pauseLabel(prefs, now: now), '已暂缓');
      expect(SetupPolicy.reminders(book, prefs, now: now), isEmpty);
      expect(
        SetupPolicy.pending(book, prefs),
        isNot(contains(SetupTask.budget)),
      );
      expect(SetupPolicy.pending(book, prefs), contains(SetupTask.accounts));

      // 1 ms before expiry is still snoozed; exact boundary expires.
      final beforeExpiry = DateTime.fromMillisecondsSinceEpoch(sevenDays - 1);
      final atExpiry = DateTime.fromMillisecondsSinceEpoch(sevenDays);
      expect(
        SetupPolicy.pauseState(prefs, now: beforeExpiry),
        SetupPause.snoozed,
      );
      expect(SetupPolicy.pauseState(prefs, now: atExpiry), isNull);
      expect(SetupPolicy.pauseLabel(prefs, now: atExpiry), isNull);
      expect(
        SetupPolicy.reminders(book, prefs, now: atExpiry),
        contains(SetupTask.accounts),
      );
      expect(
        SetupPolicy.reminders(book, prefs, now: atExpiry),
        isNot(contains(SetupTask.budget)),
      );

      // Permanent dismiss and explicit resume.
      expect(SetupPolicy.pauseUntil(-1, now: now), -1);
      prefs[SetupPolicy.resumeKey] = -1;
      expect(SetupPolicy.pauseState(prefs, now: now), SetupPause.dismissed);
      expect(SetupPolicy.pauseLabel(prefs, now: now), '不再提醒');
      expect(SetupPolicy.reminders(book, prefs, now: now), isEmpty);

      expect(SetupPolicy.pauseUntil(0, now: now), 0);
      prefs[SetupPolicy.resumeKey] = 0;
      expect(SetupPolicy.pauseState(prefs, now: now), isNull);
      expect(
        SetupPolicy.reminders(book, prefs, now: now),
        contains(SetupTask.accounts),
      );

      // Malformed or legacy unexpected values never lock reminders permanently.
      for (final bad in const ['later', true, -2]) {
        expect(
          SetupPolicy.pauseState({SetupPolicy.resumeKey: bad}, now: now),
          isNull,
          reason: '$bad',
        );
      }
      // Unrelated legacy skip keys remain untouched.
      expect(prefs['setup.skip.theme'], isTrue);
    });

    test('changedSkips deduplicates tasks and skips no-op updates', () {
      final prefs = <String, dynamic>{SetupTask.budget.skip: true};
      expect(
        SetupPolicy.changedSkips(prefs, const [
          SetupTask.budget,
          SetupTask.accounts,
          SetupTask.accounts,
        ], true),
        const [SetupTask.accounts],
      );
      expect(
        SetupPolicy.changedSkips(prefs, const [
          SetupTask.accounts,
          SetupTask.budget,
          SetupTask.budget,
        ], false),
        const [SetupTask.budget],
      );
    });
  });

  group('Setup preference persistence and refresh scope', () {
    testWidgets(
      'ignoring and pausing on tab 0 persists settings only without platform sync, keeps cached tabs and hides overview card',
      (t) async {
        final (store, calls, _) = await _bootSetup(
          t,
          initialPrefs: _onlyPending({SetupTask.budget, SetupTask.week}),
          withAccount: true,
        );
        final dynamic owner = t.state(
          find.byType(Overview, skipOffstage: false),
        );

        // Prime Report and Wallet tabs so we can verify they are not evicted.
        owner.navigate(3);
        await t.pumpAndSettle();
        owner.navigate(4);
        await t.pumpAndSettle();
        owner.navigate(0);
        await t.pumpAndSettle();

        final reportChild = _cachedTabChild(t, 3);
        final walletChild = _cachedTabChild(t, 4);
        expect(reportChild, isNotNull);
        expect(walletChild, isNotNull);
        expect(by('setup-list'), findsOneWidget);

        store.writes.clear();
        calls.clearSyncs();
        final epoch = owner.viewEpoch;
        final revision = store.book.revision;

        // Ignore one group on tab 0.
        await hit(t, by('setup-list'));
        await hit(t, by('setup-ignore-ledger'));
        expect(store.preferences[SetupTask.budget.skip], isTrue);
        expect(store.writes, [true]);
        expect(calls.widgets, isEmpty);
        expect(calls.reminders, isEmpty);
        expect(calls.privacy, [false]);
        expect(owner.viewEpoch, epoch);
        expect(store.book.revision, revision);
        expect(_cachedTabChild(t, 3), same(reportChild));
        expect(_cachedTabChild(t, 4), same(walletChild));

        // Snooze remaining tasks for 7 days on tab 0.
        await hit(t, by('setup-snooze'));
        expect(store.writes, [true, true]);
        expect(calls.widgets, isEmpty);
        expect(calls.reminders, isEmpty);
        expect(owner.viewEpoch, epoch);
        expect(_cachedTabChild(t, 3), same(reportChild));
        expect(_cachedTabChild(t, 4), same(walletChild));

        await pop(t);
        expect(by('setup-list'), findsNothing);
        expect(t.takeException(), isNull);
      },
    );

    testWidgets(
      'ignoring or pausing setup while on another tab still hides the home setup card on return',
      (t) async {
        final (store, calls, _) = await _bootSetup(
          t,
          initialPrefs: _onlyPending({SetupTask.budget, SetupTask.week}),
          withAccount: true,
        );
        final dynamic owner = t.state(
          find.byType(Overview, skipOffstage: false),
        );

        expect(by('setup-list'), findsOneWidget);
        // Keep the checklist open over a different tab. The search shortcut
        // exists only on Home, which is the cached tab under test.
        await hit(t, by('setup-list'));
        owner.navigate(3);
        await t.pumpAndSettle();
        expect(owner.tab, 3);

        store.writes.clear();
        calls.clearSyncs();

        await hit(t, by('setup-ignore-ledger'));
        await hit(t, by('setup-snooze'));
        expect(store.writes, [true, true]);
        expect(calls.widgets, isEmpty);
        expect(calls.reminders, isEmpty);

        await pop(t);
        owner.navigate(0);
        await t.pumpAndSettle();
        expect(by('setup-list'), findsNothing);
        expect(t.takeException(), isNull);
      },
    );

    testWidgets(
      'failed skip and pause keep valid choices and remain retryable across settings, backup and throw failures',
      (t) async {
        final (store, calls, status) = await _bootSetup(
          t,
          initialPrefs: _onlyPending({SetupTask.budget, SetupTask.week}),
          withAccount: true,
        );
        final dynamic owner = t.state(
          find.byType(Overview, skipOffstage: false),
        );
        store.writes.clear();
        calls.clearSyncs();

        await hit(t, by('setup-list'));

        // Settings write failure: choice stays in prefs, retry banner/status activates.
        store.nextFailure = WriteStage.settings;
        await hit(t, by('setup-ignore-ledger'));
        expect(store.preferences[SetupTask.budget.skip], isTrue);
        expect(owner.diskIssue, isTrue);
        expect(status.value, WriteStage.settings);
        expect(calls.widgets, isEmpty);
        expect(calls.reminders, isEmpty);

        // User retries persistence: commits and clears diskIssue without losing skip.
        expect(await owner.persist(), isTrue);
        await t.pumpAndSettle();
        expect(owner.diskIssue, isFalse);
        expect(status.value, isNull);
        expect(store.preferences[SetupTask.budget.skip], isTrue);

        // Backup failure after preferences commit: snooze value stays intact.
        store.writes.clear();
        calls.clearSyncs();
        store.nextFailure = WriteStage.backup;
        await hit(t, by('setup-snooze'));
        final snoozedUntil = store.preferences[SetupPolicy.resumeKey];
        expect(snoozedUntil, isA<int>());
        expect(snoozedUntil, greaterThan(0));
        expect(owner.diskIssue, isTrue);
        expect(status.value, WriteStage.backup);
        expect(calls.widgets, isEmpty);
        expect(calls.reminders, isEmpty);

        // Resume then dismiss with thrown I/O error: still retryable and choice kept.
        await hit(t, by('setup-resume'));
        expect(owner.diskIssue, isFalse);
        store.throwNext = true;
        await hit(t, by('setup-dismiss'));
        expect(store.preferences[SetupPolicy.resumeKey], -1);
        expect(owner.diskIssue, isTrue);
        expect(status.value, WriteStage.book);

        expect(await owner.persist(), isTrue);
        await t.pumpAndSettle();
        expect(owner.diskIssue, isFalse);
        expect(status.value, isNull);
        expect(store.preferences[SetupPolicy.resumeKey], -1);
        expect(t.takeException(), isNull);
      },
    );

    testWidgets(
      'concurrent full book save and setup skip does not swallow platform sync',
      (t) async {
        final (store, calls, _) = await _bootSetup(
          t,
          initialPrefs: _onlyPending({SetupTask.budget}),
          withAccount: true,
        );
        final dynamic owner = t.state(
          find.byType(Overview, skipOffstage: false),
        );
        await hit(t, by('setup-list'));
        store.writes.clear();
        calls.clearSyncs();

        final fullWrite = store.enqueue();
        final skipWrite = store.enqueue();
        store.personal.add(
          Entry(0, '12:10', '午饭', 2600, Kind.food, account: 'card'),
        );
        final saving = owner.persist();
        await hit(t, by('setup-ignore-ledger'));
        expect(store.writes, [false, true]);

        fullWrite.complete(true);
        await t.pump();
        skipWrite.complete(true);
        await t.pumpAndSettle();

        expect(await saving, isTrue);
        expect(store.preferences[SetupTask.budget.skip], isTrue);
        expect(calls.widgets, isNotEmpty);
        expect(calls.reminders, isNotEmpty);
        expect(t.takeException(), isNull);
      },
    );
  });
}
