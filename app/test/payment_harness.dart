import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/main.dart';
import 'package:ledger/storage.dart';
import 'package:material_ui/material_ui.dart' hide Flow;

class PaymentTestLedger extends Library {
  PaymentTestLedger() : super(Directory('.'), clock: () => sampleDay) {
    demo = false;
    personal = LedgerBook.blank();
    preferences = {'brandAsked': true, 'summaryFirst': true};
  }
  bool write = true;
  int saved = 0;
  @override
  Future<bool> changeBook(bool target, {DateTime? clock}) async {
    demo = target;
    return true;
  }

  @override
  Future<bool> save({bool prefsOnly = false}) async {
    if (write && !prefsOnly) saved = book.records.length;
    return write;
  }
}

class PaymentFixture {
  final ledger = PaymentTestLedger();
  final queue = <Json>[];
  final images = <String>[];
  String recent = '';
  bool legacy = false;
  final calls = <String>[];
  bool notifications = false, screen = false, waiting = false;
  bool? notificationConnected, screenEnabled;
  bool failRead = false, failConsume = false;
  Future<void> Function(String method)? beforePayment;
  bool failConfig = false;
  Map settings = {};
  Future<void> start(
    WidgetTester tester, {
    bool configured = false,
    Size size = const Size(393, 852),
  }) async {
    if (configured) {
      ledger.book.accounts.add(Account('c', '饭卡', 9000));
      ledger.book.options.addAll({
        'payment.scope': '0' * 32,
        'payment.grant': '1' * 32,
        'payment.wx': true,
        'payment.wx.account': 'c',
        'payment.screen': true,
        'payment.notifications': true,
        'payment.auto': true,
        if (!legacy) 'payment.reviewedV2': true,
      });
      settings = {'scope': '0' * 32, 'grant': '1' * 32};
    }
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(device, (call) async {
      if (call.method.startsWith('payment')) {
        calls.add(call.method);
        await beforePayment?.call(call.method);
      }
      if (call.method == 'pickReceipts') return images;
      if (call.method == 'paymentRead') {
        if (failRead) throw PlatformException(code: 'read');
        return {
          'granted': notifications,
          if (notificationConnected != null)
            'notificationConnected': notificationConnected,
          'screenGranted': screen,
          if (screenEnabled != null) 'screenEnabled': screenEnabled,
          'waiting': waiting,
          'legacy': legacy,
          'recent': recent,
          'recentAt': sampleDay
              .add(const Duration(hours: 11, minutes: 24))
              .millisecondsSinceEpoch,
          'canReadPictures': true,
          'configured': settings['scope'] == call.arguments,
          'grant': settings['grant'],
          'rows': jsonEncode(queue),
        };
      }
      if (call.method == 'paymentConfig') {
        if (failConfig) throw PlatformException(code: 'config');
        settings = call.arguments as Map;
        legacy = settings['reviewedV2'] != true;
      }
      if (call.method == 'paymentConsume') {
        if (failConsume) throw PlatformException(code: 'consume');
        // A paymentAvailable callback can acknowledge during a guarded pump.
        expectSync(ledger.saved, ledger.book.records.length);
        final ids = (call.arguments as Map)['ids'] as List;
        queue.removeWhere((row) => ids.contains(row['id']));
      }
      if (call.method == 'paymentSettings' ||
          call.method == 'paymentScreenSettings') {
        return true;
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(device, null));
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(Ledger(library: ledger));
    await tester.pumpAndSettle();
  }

  Json row(
    String key, {
    String source = 'wx',
    String app = '',
    String name = '小满食堂',
    int fen = 1080,
    bool strict = true,
    bool page = true,
    String order = '',
  }) => {
    'id': key * 32,
    'source': source,
    if (app.isNotEmpty) 'app': app,
    'time': sampleDay.add(const Duration(hours: 11)).millisecondsSinceEpoch,
    'name': name,
    'fen': fen,
    'strict': strict,
    'screen': page,
    'orderId': order,
    'grant': '1' * 32,
  };
}

const samplePaymentDetail = '''
账单详情
晴天书店
-18.00
当前状态 支付成功
支付时间 2026年12月29日 11:23:54
付款方式 零钱
交易单号 420000248820261224001
''';

const sampleRefundDetail = '''
退款详情
晴天书店
+4.20
退款状态 退款成功
退款时间 2026-12-29 14:26:03
退款单号 520000248820261224001
交易单号 420000248820261224001
''';

Future<void> tapPayment(WidgetTester t, Finder finder) async {
  if (finder.hitTestable().evaluate().isEmpty) {
    await Scrollable.ensureVisible(t.element(finder), alignment: .5);
    await t.pumpAndSettle();
  }
  expect(finder.hitTestable(), findsOneWidget);
  await t.tap(finder);
  await t.pumpAndSettle();
}
