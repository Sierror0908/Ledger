import 'package:flutter/semantics.dart' show SemanticsAction;
import 'package:ledger/book.dart' hide Flow;
import 'package:ledger/main.dart' show Overview;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide Flow;

import 'overview_test.dart' show boot;
import 'classic_ui_test.dart' show openAction;
import 'posting_test.dart' show tap, press;
import 'studio_sample.dart' show dateCell;

Future<void> start(WidgetTester t, {bool small = false}) async {
  await boot(
    t,
    classic: true,
    size: small ? const Size(320, 650) : const Size(360, 745),
    night: small,
    scale: small ? 1.45 : 1,
  );
  await t.tap(find.byIcon(Icons.add_rounded).first);
  await t.pumpAndSettle();
  expect(find.byKey(const Key('merchant')), findsOneWidget);
}

Future<void> reveal(WidgetTester t, String key) async {
  final target = find.byKey(Key(key)).last;
  await t.ensureVisible(target);
  await t.pumpAndSettle();
  await t.tap(target);
  await t.pumpAndSettle();
}

void main() {
  for (final income in [false, true]) {
    testWidgets(
      'home + posts ${income ? "income" : "expenses"} today while reading yesterday',
      (t) async {
        await boot(t, classic: true, size: const Size(360, 745));
        final dynamic host = t.state(find.byType(Overview));
        final book = host.book as LedgerBook;
        await t.drag(find.byKey(const Key('deck')), const Offset(160, 0));
        await t.pumpAndSettle();
        expect(host.day, -1);
        await tap(t, 2);
        if (income) await tap(t, '收入');
        expect(
          find.descendant(
            of: find.byKey(const Key('entry-date')),
            matching: find.textContaining('今天'),
          ),
          findsOneWidget,
        );
        await press(t, '19');
        await tap(t, const Key('key-完成'));
        final saved = book.records.values.last;
        expect((saved.day, saved.income, saved.raw), (0, income, 1900));
        expect(host.day, -1);
      },
    );
  }

  testWidgets('home search starts today and allows an explicit backdate', (
    t,
  ) async {
    await boot(t, classic: true);
    final dynamic host = t.state(find.byType(Overview));
    final book = host.book as LedgerBook;
    await t.drag(find.byKey(const Key('deck')), const Offset(160, 0));
    await t.pumpAndSettle();
    expect(host.day, -1);
    await openAction(t, '记收入');
    expect(
      find.descendant(
        of: find.byKey(const Key('entry-date')),
        matching: find.textContaining('今天'),
      ),
      findsOneWidget,
    );
    await tap(t, const Key('entry-date'));
    await tap(t, const Key('input--2'));
    await tap(t, const Key('date-confirm'));
    await press(t, '15');
    await tap(t, const Key('key-完成'));
    final saved = book.records.values.last;
    expect((saved.day, saved.income, saved.raw), (-2, true, 1500));
  });

  testWidgets('calendar + still honors an explicitly selected date', (t) async {
    await boot(t, classic: true);
    final dynamic host = t.state(find.byType(Overview));
    final book = host.book as LedgerBook;
    await tap(t, 1);
    await t.tapAt(dateCell(t, -1));
    await t.pumpAndSettle();
    expect(host.calendar.day, -1);
    await tap(t, 2);
    await press(t, '16');
    await tap(t, const Key('key-完成'));
    final saved = book.records.values.last;
    expect((saved.day, saved.raw), (-1, 1600));
  });

  testWidgets(
    'category shortcuts keep selection and accessible actions without corner badges',
    (t) async {
      await start(t);
      final food = find.byKey(const Key('cat-food'));
      final child = find.byKey(const Key('cat-quick_food_0'));
      final control = find.semantics.byLabel('餐饮');
      expect(
        find.descendant(of: food, matching: find.byType(CircleAvatar)),
        findsNothing,
      );
      expect(
        t.getSemantics(food).flagsCollection.isExpanded.toBoolOrNull(),
        isFalse,
      );
      t.semantics.performAction(control, SemanticsAction.expand);
      await t.pumpAndSettle();
      expect(
        t.getSemantics(food).flagsCollection.isExpanded.toBoolOrNull(),
        isTrue,
      );
      await t.tap(child);
      await t.pumpAndSettle();
      for (final target in [food, child]) {
        final node = t.getSemantics(target);
        expect(node.flagsCollection.isSelected.toBoolOrNull(), isTrue);
        expect(
          node.getSemanticsData().hasAction(SemanticsAction.longPress),
          isTrue,
        );
      }
      t.semantics.performAction(control, SemanticsAction.collapse);
      await t.pumpAndSettle();
      expect(child, findsNothing);
      expect(
        t.getSemantics(food).flagsCollection.isExpanded.toBoolOrNull(),
        isFalse,
      );
    },
  );
  testWidgets(
    'large receipt labels fit inside the selection on a narrow phone',
    (t) async {
      await boot(t, classic: true, size: const Size(320, 680), scale: 1.6);
      await t.tap(find.byIcon(Icons.add_rounded).first);
      await t.pumpAndSettle();
      for (final name in ['支出', '收入', '转账']) {
        final label = find.text(name).first;
        final tap = find
            .ancestor(of: label, matching: find.byType(GestureDetector))
            .first;
        final box = t.renderObject<RenderBox>(label);
        final target = t.getRect(tap);
        expect(target.shortestSide, greaterThanOrEqualTo(48));
        expect(
          box.localToGlobal(Offset.zero).dx - target.left,
          greaterThanOrEqualTo(9),
        );
        expect(
          target.right -
              box.localToGlobal(box.size.bottomRight(Offset.zero)).dx,
          greaterThanOrEqualTo(9),
        );
        expect(
          t.getTopLeft(find.byKey(const Key('merchant'))).dy - target.bottom,
          greaterThanOrEqualTo(6),
        );
        await t.tap(label);
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
      }
    },
  );
  testWidgets(
    'F34 a temporarily identical pair never posts or silently exchanges its endpoints',
    (t) async {
      await start(t);
      final dynamic h = t.state(find.byType(Overview));
      final b = h.book as LedgerBook;
      await tap(t, '转账');
      String side(String role) => b.usable
          .singleWhere(
            (a) => find
                .descendant(
                  of: find.byKey(Key(role)),
                  matching: find.text(a.name),
                )
                .evaluate()
                .isNotEmpty,
          )
          .id;
      final source = side('from'), dest = side('into');
      expect(source, isNot(dest));
      final before = (b.records.length, b.balance(source), b.balance(dest));
      await tap(t, const Key('into'));
      await tap(t, const Key('receipt-close'));
      expect((side('from'), side('into')), (source, dest));
      await tap(t, const Key('into'));
      await reveal(t, 'choose-account-$source');
      expect((side('from'), side('into')), (source, source));
      await press(t, '12');
      await tap(t, const Key('key-完成'));
      expect(find.text('请选择不同的转出和转入账户'), findsOneWidget);
      expect((b.records.length, b.balance(source), b.balance(dest)), before);
      await tap(t, const Key('from'));
      await reveal(t, 'choose-account-$dest');
      expect((side('from'), side('into')), (dest, source));
      await tap(t, const Key('key-完成'));
      expect(b.records.length, before.$1 + 1);
      expect(
        (b.balance(source), b.balance(dest)),
        (before.$2 + 1200, before.$3 - 1200),
      );
      expect(t.takeException(), isNull);
    },
  );
  testWidgets('classic calculator, shop search, repeat and custom note', (
    t,
  ) async {
    await start(t);
    await press(t, '12+3');
    expect(find.text('12 + 3'), findsOneWidget);
    await tap(t, const Key('merchant'));
    await t.enterText(find.byKey(const Key('shop-search')), 'xbk');
    await t.pumpAndSettle();
    await tap(t, '星巴克');
    expect(find.textContaining('星巴克', findRichText: true), findsWidgets);
    await tap(t, const Key('entry-note'));
    await t.enterText(find.byType(TextFormField).last, '一杯咖啡');
    await t.pumpAndSettle();
    await tap(t, '完成');
    expect(find.text('一杯咖啡'), findsOneWidget);
    await tap(t, const Key('key-再记'));
    expect(find.text('已记入 星巴克'), findsOneWidget);
    await tap(t, const Key('merchant'));
    await t.enterText(find.byKey(const Key('shop-search')), '小巷茶铺');
    await t.pumpAndSettle();
    await tap(t, '使用「小巷茶铺」');
    await press(t, '6.5');
    await tap(t, const Key('key-完成'));
    expect(find.byKey(const Key('merchant')), findsNothing);
    expect(t.takeException(), isNull);
  });
  testWidgets(
    'classic transfer, account swap, fees and expense flow on small dark screen',
    (t) async {
      await start(t, small: true);
      await tap(t, '收入');
      await tap(t, const Key('cat-interest'));
      await tap(t, '转账');
      await press(t, '20');
      await tap(t, Icons.arrow_forward_rounded);
      await tap(t, const Key('into'));
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.text('转账手续费'), findsNothing);
      expect(find.textContaining('实际到账'), findsNothing);
      await t.longPress(find.byKey(const Key('transfer-direction')));
      await t.pumpAndSettle();
      await tap(t, '转账手续费');
      await t.tap(find.byKey(const Key('key-1')).last);
      await t.pumpAndSettle();
      await tap(t, '保存');
      await tap(t, const Key('key-完成'));
      expect(find.byKey(const Key('merchant')), findsNothing);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets('reversing a transfer twice keeps both manually agreed amounts', (
    t,
  ) async {
    await start(t);
    await tap(t, '转账');
    await press(t, '100');
    await tap(t, const Key('into'));
    await reveal(t, 'choose-account-Plasma 卡');
    expect(find.text('转账手续费'), findsNothing);
    expect(find.textContaining('实际到账'), findsNothing);
    await t.longPress(find.byKey(const Key('transfer-direction')));
    await t.pumpAndSettle();
    await t.tap(find.textContaining('实际到账').last);
    await t.pumpAndSettle();
    for (final c in '18.75'.split('')) {
      await t.tap(find.byKey(Key('key-$c')).last);
      await t.pumpAndSettle();
    }
    await tap(t, '保存');
    expect(find.text(r'实际到账 $18.75'), findsOneWidget);
    await tap(t, Icons.arrow_forward_rounded);
    expect(find.text('实际到账 ¥100.00'), findsOneWidget);
    await tap(t, Icons.arrow_forward_rounded);
    expect(find.text(r'实际到账 $18.75'), findsOneWidget);
    await tap(t, const Key('key-完成'));
    expect(find.byKey(const Key('merchant')), findsNothing);
    expect(t.takeException(), isNull);
  });
  testWidgets(
    'dismissed draft resumes the exact expression from its top message',
    (t) async {
      await start(t);
      await press(t, '13+5');
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.text('刚填的还没存'), findsOneWidget);
      await t.pump(const Duration(milliseconds: 5120));
      await tap(t, '接着填');
      expect(find.text('13 + 5'), findsOneWidget);
      await tap(t, const Key('key-完成'));
      expect(find.byKey(const Key('draft-ticket')), findsNothing);
      expect(find.text('已记一笔 · 支出 ¥18.00'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'classic category manager creates and selects nested categories',
    (t) async {
      await start(t);
      await t.longPress(find.byKey(const Key('cat-food')));
      await t.pumpAndSettle();
      expect(find.text('编辑分类'), findsOneWidget);
      await reveal(t, 'add-child');
      await t.enterText(find.byKey(const Key('category-name')).last, '堂食');
      await t.pumpAndSettle();
      await reveal(t, 'save-category');
      await reveal(t, 'save-category');
      await tap(t, const Key('cat-food'));
      await t.drag(
        find.byKey(const Key('subcats-food')),
        const Offset(-245, 0),
      );
      await t.pumpAndSettle();
      await tap(t, '堂食');
      expect(find.textContaining('堂食', findRichText: true), findsWidgets);
      await tap(t, '收入');
      await tap(t, const Key('cat-manage'));
      await tap(t, const Key('add-category'));
      await t.enterText(find.byKey(const Key('category-name')), '稿费');
      await t.pumpAndSettle();
      await reveal(t, 'save-category');
      await t.drag(
        find.byKey(const Key('catalog-true')),
        const Offset(0, -454),
      );
      await t.pumpAndSettle();
      expect(find.text('稿费'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'classic date and time: month, wheel and keyboard share selection',
    (t) async {
      await start(t);
      await tap(t, const Key('entry-date'));
      await tap(t, const Key('date-year'));
      expect(find.byKey(const Key('year-ruler')), findsOneWidget);
      await tap(t, const Key('date-next'));
      await tap(t, const Key('date-month-2'));
      expect(find.text('2027年2月'), findsOneWidget);
      await tap(t, const Key('date-shortcut-0'));
      await tap(t, const Key('input--1'));
      await tap(t, const Key('date-clock'));
      await t.drag(
        find.byType(ListWheelScrollView).first,
        const Offset(0, -88),
      );
      await t.pumpAndSettle();
      await tap(t, const Key('date-shortcut-1'));
      await tap(t, const Key('date-keypad'));
      for (final n in '1648'.split('')) {
        await tap(t, Key('date-key-$n'));
      }
      await tap(t, const Key('date-confirm'));
      expect(find.text('昨天 16:48'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'classic date keypad rejects impossible dates and accepts leap day at large scale',
    (t) async {
      await start(t, small: true);
      await tap(t, const Key('entry-date'));
      await tap(t, const Key('date-keypad'));
      for (var i = 0; i < 5; i++) {
        final size = t.getSize(find.byKey(Key('date-field-$i')));
        expect(size.height, greaterThanOrEqualTo(48));
        expect(size.width, greaterThanOrEqualTo(46));
      }
      await tap(t, const Key('date-field-0'));
      for (final n in '20260229'.split('')) {
        await tap(t, Key('date-key-$n'));
      }
      await tap(t, const Key('date-confirm'));
      expect(find.text('请检查这一天是否存在'), findsOneWidget);
      await tap(t, const Key('date-field-0'));
      for (final n in '202402290005'.split('')) {
        await tap(t, Key('date-key-$n'));
      }
      await tap(t, const Key('date-confirm'));
      expect(find.text('2月29日 00:05'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
}
