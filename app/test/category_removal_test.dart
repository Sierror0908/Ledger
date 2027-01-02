import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/main.dart' show Overview;

import 'bills_test.dart' show by, hit;
import 'classic_ui_test.dart' show openAction;
import 'entry_parity_test.dart' show reopenEntryBook;
import 'overview_test.dart' show boot;
import 'posting_test.dart' show press, tap;
import 'setup_checklist_test.dart' show mount;

Category custom(LedgerBook b, {bool income = false, String parent = ''}) {
  final c = Category(
    b.newId('c'),
    '手作',
    income ? Kind.pay : Kind.market,
    parent: parent,
    income: income,
  );
  b.categories.insert(0, c);
  return c;
}

void main() {
  setUp(() => setBookDay(sampleDay));

  test('preset IDs, stale editors and the last visible root are protected', () {
    final b = LedgerBook.blank();
    final food = b.category('food')!..name = '改过名字';
    final quick = Category('quick_food_0', '早餐', Kind.food, parent: 'food');
    b.categories.add(quick);
    for (final target in [food, quick, b.category('pay')!]) {
      expect(b.removeUnusedCategory(target), CategoryRemovalBlock.preset);
    }
    for (final income in [false, true]) {
      final target = custom(b, income: income);
      for (final c in b.categories) {
        if (c != target && c.income == income) c.hidden = true;
      }
      expect(b.removeUnusedCategory(target), CategoryRemovalBlock.lastVisible);
      expect(
        b.removeUnusedCategory(Category(target.id, target.name, target.icon)),
        CategoryRemovalBlock.unavailable,
      );
      expect(b.category(target.id), same(target));
    }
  });

  test(
    'children, budget, merchants, draft, hidden template and plan survive',
    () {
      final b = LedgerBook.blank();
      final c = custom(b);
      final entry = Entry(
        0,
        '08:00',
        '手作',
        200,
        c.icon,
        account: '',
        categoryId: c.id,
      );
      void blocked(CategoryRemovalBlock reason) {
        final revision = b.revision;
        expect(b.removeUnusedCategory(c), reason);
        expect(b.category(c.id), same(c));
        expect(b.revision, revision);
      }

      final child = custom(b, parent: c.id)..hidden = true;
      blocked(CategoryRemovalBlock.children);
      expect(b.removeUnusedCategory(child), isNull);
      b.caps[c.id] = 3000;
      blocked(CategoryRemovalBlock.budget);
      b.caps.clear();
      b.shops.set(c.id, ['手工店']);
      blocked(CategoryRemovalBlock.merchant);
      b.shops.reset(c.id);
      b.merchants['店'] = c.id;
      blocked(CategoryRemovalBlock.merchant);
      b.merchants.clear();
      b.merchantRules['店'] = c.id;
      blocked(CategoryRemovalBlock.merchant);
      b.merchantRules.clear();
      b.draft = {'category': c.id};
      blocked(CategoryRemovalBlock.draft);
      b.draft = null;
      b.templates.add(QuickItem(entry, active: false));
      blocked(CategoryRemovalBlock.template);
      b.templates.clear();
      b.add(
        entry.copy(flow: Flow.planned, repeat: Repeat.monthly, paused: true),
      );
      blocked(CategoryRemovalBlock.plan);
      expect(decodeBook(encodeBook(b)).plans.values.single.categoryId, c.id);
    },
  );

  test(
    'linked refund preserves its original income category across restore',
    () {
      final b = LedgerBook.blank();
      final income = custom(b, income: true);
      final original = b.add(
        const Entry(0, '08:00', '午餐', 1200, Kind.food, account: ''),
      );
      final credit = b.add(
        Entry(
          0,
          '12:00',
          '返还',
          100,
          Kind.pay,
          account: '',
          flow: Flow.income,
          categoryId: income.id,
        ),
      );
      final refund = b.linkCredit(original, credit);
      expect(refund.categoryId, isNot(income.id));
      expect(b.removeUnusedCategory(income), CategoryRemovalBlock.history);
      final cold = decodeBook(encodeBook(b));
      expect(cold.unlinkCredit(cold.records[refund.id]!).categoryId, income.id);
    },
  );

  testWidgets('add, cancel, then delete an unused category and reopen', (
    t,
  ) async {
    await boot(t, classic: true);
    final dynamic owner = t.state(find.byType(Overview));
    final LedgerBook b = owner.book;
    final before = b.records.length;
    final total = b.month(today).sum(Flow.expense);
    await openAction(t, '分类');
    await hit(t, by('add-category'));
    expect(by('delete-category'), findsNothing);
    await t.enterText(by('category-name'), '误建');
    await t.pumpAndSettle();
    await hit(t, by('save-category'));
    final c = b.categories.singleWhere((c) => c.name == '误建');
    b.options['recentExpenseCat'] = c.id;
    await hit(t, by('category-${c.id}'));
    await hit(t, by('delete-category'));
    expect(find.textContaining('「误建」'), findsOneWidget);
    await hit(t, find.text('取消'));
    expect(b.category(c.id), same(c));
    expect(b.options['recentExpenseCat'], c.id);
    await hit(t, by('delete-category'));
    await hit(t, find.text('删除'));
    expect(b.category(c.id), isNull);
    expect(b.options.containsKey('recentExpenseCat'), isFalse);
    expect(by('category-${c.id}'), findsNothing);
    final cold = await reopenEntryBook(t, b);
    expect(cold.category(c.id), isNull);
    expect(cold.records.length, before);
    expect(cold.month(today).sum(Flow.expense), total);
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'new reference during confirmation blocks deletion and allows hiding',
    (t) async {
      final b = LedgerBook.blank();
      final c = custom(b);
      b.options['expenseOrder'] = true;
      b.accounts.add(Account('a', '零钱', 12000));
      await mount(t, b, {}, english: true);
      await openAction(t, '分类');
      await hit(t, by('category-${c.id}'));
      await hit(t, find.text('Delete category'));
      final row = b.add(
        Entry(0, '08:00', '早餐', 1500, c.icon, account: 'a', categoryId: c.id),
      );
      await hit(t, find.text('Delete'));
      expect(find.text('Cannot delete category'), findsOneWidget);
      expect(find.textContaining('existing entries'), findsWidgets);
      await hit(t, find.text('Got it'));
      await hit(t, find.text('Show when entering transactions'));
      await hit(t, by('save-category'));
      final cold = decodeBook(encodeBook(b));
      expect(cold.category(c.id)!.hidden, isTrue);
      expect(cold.records[row.id]!.categoryId, c.id);
      expect(cold.balance('a'), 10500);
      expect(cold.month(today).sum(Flow.expense), 1500);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'a hidden subcategory can be removed without closing its parent',
    (t) async {
      final b = LedgerBook.blank();
      final child = custom(b, parent: 'coffee')..hidden = true;
      await mount(t, b, {}, narrow: true);
      await hit(t, by('dock-search'));
      await t.enterText(by('global-query'), '分类');
      await t.pumpAndSettle();
      await hit(t, by('action-分类'));
      await hit(t, by('category-coffee'));
      await hit(t, by('order-child-${child.id}'));
      await hit(t, by('delete-category'));
      await hit(t, find.text('删除'));
      expect(b.category(child.id), isNull);
      expect(by('order-child-${child.id}'), findsNothing);
      await hit(t, by('delete-category'));
      expect(find.text('预设分类只能隐藏。'), findsOneWidget);
      await hit(t, find.text('知道了'));
      await hit(t, by('save-category'));
      expect(b.category('coffee'), isNotNull);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('legacy editor removes unused selection before posting', (
    t,
  ) async {
    await boot(t);
    final dynamic owner = t.state(find.byType(Overview));
    final LedgerBook b = owner.book;
    final c = custom(b);
    final before = b.records.length;
    await tap(t, 2);
    await t.longPress(by('cat-${c.id}'));
    await t.pumpAndSettle();
    await hit(t, by('delete-category'));
    await hit(t, find.text('删除'));
    expect(b.category(c.id), isNull);
    await press(t, '15');
    await tap(t, '完成');
    expect(b.records.length, before + 1);
    expect(b.records.values.any((e) => e.categoryId == c.id), isFalse);
    expect(t.takeException(), isNull);
  });
}
