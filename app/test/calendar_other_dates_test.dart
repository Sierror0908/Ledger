import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/period.dart' show stamp;
import 'package:material_ui/material_ui.dart' hide Flow;

import 'bills_test.dart' show hit, by, pop;
import 'book_test.dart' show basic;
import 'overview_test.dart' show boot;
import 'studio_harness.dart' show go, ownerOf;
import 'studio_sample.dart' show dateCell;

Finder get _link => by('calendar-other-dates');
Finder get _queue => by('calendar-other-list');
Finder _ticket(Entry due) => by('calendar-month-${due.id}-${due.day}');
Finder _inside(Finder parent, String label) =>
    find.descendant(of: parent, matching: find.text(label));

Future<void> _mount(
  WidgetTester tester,
  LedgerBook book, {
  bool small = false,
  bool reduced = false,
}) async {
  await boot(
    tester,
    classic: true,
    size: small ? const Size(320, 660) : const Size(390, 844),
    scale: small ? 1.5 : 1,
    night: small,
  );
  final owner = ownerOf(tester);
  owner.change(() {
    owner.book = book;
    owner.reduced = reduced;
  });
  await tester.pumpAndSettle();
  await go(tester, 1);
}

Future<void> _reveal(WidgetTester tester) async {
  if (_link.evaluate().isEmpty) {
    await tester.dragFrom(const Offset(162, 494), const Offset(0, -224));
    await tester.pumpAndSettle();
  }
  await Scrollable.ensureVisible(tester.element(_link), alignment: .58);
  await tester.pumpAndSettle();
  expect(_link.hitTestable(), findsOneWidget);
}

void main() {
  setUp(() => setBookDay(sampleDay));
  tearDown(() => setBookDay(sampleDay));

  testWidgets(
    'other dates open as joined tickets, confirm and undo only that occurrence',
    (t) async {
      final b = basic();
      final due = b.add(
        const Entry(
          1,
          '09:00',
          '月费',
          1750,
          Kind.cloud,
          account: 'a',
          flow: Flow.planned,
          repeat: Repeat.monthly,
        ),
      );
      b.add(
        const Entry(
          3,
          '16:50',
          '下月项目',
          1800,
          Kind.cloud,
          account: 'a',
          flow: Flow.planned,
        ),
      );
      await _mount(t, b);
      final owner = ownerOf(t);
      await _reveal(t);
      expect(t.getSize(_link).height, greaterThanOrEqualTo(48));
      expect(_inside(_link, '12月其他待办'), findsOneWidget);
      expect(_inside(_link, '1 笔'), findsOneWidget);
      expect(
        find.descendant(
          of: _link,
          matching: find.byIcon(Icons.chevron_right_rounded),
        ),
        findsOneWidget,
      );
      expect(_ticket(due), findsNothing);
      await t.tap(_link);
      await t.pump();
      await t.pump(const Duration(milliseconds: 65));
      final start = t.getTopLeft(_queue).dy;
      await t.pumpAndSettle();
      expect(start, greaterThan(t.getTopLeft(_queue).dy));
      expect(_inside(_queue, '下月项目'), findsNothing);
      expect(_inside(_ticket(due), '待扣'), findsOneWidget);
      final paint = find.descendant(
        of: _ticket(due),
        matching: find.byWidgetPredicate(
          (w) =>
              w is CustomPaint &&
              w.painter.runtimeType.toString() == '_CoupledPaper',
        ),
      );
      final dynamic paper = t.widget<CustomPaint>(paint).painter;
      expect(paper.attached, isTrue);
      expect(paper.split, isFalse);
      await hit(t, _ticket(due));
      await hit(t, by('confirm-due'));
      expect((b.balance('a'), b.records.length), (18250, 1));
      expect(b.linked.keys, contains(due.occurrenceKey));
      expect(find.text('撤销已扣'), findsOneWidget);
      await t.pump(const Duration(milliseconds: 450));
      await hit(t, by('confirm-due'));
      expect((b.balance('a'), b.records.length), (20000, 0));
      expect(b.linked, isEmpty);
      await pop(t);
      expect(_ticket(due).hitTestable(), findsOneWidget);
      expect((owner.calendar.day, owner.calendar.level), (0, 1));
      await hit(t, _ticket(due));
      await hit(t, by('confirm-due'));
      await pop(t);
      expect(by('calendar-other-empty'), findsOneWidget);
      expect(_ticket(due), findsNothing);
      await pop(t);
      expect(_link, findsNothing);
      expect((owner.calendar.day, owner.calendar.level), (0, 1));
      expect((b.balance('a'), b.records.length), (18250, 1));
      expect(b.nextDue(due)!.day, greaterThan(2));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'foreign and unpriced tickets preserve their units and redact while open on a narrow dark screen',
    (t) async {
      final book = basic()..rates['JPY'] = Quote(45000, stamp(today), '测试');
      book.rates.remove('USD');
      final yen = book.add(
        const Entry(
          1,
          '08:30',
          '日区订阅',
          4500,
          Kind.cloud,
          account: 'a',
          unit: 'JPY',
          nativeAmount: 1000,
          settleCny: true,
          flow: Flow.planned,
        ),
      );
      final dollar = book.add(
        const Entry(
          1,
          '14:30',
          '待收款',
          0,
          Kind.pay,
          account: '',
          unit: 'USD',
          nativeAmount: 1234,
          flow: Flow.planned,
          plannedFlow: Flow.income,
        ),
      );
      final transfer = book.add(
        const Entry(
          2,
          '11:30',
          '转入备用金',
          1800,
          Kind.food,
          account: 'a',
          to: 'b',
          flow: Flow.planned,
          plannedFlow: Flow.transfer,
        ),
      );
      await _mount(t, book, small: true, reduced: true);
      await _reveal(t);
      expect(_inside(_link, '3 笔'), findsOneWidget);
      await hit(t, _link);
      expect(_inside(_ticket(yen), 'JP¥1,000'), findsOneWidget);
      expect(_inside(_ticket(yen), '¥45.00'), findsOneWidget);
      expect(_inside(_ticket(dollar), r'+$12.34'), findsOneWidget);
      expect(_inside(_ticket(dollar), '未折合'), findsOneWidget);
      expect(_inside(_ticket(dollar), '待收'), findsOneWidget);
      expect(_inside(_ticket(transfer), '待转'), findsOneWidget);
      final owner = ownerOf(t);
      owner.change(() => owner.hidden = true);
      await t.pumpAndSettle();
      expect(_inside(_queue, '••••'), findsNWidgets(3));
      expect(
        find.bySemanticsLabel(RegExp(r'45\.00|12\.34|1,000|18\.00')),
        findsNothing,
      );
      owner.change(() => owner.hidden = false);
      await t.pumpAndSettle();
      await hit(t, _ticket(transfer));
      await hit(t, by('confirm-due'));
      expect((book.balance('a'), book.balance('b')), (18200, 6800));
      await pop(t);
      expect(_ticket(transfer), findsNothing);
      expect(_ticket(yen), findsOneWidget);
      await pop(t);
      expect(_inside(_link, '2 笔'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'card reminders have a real destination and vanish with hidden amounts',
    (t) async {
      final b = basic();
      b.accounts.add(
        Account('c', '番茄信用卡', -23899, type: AccountType.credit, dueDay: 30),
      );
      await _mount(t, b);
      final owner = ownerOf(t);
      owner.change(() => owner.prefs['film'] = true);
      await t.pumpAndSettle();
      await _reveal(t);
      await hit(t, _link);
      expect(_inside(_queue, '番茄信用卡'), findsOneWidget);
      expect(
        find.descendant(
          of: by('calendar-payment-c'),
          matching: find.text('••••', findRichText: true),
        ),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel(RegExp('238.99')), findsNothing);
      await hit(t, by('calendar-payment-c'));
      expect(find.text('还剩'), findsOneWidget);
      await pop(t);
      owner.change(() => owner.hidden = true);
      await t.pumpAndSettle();
      expect(by('calendar-other-empty'), findsOneWidget);
      expect(find.text('番茄信用卡'), findsNothing);
      await pop(t);
      expect(_link, findsNothing);
      expect(b.plans, isEmpty);
      expect(b.records, isEmpty);
      expect(b.balance('c'), -23899);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'day, month and year changes keep only other dates in the visible civil month',
    (t) async {
      final book = basic();
      final due = book.add(
        const Entry(
          1,
          '09:30',
          '明日费用',
          4500,
          Kind.cloud,
          account: 'a',
          flow: Flow.planned,
        ),
      );
      final jan = book.add(
        const Entry(
          6,
          '11:30',
          '新年费用',
          6600,
          Kind.cloud,
          account: 'a',
          flow: Flow.planned,
        ),
      );
      await _mount(t, book);
      await _reveal(t);
      await hit(t, _link);
      expect(_ticket(due), findsOneWidget);
      expect(_ticket(jan), findsNothing);
      await pop(t);
      await t.tapAt(dateCell(t, 1));
      await t.pumpAndSettle();
      expect(_link, findsNothing);
      expect(find.text(due.title), findsOneWidget);
      await t.fling(by('g-lens'), const Offset(-210, 0), 1500);
      await t.pumpAndSettle();
      expect(ownerOf(t).calendar.date, DateTime(2027, 1, 30));
      await _reveal(t);
      expect(_inside(_link, '1月其他待办'), findsOneWidget);
      await hit(t, _link);
      expect(_ticket(jan), findsOneWidget);
      expect(_ticket(due), findsNothing);
      await hit(t, by('calendar-upcoming-6'));
      expect((ownerOf(t).calendar.day, ownerOf(t).calendar.level), (6, 2));
      expect(_link, findsNothing);
      expect(find.text(jan.title), findsOneWidget);
      await hit(t, by('calendar-level-1'));
      expect(_link, findsNothing);
      expect(t.takeException(), isNull);
    },
  );
}
