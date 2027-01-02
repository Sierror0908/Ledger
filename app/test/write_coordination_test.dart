import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/main.dart'
    show BrandCache, Overview, device, ledgerLocales;
import 'package:ledger/storage.dart';
import 'package:ledger/write_coordination.dart';
import 'package:material_ui/material_ui.dart' hide Flow;

class _QueuedWrite {
  _QueuedWrite(this.failure);
  final WriteStage? failure;
  final completer = Completer<bool>();
}

class _CoordinatedLibrary extends Library {
  _CoordinatedLibrary() : super(Directory('.')) {
    sample = LedgerBook.blank(demo: true);
    personal = LedgerBook.blank();
    preferences['pool'] = false;
  }

  final writes = <bool>[];
  final queue = <_QueuedWrite>[];

  Completer<bool> enqueue({WriteStage? failure}) {
    final item = _QueuedWrite(failure);
    queue.add(item);
    return item.completer;
  }

  @override
  Future<bool> save({bool prefsOnly = false}) {
    writes.add(prefsOnly);
    if (queue.isNotEmpty) {
      final next = queue.removeAt(0);
      return next.completer.future.then((ok) {
        failed = !ok;
        failedStage = ok ? null : next.failure;
        return ok;
      });
    }
    failed = false;
    failedStage = null;
    return Future.value(true);
  }
}

class _PlatformSyncs {
  final widgets = <Object?>[];
  final reminders = <Object?>[];

  void clear() {
    widgets.clear();
    reminders.clear();
  }
}

Future<(_CoordinatedLibrary, _PlatformSyncs, ValueNotifier<WriteStage?>)>
_bootOverview(WidgetTester t) async {
  final store = _CoordinatedLibrary();
  final calls = _PlatformSyncs();
  final status = ValueNotifier<WriteStage?>(null);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(device, (call) async {
    switch (call.method) {
      case 'syncWidgets':
        calls.widgets.add(call.arguments);
      case 'reminders':
        calls.reminders.add(call.arguments);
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
  store.writes.clear();
  calls.clear();
  return (store, calls, status);
}

void main() {
  setUp(() => setBookDay(sampleDay));

  group('WriteCoordinator', () {
    test(
      'tracks writeNumber, full/settings-only mode and sync eligibility',
      () {
        final writes = WriteCoordinator();
        final ledger = Object();

        expect(writes.writeNumber, 0);
        expect(writes.activeWrites, 0);

        final full = writes.begin(ledger: ledger);
        expect(writes.writeNumber, 1);
        expect(writes.activeWrites, 1);
        expect(full.request, 1);
        expect(full.full, isTrue);
        expect(full.prefsOnly, isFalse);
        expect(full.sync, isTrue);

        final fullResult = writes.finish(
          full,
          failure: null,
          mounted: true,
          currentLedger: ledger,
          libraryLedger: ledger,
          currentDiskIssue: false,
        );
        expect(writes.activeWrites, 0);
        expect(fullResult.diskIssue, isNull);
        expect(fullResult.syncPlatform, isTrue);

        final localPrefs = writes.begin(
          ledger: ledger,
          settingsOnly: true,
          sync: false,
        );
        expect(writes.writeNumber, 2);
        expect(localPrefs.full, isFalse);
        expect(localPrefs.prefsOnly, isTrue);
        expect(localPrefs.sync, isFalse);

        final localResult = writes.finish(
          localPrefs,
          failure: null,
          mounted: true,
          currentLedger: ledger,
          libraryLedger: ledger,
          currentDiskIssue: false,
        );
        expect(localResult.diskIssue, isNull);
        expect(localResult.syncPlatform, isFalse);

        final syncedPrefs = writes.begin(
          ledger: ledger,
          settingsOnly: true,
          sync: true,
        );
        expect(writes.writeNumber, 3);
        expect(syncedPrefs.prefsOnly, isTrue);
        expect(syncedPrefs.sync, isTrue);

        final syncedResult = writes.finish(
          syncedPrefs,
          failure: null,
          mounted: true,
          currentLedger: ledger,
          libraryLedger: ledger,
          currentDiskIssue: false,
        );
        expect(syncedResult.diskIssue, isNull);
        expect(syncedResult.syncPlatform, isTrue);
      },
    );

    test(
      'later settings-only success cannot mask an in-flight full book failure',
      () {
        for (final prefsSync in [false, true]) {
          final writes = WriteCoordinator();
          final ledger = Object();

          final full = writes.begin(ledger: ledger);
          final prefs = writes.begin(
            ledger: ledger,
            settingsOnly: true,
            sync: prefsSync,
          );
          expect(full.full, isTrue);
          expect(prefs.prefsOnly, isTrue);

          final fullOut = writes.finish(
            full,
            failure: WriteStage.book,
            mounted: true,
            currentLedger: ledger,
            libraryLedger: ledger,
            currentDiskIssue: false,
          );
          expect(
            fullOut.diskIssue,
            const DiskIssueUpdate.failed(WriteStage.book),
          );
          expect(fullOut.syncPlatform, isFalse);

          final prefsOut = writes.finish(
            prefs,
            failure: null,
            mounted: true,
            currentLedger: ledger,
            libraryLedger: ledger,
            currentDiskIssue: true,
          );
          expect(
            prefsOut.diskIssue,
            const DiskIssueUpdate.failed(WriteStage.book),
          );
          expect(prefsOut.syncPlatform, isFalse);
          expect(writes.unresolvedFailure, WriteStage.book);

          // A retry (or subsequent save while diskIssue is active) upgrades to
          // full and clears the failure once it reaches disk.
          final retry = writes.begin(
            ledger: ledger,
            settingsOnly: true,
            sync: false,
            diskIssue: true,
          );
          expect(retry.full, isTrue);
          final retryOut = writes.finish(
            retry,
            failure: null,
            mounted: true,
            currentLedger: ledger,
            libraryLedger: ledger,
            currentDiskIssue: true,
          );
          expect(retryOut.diskIssue, const DiskIssueUpdate.cleared());
          expect(retryOut.syncPlatform, isTrue);
          expect(writes.unresolvedFailure, isNull);
        }
      },
    );

    test('out-of-order settings-only success before full book failure still surfaces failure and blocks sync', () {
      final writes = WriteCoordinator();
      final ledger = Object();

      final full = writes.begin(ledger: ledger);
      final prefs = writes.begin(
        ledger: ledger,
        settingsOnly: true,
        sync: true,
      );

      final prefsOut = writes.finish(
        prefs,
        failure: null,
        mounted: true,
        currentLedger: ledger,
        libraryLedger: ledger,
        currentDiskIssue: false,
      );
      expect(prefsOut.diskIssue, isNull);
      expect(prefsOut.syncPlatform, isFalse);

      final fullOut = writes.finish(
        full,
        failure: WriteStage.book,
        mounted: true,
        currentLedger: ledger,
        libraryLedger: ledger,
        currentDiskIssue: false,
      );
      expect(fullOut.diskIssue, const DiskIssueUpdate.failed(WriteStage.book));
      expect(fullOut.syncPlatform, isFalse);
    });

    test(
      'concurrent settings failure does not downgrade a book failure stage',
      () {
        final writes = WriteCoordinator();
        final ledger = Object();

        final full = writes.begin(ledger: ledger);
        final prefs = writes.begin(
          ledger: ledger,
          settingsOnly: true,
          sync: false,
        );

        final fullOut = writes.finish(
          full,
          failure: WriteStage.book,
          mounted: true,
          currentLedger: ledger,
          libraryLedger: ledger,
          currentDiskIssue: false,
        );
        expect(
          fullOut.diskIssue,
          const DiskIssueUpdate.failed(WriteStage.book),
        );

        final prefsOut = writes.finish(
          prefs,
          failure: WriteStage.settings,
          mounted: true,
          currentLedger: ledger,
          libraryLedger: ledger,
          currentDiskIssue: true,
        );
        expect(
          prefsOut.diskIssue,
          const DiskIssueUpdate.failed(WriteStage.book),
        );
        expect(prefsOut.syncPlatform, isFalse);
      },
    );

    test('newer successful full write supersedes older failure without false report', () {
      // Out-of-order: newer full succeeds first, older full fails later.
      final outOfOrder = WriteCoordinator();
      final ledger = Object();
      final older = outOfOrder.begin(ledger: ledger);
      final newer = outOfOrder.begin(ledger: ledger);

      final newerOut = outOfOrder.finish(
        newer,
        failure: null,
        mounted: true,
        currentLedger: ledger,
        libraryLedger: ledger,
        currentDiskIssue: false,
      );
      expect(newerOut.diskIssue, isNull);
      expect(newerOut.syncPlatform, isFalse);

      final olderOut = outOfOrder.finish(
        older,
        failure: WriteStage.book,
        mounted: true,
        currentLedger: ledger,
        libraryLedger: ledger,
        currentDiskIssue: false,
      );
      expect(olderOut.diskIssue, isNull);
      expect(olderOut.syncPlatform, isTrue);
      expect(outOfOrder.unresolvedFailure, isNull);

      // In-order: older full fails while newer full is still running, then newer succeeds.
      final inOrder = WriteCoordinator();
      final first = inOrder.begin(ledger: ledger);
      final second = inOrder.begin(ledger: ledger);

      final firstOut = inOrder.finish(
        first,
        failure: WriteStage.book,
        mounted: true,
        currentLedger: ledger,
        libraryLedger: ledger,
        currentDiskIssue: false,
      );
      expect(firstOut.diskIssue, isNull);
      expect(firstOut.syncPlatform, isFalse);

      final secondOut = inOrder.finish(
        second,
        failure: null,
        mounted: true,
        currentLedger: ledger,
        libraryLedger: ledger,
        currentDiskIssue: false,
      );
      expect(secondOut.diskIssue, isNull);
      expect(secondOut.syncPlatform, isTrue);
      expect(inOrder.unresolvedFailure, isNull);
    });

    test('older success cannot publish platform sync or clear a newer write failure', () {
      final writes = WriteCoordinator();
      final ledger = Object();

      final older = writes.begin(ledger: ledger);
      final newer = writes.begin(ledger: ledger);

      final newerOut = writes.finish(
        newer,
        failure: WriteStage.book,
        mounted: true,
        currentLedger: ledger,
        libraryLedger: ledger,
        currentDiskIssue: false,
      );
      expect(newerOut.diskIssue, const DiskIssueUpdate.failed(WriteStage.book));
      expect(newerOut.syncPlatform, isFalse);

      final olderOut = writes.finish(
        older,
        failure: null,
        mounted: true,
        currentLedger: ledger,
        libraryLedger: ledger,
        currentDiskIssue: true,
      );
      expect(olderOut.diskIssue, const DiskIssueUpdate.failed(WriteStage.book));
      expect(olderOut.syncPlatform, isFalse);
    });

    test(
      'concurrent local feedback failure keeps earlier successful full sync',
      () {
        final writes = WriteCoordinator();
        final ledger = Object();

        final full = writes.begin(ledger: ledger);
        final feedback = writes.begin(
          ledger: ledger,
          settingsOnly: true,
          sync: false,
        );
        expect(feedback.prefsOnly, isTrue);

        final fullOut = writes.finish(
          full,
          failure: null,
          mounted: true,
          currentLedger: ledger,
          libraryLedger: ledger,
          currentDiskIssue: false,
        );
        expect(fullOut.diskIssue, isNull);
        expect(fullOut.syncPlatform, isFalse);

        final feedbackOut = writes.finish(
          feedback,
          failure: WriteStage.settings,
          mounted: true,
          currentLedger: ledger,
          libraryLedger: ledger,
          currentDiskIssue: false,
        );
        expect(
          feedbackOut.diskIssue,
          const DiskIssueUpdate.failed(WriteStage.settings),
        );
        expect(feedbackOut.syncPlatform, isTrue);
      },
    );

    test('unmounted and switched-ledger guards suppress stale UI, sync and notices', () {
      final writes = WriteCoordinator();
      final oldLedger = Object();
      final newLedger = Object();

      final unmountedTicket = writes.begin(ledger: oldLedger, hasPosted: true);
      final unmountedOut = writes.finish(
        unmountedTicket,
        failure: WriteStage.book,
        mounted: false,
        currentLedger: oldLedger,
        libraryLedger: oldLedger,
        currentDiskIssue: false,
      );
      expect(unmountedOut.diskIssue, isNull);
      expect(unmountedOut.syncPlatform, isFalse);
      expect(unmountedOut.notifyRecurring, isFalse);
      expect(unmountedOut.syncRemindersForPosted, isFalse);

      final switchedTicket = writes.begin(ledger: oldLedger, hasPosted: true);
      final switchedOut = writes.finish(
        switchedTicket,
        failure: WriteStage.book,
        mounted: true,
        currentLedger: newLedger,
        libraryLedger: oldLedger,
        currentDiskIssue: false,
      );
      expect(switchedOut.diskIssue, isNull);
      expect(switchedOut.syncPlatform, isFalse);
      expect(switchedOut.notifyRecurring, isFalse);
      expect(switchedOut.syncRemindersForPosted, isFalse);

      // A subsequent write on the new ledger starts clean.
      final fresh = writes.begin(
        ledger: newLedger,
        settingsOnly: true,
        sync: false,
      );
      expect(fresh.prefsOnly, isTrue);
      final freshOut = writes.finish(
        fresh,
        failure: null,
        mounted: true,
        currentLedger: newLedger,
        libraryLedger: newLedger,
        currentDiskIssue: false,
      );
      expect(freshOut.diskIssue, isNull);
      expect(freshOut.syncPlatform, isFalse);
    });

    test(
      'recurring notifications are claimed only on full writes and once',
      () {
        final writes = WriteCoordinator();
        final ledger = Object();

        final prefs = writes.begin(
          ledger: ledger,
          settingsOnly: true,
          sync: false,
          hasPosted: true,
        );
        expect(prefs.claimPosted, isFalse);
        final prefsOut = writes.finish(
          prefs,
          failure: null,
          mounted: true,
          currentLedger: ledger,
          libraryLedger: ledger,
          currentDiskIssue: false,
        );
        expect(prefsOut.notifyRecurring, isFalse);
        expect(prefsOut.syncRemindersForPosted, isFalse);

        final full = writes.begin(ledger: ledger, hasPosted: true);
        expect(full.claimPosted, isTrue);
        final fullOut = writes.finish(
          full,
          failure: WriteStage.backup,
          mounted: true,
          currentLedger: ledger,
          libraryLedger: ledger,
          currentDiskIssue: false,
        );
        expect(fullOut.notifyRecurring, isTrue);
        expect(fullOut.syncRemindersForPosted, isTrue);

        // Finishing the same ticket a second time is a safe no-op.
        final duplicate = writes.finish(
          full,
          failure: WriteStage.backup,
          mounted: true,
          currentLedger: ledger,
          libraryLedger: ledger,
          currentDiskIssue: true,
        );
        expect(duplicate.notifyRecurring, isFalse);
        expect(duplicate.syncRemindersForPosted, isFalse);
        expect(duplicate.syncPlatform, isFalse);
        expect(duplicate.diskIssue, isNull);
        expect(writes.activeWrites, 0);
      },
    );

    test('external failure cannot be cleared by an earlier settings save', () {
      final writes = WriteCoordinator();
      final ledger = Object();

      final prefs = writes.begin(
        ledger: ledger,
        settingsOnly: true,
        sync: false,
      );
      writes.recordFailure(ledger: ledger, stage: WriteStage.book);

      final prefsOut = writes.finish(
        prefs,
        failure: null,
        mounted: true,
        currentLedger: ledger,
        libraryLedger: ledger,
        currentDiskIssue: true,
      );
      expect(prefsOut.diskIssue, const DiskIssueUpdate.failed(WriteStage.book));
      expect(writes.unresolvedFailure, WriteStage.book);
    });
  });

  group('Overview write coordination', () {
    for (final prefsSync in [false, true]) {
      testWidgets(
        'settings-only success cannot hide in-flight full book failure · sync=$prefsSync',
        (t) async {
          final (store, calls, status) = await _bootOverview(t);
          final dynamic owner = t.state(find.byType(Overview));

          store.book.accounts.add(Account('card', '储蓄卡', 10000));
          store.book.add(
            Entry(0, '09:40', '早餐', 1600, Kind.food, account: 'card'),
          );
          final fullWait = store.enqueue(failure: WriteStage.book);
          final prefsWait = store.enqueue();

          final fullSaving = owner.persist() as Future<bool>;
          final prefsSaving = owner.persist(
            settingsOnly: true,
            sync: prefsSync,
          ) as Future<bool>;
          expect(owner.writeNumber, greaterThanOrEqualTo(2));
          expect(store.writes, [false, true]);

          fullWait.complete(false);
          await t.pump();
          expect(owner.diskIssue, isTrue);
          expect(status.value, WriteStage.book);

          prefsWait.complete(true);
          await t.pumpAndSettle();
          expect(await fullSaving, isFalse);
          expect(await prefsSaving, isTrue);
          expect(owner.diskIssue, isTrue);
          expect(status.value, WriteStage.book);
          expect(calls.widgets, isEmpty);
          expect(calls.reminders, isEmpty);

          // Retry persists the full ledger, clears the error banner and syncs.
          final retried = await (owner.persist() as Future<bool>);
          await t.pumpAndSettle();
          expect(retried, isTrue);
          expect(store.writes, [false, true, false]);
          expect(owner.diskIssue, isFalse);
          expect(status.value, isNull);
          expect(calls.widgets, hasLength(1));
          expect(calls.reminders, hasLength(1));
        },
      );
    }

    testWidgets(
      'older full write failing after a newer full write succeeds does not raise diskIssue',
      (t) async {
        final (store, calls, status) = await _bootOverview(t);
        final dynamic owner = t.state(find.byType(Overview));

        store.book.accounts.add(Account('card', '储蓄卡', 10000));
        store.book.add(
          Entry(0, '12:15', '午餐', 2400, Kind.food, account: 'card'),
        );
        final olderWait = store.enqueue(failure: WriteStage.book);
        final newerWait = store.enqueue();

        final olderSaving = owner.persist() as Future<bool>;
        final newerSaving = owner.persist() as Future<bool>;

        newerWait.complete(true);
        await t.pump();
        olderWait.complete(false);
        await t.pumpAndSettle();

        expect(await newerSaving, isTrue);
        expect(await olderSaving, isFalse);
        expect(owner.diskIssue, isFalse);
        expect(status.value, isNull);
        expect(calls.widgets, hasLength(1));
        expect(calls.reminders, hasLength(1));
      },
    );
  });
}
