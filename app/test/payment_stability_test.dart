import 'dart:async';

import 'package:flutter/services.dart' show MethodCall;
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/main.dart' show device;
import 'package:ledger/services.dart' show paymentCaptureEnabled;
import 'package:material_ui/material_ui.dart';

import 'payment_harness.dart';
import 'studio_harness.dart' show id;

Future<PaymentFixture> _open(
  WidgetTester t, {
  Size size = const Size(393, 852),
}) async {
  final env = PaymentFixture()
    ..screen = true
    ..notifications = true;
  await env.start(t, configured: true, size: size);
  await tapPayment(t, id('dock-search'));
  await t.enterText(id('global-query'), '自动记账');
  await t.pumpAndSettle();
  await tapPayment(t, id('action-自动记账'));
  return env;
}

Future<void> _notify(WidgetTester t) async {
  await t.binding.defaultBinaryMessenger.handlePlatformMessage(
    device.name,
    device.codec.encodeMethodCall(const MethodCall('paymentAvailable')),
    null,
  );
}

void main() {
  if (!paymentCaptureEnabled) {
    test(
      'payment controls',
      () {},
      skip: 'Run with LEDGER_PAYMENT_CAPTURE=true',
    );
    return;
  }
  testWidgets(
    'the account row expands without a one-frame jump or scrolling its parent',
    (t) async {
      await _open(t, size: const Size(335, 660));
      final scroller = Scrollable.of(t.element(id('notice-ali'))).position;
      scroller.jumpTo(50);
      await t.pumpAndSettle();
      final y = t.getTopLeft(id('notice-ali')).dy;
      final initial = t.getTopLeft(id('notice-union')).dy;
      final offset = scroller.pixels;
      await t.tap(id('notice-ali'));
      await t.pump();
      await t.pump();
      await t.pump(const Duration(milliseconds: 48));
      final during = t.getTopLeft(id('notice-union')).dy;
      await t.pumpAndSettle();
      final end = t.getTopLeft(id('notice-union')).dy;
      expect(during, greaterThan(initial));
      expect(during, lessThan(end));
      expect(t.getTopLeft(id('notice-ali')).dy, y);
      expect(scroller.pixels, offset);
    },
  );
  testWidgets('account choice survives a concurrent permission refresh', (
    t,
  ) async {
    final env = await _open(t);
    await tapPayment(t, id('payment-account-wx'));
    final read = Completer<void>();
    env.beforePayment = (method) async {
      if (method == 'paymentRead') await read.future;
    };
    await _notify(t);
    await t.tap(find.text('未绑定').last);
    await t.pump();
    await t.pump(const Duration(milliseconds: 280));
    expect(env.ledger.book.options['payment.wx.account'], 'c');
    read.complete();
    await t.pumpAndSettle();
    expect(env.ledger.book.options['payment.wx.account'], '');
    expect(env.ledger.book.options['payment.auto'], isFalse);
    expect(env.ledger.book.records, isEmpty);
  });
  testWidgets(
    'review-only inputs and an unbound wallet keep existing automatic links',
    (t) async {
      final env = await _open(t);
      final b = env.ledger.book;
      expect(b.options.containsKey('payment.autoScope'), isFalse);
      await tapPayment(t, id('notice-ali'));
      await tapPayment(t, id('notice-union'));
      await tapPayment(t, id('payment-account-union'));
      await tapPayment(t, find.text('饭卡').last);
      await tapPayment(t, id('payment-shops'));
      await tapPayment(t, id('notice-jd'));
      await tapPayment(t, id('payment-shops'));
      await tapPayment(t, id('payment-pictures'));
      await tapPayment(t, find.text('同意并开启').last);
      expect(b.options['payment.auto'], isTrue);
      expect(b.options['payment.autoScope'], {
        'wx': 'c',
        'notifications': true,
        'screen': true,
      });
      expect(id('payment-auto-extend'), findsNothing);
      env.queue.addAll([
        env.row('a', fen: 101),
        {...env.row('b', fen: 202), 'grant': env.settings['grant']},
        {
          ...env.row('c', fen: 303, source: 'ali'),
          'grant': env.settings['grant'],
        },
        {
          ...env.row('d', fen: 404, source: 'union'),
          'grant': env.settings['grant'],
        },
      ]);
      await _notify(t);
      await t.pumpAndSettle();
      expect(b.balance('c'), 8798);
      expect(env.queue.map((e) => e['fen']), [101, 303, 404]);
    },
  );
  testWidgets(
    'a new account needs explicit approval, without promoting old receipts',
    (t) async {
      final env = await _open(t);
      final b = env.ledger.book;
      b.accounts.add(Account('d', '通勤卡', 5000));
      await tapPayment(t, id('notice-ali'));
      await tapPayment(t, id('payment-account-ali'));
      await tapPayment(t, find.text('通勤卡').last);
      final grant = env.settings['grant'];
      env.queue.add({...env.row('a', source: 'ali'), 'grant': grant});
      await _notify(t);
      await t.pumpAndSettle();
      expect(b.records, isEmpty);
      await tapPayment(t, id('payment-auto-extend'));
      expect(find.textContaining('支付宝 → 通勤卡'), findsOneWidget);
      await tapPayment(t, find.text('取消').last);
      expect(env.settings['grant'], grant);
      await tapPayment(t, id('payment-auto-extend'));
      await tapPayment(t, find.text('开启').last);
      expect(id('payment-auto-extend'), findsNothing);
      expect(b.records, isEmpty);
      expect(env.queue, hasLength(1));
      env.queue.add({
        ...env.row('b', source: 'ali', fen: 1270),
        'grant': env.settings['grant'],
      });
      await _notify(t);
      await t.pumpAndSettle();
      expect(env.queue.single['id'], 'a' * 32);
      expect(b.balance('d'), 3730);
      await tapPayment(t, id('payment-account-ali'));
      await tapPayment(t, find.text('饭卡').last);
      expect(b.options['payment.autoScope'], {
        'wx': 'c',
        'notifications': true,
        'screen': true,
      });
      expect(id('payment-auto-extend'), findsOneWidget);
    },
  );
  testWidgets(
    'a reenabled method stays review only while the other method still posts',
    (t) async {
      final env = await _open(t);
      final b = env.ledger.book;
      await tapPayment(t, id('payment.notifications'));
      await tapPayment(t, id('payment.notifications'));
      await tapPayment(t, find.text('同意并开启').last);
      expect(b.options['payment.autoScope'], {'wx': 'c', 'screen': true});
      expect(id('payment-auto-extend'), findsOneWidget);
      env.queue.addAll([
        {...env.row('a', page: false), 'grant': env.settings['grant']},
        {...env.row('b', fen: 500), 'grant': env.settings['grant']},
      ]);
      await _notify(t);
      await t.pumpAndSettle();
      expect(b.balance('c'), 8500);
      expect(env.queue.single['id'], 'a' * 32);
      await tapPayment(t, id('payment.screen'));
      expect(b.options['payment.auto'], isFalse);
      expect(b.options['payment.autoScope'], isEmpty);
      expect(b.balance('c'), 8500);
    },
  );
  testWidgets(
    'account editor owns the keyboard and focus while the underlying list stays in place',
    (t) async {
      final env = await _open(t, size: const Size(360, 720));
      final list = find.byKey(
        const PageStorageKey('payment-settings-list'),
        skipOffstage: false,
      );
      final height = t.getSize(list).height;
      await tapPayment(t, id('payment-account-wx'));
      await tapPayment(t, id('payment-new-account'));
      final input = find.descendant(
        of: id('bank-name'),
        matching: find.byType(EditableText),
      );
      await t.enterText(input, '储值账户');
      final focus = t.widget<EditableText>(input).focusNode;
      expect(focus.hasFocus, isTrue);
      t.view.viewInsets = const FakeViewPadding(bottom: 245);
      await t.pump();
      await _notify(t);
      await t.pumpAndSettle();
      expect(t.getSize(list).height, height);
      expect(t.widget<EditableText>(input).focusNode, same(focus));
      expect(focus.hasFocus, isTrue);
      expect(t.widget<EditableText>(input).controller.text, '储值账户');
      t.view.resetViewInsets();
      await t.pumpAndSettle();
      await tapPayment(t, id('card-save'));
      expect(
        env.ledger.book.nameOf(
          env.ledger.book.options['payment.wx.account'] as String,
        ),
        '储值账户',
      );
      expect(t.getSize(list).height, height);
    },
  );
  testWidgets(
    'failed save restores an ungranted option and failed native apply restores the account',
    (t) async {
      final env = await _open(t);
      env.ledger.write = false;
      await tapPayment(t, id('notice-ali'));
      expect(id('payment-account-ali'), findsNothing);
      expect(env.calls, isNot(contains('paymentConfig')));
      expect(env.ledger.book.options['payment.grant'], '1' * 32);
      env.ledger.write = true;
      env.failConfig = true;
      await tapPayment(t, id('payment-account-wx'));
      await tapPayment(t, find.text('未绑定').last);
      expect(env.ledger.book.options['payment.wx.account'], 'c');
      expect(env.ledger.book.options['payment.grant'], '1' * 32);
      expect(find.text('重新绑定本机'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    },
  );
  testWidgets(
    'resume updates real permission and shows a precise status for each result',
    (t) async {
      final env = await _open(t);
      env.screen = false;
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpAndSettle();
      expect(id('payment.screen.access'), findsOneWidget);
      expect(env.ledger.book.options['payment.screen'], isTrue);
      env.screen = true;
      for (final (code, label, reason) in [
        ('noSuccess', '未确认付款成功', '可能仍在收银台'),
        ('missingAmount', '未读到实付金额', '页面显示付款成功'),
        ('ambiguousAmount', '实付金额不明确', '无法确定哪一项'),
      ]) {
        env.recent = code;
        await _notify(t);
        await t.pumpAndSettle();
        expect(id('payment.screen.access'), findsNothing);
        expect(find.text(label), findsOneWidget);
        await tapPayment(t, id('payment-recent'));
        expect(find.textContaining(reason), findsOneWidget);
        await t.binding.handlePopRoute();
        await t.pumpAndSettle();
      }
      expect(env.ledger.book.records, isEmpty);
      expect(env.calls, isNot(contains('paymentConfig')));
    },
  );
  testWidgets(
    'save and native read keep the account arrow, switch tone and surrounding rows stable',
    (t) async {
      final env = await _open(t);
      final config = Completer<void>(), read = Completer<void>();
      env.beforePayment = (method) async {
        if (method == 'paymentConfig') await config.future;
        if (method == 'paymentRead') await read.future;
      };
      final account = id('payment-account-wx');
      final arrow = find.descendant(
        of: account,
        matching: find.byIcon(Icons.chevron_right_rounded),
      );
      final fixed = t.getRect(arrow);
      final wallet = t.element(id('notice-wx'));
      final initial = t.getRect(id('notice-union'));
      final reads = env.calls.where((m) => m == 'paymentRead').length;
      void stable() {
        expect(arrow, findsOneWidget);
        expect(t.getRect(arrow), fixed);
        expect(t.element(id('notice-wx')), same(wallet));
        expect(t.getRect(id('notice-union')), initial);
        final fade = find.descendant(
          of: id('notice-wx'),
          matching: find.byType(Opacity),
        );
        expect(
          t.widgetList<Opacity>(fade).every((w) => w.opacity == 1),
          isTrue,
        );
      }

      await t.tap(id('notice-ali'));
      await t.pump();
      stable();
      await t.pump(const Duration(milliseconds: 200));
      stable();
      // A system metric change also rebuilds MediaQuery consumers.
      t.view.viewInsets = const FakeViewPadding(bottom: 120);
      await t.pump();
      await t.pump(const Duration(milliseconds: 220));
      stable();
      t.view.resetViewInsets();
      expect(find.byType(CircularProgressIndicator), findsWidgets);
      await _notify(t);
      await _notify(t);
      config.complete();
      await t.pump();
      await t.pump(const Duration(milliseconds: 180));
      stable();
      read.complete();
      await t.pumpAndSettle();
      expect(env.calls.where((m) => m == 'paymentRead').length, reads + 1);
      expect(id('payment-account-ali'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    },
  );
}
