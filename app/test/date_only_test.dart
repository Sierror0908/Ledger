import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/main.dart' show Overview, device;
import 'package:ledger/statement_export.dart';
import 'package:ledger/storage.dart';
import 'package:material_ui/material_ui.dart' hide Flow;

import 'bills_test.dart' show by, hit, pop;
import 'posting_test.dart' show tap, press;
import 'setup_checklist_test.dart' show mount, onlyPending;

class _ControlledLibrary extends Library {
  _ControlledLibrary(LedgerBook personalBook, Json initialPrefs)
    : super(Directory('.')) {
    sample = LedgerBook.showcase();
    personal = personalBook;
    demo = false;
    preferences = initialPrefs;
  }

  Future<bool> Function({bool prefsOnly}) onSave = ({
    bool prefsOnly = false,
  }) async => true;

  @override
  Future<bool> save({bool prefsOnly = false}) => onSave(prefsOnly: prefsOnly);
}

void main() {
  setUp(() => setBookDay(sampleDay));
  const purchase = Entry(-1, '', '通勤', 300, Kind.train, account: '');
  test(
    'civil day survives a backup and does not serialize as a true midnight',
    () async {
      final book = LedgerBook.blank();
      final plain = book.add(purchase);
      final midnight = book.add(purchase.copy(time: '00:00'));
      final restored = decodeBook(encodeBook(book));
      expect(restored.records[plain.id]!.time, isEmpty);
      expect(restored.records[midnight.id]!.time, '00:00');
      expect(restored.records[plain.id]!.dated('昨天'), '昨天');
      expect(restored.records[midnight.id]!.dated('昨天'), '昨天 00:00');
      expect(
        () => decodeEntry({...encodeEntry(plain), 'time': '11:20'}),
        throwsFormatException,
      );
      expect(
        () => book.add(purchase.copy(flow: Flow.planned)),
        throwsFormatException,
      );
      final csv = utf8.decode(
        await StatementExport(restored).encode(StatementFormat.csv),
      );
      expect(csv, contains(',,"支出","通勤",'));
      expect(csv, contains(',00:00,"支出","通勤",'));
      expect(
        await StatementExport(restored).encode(StatementFormat.excel),
        isNotEmpty,
      );
    },
  );
  test('no artificial midnight matches, no silent loss of repeat commutes', () {
    final book = LedgerBook.blank();
    final saved = book.add(purchase);
    final index = ReceiptIndex()..add(saved);
    expect(ReceiptMatch.find(book, purchase), isNull);
    final later = purchase.copy(time: '17:20');
    expect(index.match(book, later)?.reason, '同日 · 同额');
    expect(ReceiptMatch.find(book, later, cautious: true)?.entry.id, saved.id);
    expect(index.match(book, purchase.copy(day: -2, time: '23:59')), isNull);
    expect(index.match(book, purchase.copy(title: '其他')), isNull);
    final credit = book.refund(saved, 100, day: 0, time: '', account: '');
    expect(credit.dateOnly, isTrue);
    expect(decodeBook(encodeBook(book)).refunded(saved.id), 100);
  });
  testWidgets('settings exposes the date only toggle without a second page', (
    t,
  ) async {
    final prefs = <String, dynamic>{};
    await mount(t, LedgerBook.blank(), prefs);
    await hit(t, by('dock-search'));
    await t.enterText(by('global-query'), '全部设置');
    await t.pumpAndSettle();
    await hit(t, by('action-全部设置'));
    await hit(t, by('date-only-entries'));
    expect(prefs['dateOnlyEntries'], true);
    await hit(t, by('date-only-entries'));
    expect(prefs['dateOnlyEntries'], false);
  });
  for (final english in [false, true]) {
    testWidgets('date-only help has its own tap target · English=$english', (
      t,
    ) async {
      final prefs = <String, dynamic>{'dateOnlyEntries': english};
      await mount(t, LedgerBook.blank(), prefs, narrow: true, english: english);
      await hit(t, by('dock-search'));
      await t.enterText(by('global-query'), '全部设置');
      await t.pumpAndSettle();
      await hit(t, by('action-全部设置'));
      final row = by('date-only-entries');
      final help = by('date-only-help');
      final helpLabel = english ? 'About Date only' : '只记日期说明';
      final switchLabel = english ? 'Date only' : '只记日期';
      final switchControl = find.descendant(
        of: row,
        matching: find.byWidgetPredicate(
          (w) =>
              w is Semantics &&
              w.properties.label == switchLabel &&
              w.properties.toggled != null,
        ),
      );
      expect(find.descendant(of: row, matching: help), findsOneWidget);
      expect(switchControl, findsOneWidget);
      expect(t.getSize(help).shortestSide, greaterThanOrEqualTo(48));
      expect(t.getSize(switchControl).shortestSide, greaterThanOrEqualTo(48));
      expect(t.getRect(help).overlaps(t.getRect(switchControl)), isFalse);
      // Ledger uses material_ui's Tooltip, not flutter_test's Material type.
      final tooltip = find.ancestor(of: help, matching: find.byType(Tooltip));
      expect(t.widget<Tooltip>(tooltip).message, helpLabel);
      final helpNode = t.getSemantics(help);
      final switchNode = t.getSemantics(switchControl);
      expect(helpNode.label, helpLabel);
      expect(switchNode.label, switchLabel);
      expect(helpNode.id, isNot(switchNode.id));
      expect(helpNode.parent, isNot(switchNode));
      expect(switchNode.parent, isNot(helpNode));
      expect(t.widget<Semantics>(switchControl).properties.toggled, english);

      await hit(t, help);
      expect(
        find.textContaining(
          english
              ? 'When on, new entries only pick a date without a time.'
              : '开启后，记账只选日期，无需填写具体时间。',
        ),
        findsOneWidget,
      );
      expect(
        find.textContaining(english ? 'Existing entries' : '已有流水不变'),
        findsOneWidget,
      );
      expect(prefs['dateOnlyEntries'], english);
      await pop(t);
      await hit(t, find.descendant(of: row, matching: find.text(switchLabel)));
      expect(prefs['dateOnlyEntries'], !english);
      expect(t.widget<Semantics>(switchControl).properties.toggled, !english);
      expect(t.takeException(), isNull);
    });
  }

  for (final english in [false, true]) {
    testWidgets(
      'date-only search guides choice without flipping switch · English=$english',
      (t) async {
        final book = LedgerBook.blank();
        final prefs = <String, dynamic>{};
        await mount(t, book, prefs, dark: english, english: english);
        await hit(t, by('dock-search'));
        await t.enterText(by('global-query'), english ? 'Date only' : '只记日期');
        await t.pumpAndSettle();
        await hit(t, by('action-只记日期'));
        expect(find.text(english ? 'Entry time' : '记账时间'), findsOneWidget);
        expect(prefs['dateOnlyEntries'], isNull);
        await pop(t);
        expect(prefs['dateOnlyEntries'], isNull);
        await hit(t, by('dock-search'));
        await t.enterText(by('global-query'), english ? 'Date only' : '只记日期');
        await t.pumpAndSettle();
        await hit(t, by('action-只记日期'));
        await hit(t, find.text(english ? 'Date only' : '只记日期'));
        expect(prefs['dateOnlyEntries'], isTrue);
        expect(book.records, isEmpty);
        expect(t.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'date-only switch pending keeps track, isolates row, and rolls back on save failure',
    (t) async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(device, (call) async => null);
      addTearDown(() => messenger.setMockMethodCallHandler(device, null));
      final book = LedgerBook.blank();
      final prefs = onlyPending({});
      final lib = _ControlledLibrary(book, prefs);
      await mount(
        t,
        lib.book,
        lib.preferences,
        narrow: true,
        dark: true,
        english: true,
        library: lib,
      );
      await hit(t, by('dock-search'));
      await t.enterText(by('global-query'), '全部设置');
      await t.pumpAndSettle();
      await hit(t, by('action-全部设置'));

      final row = by('date-only-entries');
      final help = by('date-only-help');
      final cleanup = by('speech-settings');
      final templates = by('manage-quick-templates');
      final track = find.descendant(
        of: row,
        matching: find.byType(AnimatedContainer),
      );
      final beforeTrack = t.getRect(track);
      final beforeCleanup = t.getRect(cleanup);
      final beforeTemplates = t.getRect(templates);

      final pendingSave = Completer<bool>();
      lib.onSave = ({bool prefsOnly = false}) => pendingSave.future;
      await t.tap(find.descendant(of: row, matching: find.text('Date only')));
      await t.pump();
      expect(
        find.descendant(
          of: row,
          matching: find.byType(CircularProgressIndicator),
        ),
        findsOneWidget,
      );
      expect(t.getRect(track), beforeTrack);
      expect(
        find.descendant(
          of: row,
          matching: find.byIcon(Icons.calendar_today_outlined),
        ),
        findsOneWidget,
      );
      expect(help.hitTestable(), findsOneWidget);
      expect(
        find.descendant(
          of: cleanup,
          matching: find.byType(CircularProgressIndicator),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: templates,
          matching: find.byType(CircularProgressIndicator),
        ),
        findsNothing,
      );
      expect(t.getRect(cleanup), beforeCleanup);
      expect(t.getRect(templates), beforeTemplates);

      lib.failedStage = WriteStage.settings;
      pendingSave.complete(false);
      await t.pumpAndSettle();
      expect(prefs['dateOnlyEntries'], isNull);
      expect(
        find.descendant(
          of: row,
          matching: find.byType(CircularProgressIndicator),
        ),
        findsNothing,
      );
      expect(find.text('Could not save. Try again.'), findsOneWidget);
      await hit(t, find.text('Could not save. Try again.'));

      lib.failedStage = null;
      lib.onSave = ({bool prefsOnly = false}) async => true;
      await hit(t, find.descendant(of: row, matching: find.text('Date only')));
      expect(prefs['dateOnlyEntries'], isTrue);
      await pop(t);
      await hit(t, by('action-全部设置'));
      final reopenedSwitch = find.descendant(
        of: by('date-only-entries'),
        matching: find.byWidgetPredicate(
          (w) =>
              w is Semantics &&
              w.properties.label == 'Date only' &&
              w.properties.toggled != null,
        ),
      );
      expect(t.widget<Semantics>(reopenedSwitch).properties.toggled, isTrue);
      expect(prefs['dateOnlyEntries'], isTrue);
      expect(book.records, isEmpty);
      expect(t.takeException(), isNull);
    },
  );
  Future<void> openEntry(WidgetTester t) async {
    await hit(t, by('dock-search'));
    await t.enterText(by('global-query'), '记支出');
    await t.pumpAndSettle();
    await hit(t, by('action-记支出'));
  }

  for (final timed in [false, true]) {
    testWidgets('date-first keypad and per-entry override, timed=$timed', (
      t,
    ) async {
      final book = LedgerBook.blank();
      await mount(t, book, {'dateOnlyEntries': true}, narrow: !timed);
      await openEntry(t);
      await press(t, '18');
      await tap(t, const Key('entry-date'));
      expect(by('date-clock'), findsNothing);
      await tap(t, const Key('date-keypad'));
      expect(by('date-field-3'), findsNothing);
      await tap(t, const Key('date-keypad'));
      await tap(t, const Key('date-shortcut-1'));
      if (timed) {
        await tap(t, const Key('date-precision'));
        expect(by('date-clock'), findsOneWidget);
        await tap(t, const Key('date-keypad'));
        for (final n in '0743'.split('')) {
          await tap(t, Key('date-key-$n'));
        }
      }
      await tap(t, const Key('date-confirm'));
      await tap(t, const Key('key-完成'));
      expect(book.records.values.single.day, -1);
      expect(book.records.values.single.time, timed ? '07:43' : '');
      expect(t.takeException(), isNull);
    });
  }
  testWidgets('scheduling from a date-only entry keeps a real due clock', (
    t,
  ) async {
    await mount(t, LedgerBook.blank(), {'dateOnlyEntries': true});
    final dynamic owner = t.state(find.byType(Overview));
    final LedgerBook book = owner.book;
    await openEntry(t);
    await press(t, '22');
    await tap(t, const Key('entry-date'));
    await tap(t, const Key('entry-plan'));
    await tap(t, const Key('date-repeat-monthly'));
    expect(by('date-clock'), findsOneWidget);
    await tap(t, const Key('date-confirm'));
    await tap(t, const Key('key-保存计划'));
    expect(book.plans.values.single.time, matches(RegExp(r'^\d\d:\d\d$')));
  });
}
