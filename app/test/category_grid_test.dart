import 'package:flutter/semantics.dart' show SemanticsAction;
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/main.dart' show Overview;
import 'package:material_ui/material_ui.dart' hide Flow;

import 'bills_test.dart' show hit;
import 'classic_templates_test.dart' show dragCell, id;
import 'classic_ui_test.dart' show openAction;
import 'entry_parity_test.dart' show reopenEntryBook;
import 'overview_test.dart' show boot;

void main() {
  setUp(() => setBookDay(sampleDay));

  testWidgets(
    'centered category labels, accessible moves and drag order survive reload',
    (t) async {
      await boot(t, classic: true);
      final dynamic owner = t.state(find.byType(Overview));
      final LedgerBook b = owner.book;
      final initial = b.records.length;
      await openAction(t, '分类');
      final food = id('category-food'), coffee = id('category-coffee');
      final box = t.getRect(food);
      expect(box.height, lessThanOrEqualTo(98));
      for (final target in [
        find.byType(Icon),
        find.text('餐饮'),
        find.textContaining('笔'),
      ]) {
        final child = find.descendant(of: food, matching: target);
        expect(t.getCenter(child).dx, closeTo(box.center.dx, .1));
      }
      final control = find.semantics.byLabel(RegExp('餐饮'));
      t.semantics.performAction(control, SemanticsAction.increase);
      await t.pumpAndSettle();
      expect(t.getCenter(food).dx, greaterThan(t.getCenter(coffee).dx));
      t.semantics.performAction(control, SemanticsAction.decrease);
      await t.pumpAndSettle();
      expect(t.getRect(food), box);
      await dragCell(t, food, coffee);
      final cold = await reopenEntryBook(t, b);
      expect(cold.options['expenseOrder'], isTrue);
      expect(
        cold.categories
            .where((c) => c.parent.isEmpty && !c.income)
            .take(2)
            .map((c) => c.id),
        ['coffee', 'food'],
      );
      expect(cold.records.length, initial);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('subcategory rows accept a long press away from the icon', (
    t,
  ) async {
    await boot(t, classic: true);
    final dynamic owner = t.state(find.byType(Overview));
    final LedgerBook b = owner.book;
    final initial = b.records.length;
    await openAction(t, '分类');
    await hit(t, id('category-food'));
    final first = id('order-child-quick_food_0');
    final second = id('order-child-quick_food_1');
    await Scrollable.ensureVisible(t.element(first), alignment: .3);
    await t.pumpAndSettle();
    expect(find.byIcon(Icons.drag_handle_rounded), findsNothing);
    final dest = t.getCenter(second);
    final g = await t.startGesture(t.getCenter(first));
    await t.pump(const Duration(milliseconds: 600));
    await g.moveTo(dest - const Offset(0, 10));
    await t.pumpAndSettle();
    await g.moveTo(dest);
    await t.pumpAndSettle();
    await g.up();
    await t.pumpAndSettle();
    expect(t.getCenter(first).dy, greaterThan(t.getCenter(second).dy));
    await hit(t, id('save-category'));
    final cold = await reopenEntryBook(t, b);
    expect(
      cold.categories.where((c) => c.parent == 'food').first.id,
      'quick_food_1',
    );
    expect(cold.records.length, initial);
    expect(t.takeException(), isNull);
  });

  testWidgets('merchant names share a baseline even when one wraps', (t) async {
    await boot(t, classic: true);
    await openAction(t, '分类');
    await hit(t, id('category-food'));
    await hit(t, find.text('常用商家'));
    await hit(t, id('merchant-category-cloud'));
    double top(String name) => t
        .getTopLeft(
          find.descendant(
            of: id('merchant-item-$name'),
            matching: find.text(name),
          ),
        )
        .dy;
    expect(top('Apple Music'), closeTo(top('iCloud'), .01));
    expect(top('Apple Music'), closeTo(top('Spotify'), .01));
    expect(top('Netflix'), closeTo(top('iCloud'), .01));
    t.view.physicalSize = const Size(320, 740);
    t.platformDispatcher.textScaleFactorTestValue = 1.35;
    await t.pumpAndSettle();
    expect(top('Apple Music'), closeTo(top('iCloud'), .01));
    expect(top('Spotify'), closeTo(top('iCloud'), .01));
    expect(top('Netflix'), greaterThan(top('iCloud')));
    expect(t.takeException(), isNull);
  });
}
