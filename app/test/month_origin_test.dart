import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/main.dart' show ClassicStatement, Overview;
import 'package:ledger/period.dart';
import 'package:ledger/storage.dart';
import 'package:material_ui/material_ui.dart' hide Flow;

import 'bills_test.dart' show by, hit;
import 'overview_test.dart' show boot;
import 'book_test.dart' show basic, item;

void main() {
  setUp(() => setBookDay(sampleDay));
  tearDown(() => setBookDay(sampleDay));
  for (final n in [1, 15, 28, 29, 30, 31]) {
    test(
      'F24 F30 opening on the $n stays contiguous over short months and new year',
      () {
        final book = basic()..statementDay = n;
        DateTime at(int month) {
          final end = DateTime(2023, month + 1, 0);
          return DateTime(2023, month, math.min(n, end.day));
        }

        for (int m = 1; m <= 36; m++) {
          final range = book.summaryMonth(DateTime(2023, m));
          expect(dateAt(range.start), at(m));
          expect(dateAt(range.end + 1), at(m + 1));
          expect(book.statement(range.start), range);
          expect(book.statement(range.end), range);
          expect(book.statement(range.start - 1, shift: 1), range);
          expect(book.statement(range.end + 1, shift: -1), range);
          final r = ClassicStatement(book, SpendingIndex(book.all), range);
          expect(r.period, Period.month);
          expect(r.shifted(1)!.start, range.end + 1);
          expect(r.shifted(-1)!.end, range.start - 1);
        }
        final reopened = Library.preview(Library.export(book));
        expect(reopened.statementDay, n);
        final d = jsonDecode(Library.export(book)) as Map;
        d['statementDay'] = 32;
        expect(() => Library.preview(jsonEncode(d)), throwsFormatException);
      },
    );
  }

  test('F24 F28 February opening date is counted exactly once without moving natural budgets', () {
    setBookDay(DateTime(2024, 2, 29));
    final b = basic()
      ..statementDay = 31
      ..budget = 72000;
    for (final (d, n) in [
      (-1, 2900),
      (0, 3100),
      (1, 700),
      (30, 4200),
      (31, 1280),
    ]) {
      b.add(item(n).copy(day: d));
    }
    final span = b.statement(0);
    expect(span, const DaySpan(0, 30));
    expect(dateAt(span.end), DateTime(2024, 3, 30));
    expect(b.spent(span), 8000);
    expect(b.budgetStatus().spent, 6000);
    expect(b.spent(b.statement(0, shift: -1)), 2900);
    expect(b.spent(b.statement(0, shift: 1)), 1280);
    final r = ClassicStatement(b, SpendingIndex(b.all), span);
    expect(r.paid, 8000);
    expect(r.bins.last.range, span);
  });

  testWidgets(
    'F30 compact grid selects 31, reopens on 31 and cancels without changing the anchored December statement',
    (t) async {
      await boot(t, classic: true, size: const Size(320, 568), scale: 1.7);
      final dynamic host = t.state(find.byType(Overview));
      final book = host.book as LedgerBook;
      final natural = book.budgetStatus().span;
      await hit(t, by('tab-4'));
      await hit(t, find.byIcon(Icons.settings_outlined).first);
      await hit(t, by('budget-settings'));
      await t.ensureVisible(find.text('月报起始日'));
      await hit(t, find.text('月报起始日'));
      await t.pumpAndSettle();
      await t.ensureVisible(by('month-origin-31'));
      await t.pumpAndSettle();
      await hit(t, by('month-origin-31'));
      expect(book.statementDay, 31);
      expect(dateAt(book.statement(0).start), DateTime(2026, 11, 30));
      expect(dateAt(book.statement(0).end), DateTime(2026, 12, 30));
      expect(host.window.span, book.statement(0));
      expect(book.budgetStatus().span, natural);
      await hit(t, find.text('月报起始日'));
      await t.pumpAndSettle();
      expect(by('month-origin-31'), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(book.statementDay, 31);
      expect(t.takeException(), isNull);
    },
  );
}
