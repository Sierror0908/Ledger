import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/main.dart'
    show ClassicStatement, StatementTrace, Overview;
import 'package:ledger/period.dart';
import 'package:material_ui/material_ui.dart' hide Flow;

import 'book_test.dart' show basic, item;
import 'overview_test.dart' show boot;

StatementTrace _trace(LedgerBook book, DaySpan span) {
  final index = SpendingIndex(book.all);
  return StatementTrace(ClassicStatement(book, index, span), index.budgetOnly);
}

Finder _id(String key) => find.byKey(Key(key));
Future<void> _tap(WidgetTester t, String key) async {
  final target = _id(key).hitTestable();
  expect(target, findsOneWidget, reason: key);
  await t.tap(target);
  await t.pumpAndSettle();
}

void main() {
  setUp(() => setBookDay(DateTime(2027)));
  tearDown(() => setBookDay(sampleDay));

  test(
    'January has a full December guide and a separate same-day comparison',
    () {
      final book = basic();
      final month = book.rangeFor(Period.month);
      expect(month, const DaySpan(0, 30));
      book.add(item(3400, day: -20));
      book.add(item(2600, day: -1));
      final empty = _trace(book, month);
      expect(empty.hasActuals, isFalse);
      expect(empty.statement.prior, 0);
      expect(empty.canCompare, isFalse);
      expect(empty.statement.traceBudget, 12000);
      expect(empty.previousPeriod, const DaySpan(-31, -1));
      expect(empty.guide.length, 31);
      expect(empty.guide.first, (fraction: 0.0, total: 0));
      expect(empty.guide.last, (fraction: 1.0, total: 6000));
      book.add(item(1500, day: -31));
      book.add(item(1850));
      book.add(item(999, day: 2, flow: Flow.planned));
      book.add(item(700, day: 5));
      final current = _trace(book, month);
      final first = current.points.single;
      expect(current.statement.total, 2550);
      expect(first.bucket, const DaySpan(0, 0));
      expect((first.total, first.previous, first.delta), (1850, 1500, 350));
      expect(current.guide.last.total, 7500);
      expect(current.fraction(first.bucket.end), 0);
      expect(current.fraction(30), 1);
      expect(current.nearest(1), 0);
      expect(current.canCompare, isTrue);
      final year = _trace(book, book.rangeFor(Period.year));
      expect(year.points.single.total, 1850);
      expect(year.guide.length, lessThanOrEqualTo(92));
      expect(year.guide.last.total, 7500);
      expect(year.statement.traceBudget, isNull);
      final week = _trace(book, book.rangeFor(Period.week));
      expect(week.points.last.bucket.end, 0);
      expect(week.fraction(0), lessThan(1));
      expect(week.points.last.total, 4450);
    },
  );

  test('one day, leap month, custom range and upcoming month obey their own boundaries', () {
    final b = basic();
    b.add(item(222));
    final single = _trace(b, const DaySpan(0, 0));
    expect(single.fraction(0), .5);
    expect(single.points.single.total, 222);
    expect(single.guide, isEmpty);
    final cross = _trace(b, const DaySpan(-9, 4));
    expect(cross.points.length, 10);
    expect(cross.fraction(0), closeTo(9 / 13, .0001));
    expect(cross.nearest(3 / 13), 3);
    expect(cross.nearest(.99), 9);
    expect(cross.statement.traceBudget, isNull);
    final future = _trace(b, const DaySpan(31, 58));
    expect(future.points, isEmpty);
    expect(future.nearest(.5), isNull);
    expect(future.guide.single.total, 222);
    setBookDay(DateTime(2028, 3, 2));
    final leap = basic();
    leap.add(item(593, day: -2));
    final march = _trace(leap, leap.rangeFor(Period.month));
    expect(march.guide.length, 29);
    expect(march.guide.last, (fraction: 1.0, total: 593));
    expect(march.statement.prior, 0);
    expect(march.points.length, 2);
    final february = _trace(leap, leap.rangeFor(Period.month, shift: -1));
    expect(february.points.length, 29);
    expect(february.fraction(february.last), 1);
  });

  test(
    'a missing previous quote suppresses the guide, not known current postings',
    () {
      final b = basic();
      b.rates.remove('BTC');
      b.add(
        const Entry(
          -1,
          '09:00',
          '旧账',
          0,
          Kind.food,
          unit: 'BTC',
          nativeAmount: 1,
          account: '',
        ),
      );
      b.add(item(200, day: -20));
      b.add(item(305));
      final path = _trace(b, b.rangeFor(Period.month));
      expect(path.guide, isEmpty);
      expect(path.points.single.total, 305);
      expect(path.statement.traceBudget, 12000);
    },
  );

  testWidgets(
    'empty and first day charts keep their bounds and only inspect posted dates',
    (t) async {
      await boot(
        t,
        classic: true,
        size: const Size(320, 680),
        scale: 1.5,
        night: true,
      );
      final dynamic owner = t.state(find.byType(Overview));
      final b = basic()..add(item(3250, day: -14));
      owner.change(() {
        owner.book = b;
        owner.window.reset(0, 30, Flow.expense, preset: Period.month);
      });
      await t.pumpAndSettle();
      await _tap(t, 'tab-3');
      final chart = _id('report-trace');
      final size = t.getSize(chart);
      expect(_id('report-trace-empty'), findsOneWidget);
      expect(_id('report-trace-guide'), findsOneWidget);
      expect(_id('report-trace-budget'), findsOneWidget);
      expect(_id('classic-compare'), findsNothing);
      expect(_id('classic-measure-1'), findsNothing);
      await _tap(t, 'report-trace');
      expect(_id('report-date-detail'), findsNothing);
      owner.change(() => b.add(item(925)));
      await t.pumpAndSettle();
      expect(t.getSize(chart), size);
      expect(_id('report-trace-empty'), findsNothing);
      expect(_id('report-trace-guide'), findsOneWidget);
      expect(t.getSemantics(chart).value, contains('¥9.25'));
      await t.tapAt(t.getRect(chart).centerRight - const Offset(6, 0));
      await t.pumpAndSettle();
      expect(_id('report-date-detail'), findsOneWidget);
      expect(find.textContaining('1月1日 · 1 笔'), findsOneWidget);
      await _tap(t, 'report-date-detail');
      expect(find.text('午餐'), findsWidgets);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      owner.change(() => owner.hidden = true);
      await t.pumpAndSettle();
      expect(chart, findsNothing);
      expect(_id('report-trace-budget'), findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'a shortage keeps both account management and funding reachable',
    (t) async {
      setBookDay(sampleDay);
      await boot(t, classic: true, size: const Size(320, 660), scale: 1.6);
      await _tap(t, 'tab-4');
      expect(_id('wallet-manage'), findsNothing);
      final accounts = t.getRect(_id('wallet-accounts-status'));
      final gaps = t.getRect(_id('wallet-funding-gaps'));
      expect(accounts.overlaps(gaps), isFalse);
      expect(accounts.height, greaterThanOrEqualTo(48));
      expect(gaps.height, greaterThanOrEqualTo(48));
      await _tap(t, 'wallet-accounts-status');
      expect(find.text('账户管理'), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      final dynamic owner = t.state(find.byType(Overview));
      final cards = (owner.book as LedgerBook).usable;
      final amount = find.descendant(
        of: _id('wallet-funding-gaps'),
        matching: find.textContaining('缺 '),
      );
      owner.change(() {
        owner.prefs['film'] = true;
        owner.unveiled.addAll(cards.map((a) => a.id));
      });
      await t.pumpAndSettle();
      expect(amount, findsOneWidget);
      owner.change(
        () => owner.unveiled.removeWhere((String id) => id != cards.first.id),
        local: true,
      );
      await t.pumpAndSettle();
      expect(owner.unveiled, isNotEmpty);
      expect(amount, findsNothing);
      await _tap(t, 'wallet-funding-gaps');
      expect(find.text('账单缺口'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'account rows wrap names, retain signed native precision and refresh while open',
    (t) async {
      await boot(t, classic: true, size: const Size(320, 680), scale: 1.6);
      final dynamic owner = t.state(find.byType(Overview));
      final b = LedgerBook.blank();
      const name = '可反复核对的外币账户名称很长';
      b.accounts.addAll([
        Account(
          'a',
          name,
          -45678453123,
          unit: 'USD',
          tail: '7654',
          type: AccountType.credit,
        ),
        Account('b', '交通卡', 0, unit: 'JPY'),
        Account('c', '数字资产', 123456789, unit: 'BTC'),
        Account('d', '其他扣款', 333333, track: false, unit: 'CAD'),
        Account('e', '以前的银行卡', 57900, archived: true),
      ]);
      owner.change(() => owner.book = b);
      await t.pumpAndSettle();
      await _tap(t, 'tab-4');
      await _tap(t, 'wallet-accounts-status');
      Finder within(String account, String label) => find.descendant(
        of: _id('manage-account-$account'),
        matching: find.text(label),
      );
      final signed = within('a', cash(-45678453123, 'USD'));
      expect(within('a', 'USD'), findsOneWidget);
      expect(signed, findsOneWidget);
      expect(t.getRect(within('a', name)).overlaps(t.getRect(signed)), isFalse);
      expect(within('b', 'JP¥0'), findsOneWidget);
      expect(within('c', '1.23456789'), findsOneWidget);
      expect(within('d', '未跟踪'), findsOneWidget);
      expect(within('e', '¥579.00'), findsOneWidget);
      owner.change(() => b.correct('b', 300));
      await t.pumpAndSettle();
      expect(within('b', 'JP¥300'), findsOneWidget);
      owner.change(() => owner.hidden = true);
      await t.pumpAndSettle();
      expect(signed, findsNothing);
      expect(within('b', 'JP¥300'), findsNothing);
      expect(within('c', '1.23456789'), findsNothing);
      expect(within('d', '未跟踪'), findsOneWidget);
      expect(
        find.bySemanticsLabel(RegExp('456,784,531|1.23456789|JP¥300')),
        findsNothing,
      );
      // Long lists stay navigable even when the last row starts offscreen.
      final archived = _id('manage-account-e');
      await Scrollable.ensureVisible(t.element(archived), alignment: .5);
      await t.pumpAndSettle();
      await _tap(t, 'manage-account-e');
      expect(find.text('恢复账户'), findsOneWidget);
      expect(find.text('¥579.00'), findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'a revealed account in management reseals on background and remains private to readers',
    (t) async {
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await boot(t, classic: true);
      final dynamic owner = t.state(find.byType(Overview));
      final b = basic(95762, 48965);
      owner.change(() {
        owner.book = b;
        owner.prefs['film'] = true;
        owner.unveiled.add('a');
      });
      await t.pumpAndSettle();
      await _tap(t, 'tab-4');
      await _tap(t, 'wallet-accounts-status');
      expect(find.text('¥957.62'), findsOneWidget);
      expect(find.text('¥489.65'), findsNothing);
      expect(find.bySemanticsLabel(RegExp('A.*957.62')), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('B.*余额已隐藏')), findsOneWidget);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await t.pumpAndSettle();
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpAndSettle();
      expect(owner.unveiled, isEmpty);
      expect(find.text('¥957.62'), findsNothing);
      expect(find.bySemanticsLabel(RegExp('957.62|489.65')), findsNothing);
      expect(find.bySemanticsLabel(RegExp('A.*余额已隐藏')), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
}
