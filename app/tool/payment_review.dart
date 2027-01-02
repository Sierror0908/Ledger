// Exercises both the first-use settings and review of ambiguous payments.
// Only the method channel is simulated. No live payment app or account is used.
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/services.dart' show paymentCaptureEnabled;
import 'package:material_ui/material_ui.dart' hide Flow;

import '../test/payment_harness.dart';
import '../test/studio_harness.dart' show id;
import 'layout_review.dart' show loadReviewFonts, inspectReview;

void main() {
  if (!paymentCaptureEnabled) {
    test(
      'Payment screenshot review',
      () {},
      skip: 'Run with --dart-define=LEDGER_PAYMENT_CAPTURE=true',
    );
    return;
  }
  setUp(() => setBookDay(sampleDay));
  for (final (label, size, scale, dark) in [
    ('dark', const Size(1280 / 3.25, 2772 / 3.25), 1.0, true),
    ('light', const Size(1280 / 3.25, 2772 / 3.25), 1.0, false),
    ('narrow', const Size(320, 660), 1.5, true),
    ('large', const Size(360, 760), 1.7, false),
  ]) {
    Future<void> boot(
      WidgetTester t,
      PaymentFixture fixture, {
      bool review = false,
    }) async {
      await loadReviewFonts(t);
      final shadows = debugDisableShadows;
      debugDisableShadows = false;
      t.view.padding = const FakeViewPadding(top: 32, bottom: 18);
      t.platformDispatcher.textScaleFactorTestValue = scale;
      t.platformDispatcher.platformBrightnessTestValue = dark
          ? Brightness.dark
          : Brightness.light;
      addTearDown(() {
        debugDisableShadows = shadows;
        t.platformDispatcher.clearAllTestValues();
      });
      await fixture.start(t, configured: review, size: size);
    }

    testWidgets('$label · choose app, create account, review access', (
      t,
    ) async {
      final fixture = PaymentFixture();
      await boot(t, fixture);
      Future<Finder> reveal(String key, {double? scrollBy}) async {
        final row = id(key);
        if (scrollBy != null && row.evaluate().isEmpty) {
          final list = find
              .descendant(
                of: find.byType(ListView).last,
                matching: find.byType(Scrollable),
              )
              .first;
          await t.scrollUntilVisible(
            row,
            scrollBy,
            scrollable: list,
            maxScrolls: 8,
          );
          await t.pumpAndSettle();
        }
        if (row.hitTestable().evaluate().isEmpty) {
          await Scrollable.ensureVisible(t.element(row), alignment: .5);
          await t.pumpAndSettle();
        }
        expect(row.hitTestable(), findsOneWidget);
        return row;
      }

      Future<void> hit(String key, {double? scrollBy}) async =>
          tapPayment(t, await reveal(key, scrollBy: scrollBy));

      Future<void> shot(String name) => inspectReview(t, '$label/$name');
      // Start where a new personal ledger would, without knowing the name
      // of the feature or depending on a previously saved search.
      await hit('tab-4');
      await tapPayment(t, find.byIcon(Icons.settings_outlined));
      expect(id('recurring-settings'), findsNothing);
      await shot('00-个人账本设置');
      await hit('payment-notices');
      expect(id('payment-status'), findsNothing);
      await shot('01-初次使用');
      await hit('payment-help');
      await shot('01b-识别说明');
      await t.state<NavigatorState>(find.byType(Navigator).last).maybePop();
      await t.pumpAndSettle();
      await hit('notice-wx');
      await shot('02-微信支付');
      await hit('payment-account-wx');
      final lastChoice = t.getRect(find.text('未绑定').last);
      expect(
        t.getRect(id('payment-new-account')).top - lastChoice.bottom,
        greaterThanOrEqualTo(16),
      );
      await shot('03-选择账户');
      await hit('payment-new-account');
      await shot('04-添加账户');
      await hit('card-save');
      await shot('05-名称为空');
      await t.enterText(
        find.descendant(
          of: id('bank-name'),
          matching: find.byType(EditableText),
        ),
        '早餐卡',
      );
      await t.pumpAndSettle();
      await hit('card-save');
      await shot('06-绑定账户');
      await hit('payment.notifications');
      await shot('07-通知权限');
      await tapPayment(t, find.text('取消').last);
      await hit('payment.screen');
      await shot('08-结果页权限');
      fixture.screen = true;
      await tapPayment(t, find.text('同意并开启').last);
      await hit('payment-pictures');
      await shot('09-图片权限');
      await tapPayment(t, find.text('同意并开启').last);
      await hit('payment-auto', scrollBy: 280);
      await shot('10-自动入账');
      await tapPayment(t, find.text('开启').last);
      await shot('11-已开启');
      await hit('notice-ali', scrollBy: -280);
      expect(fixture.settings['ali'], isTrue);
      expect(fixture.ledger.book.options['payment.auto'], isFalse);
      // A second account row can push this switch below the fold.
      await reveal('payment-auto', scrollBy: 280);
      await shot('12-两个来源');
      await t.state<NavigatorState>(find.byType(Navigator).last).maybePop();
      await t.pumpAndSettle();
      expect(
        find.descendant(of: id('payment-notices'), matching: find.text('先核对')),
        findsOneWidget,
      );
      await shot('12b-回到设置');
      await hit('payment-notices');
      expect(find.textContaining('识别中 · 支付成功页 · 先核对'), findsOneWidget);
      expect(fixture.ledger.book.records, isEmpty);
    });
    testWidgets('$label · conflicting totals, correct and confirm', (t) async {
      final fixture = PaymentFixture()..screen = true;
      fixture.queue.addAll([
        fixture.row('a', order: 'a' * 32),
        fixture.row('b', order: 'a' * 32, fen: 2000),
      ]);
      await boot(t, fixture, review: true);
      Future<void> shot(String name) => inspectReview(t, '$label/$name');
      Future<void> pop() async {
        t.state<NavigatorState>(find.byType(Navigator).last).pop();
        await t.pumpAndSettle();
      }

      final key = 'a' * 32;
      await shot('13-概览');
      await tapPayment(t, id('home-payments'));
      await shot('14-待确认');
      for (final (action, label) in [
        ('once', '15-本次账户'),
        ('amount', '16-调整金额'),
        ('merchant', '17-调整商家'),
      ]) {
        await tapPayment(t, id('$action-$key'));
        await shot(label);
        await pop();
      }
      await tapPayment(t, find.text('支出分类').first);
      await shot('18-选择分类');
      await pop();
      await tapPayment(t, id('confirm-$key'));
      await shot('19-确认冲突');
      await tapPayment(t, find.text('仍然记入'));
      expect(fixture.ledger.book.records, hasLength(1));
      await shot('20-下一笔');
    });
  }
}
