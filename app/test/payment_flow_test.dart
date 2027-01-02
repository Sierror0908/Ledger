import 'package:flutter/services.dart' show MethodCall;
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/main.dart' show device;
import 'package:ledger/services.dart' show paymentCaptureEnabled;
import 'package:material_ui/material_ui.dart' hide Flow;

import 'studio_harness.dart' show id;
import 'payment_harness.dart';

Future<void> _openPaymentSettings(WidgetTester t) async {
  await tapPayment(t, id('dock-search'));
  await t.enterText(id('global-query'), '全部设置');
  await t.pumpAndSettle();
  await tapPayment(t, id('action-全部设置'));
}

Future<void> _paymentChanged(WidgetTester t) async {
  await t.binding.defaultBinaryMessenger.handlePlatformMessage(
    device.name,
    device.codec.encodeMethodCall(const MethodCall('paymentAvailable')),
    null,
  );
  await t.pumpAndSettle();
}

void main() {
  setUp(() => setBookDay(sampleDay));
  if (!paymentCaptureEnabled) {
    testWidgets(
      'upgrades leave queued receipts, grants and balances intact on resume',
      (t) async {
        final env = PaymentFixture()
          ..screen = true
          ..notifications = true;
        final rows = [env.row('a'), env.row('b', strict: false)];
        env.queue.addAll(rows);
        await env.start(t, configured: true);
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        await _paymentChanged(t);
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await _paymentChanged(t);
        await _openPaymentSettings(t);
        expect(id('payment-notices'), findsNothing);
        expect(id('speech-settings'), findsOneWidget);
        await tapPayment(t, id('setup-settings'));
        expect(id('setup-payments'), findsNothing);
        expect(id('setup-restore-payments'), findsNothing);
        expect(id('setup-voice'), findsOneWidget);
        expect(env.calls, isEmpty);
        expect(env.queue, rows);
        final book = env.ledger.book;
        expect(book.options['payment.scope'], '0' * 32);
        expect(book.options['payment.grant'], '1' * 32);
        expect(book.options['payment.wx.account'], 'c');
        expect(book.options['payment.notifications'], isTrue);
        expect(book.options['payment.screen'], isTrue);
        expect(book.options['payment.auto'], isTrue);
        expect(book.records, isEmpty);
        expect(book.balance('c'), 9000);
      },
    );
    testWidgets(
      'retired shortcuts are dormant while bills, transfers and OCR remain',
      (t) async {
        final env = PaymentFixture();
        final prefs = env.ledger.preferences;
        prefs['favorite'] = '支付自动记账';
        prefs['setup.skip.payments'] = true;
        await env.start(t);
        await t.longPress(id('dock-search'));
        await t.pumpAndSettle();
        expect(id('direct-actions'), findsOneWidget);
        expect(id('direct-clear'), findsNothing);
        await t.binding.handlePopRoute();
        await t.pumpAndSettle();
        await tapPayment(t, id('dock-search'));
        for (final query in [
          '自动记账',
          '支付自动记账',
          '支付通知',
          '支付成功页',
          '待确认支付',
          'Payment alerts',
          'Payment capture',
        ]) {
          await t.enterText(id('global-query'), query);
          await t.pumpAndSettle();
          expect(id('action-自动记账'), findsNothing, reason: query);
          expect(id('action-图片识别'), findsNothing, reason: query);
        }
        for (final (query, target) in [
          ('转账', '转账'),
          ('图片识别', '图片识别'),
          ('到期自动记账', '周期账单'),
        ]) {
          await t.enterText(id('global-query'), query);
          await t.pumpAndSettle();
          expect(id('action-$target'), findsOneWidget, reason: query);
        }
        await tapPayment(t, id('action-周期账单'));
        expect(id('bill-auto'), findsOneWidget);
        expect(env.calls, isEmpty);
        expect(prefs['favorite'], '支付自动记账');
        expect(prefs['setup.skip.payments'], isTrue);
      },
    );
    return;
  }
  testWidgets(
    'a result received in the payment app prompts on return, without posting',
    (t) async {
      final env = PaymentFixture()..screen = true;
      await env.start(t, configured: true);
      final calls = env.calls.length;
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      env.queue.add({...env.row('d'), 'outgoing': true});
      await t.binding.defaultBinaryMessenger.handlePlatformMessage(
        device.name,
        device.codec.encodeMethodCall(const MethodCall('paymentAvailable')),
        null,
      );
      await t.pump();
      expect(env.calls, hasLength(calls));
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpAndSettle();
      expect(find.text('转出待核对'), findsOneWidget);
      await tapPayment(t, find.text('核对').last);
      expect(find.text('转出金额'), findsOneWidget);
      expect(env.ledger.book.records, isEmpty);
      expect(env.ledger.book.balance('c'), 9000);
    },
  );
  testWidgets(
    'outgoing wins over a duplicate merchant result, needs category and explicit consent',
    (t) async {
      final env = PaymentFixture()
        ..screen = true
        ..notifications = true;
      final key = 'b' * 32;
      final order = 'a' * 32;
      env.queue.addAll([
        env.row('a', order: order, page: false),
        {...env.row('b', order: order), 'outgoing': true},
        {...env.row('c', order: order, page: false), 'outgoing': true},
      ]);
      await env.start(t, configured: true);
      expect(env.ledger.book.records, isEmpty);
      expect(env.ledger.book.balance('c'), 9000);
      await tapPayment(t, id('home-payments'));
      expect(find.text('转出金额'), findsOneWidget);
      expect(find.text('商家'), findsNothing);
      await tapPayment(t, id('confirm-$key'));
      expect(env.ledger.book.records, isEmpty);
      await tapPayment(t, id('category-$key'));
      await tapPayment(t, id('posting-parent-market'));
      await tapPayment(t, id('confirm-$key'));
      await tapPayment(t, find.text('取消').last);
      expect(env.ledger.book.records, isEmpty);
      await tapPayment(t, id('confirm-$key'));
      await tapPayment(t, find.text('记为支出').last);
      expect(env.ledger.book.records.values.single.title, '微信转账');
      expect(env.ledger.book.balance('c'), 7920);
      expect(env.queue, isEmpty);
    },
  );

  testWidgets(
    'ignoring outgoing never auto-posts a related uncertain receipt after refresh',
    (t) async {
      final env = PaymentFixture()
        ..screen = true
        ..notifications = true;
      env.queue.addAll([
        {...env.row('a'), 'outgoing': true},
        env.row('b', page: false),
      ]);
      await env.start(t, configured: true);
      expect(env.ledger.book.records, isEmpty);
      await tapPayment(t, id('home-payments'));
      await tapPayment(t, id('ignore-${'a' * 32}'));
      expect(env.ledger.book.records, isEmpty);
      expect(env.queue.single['id'], 'b' * 32);
      expect(find.textContaining('可能是同一笔转出'), findsOneWidget);
      await tapPayment(t, id('ignore-${'b' * 32}'));
      expect(env.queue, isEmpty);
      expect(env.ledger.book.balance('c'), 9000);
    },
  );

  testWidgets(
    'only personal settings show the compact beta label and current status',
    (t) async {
      final env = PaymentFixture()..screen = true;
      await env.start(t, configured: true, size: const Size(320, 660));
      await _openPaymentSettings(t);
      await tapPayment(t, id('payment-notices'));
      expect(t.widget<Text>(id('payment-beta')).data, '测试中');
      expect(id('payment-status'), findsOneWidget);
      expect(find.textContaining('测试中 ·'), findsNothing);
      expect(find.textContaining('漏记'), findsNothing);
      await tapPayment(t, id('payment-help'));
      expect(find.text('漏记了怎么办？'), findsOneWidget);
      expect(find.textContaining('待对方收款时不入账'), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.text('漏记了怎么办？'), findsNothing);
      expect(find.textContaining('支付成功页已连接'), findsOneWidget);
      env.failRead = true;
      await _paymentChanged(t);
      expect(find.textContaining('暂时无法读取支付记录'), findsOneWidget);
      expect(find.textContaining('已连接'), findsNothing);
      env.failRead = false;
      await tapPayment(t, find.byIcon(Icons.refresh_rounded).last);
      expect(find.textContaining('暂时无法读取支付记录'), findsNothing);
      expect(find.textContaining('支付成功页已连接'), findsOneWidget);
      expect(env.calls, everyElement('paymentRead'));
      expect(t.takeException(), isNull);
    },
  );

  for (final disk in [false, true]) {
    testWidgets(
      'inbox retries ${disk ? "saving" : "acknowledging"} without a second debit',
      (t) async {
        final env = PaymentFixture()..screen = true;
        env.queue.add(env.row('b', strict: false));
        await env.start(t, configured: true);
        await tapPayment(t, id('home-payments'));
        env.ledger.write = !disk;
        env.failConsume = !disk;
        await tapPayment(t, id('confirm-${'b' * 32}'));
        expect(env.queue, hasLength(1));
        expect(env.ledger.book.balance('c'), 7920);
        expect(env.ledger.book.records, hasLength(1));
        expect(find.text('已全部处理'), findsNothing);
        if (disk) {
          expect(find.textContaining('未保存，请点上方重试'), findsOneWidget);
          expect(env.calls, isNot(contains('paymentConsume')));
          env.ledger.write = true;
          await tapPayment(t, id('save-retry'));
          expect(id('save-retry'), findsNothing);
        }
        expect(find.textContaining('已保存，请刷新待确认支付'), findsOneWidget);
        env.failConsume = false;
        await tapPayment(t, find.byIcon(Icons.refresh_rounded).last);
        expect(find.text('已全部处理'), findsOneWidget);
        expect(env.queue, isEmpty);
        expect(env.ledger.book.balance('c'), 7920);
        expect(env.ledger.book.records, hasLength(1));
        expect(env.ledger.saved, 1);
        expect(t.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'system accessibility alone is not consent; a result-only setup can recover in place',
    (t) async {
      final env = PaymentFixture()..screenEnabled = true;
      await env.start(t);
      await _openPaymentSettings(t);
      await tapPayment(t, id('payment-notices'));
      String status() => t.widget<Text>(id('payment-status')).data!;
      expect(status(), '未开启');
      await tapPayment(t, id('notice-wx'));
      expect(status(), '已授权，未启用');
      expect(env.settings['screen'], isFalse);
      expect(env.settings['notifications'], isFalse);
      await tapPayment(t, id('payment-next'));
      expect(find.textContaining('无障碍服务可读取屏幕'), findsOneWidget);
      await tapPayment(t, find.text('同意并开启').last);
      expect(status(), '支付成功页未连接');
      expect(env.settings['screen'], isTrue);
      expect(env.settings['notifications'], isFalse);
      expect(id('payment-auto'), findsNothing);
      expect(id('payment-recent'), findsNothing);
      expect(env.calls, isNot(contains('paymentScreenSettings')));
      final grant = env.settings['grant'];
      await tapPayment(t, id('payment-next'));
      expect(env.calls.last, 'paymentScreenSettings');
      env.screen = true;
      await _paymentChanged(t);
      expect(status(), '支付成功页已连接');
      expect(find.text('暂无回执'), findsOneWidget);
      await tapPayment(t, id('payment-recent'));
      expect(find.textContaining('近一小时没收到回执'), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      env.queue.add({...env.row('e'), 'grant': grant});
      await _paymentChanged(t);
      expect(id('payment-inbox'), findsOneWidget);
      await tapPayment(t, id('payment-inbox'));
      expect(find.text('小满食堂'), findsOneWidget);
      expect(env.ledger.book.records, isEmpty);
      expect(env.calls, isNot(contains('paymentSettings')));
      expect(env.settings['grant'], grant);
    },
  );
  testWidgets(
    'image fallback is opt-in, survives system access repair and does not grant auto posting',
    (t) async {
      final env = PaymentFixture()..screen = true;
      env.ledger.book.accounts.add(Account('c', '午餐卡', 9000));
      await env.start(t);
      await _openPaymentSettings(t);
      await tapPayment(t, id('payment-notices'));
      await tapPayment(t, id('notice-wx'));
      await tapPayment(t, id('payment.screen'));
      await tapPayment(t, find.text('同意并开启'));
      expect(env.settings['notifications'], isFalse);
      final grant = env.settings['grant'];
      await tapPayment(t, id('payment-pictures'));
      await tapPayment(t, find.text('取消').last);
      expect(env.settings['grant'], grant);
      expect(env.settings['pictures'], isFalse);
      await tapPayment(t, id('payment-pictures'));
      await tapPayment(t, find.text('同意并开启'));
      expect(env.settings['pictures'], isTrue);
      env.screen = false;
      await _paymentChanged(t);
      expect(find.text('支付成功页未授权'), findsOneWidget);
      expect(find.text('已暂停'), findsOneWidget);
      await tapPayment(t, id('payment.screen.access'));
      expect(env.calls.last, 'paymentScreenSettings');
      env.screen = true;
      await _paymentChanged(t);
      expect(find.text('支付成功页已连接'), findsOneWidget);
      expect(find.text('已暂停'), findsNothing);
      expect(find.text('绑定付款账户'), findsOneWidget);
      await tapPayment(t, id('payment-auto'));
      await tapPayment(t, find.text('午餐卡').last);
      expect(env.ledger.book.options['payment.wx.account'], 'c');
      expect(env.ledger.book.options['payment.auto'], isFalse);
      expect(env.settings['pictures'], isTrue);
      expect(env.settings['notifications'], isFalse);
      expect(env.ledger.book.balance('c'), 9000);
      expect(env.calls, isNot(contains('paymentSettings')));
    },
  );
  testWidgets(
    'a checkout that closed early offers a local screenshot once without recording',
    (t) async {
      final env = PaymentFixture()..screen = true;
      await env.start(t, configured: true);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      env.recent = 'unreadable';
      await _paymentChanged(t);
      expect(find.text('未读到付款结果'), findsNothing);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpAndSettle();
      expect(find.text('未读到付款结果'), findsOneWidget);
      await tapPayment(t, find.text('截图补记'));
      await _paymentChanged(t);
      expect(find.text('未读到付款结果'), findsNothing);
      expect(env.ledger.book.balance('c'), 9000);
      expect(env.ledger.book.records, isEmpty);
      expect(env.calls, everyElement('paymentRead'));
      await _openPaymentSettings(t);
      await tapPayment(t, id('payment-notices'));
      for (final (code, text) in [
        ('unsupportedResult', '暂不支持此页面'),
        ('unverifiedNotification', '通知未确认付款'),
        ('unverifiedTransfer', '未确认转出'),
        ('incomplete', '回执不完整'),
      ]) {
        env.recent = code;
        await _paymentChanged(t);
        expect(
          find.descendant(of: id('payment-recent'), matching: find.text(text)),
          findsOneWidget,
        );
      }
    },
  );
  testWidgets(
    'reconnecting a mismatched grant leaves capture off until approved again',
    (t) async {
      final env = PaymentFixture()..screen = true;
      await env.start(t, configured: true);
      env.settings['grant'] = 'f' * 32;
      env.queue.add(env.row('a'));
      await _paymentChanged(t);
      await _openPaymentSettings(t);
      await tapPayment(t, id('payment-notices'));
      expect(find.text('重新绑定本机'), findsOneWidget);
      expect(id('payment-inbox'), findsOneWidget);
      await tapPayment(t, id('payment-next'));
      expect(env.settings['screen'], isFalse);
      expect(env.settings['notifications'], isFalse);
      expect(env.ledger.book.options['payment.auto'], isFalse);
      expect(env.ledger.book.options['payment.wx.account'], 'c');
      expect(env.ledger.book.records, isEmpty);
      expect(env.queue, hasLength(1));
    },
  );
  testWidgets(
    'granted and disconnected waits without opening settings or changing consent',
    (t) async {
      final env = PaymentFixture()
        ..notifications = true
        ..notificationConnected = false;
      await env.start(t, configured: true);
      final grant = env.ledger.book.options['payment.grant'];
      await _openPaymentSettings(t);
      expect(
        find.descendant(of: id('payment-notices'), matching: find.text('等待连接')),
        findsOneWidget,
      );
      await tapPayment(t, id('payment-notices'));
      expect(find.text('未连接，重新开启'), findsOneWidget);
      expect(find.textContaining('已连接'), findsNothing);
      expect(
        find.descendant(
          of: id('payment.notifications.access'),
          matching: find.text('去授权'),
        ),
        findsNothing,
      );
      expect(id('payment.notifications.access'), findsOneWidget);
      expect(env.calls, everyElement('paymentRead'));
      await tapPayment(t, id('payment.notifications.access'));
      expect(env.calls.where((m) => m == 'paymentSettings'), hasLength(1));
      env.notificationConnected = true;
      await _paymentChanged(t);
      expect(find.textContaining('支付通知已连接'), findsOneWidget);
      expect(id('payment.notifications.access'), findsNothing);
      env.notificationConnected = false;
      await _paymentChanged(t);
      expect(find.text('未连接，重新开启'), findsOneWidget);
      expect(env.calls.where((m) => m == 'paymentSettings'), hasLength(1));
      expect(env.calls, isNot(contains('paymentConfig')));
      expect(env.ledger.book.options['payment.grant'], grant);
      expect(env.ledger.book.options['payment.auto'], isTrue);
      expect(env.ledger.book.records, isEmpty);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'result capture stays active when notifications disconnect and can still be disabled',
    (t) async {
      final env = PaymentFixture()
        ..notifications = true
        ..notificationConnected = false
        ..screen = true;
      await env.start(t, configured: true);
      await _openPaymentSettings(t);
      expect(
        find.descendant(of: id('payment-notices'), matching: find.text('自动入账')),
        findsOneWidget,
      );
      await tapPayment(t, id('payment-notices'));
      expect(find.textContaining('支付成功页已连接'), findsOneWidget);
      expect(find.text('未连接，重新开启'), findsOneWidget);
      await tapPayment(t, id('payment.notifications'));
      expect(env.settings['notifications'], isFalse);
      expect(env.settings['screen'], isTrue);
      expect(find.text('未连接，重新开启'), findsNothing);
      expect(find.textContaining('支付成功页已连接'), findsOneWidget);
      expect(find.text('可撤销'), findsOneWidget);
      await tapPayment(t, id('payment.notifications'));
      expect(find.textContaining('读取所有通知'), findsOneWidget);
      expect(find.textContaining('请在系统设置中允许'), findsNothing);
      await tapPayment(t, find.text('取消').last);
      expect(env.calls, isNot(contains('paymentSettings')));
      expect(env.calls, isNot(contains('paymentScreenSettings')));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'legacy notification bridge stays active and disconnect never discards queued results',
    (t) async {
      final env = PaymentFixture()..notifications = true;
      await env.start(t, configured: true);
      await _openPaymentSettings(t);
      await tapPayment(t, id('payment-notices'));
      expect(find.textContaining('支付通知已连接'), findsOneWidget);
      env.notificationConnected = false;
      env.queue.add({...env.row('9', page: false), 'outgoing': true});
      await _paymentChanged(t);
      expect(find.text('未连接，重新开启'), findsOneWidget);
      expect(id('payment-inbox'), findsOneWidget);
      expect(env.queue, hasLength(1));
      expect(env.ledger.book.records, isEmpty);
      expect(env.ledger.book.balance('c'), 9000);
      expect(env.calls, everyElement('paymentRead'));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'awaiting collection produces a status only and shows missing access',
    (t) async {
      final env = PaymentFixture()
        ..waiting = true
        ..screen = true;
      await env.start(t, configured: true);
      expect(id('home-payments'), findsNothing);
      await tapPayment(t, id('dock-search'));
      await t.enterText(id('global-query'), '自动记账');
      await t.pumpAndSettle();
      await tapPayment(t, id('action-自动记账'));
      expect(find.textContaining('转账待对方收款'), findsOneWidget);
      expect(find.textContaining('支付成功页已连接'), findsOneWidget);
      expect(
        find.descendant(
          of: id('payment.notifications.access'),
          matching: find.text('去授权'),
        ),
        findsOneWidget,
      );
      expect(env.ledger.book.records, isEmpty);
      expect(env.ledger.book.balance('c'), 9000);
      expect(env.calls, isNot(contains('paymentConsume')));
    },
  );

  testWidgets(
    'switching from the example returns to automatic entry, with no implicit grants',
    (t) async {
      final env = PaymentFixture();
      env.ledger.sample = LedgerBook.showcase();
      env.ledger.demo = true;
      await env.start(t);
      await tapPayment(t, id('dock-search'));
      await t.enterText(id('global-query'), '自动记账');
      await t.pumpAndSettle();
      await tapPayment(t, id('action-自动记账'));
      expect(env.calls, isEmpty);
      expect(id('payment-beta'), findsNothing);
      expect(id('payment-status'), findsNothing);
      await tapPayment(t, id('payment-personal'));
      await tapPayment(t, find.text('切换').last);
      expect(env.ledger.demo, isFalse);
      expect(id('notice-wx'), findsOneWidget);
      expect(env.ledger.book.records, isEmpty);
      expect(env.settings, isEmpty);
      expect(env.calls, everyElement('paymentRead'));
    },
  );

  testWidgets(
    'new user can decline, enable and pause result capture without granting notifications',
    (t) async {
      final env = PaymentFixture();
      await env.start(t);
      expect(env.calls, isEmpty);
      await tapPayment(t, id('dock-search'));
      await t.enterText(id('global-query'), '自动记账');
      await t.pumpAndSettle();
      await tapPayment(t, id('action-自动记账'));
      await tapPayment(t, id('notice-wx'));
      expect(env.settings['notifications'], isFalse);
      expect(env.settings['screen'], isFalse);
      await tapPayment(t, id('payment-account-wx'));
      expect(id('payment-new-account'), findsOneWidget);
      await tapPayment(t, id('payment-new-account'));
      await tapPayment(t, id('card-save'));
      expect(find.text('请填写账户名称'), findsOneWidget);
      final name = find.descendant(
        of: id('bank-name'),
        matching: find.byType(EditableText),
      );
      expect(t.widget<EditableText>(name).focusNode.hasFocus, isTrue);
      FocusManager.instance.primaryFocus?.unfocus();
      await t.pumpAndSettle();
      expect(
        t.getSize(id('card-preview-name')).height,
        greaterThanOrEqualTo(48),
      );
      await tapPayment(t, id('card-preview-name'));
      expect(t.widget<EditableText>(name).focusNode.hasFocus, isTrue);
      await t.enterText(name, '通勤卡');
      await t.pumpAndSettle();
      await tapPayment(t, id('card-save'));
      expect(
        env.ledger.book.options['payment.wx.account'],
        env.ledger.book.accounts.single.id,
      );
      expect(find.text('通勤卡'), findsOneWidget);
      expect(env.ledger.book.options['payment.auto'], isFalse);
      await tapPayment(t, id('payment.notifications'));
      expect(find.textContaining('读取所有通知'), findsOneWidget);
      expect(find.textContaining('不保存通知原文'), findsOneWidget);
      expect(find.textContaining('请在系统设置中允许'), findsOneWidget);
      await tapPayment(t, find.text('取消').last);
      expect(env.calls, isNot(contains('paymentSettings')));
      await tapPayment(t, id('payment.screen'));
      expect(find.textContaining('无障碍服务可读取屏幕'), findsOneWidget);
      expect(find.textContaining('不操作屏幕'), findsOneWidget);
      await tapPayment(t, find.text('取消').last);
      expect(env.settings['screen'], isFalse);
      expect(env.calls, isNot(contains('paymentScreenSettings')));
      await tapPayment(t, id('payment.screen'));
      await tapPayment(t, find.text('同意并开启'));
      expect(env.settings['screen'], isTrue);
      expect(env.settings['notifications'], isFalse);
      expect(env.settings['pictures'], isFalse);
      expect(env.calls, contains('paymentScreenSettings'));
      expect(id('payment.screen.access'), findsOneWidget);
      env.screen = true;
      await tapPayment(t, find.byIcon(Icons.refresh_rounded).last);
      await tapPayment(t, id('payment-pictures'));
      expect(find.textContaining('不保存原图'), findsOneWidget);
      await tapPayment(t, find.text('同意并开启'));
      expect(env.settings['pictures'], isTrue);
      await tapPayment(t, id('payment.screen'));
      expect(env.settings['screen'], isFalse);
      expect(env.settings['pictures'], isFalse);
      expect(find.text('开启支付成功页'), findsOneWidget);
      expect(env.calls, isNot(contains('paymentSettings')));
      expect(env.ledger.book.records, isEmpty);
    },
  );

  testWidgets(
    'only granted sources post, no double count when both transports arrive',
    (t) async {
      final env = PaymentFixture()..screen = true;
      env.queue.addAll([
        env.row('a', strict: false, order: 'a' * 32),
        env.row('b', order: 'a' * 32),
        env.row('c', page: false, fen: 1200),
      ]);
      await env.start(t, configured: true);
      expect(env.ledger.book.balance('c'), 7920);
      expect(env.queue.single['id'], 'c' * 32);
      expect(id('home-payments'), findsOneWidget);
      await tapPayment(t, id('home-payments'));
      await tapPayment(t, id('ignore-${'c' * 32}'));
      expect(env.queue, isEmpty);
      expect(env.ledger.book.records, hasLength(1));
    },
  );

  testWidgets(
    'one platform order with conflicting totals stays pending, editable and local',
    (t) async {
      final env = PaymentFixture()..screen = true;
      env.queue.addAll([
        env.row('a', order: 'a' * 32),
        env.row('b', order: 'a' * 32, fen: 2020),
      ]);
      await env.start(t, configured: true);
      expect(env.ledger.book.records, isEmpty);
      await tapPayment(t, id('home-payments'));
      expect(find.text('同一订单的金额不同'), findsWidgets);
      final key = 'a' * 32;
      await tapPayment(t, id('merchant-$key'));
      await t.enterText(find.byType(EditableText).last, '楼下早餐');
      await t.pumpAndSettle();
      await tapPayment(t, find.text('保存').last);
      expect(find.text('楼下早餐'), findsOneWidget);
      await tapPayment(t, id('confirm-$key'));
      await tapPayment(t, find.text('仍然记入'));
      expect(env.ledger.book.records.values.single.title, '楼下早餐');
      expect(env.queue, hasLength(1));
      expect(env.ledger.book.balance('c'), 7920);
    },
  );

  testWidgets('a failed save does not acknowledge the receipt', (t) async {
    final env = PaymentFixture()..screen = true;
    env.ledger.write = false;
    env.queue.add(env.row('1'));
    await env.start(t, configured: true);
    expect(env.queue, hasLength(1));
    expect(env.calls, isNot(contains('paymentConsume')));
  });
}
