import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/main.dart' show Overview;
import 'package:material_ui/material_ui.dart' hide Flow;

import 'bills_test.dart' show by, hit, pop;
import 'overview_test.dart' show boot;

void main() {
  setUp(() => setBookDay(sampleDay));

  testWidgets(
    'quick category, subcategory and merchant rows share column edges',
    (t) async {
      await boot(t, classic: true);
      final dynamic owner = t.state(find.byType(Overview));
      final LedgerBook b = owner.book;
      final item = b.templates.firstWhere((e) => e.entry.raw == 1590);
      await hit(t, by('drawer-grip'));
      await hit(t, find.text('随手记'));
      await hit(t, by('quick-edit-${item.entry.id}'));
      expect(item.active, isTrue);

      void sameColumn(String a, String b) {
        final first = t.getRect(by(a)), next = t.getRect(by(b));
        expect(first.bottom, lessThan(next.top));
        expect(first.left, closeTo(next.left, .01));
        expect(first.right, closeTo(next.right, .01));
      }

      final toggle = by('quick-cat-toggle');
      final start = t.getRect(by('quick-cat-food'));
      expect(t.getSize(toggle).height, greaterThanOrEqualTo(48));
      expect(t.getBottomLeft(toggle).dy, lessThanOrEqualTo(start.top));
      await hit(t, toggle);
      expect(t.getRect(by('quick-cat-food')), start);
      sameColumn('quick-cat-food', 'quick-cat-daily');
      sameColumn('quick-cat-coffee', 'quick-cat-home');
      sameColumn('quick-cat-market', 'quick-cat-game');
      await hit(t, by('quick-cat-food'));
      await hit(t, toggle);
      await hit(t, by('quick-sub-toggle'));
      sameColumn('quick-sub-quick_food_0', 'quick-sub-quick_food_3');
      sameColumn('quick-sub-quick_food_2', 'quick-sub-quick_food_5');
      await hit(t, by('quick-shop-toggle'));
      sameColumn('quick-clear-shop', 'quick-shop-麦当劳');
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'a quick template keeps a deep category, child and unbound option visible',
    (t) async {
      await boot(
        t,
        classic: true,
        night: true,
        size: const Size(320, 650),
        scale: 1.35,
      );
      final dynamic owner = t.state(find.byType(Overview));
      final LedgerBook b = owner.book;
      final item = b.templates.firstWhere((it) => it.entry.raw == 1590);
      final before = b.records.length;
      await hit(t, by('drawer-grip'));
      await hit(t, find.text('随手记'));
      await hit(t, by('quick-edit-${item.entry.id}'));
      expect(by('quick-cat-game'), findsNothing);
      await hit(t, by('quick-cat-toggle'));
      await hit(t, by('quick-cat-game'));
      await hit(t, by('quick-cat-toggle'));
      expect(by('quick-cat-game'), findsOneWidget);
      await hit(t, by('quick-cat-food'));
      await hit(t, by('quick-sub-toggle'));
      await hit(t, by('quick-sub-quick_food_5'));
      await hit(t, by('quick-sub-toggle'));
      expect(by('quick-sub-quick_food_5'), findsOneWidget);
      // The header now leaves room for a first choice alongside the deep one.
      expect(by('quick-sub-quick_food_0'), findsOneWidget);
      expect(by('quick-sub-quick_food_1'), findsNothing);
      await hit(t, by('quick-shop-toggle'));
      expect(by('quick-more-shop'), findsOneWidget);
      await hit(t, by('quick-clear-shop'));
      await hit(t, by('quick-shop-toggle'));
      await hit(t, by('quick-account-toggle'));
      expect(by('quick-new-account'), findsOneWidget);
      await hit(t, by('quick-unbound'));
      await hit(t, by('quick-account-toggle'));
      expect(by('quick-unbound'), findsOneWidget);
      await hit(t, by('quick-save'));
      expect(item.entry.categoryId, 'quick_food_5');
      expect(item.entry.account, isEmpty);
      expect(item.askAccount, isFalse);
      expect(b.records.length, before);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'installment count and reminder survive folding, then cancel without a payment',
    (t) async {
      await boot(t, classic: true, size: const Size(360, 720));
      final dynamic owner = t.state(find.byType(Overview));
      final LedgerBook b = owner.book;
      final debt = b.openObligation(
        name: '测试分期',
        type: AccountType.installment,
        raw: 120000,
        unit: 'CNY',
      );
      final before = b.records.length;
      await hit(t, by('dock-search'));
      await hit(t, find.text('欠款'));
      await hit(t, by('loan-row-${debt.id}'));
      await hit(t, find.text('安排分期'));
      await hit(t, by('loan-periods-toggle'));
      await hit(t, find.text('36 期'));
      await hit(t, by('loan-periods-toggle'));
      expect(find.text('36 期'), findsNWidgets(2));
      await hit(t, by('loan-alert-toggle'));
      await hit(t, find.text('提前 7 天'));
      await hit(t, by('loan-alert-toggle'));
      expect(find.text('提前 7 天'), findsOneWidget);
      await pop(t);
      expect(b.paymentPlan(debt), isNull);
      expect(b.outstanding(debt), 120000);
      expect(b.records.length, before);
      expect(t.takeException(), isNull);
    },
  );
}
