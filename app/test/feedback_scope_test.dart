import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart' show SystemChannels;
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/main.dart' show Overview, device;
import 'package:ledger/storage.dart';
import 'package:material_ui/material_ui.dart' hide Flow;

import 'bills_test.dart' show by, hit, pop;
import 'recovery_test.dart' as recovery show personal;
import 'setup_checklist_test.dart' show mount;

class _FeedbackLibrary extends Library {
  _FeedbackLibrary({bool showcase = false}) : super(Directory('.')) {
    sample = showcase ? LedgerBook.showcase() : LedgerBook.blank(demo: true);
    personal = LedgerBook.blank();
    preferences['pool'] = false;
  }

  final writes = <(bool, bool?)>[];
  final queue = <Completer<bool>>[];
  Completer<bool>? pending;
  WriteStage? nextFailure;
  bool throwNext = false;

  Completer<bool> enqueue() {
    final wait = Completer<bool>();
    queue.add(wait);
    return wait;
  }

  @override
  Future<bool> save({bool prefsOnly = false}) {
    writes.add((prefsOnly, preferences['haptics'] as bool?));
    if (throwNext) {
      throwNext = false;
      return Future<bool>.error(const FileSystemException('disk full'));
    }
    final wait = queue.isNotEmpty
        ? queue.removeAt(0)
        : () {
            final single = pending;
            pending = null;
            return single;
          }();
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
  final haptics = <Object?>[];

  void clearSyncs() {
    widgets.clear();
    reminders.clear();
    haptics.clear();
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

void main() {
  setUp(() => setBookDay(sampleDay));

  Future<(_FeedbackLibrary, _PlatformCalls)> bootFeedback(
    WidgetTester t, {
    bool showcase = false,
  }) async {
    final store = _FeedbackLibrary(showcase: showcase);
    final calls = _PlatformCalls();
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
      }
      return null;
    });
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') {
        calls.haptics.add(call.arguments);
      }
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(device, null);
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    });
    await mount(t, store.book, store.preferences, library: store);
    return (store, calls);
  }

  Future<void> openGestureSettings(WidgetTester t) async {
    await hit(t, by('dock-search'));
    await t.enterText(by('global-query'), '手势与反馈');
    await t.pumpAndSettle();
    await hit(t, by('action-手势与反馈'));
  }

  Future<(_FeedbackLibrary, _PlatformCalls)> open(
    WidgetTester t, {
    bool showcase = false,
  }) async {
    final (store, calls) = await bootFeedback(t, showcase: showcase);
    await openGestureSettings(t);
    store.writes.clear();
    calls.clearSyncs();
    return (store, calls);
  }

  testWidgets(
    'a preference save that really re-saves the book clears its failure',
    (t) async {
      final dir = await t.runAsync(
        () => Directory.systemTemp.createTemp('ledger-write-scope-'),
      );
      final tmp = dir!;
      addTearDown(() => tmp.delete(recursive: true));
      final library = (await t.runAsync(() => recovery.personal(tmp)))!;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final synced = <String>[];
      messenger.setMockMethodCallHandler(device, (call) async {
        synced.add(call.method);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(device, null));
      await mount(t, library.book, library.preferences, library: library);
      await t.pumpAndSettle();
      final dynamic owner = t.state(find.byType(Overview, skipOffstage: false));
      synced.clear();
      await t.runAsync(() async {
        final book = library.book;
        book.accounts.add(Account('retry', '储蓄卡', 12000));
        book.add(Entry(0, '09:00', '咖啡', 1500, Kind.food, account: 'retry'));
        book.merchants['商户'] = 'unknown-category';
        final failed = owner.persist();
        book.merchants['商户'] = 'food';
        library.preferences['haptics'] = false;
        final recovered = owner.persist(settingsOnly: true, sync: false);
        expect(await failed, isFalse);
        expect(await recovered, isTrue);
        await library.flush();
        final reopened = await recovery.personal(tmp);
        expect(reopened.book.balance('retry'), 10500);
        expect(reopened.preferences['haptics'], isFalse);
      });
      await t.pumpAndSettle();
      expect(owner.diskIssue, isFalse);
      expect(synced, contains('reminders'));
    },
  );

  testWidgets(
    'a successful settings-only write cannot dismiss a failed book save',
    (t) async {
      final (store, calls) = await open(t);
      final dynamic owner = t.state(find.byType(Overview, skipOffstage: false));
      final ledger = store.enqueue();
      store.nextFailure = WriteStage.book;
      final first = owner.persist();
      final setting = store.enqueue();
      await hit(t, find.text('震动反馈'));
      expect(store.writes.map((e) => e.$1), [false, true]);

      // This store only saves preferences for the second request. Its success
      // says nothing about the book until a retry has actually saved it.
      ledger.complete(false);
      await t.pump();
      setting.complete(true);
      await t.pumpAndSettle();
      expect(await first, isFalse);
      expect(owner.diskIssue, isTrue);
      expect(calls.widgets, isEmpty);
      expect(calls.reminders, isEmpty);

      final retry = owner.persist();
      await t.pumpAndSettle();
      expect(await retry, isTrue);
      expect(store.writes.last.$1, isFalse);
      expect(owner.diskIssue, isFalse);
      expect(calls.reminders, isNotEmpty);
    },
  );

  testWidgets(
    'feedback saves only its own row and leaves cached tabs and privacy alone',
    (t) async {
      final (store, calls) = await bootFeedback(t, showcase: true);
      final dynamic owner = t.state(find.byType(Overview, skipOffstage: false));

      // Prime Report and Wallet tabs with non-default selections and scroll.
      owner.window.flow = Flow.income;
      owner.window.dimension = 1;
      owner.navigate(3);
      await t.pumpAndSettle();
      final reportController = owner.pages[3] as ScrollController;
      if (reportController.hasClients &&
          reportController.position.maxScrollExtent > 20) {
        reportController.jumpTo(20);
        await t.pumpAndSettle();
      }
      final reportOffset = reportController.hasClients
          ? reportController.offset
          : 0.0;

      final selectedCard = store.book.usable.first.id;
      owner.account = selectedCard;
      owner.navigate(4);
      await t.pumpAndSettle();

      owner.navigate(0);
      await t.pumpAndSettle();
      final reportChild = _cachedTabChild(t, 3);
      final walletChild = _cachedTabChild(t, 4);
      expect(reportChild, isNotNull);
      expect(walletChild, isNotNull);

      await openGestureSettings(t);
      store.writes.clear();
      calls.clearSyncs();

      final epoch = owner.viewEpoch;
      final revision = store.book.revision;
      final sibling = t.widget(by('search-hold-action'));
      expect(calls.privacy, [false]);

      await hit(t, find.text('震动反馈'));
      expect(owner.haptics, isFalse);
      expect(store.writes, [(true, false)]);
      expect(owner.viewEpoch, epoch);
      expect(store.book.revision, revision);
      expect(t.widget(by('search-hold-action')), same(sibling));
      expect(calls.privacy, [false]);
      expect(calls.widgets, isEmpty);
      expect(calls.reminders, isEmpty);
      expect(_cachedTabChild(t, 3), same(reportChild));
      expect(_cachedTabChild(t, 4), same(walletChild));
      expect(owner.window.flow, Flow.income);
      expect(owner.window.dimension, 1);
      expect(owner.account, selectedCard);
      if (reportController.hasClients) {
        expect(reportController.offset, reportOffset);
      }

      // Subsequent gestures are immediately silent once haptics is off.
      calls.haptics.clear();
      owner.tick();
      owner.press();
      owner.confirmHaptic();
      await t.pump();
      expect(calls.haptics, isEmpty);

      await hit(t, find.text('减弱动效'));
      expect(calls.privacy, [false]);
      // A motion preference does not change the desktop snapshot.
      expect(calls.widgets, isEmpty);
      expect(calls.reminders, isNotEmpty);

      calls.clearSyncs();
      owner.change(() => owner.hidden = true);
      await t.pumpAndSettle();
      expect(calls.privacy, [false, true]);
      expect(calls.widgets, isNotEmpty);
      expect(calls.reminders, isNotEmpty);
    },
  );

  for (final localFirst in [false, true]) {
    testWidgets(
      'failed latest book write cannot publish an earlier success · localFirst=$localFirst',
      (t) async {
        final (store, calls) = await open(t);
        final dynamic owner = t.state(
          find.byType(Overview, skipOffstage: false),
        );
        final old = store.enqueue();
        final latest = store.enqueue();
        if (localFirst) {
          await hit(t, find.text('震动反馈'));
        } else {
          unawaited(owner.persist() as Future<bool>);
        }
        store.book.accounts.add(Account('card', '储蓄卡', 10000));
        store.book.add(
          Entry(0, '10:15', '未保存', 2100, Kind.food, account: 'card'),
        );
        store.nextFailure = WriteStage.book;
        final saving = owner.persist();
        old.complete(true);
        await t.pump();
        expect(calls.widgets, isEmpty);
        expect(calls.reminders, isEmpty);
        latest.complete(false);
        await t.pumpAndSettle();
        expect(await saving, isFalse);
        expect(owner.diskIssue, isTrue);
        expect(calls.widgets, isEmpty);
        expect(calls.reminders, isEmpty);
        final retry = owner.persist();
        await t.pumpAndSettle();
        expect(await retry, isTrue);
        expect(owner.diskIssue, isFalse);
        expect(calls.widgets, hasLength(1));
        expect(calls.reminders, hasLength(1));
      },
    );
  }

  testWidgets('failed feedback write restores the untouched default', (
    t,
  ) async {
    final (store, _) = await open(t);
    final dynamic owner = t.state(find.byType(Overview, skipOffstage: false));
    final write = store.enqueue();
    store.nextFailure = WriteStage.settings;
    await hit(t, find.text('震动反馈'));
    expect(owner.haptics, isFalse);
    write.complete(false);
    await t.pumpAndSettle();
    expect(owner.haptics, isTrue);
    expect(store.preferences.containsKey('haptics'), isFalse);
    expect(owner.diskIssue, isTrue);
  });

  testWidgets('an older failure cannot reverse a newer feedback choice', (
    t,
  ) async {
    final (store, _) = await open(t);
    final dynamic owner = t.state(find.byType(Overview, skipOffstage: false));
    final first = store.enqueue();
    await hit(t, find.text('震动反馈'));
    await hit(t, find.text('震动反馈'));
    first.complete(false);
    await t.pumpAndSettle();
    expect(owner.haptics, isTrue);
    expect(store.preferences['haptics'], isTrue);
    expect(store.writes, [(true, false), (true, true)]);
  });

  testWidgets(
    'rapid double tap failing twice restores the last valid committed state',
    (t) async {
      final (store, _) = await open(t);
      final dynamic owner = t.state(find.byType(Overview, skipOffstage: false));
      final first = store.enqueue();
      final second = store.enqueue();
      await hit(t, find.text('震动反馈'));
      await hit(t, find.text('震动反馈'));
      first.complete(false);
      await t.pump();
      second.complete(false);
      await t.pumpAndSettle();
      expect(owner.haptics, isTrue);
      expect(store.preferences.containsKey('haptics'), isFalse);
      expect(owner.diskIssue, isTrue);
    },
  );

  testWidgets(
    'second rapid tap failing after first commits rolls back to first choice',
    (t) async {
      final (store, _) = await open(t);
      final dynamic owner = t.state(find.byType(Overview, skipOffstage: false));
      final first = store.enqueue();
      final second = store.enqueue();
      await hit(t, find.text('震动反馈'));
      await hit(t, find.text('震动反馈'));
      first.complete(true);
      await t.pump();
      second.complete(false);
      await t.pumpAndSettle();
      expect(owner.haptics, isFalse);
      expect(store.preferences['haptics'], isFalse);
      expect(owner.diskIssue, isTrue);
    },
  );

  testWidgets(
    'backup failure after preferences commit keeps the new feedback choice',
    (t) async {
      final (store, _) = await open(t);
      final dynamic owner = t.state(find.byType(Overview, skipOffstage: false));
      store.nextFailure = WriteStage.backup;
      await hit(t, find.text('震动反馈'));
      expect(owner.haptics, isFalse);
      expect(store.preferences['haptics'], isFalse);
      expect(owner.diskIssue, isTrue);

      // A subsequent throwing save must not misread the stale backup stage.
      store.throwNext = true;
      await hit(t, find.text('震动反馈'));
      expect(owner.haptics, isFalse);
      expect(store.preferences['haptics'], isFalse);
      expect(owner.diskIssue, isTrue);
    },
  );

  testWidgets(
    'leaving settings before write failure rolls back and preserves full save',
    (t) async {
      final (store, calls) = await open(t);
      final dynamic owner = t.state(find.byType(Overview, skipOffstage: false));
      final first = store.enqueue();
      store.nextFailure = WriteStage.settings;
      await hit(t, find.text('震动反馈'));
      expect(owner.haptics, isFalse);

      // Leave Gesture Settings before the pending write completes.
      await pop(t);
      first.complete(false);
      await t.pumpAndSettle();
      expect(owner.haptics, isTrue);
      expect(store.preferences.containsKey('haptics'), isFalse);
      expect(owner.diskIssue, isTrue);

      // Reopen Gesture Settings while diskIssue is true: toggling must not
      // downgrade the pending full write to prefsOnly.
      store.book.touch();
      await openGestureSettings(t);
      store.writes.clear();
      calls.clearSyncs();
      await hit(t, find.text('震动反馈'));
      expect(store.writes, [(false, false)]);
      expect(owner.haptics, isFalse);
      expect(owner.diskIssue, isFalse);
      expect(calls.widgets, isNotEmpty);
      expect(calls.reminders, isNotEmpty);
    },
  );

  testWidgets(
    'stale failure after switching ledger does not revert the new book',
    (t) async {
      final (store, _) = await open(t);
      final dynamic owner = t.state(find.byType(Overview, skipOffstage: false));
      final pending = store.enqueue();
      await hit(t, find.text('震动反馈'));
      expect(owner.haptics, isFalse);

      owner.book = store.personal;
      pending.complete(false);
      await t.pumpAndSettle();
      expect(owner.haptics, isFalse);
      expect(store.preferences['haptics'], isFalse);
    },
  );

  testWidgets(
    'concurrent feedback toggle does not swallow an earlier full platform sync',
    (t) async {
      final (store, calls) = await open(t);
      final dynamic owner = t.state(find.byType(Overview, skipOffstage: false));

      final firstFull = store.enqueue();
      final firstFeedback = store.enqueue();
      // Change the snapshot so widget de-duplication cannot hide a lost sync.
      store.book.accounts.add(Account('card', '储蓄卡', 12000));
      store.book.add(Entry(0, '10:35', '午餐', 1800, Kind.food, account: 'card'));
      final firstSave = owner.persist();
      await hit(t, find.text('震动反馈'));
      firstFull.complete(true);
      await t.pump();
      firstFeedback.complete(true);
      await t.pumpAndSettle();
      expect(await firstSave, isTrue);
      expect(owner.haptics, isFalse);
      expect(calls.widgets, isNotEmpty);
      expect(calls.reminders, isNotEmpty);

      calls.clearSyncs();
      final secondFull = store.enqueue();
      store.book.add(Entry(0, '12:35', '咖啡', 1200, Kind.food, account: 'card'));
      final secondSave = owner.persist();
      final secondFeedback = store.enqueue();
      store.nextFailure = WriteStage.settings;
      await hit(t, find.text('震动反馈'));
      secondFull.complete(true);
      await t.pump();
      secondFeedback.complete(false);
      await t.pumpAndSettle();
      expect(await secondSave, isTrue);
      expect(owner.haptics, isFalse);
      expect(store.preferences['haptics'], isFalse);
      expect(owner.diskIssue, isTrue);
      expect(calls.widgets, isNotEmpty);
      expect(calls.reminders, isNotEmpty);
    },
  );
}
