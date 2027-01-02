import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/main.dart' show Overview, device;
import 'package:ledger/storage.dart';
import 'package:material_ui/material_ui.dart' hide Flow;

import 'bills_test.dart' show by, hit;
import 'setup_checklist_test.dart' show mount;

class _DatePreferenceLibrary extends Library {
  _DatePreferenceLibrary({bool? initialDateOnly}) : super(Directory('.')) {
    sample = LedgerBook.blank(demo: true);
    personal = LedgerBook.blank();
    preferences['pool'] = false;
    if (initialDateOnly != null) {
      preferences['dateOnlyEntries'] = initialDateOnly;
    }
  }

  final writes = <(bool, bool?)>[];
  Completer<bool>? pending;
  WriteStage? nextFailure;

  @override
  Future<bool> save({bool prefsOnly = false}) {
    failedStage = null;
    writes.add((prefsOnly, preferences['dateOnlyEntries'] as bool?));
    final wait = pending;
    pending = null;
    final failure = nextFailure;
    nextFailure = null;
    if (wait != null) {
      return wait.future.then((ok) {
        if (!ok) failedStage = failure ?? WriteStage.settings;
        return ok;
      });
    }
    if (failure != null) {
      failedStage = failure;
      return Future.value(false);
    }
    return Future.value(true);
  }
}

Finder _dateOnlyToggle() => find.descendant(
  of: by('date-only-entries'),
  matching: find.byWidgetPredicate(
    (w) => w is Semantics && w.properties.toggled != null,
  ),
);

Semantics _toggleSemantics(WidgetTester t) =>
    t.widget<Semantics>(_dateOnlyToggle());

void main() {
  setUp(() => setBookDay(sampleDay));

  Future<_DatePreferenceLibrary> open(
    WidgetTester t, {
    bool? initialDateOnly,
  }) async {
    final store = _DatePreferenceLibrary(initialDateOnly: initialDateOnly);
    final channel =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    channel.setMockMethodCallHandler(device, (_) async => null);
    addTearDown(() => channel.setMockMethodCallHandler(device, null));
    await mount(t, store.book, store.preferences, library: store);
    await hit(t, by('dock-search'));
    await t.enterText(by('global-query'), '全部设置');
    await t.pumpAndSettle();
    await hit(t, by('action-全部设置'));
    store.writes.clear();
    return store;
  }

  testWidgets(
    'date only switch holds position while busy, rolls back on first failure, and retries locally',
    (t) async {
      final store = await open(t);
      final dynamic owner = t.state(find.byType(Overview, skipOffstage: false));
      final epoch = owner.viewEpoch;
      final sibling = t.widget(by('book-settings'));
      final toggle = _dateOnlyToggle();

      expect(_toggleSemantics(t).properties.toggled, isFalse);
      expect(_toggleSemantics(t).properties.enabled, isTrue);

      final first = store.pending = Completer<bool>();
      store.nextFailure = WriteStage.settings;
      await t.tap(toggle);
      await t.pump();

      expect(store.writes, [(true, true)]);
      expect(_toggleSemantics(t).properties.toggled, isFalse);
      expect(_toggleSemantics(t).properties.enabled, isFalse);
      expect(_toggleSemantics(t).properties.onTap, isNull);
      expect(t.widget(by('book-settings')), same(sibling));
      expect(owner.viewEpoch, epoch);

      await t.tap(toggle);
      await t.pump();
      expect(store.writes, hasLength(1));

      first.complete(false);
      await t.pumpAndSettle();

      expect(owner.dateOnlyEntries, isFalse);
      expect(store.preferences.containsKey('dateOnlyEntries'), isFalse);
      expect(owner.diskIssue, isTrue);
      expect(_toggleSemantics(t).properties.toggled, isFalse);
      expect(_toggleSemantics(t).properties.enabled, isTrue);
      expect(_toggleSemantics(t).properties.onTap, isNotNull);
      expect(t.widget(by('book-settings')), same(sibling));
      expect(owner.viewEpoch, epoch);
      expect(find.text('保存失败，请重试'), findsOneWidget);

      final retry = store.pending = Completer<bool>();
      await t.tap(toggle);
      await t.pump();

      expect(_toggleSemantics(t).properties.toggled, isFalse);
      expect(_toggleSemantics(t).properties.enabled, isFalse);
      expect(t.widget(by('book-settings')), same(sibling));

      retry.complete(true);
      await t.pumpAndSettle();

      expect(owner.dateOnlyEntries, isTrue);
      expect(store.preferences['dateOnlyEntries'], isTrue);
      expect(owner.diskIssue, isFalse);
      expect(_toggleSemantics(t).properties.toggled, isTrue);
      expect(_toggleSemantics(t).properties.enabled, isTrue);
      expect(t.widget(by('book-settings')), same(sibling));
      expect(owner.viewEpoch, epoch);
      expect(store.writes, [(true, true), (false, true)]);
    },
  );

  testWidgets('failed date only write restores an existing stored value', (
    t,
  ) async {
    final store = await open(t, initialDateOnly: true);
    final dynamic owner = t.state(find.byType(Overview, skipOffstage: false));
    final epoch = owner.viewEpoch;
    final sibling = t.widget(by('book-settings'));
    final toggle = _dateOnlyToggle();

    expect(_toggleSemantics(t).properties.toggled, isTrue);

    final write = store.pending = Completer<bool>();
    store.nextFailure = WriteStage.settings;
    await t.tap(toggle);
    await t.pump();

    expect(_toggleSemantics(t).properties.toggled, isTrue);
    expect(_toggleSemantics(t).properties.enabled, isFalse);
    expect(t.widget(by('book-settings')), same(sibling));

    write.complete(false);
    await t.pumpAndSettle();

    expect(owner.dateOnlyEntries, isTrue);
    expect(store.preferences.containsKey('dateOnlyEntries'), isTrue);
    expect(store.preferences['dateOnlyEntries'], isTrue);
    expect(_toggleSemantics(t).properties.toggled, isTrue);
    expect(_toggleSemantics(t).properties.enabled, isTrue);
    expect(t.widget(by('book-settings')), same(sibling));
    expect(owner.viewEpoch, epoch);
    expect(find.text('保存失败，请重试'), findsOneWidget);
  });

  testWidgets('backup-stage failure keeps the saved date only preference', (
    t,
  ) async {
    final store = await open(t);
    final dynamic owner = t.state(find.byType(Overview, skipOffstage: false));
    final epoch = owner.viewEpoch;
    final sibling = t.widget(by('book-settings'));
    final toggle = _dateOnlyToggle();

    final write = store.pending = Completer<bool>();
    store.nextFailure = WriteStage.backup;
    await t.tap(toggle);
    await t.pump();

    write.complete(false);
    await t.pumpAndSettle();

    expect(owner.dateOnlyEntries, isTrue);
    expect(store.preferences['dateOnlyEntries'], isTrue);
    expect(_toggleSemantics(t).properties.toggled, isTrue);
    expect(_toggleSemantics(t).properties.enabled, isTrue);
    expect(t.widget(by('book-settings')), same(sibling));
    expect(owner.viewEpoch, epoch);
    expect(find.text('保存失败，请重试'), findsNothing);
  });

  testWidgets(
    'leaving settings during a failing write rolls back without error',
    (t) async {
      final store = await open(t);
      final dynamic owner = t.state(find.byType(Overview, skipOffstage: false));
      final epoch = owner.viewEpoch;

      final write = store.pending = Completer<bool>();
      store.nextFailure = WriteStage.settings;
      await t.tap(_dateOnlyToggle());
      await t.pump();

      await t.binding.handlePopRoute();
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));

      write.complete(false);
      await t.pumpAndSettle();

      expect(owner.dateOnlyEntries, isFalse);
      expect(store.preferences.containsKey('dateOnlyEntries'), isFalse);
      expect(owner.viewEpoch, epoch);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('an older date preference failure cannot reverse a newer write', (
    t,
  ) async {
    final store = await open(t);
    final dynamic owner = t.state(find.byType(Overview, skipOffstage: false));
    final epoch = owner.viewEpoch;

    final first = store.pending = Completer<bool>();
    store.nextFailure = WriteStage.settings;
    await t.tap(_dateOnlyToggle());
    await t.pump();

    final second = store.pending = Completer<bool>();
    final later = owner.persist(settingsOnly: true) as Future<bool>;

    first.complete(false);
    second.complete(true);
    expect(await later, isTrue);
    await t.pumpAndSettle();

    expect(owner.dateOnlyEntries, isTrue);
    expect(store.preferences['dateOnlyEntries'], isTrue);
    expect(_toggleSemantics(t).properties.toggled, isTrue);
    expect(_toggleSemantics(t).properties.enabled, isTrue);
    expect(owner.viewEpoch, epoch);
    expect(find.text('保存失败，请重试'), findsNothing);
  });
}
