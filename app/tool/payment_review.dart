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

    Future<Finder> reveal(
      WidgetTester t,
      String key, {
      double scrollBy = 280,
    }) async {
      final row = id(key);
      if (row.evaluate().isEmpty) {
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
          maxScrolls: 10,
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

    for (final en in [false, true]) {
      testWidgets(
        '$label · shopping apps and cross-channel review · ${en ? "en" : "zh"}',
        (t) async {
          final fixture = PaymentFixture()
            ..screen = true
            ..notifications = true;
          if (en) fixture.ledger.preferences['language'] = 'en';
          await boot(t, fixture, review: true);
          Future<void> shot(String name) =>
              inspectReview(t, '$label/${en ? "en" : "zh"}-$name');
          Future<void> hit(String key, {double scrollBy = 280}) async =>
              tapPayment(t, await reveal(t, key, scrollBy: scrollBy));
          await tapPayment(t, id('dock-search'));
          await t.enterText(id('global-query'), '云闪付');
          await t.pumpAndSettle();
          await tapPayment(t, id('action-自动记账'));
          await hit('notice-union');
          await hit('payment-account-union');
          await tapPayment(t, find.text('饭卡').last);
          await shot('34-云闪付账户');
          await hit('payment-shops');
          await hit('notice-jd');
          await hit('notice-waimai');
          await Scrollable.ensureVisible(
            t.element(id('notice-waimai')),
            alignment: .45,
          );
          await t.pumpAndSettle();
          await shot('35-选择购物应用');
          await hit('payment-shops', scrollBy: -280);
          await hit('notice-shop');
          await shot('36-购物已暂停');
          await hit('notice-shop');
          expect(fixture.ledger.book.options['payment.auto'], isTrue);
          await hit('payment-auto');
          await hit('payment-auto');
          await shot('37-自动入账范围');
          await tapPayment(t, find.text(en ? 'Enable' : '开启').last);
          await shot('38-混合来源');
          final wallet = 'a' * 32, shop = 'b' * 32;
          fixture.queue.addAll(
            [
              fixture.row('a', order: '1' * 32),
              fixture.row(
                'b',
                source: 'shop',
                app: 'jd',
                name: '冬日书店',
                order: '2' * 32,
              ),
              fixture.row('c', source: 'union', name: '花园茶室', fen: 1790),
            ].map((r) => {...r, 'grant': fixture.settings['grant']}),
          );
          await tapPayment(t, find.byIcon(Icons.refresh_rounded).last);
          await hit('payment-inbox', scrollBy: -280);
          expect(fixture.ledger.book.records, isEmpty);
          await shot('39-多来源同额');
          await hit('confirm-$wallet');
          await shot('40-可能已记过');
          await hit('confirm-$shop');
          await shot('41-比对流水');
          await tapPayment(t, find.text(en ? 'Match' : '同一笔'));
          await shot('42-云闪付核对');
          expect(fixture.ledger.book.balance('c'), 7920);
          expect(fixture.queue.single['source'], 'union');
        },
      );
      testWidgets(
        '$label · payment details and diagnostics · ${en ? "en" : "zh"}',
        (t) async {
          final fixture = PaymentFixture()
            ..screen = true
            ..notifications = true
            ..recent = 'unverifiedTransfer';
          if (en) fixture.ledger.preferences['language'] = 'en';
          fixture.images.addAll([samplePaymentDetail, sampleRefundDetail]);
          await boot(t, fixture, review: true);
          Future<void> shot(String name) =>
              inspectReview(t, '$label/${en ? "en" : "zh"}-$name');
          await tapPayment(t, id('dock-search'));
          await t.enterText(id('global-query'), '自动记账');
          await t.pumpAndSettle();
          await tapPayment(t, id('action-自动记账'));
          await shot('21-识别状态');
          await tapPayment(t, id('payment-recent'));
          expect(
            find.textContaining(
              en ? 'The result did not confirm' : '未确认转出方向或金额',
            ),
            findsOneWidget,
          );
          await shot('22-未触发原因');
          await t.state<NavigatorState>(find.byType(Navigator).last).maybePop();
          await t.pumpAndSettle();
          await tapPayment(t, id('payment-details'));

          await shot('24-详情核对');
          expect(fixture.ledger.book.records, isEmpty);
          await tapPayment(t, find.text(en ? 'Confirm entry' : '确认记入'));
          await tapPayment(t, find.text(en ? 'Deposit to' : '收款账户'));
          await shot('24b-到账账户');
          await tapPayment(t, find.text('饭卡').last);
          await tapPayment(t, find.text(en ? 'Original purchase' : '原消费'));
          await shot('25-退款原单');
          await tapPayment(
            t,
            id('refund-purchase-${fixture.ledger.book.records.keys.single}'),
          );
          expect(
            find.text(en ? 'Choose the original purchase.' : '请选择原消费'),
            findsNothing,
          );
          await shot('26-原单退款');
          expect(fixture.ledger.book.balance('c'), 7200);
        },
      );
    }

    testWidgets('$label · choose app, create account, review access', (
      t,
    ) async {
      final fixture = PaymentFixture();
      await boot(t, fixture);
      Future<void> hit(String key, {double scrollBy = 280}) async =>
          tapPayment(t, await reveal(t, key, scrollBy: scrollBy));

      Future<void> shot(String name) => inspectReview(t, '$label/$name');
      // Start where a new personal ledger would, without knowing the name
      // of the feature or depending on a previously saved search.
      await hit('tab-4');
      await tapPayment(t, find.byIcon(Icons.settings_outlined));
      expect(id('recurring-settings'), findsNothing);
      await shot('00-个人账本设置');
      await hit('payment-notices');
      expect(t.widget<Text>(id('payment-status')).data, '未开启');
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
      expect(find.text('绑定默认付款账户后可开启'), findsNothing);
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
      expect(fixture.ledger.book.options['payment.auto'], isTrue);
      // A second account row can push this switch below the fold.
      await reveal(t, 'payment-auto');
      await shot('12-两个来源');
      await t.state<NavigatorState>(find.byType(Navigator).last).maybePop();
      await t.pumpAndSettle();
      expect(
        find.descendant(
          of: id('payment-notices'),
          matching: find.text('部分自动入账'),
        ),
        findsOneWidget,
      );
      await shot('12b-回到设置');
      await hit('payment-notices');
      expect(find.text('支付成功页已连接'), findsOneWidget);
      expect(fixture.ledger.book.records, isEmpty);
    });
    testWidgets('$label · Android access and result-only recovery', (t) async {
      final fixture = PaymentFixture()..screenEnabled = true;
      await boot(t, fixture);
      Future<void> shot(String name) => inspectReview(t, '$label/$name');
      Future<void> refresh() =>
          tapPayment(t, find.byIcon(Icons.refresh_rounded).last);
      await tapPayment(t, id('dock-search'));
      await t.enterText(id('global-query'), '截图补记');
      await t.pumpAndSettle();
      await tapPayment(t, id('action-自动记账'));
      await tapPayment(t, id('notice-wx'));
      await shot('27-系统已授权');
      await tapPayment(t, id('payment-next'));
      await tapPayment(t, find.text('同意并开启').last);
      await shot('28-服务未连接');
      fixture.screen = true;
      await refresh();
      await shot('29-暂无回执');
      fixture.recent = 'unsupportedResult';
      await refresh();
      await shot('30-不支持的结果页');
      await tapPayment(t, id('payment-recent'));
      await shot('31-回执说明');
      await t.state<NavigatorState>(find.byType(Navigator).last).maybePop();
      await t.pumpAndSettle();
      fixture.recent = 'transfer';
      fixture.queue.add({...fixture.row('a'), 'outgoing': true});
      await refresh();
      await shot('32-待核对入口');
      await tapPayment(t, id('payment-inbox'));
      await shot('33-转出核对');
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
