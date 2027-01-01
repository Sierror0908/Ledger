import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/main.dart' show Overview;
import 'package:ledger/statement_export.dart';
import 'package:material_ui/material_ui.dart' hide Flow;

import 'bills_test.dart' show by, hit;
import 'posting_test.dart' show tap, press;
import 'setup_checklist_test.dart' show mount;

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
