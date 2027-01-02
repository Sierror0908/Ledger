import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/main.dart' show Overview;
import 'package:material_ui/material_ui.dart' hide Flow;

import 'bills_test.dart' show hit, by, pop;
import 'overview_test.dart' show boot;

void main() {
  setUp(() => setBookDay(sampleDay));
  test('30-day preview keeps unpaid expenses only, including today', () {
    final b = LedgerBook.blank();
    Entry bill(int day) => Entry(
      day,
      '10:00',
      '会员',
      990,
      Kind.music,
      id: 'plan-$day',
      flow: Flow.planned,
    );
    for (final day in [-1, 0, 29, 30]) {
      final e = bill(day);
      b.plans[e.id] = e;
    }
    b.plans['plan-1'] = bill(1).copy(paused: true);
    b.plans['plan-2'] = bill(2).copy(plannedFlow: Flow.income);
    expect(b.recurringDebits.map((e) => e.day), [0, 29]);
    expect(b.records, isEmpty);
  });

  test(
    'weekly charges, original price and withdrawal share one projection',
    () {
      final b = LedgerBook.blank()
        ..accounts.add(Account('a', '主卡', 888800))
        ..accounts.add(Account('b', '备用', 0));
      final bill = b.add(
        const Entry(
          0,
          '08:35',
          '周刊',
          4500,
          Kind.music,
          unit: 'JPY',
          nativeAmount: 1000,
          account: 'a',
          flow: Flow.planned,
          settleCny: true,
          repeat: Repeat.weekly,
        ),
      );
      b.add(
        const Entry(
          1,
          '10:00',
          '电话',
          990,
          Kind.cloud,
          account: 'a',
          flow: Flow.planned,
        ),
      );
      b.add(
        const Entry(
          2,
          '10:00',
          '转账',
          888,
          Kind.home,
          account: 'a',
          to: 'b',
          flow: Flow.planned,
          plannedFlow: Flow.transfer,
        ),
      );
      expect(b.debitPreview.totals, {'JPY': 5000, 'CNY': 990});
      expect(b.recurringDebits.map((e) => e.day), [0, 1, 7, 14, 21, 28]);
      final receipt = b.confirm(b.nextDue(bill)!, settledFen: 4560)!;
      expect(b.debitPreview.totals, {'JPY': 4000, 'CNY': 990});
      b.withdraw(receipt);
      expect(b.debitPreview.totals, {'JPY': 5000, 'CNY': 990});
    },
  );

  testWidgets('home keeps a single add or manage action for non-debit plans', (
    t,
  ) async {
    await boot(t, classic: true);
    final dynamic owner = t.state(find.byType(Overview));
    final b = LedgerBook.blank();
    owner.change(() => owner.book = b);
    await t.pumpAndSettle();
    await hit(t, by('drawer-grip'));
    final heading = by('home-recurring');
    Finder link(String text) =>
        find.descendant(of: heading, matching: find.text(text));
    await hit(t, link('添加'));
    await hit(t, find.text('周期收入'));
    expect(find.text('新增周期收入'), findsOneWidget);
    await pop(t);
    await pop(t);
    owner.change(() {
      b.add(
        const Entry(
          1,
          '10:00',
          '工资',
          990,
          Kind.pay,
          account: '',
          flow: Flow.planned,
          plannedFlow: Flow.income,
        ),
      );
    });
    await t.pumpAndSettle();
    expect(link('管理'), findsOneWidget);
    await hit(t, link('周期账单'));
    expect(find.text('工资'), findsOneWidget);
    expect(by('bill-debits-30'), findsNothing);
  });

  for (final hide in [true, false]) {
    testWidgets('preview lists each occurrence at large text, masked=$hide', (
      t,
    ) async {
      await boot(
        t,
        classic: true,
        night: hide,
        size: const Size(370, 810),
        scale: 2,
      );
      final dynamic owner = t.state(find.byType(Overview));
      final b = LedgerBook.blank();
      b.add(
        const Entry(
          0,
          '10:00',
          '很长的摄影计划（家庭版会员自动续费）',
          12345,
          Kind.cloud,
          account: '',
          flow: Flow.planned,
          repeat: Repeat.weekly,
        ),
      );
      owner.change(() {
        owner.book = b;
        owner.hidden = hide;
      });
      await t.pumpAndSettle();
      await hit(t, by('dock-search'));
      await hit(t, by('action-周期账单'));
      await hit(t, by('bill-debits-30'));
      expect(find.text('按原币汇总'), findsOneWidget);
      expect(
        find.text(cash(61725, 'CNY')),
        hide ? findsNothing : findsOneWidget,
      );
      expect(find.text(cash(12345, 'CNY')), hide ? findsNothing : findsWidgets);
      final last = by('preview-${b.recurringDebits.last.occurrenceKey}');
      await t.scrollUntilVisible(
        last,
        220,
        scrollable: find.byType(Scrollable).last,
      );
      expect(last, findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }
}
