import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/main.dart' show device;
import 'package:ledger/payment_detail.dart';
import 'package:ledger/services.dart' show paymentCaptureEnabled;
import 'package:material_ui/material_ui.dart' show AppLifecycleState;

import 'payment_harness.dart';
import 'studio_harness.dart' show id;

const _jd = '''
微信支付
支付成功
¥10.90
京东商城
原价 11.00元
优惠 -¥0.10
''';

Future<void> _open(WidgetTester t, PaymentFixture f) async {
  await f.start(t, configured: true);
  await tapPayment(t, id('dock-search'));
  await t.enterText(id('global-query'), '自动记账');
  await t.pumpAndSettle();
  await tapPayment(t, id('action-自动记账'));
  await tapPayment(t, id('payment-details'));
}

void main() {
  late LedgerBook b;
  var serial = 0;
  List<PaymentReceipt> read(String text) => PaymentDetail.supplement(
    b,
    text,
    nonce: () => (++serial).toRadixString(16).padLeft(32, '0'),
  );
  setUp(() {
    setBookDay(sampleDay);
    b = LedgerBook.blank()
      ..accounts.addAll([Account('a', '饭卡', 30000), Account('b', '现金', 0)])
      ..options.addAll({
        'payment.wx.account': 'a',
        'payment.wx': true,
        'payment.auto': true,
        'payment.notifications': true,
        'payment.grant': 'approved',
      });
  });

  test(
    'one picker accepts mixed platforms and keeps settlement IDs compatible',
    () {
      final wx = read(samplePaymentDetail).single;
      final ali = read(
        samplePaymentDetail
            .replaceFirst('零钱', '花呗')
            .replaceFirst('交易单号', '支付宝交易号'),
      ).single;
      expect((wx.source, ali.source), ('wx', 'ali'));
      expect(wx.orderId, '51ad62ef74bdf3e41cf7c3adafab6875');
      expect(ali.orderId, isNot(wx.orderId));
      final crop = read(samplePaymentDetail.replaceFirst('-18.00', '￥18.00'))
          .single;
      expect(crop.imageDraft, isTrue);
      expect(crop.orderId, wx.orderId);
      expect(crop.canPost(b), isFalse);
      wx.post(b);
      expect(crop.processed(b), isTrue);
      expect(b.balance('a'), 28200);
      expect(
        jsonEncode(encodeBook(b)),
        isNot(contains('420000248820261224001')),
      );
    },
  );

  test('payment result and a bare crop retain known fields without guessing a date, card or direction', () {
    final jd = read('09:46\n$_jd').single;
    expect((jd.source, jd.fen, jd.name), ('wx', 1090, '京东商城'));
    expect(jd.account(b), isEmpty);
    expect(jd.scan!.hasDate || jd.scan!.hasTime, isFalse);
    expect(jd.scan!.uncertainFlow, isFalse);
    expect(() => jd.post(b), throwsFormatException);
    final crop = read('晴天书店\n¥17.20').single;
    expect((crop.source, crop.fen, crop.name), ('', 1720, '晴天书店'));
    expect(crop.scan!.uncertainFlow, isTrue);
    expect(crop.scan!.draft.transcript, isNull);
    expect(crop.account(b), isEmpty);
    expect(
      read('支付成功\n实付 ¥12.88\n创建时间 2026-12-28 10:14').single.scan!.hasDate,
      isFalse,
    );
    final missing = read('微信支付\n支付成功\n商户名称 晴天书店').single;
    expect((missing.name, missing.fen), ('晴天书店', 0));
    expect(read('').single.imageDraft, isTrue);
    expect(b.records, isEmpty);
  });

  test(
    'notification grammar, list rows and credit direction stay separate',
    () {
      final notification = read(
        '微信支付\n你向京东商城付款177.63元\n付款时间\n2026年12月29日 11:12:13',
      ).single;
      expect(
        (notification.name, notification.fen, notification.clock),
        ('京东商城', 17763, '11:12'),
      );
      expect(notification.scan!.uncertainFlow, isFalse);
      final list = read(
        '支付宝账单\n新月食堂 -10.90\n12-24 08:55\n转账-测试对象 +18.20\n12-23 14:30\n春日文具 -8.50\n12-23 07:50',
      );
      expect(list.map((r) => r.fen), [1090, 1820, 850]);
      expect(
        list.every((r) => r.source == 'ali' && r.scan!.inferredYear),
        isTrue,
      );
      final credit = list[1];
      expect(credit.name, isEmpty);
      expect(credit.outgoing, isFalse);
      expect(credit.candidate(b).income, isTrue);
      expect(credit.scan!.draft.title, isEmpty);
      expect(() => credit.post(b), throwsFormatException);
      final category = b.categories.firstWhere((c) => c.income && !c.hidden);
      final posted = credit
          .reviewedImage(
            Entry(
              -6,
              '14:30',
              '测试收入',
              1820,
              category.icon,
              categoryId: category.id,
              flow: Flow.income,
              account: 'a',
            ),
          )
          .post(b);
      expect((posted.income, b.balance('a')), (true, 31820));
    },
  );

  test('pending and failed transfers, conflicts and refunds never fall back to ordinary expense', () {
    for (final text in [
      '微信转账\n向测试对象转账 10.80元\n待对方收款',
      '支付成功\n¥102.00\n收款方\n星星商店\n支付未完成',
      '转账成功\n¥25.00\n等待对方收款',
      '微信支付\n支付失败\n¥18.00',
      '微信支付\n退款到账\n+4.20',
      sampleRefundDetail.replaceFirst('520000248820261224001', ''),
      sampleRefundDetail.replaceFirst('+4.20', '-4.20'),
      '付款成功\n-18.00\n已退回',
    ]) {
      expect(read(text), isEmpty, reason: text);
    }
    final refund = read(sampleRefundDetail).single;
    expect(refund.refund, isTrue);
    expect(refund.purchases(b), isEmpty);
    expect(() => refund.post(b), throwsFormatException);
    expect(b.records, isEmpty);
  });

  test('an outgoing draft needs a time and a second account before it can move money', () {
    final transfer = read('微信转账\n转账给测试对象\n转账成功\n¥15.80').single;
    expect(transfer.outgoing, isTrue);
    expect((transfer.name, transfer.fen), ('', 1580));
    expect(transfer.scan!.draft.title, isEmpty);
    expect(
      () => transfer.forAccount('a').postTransfer(b, 'b'),
      throwsFormatException,
    );
    expect(
      () => transfer.reviewedImage(transfer.candidate(b)),
      throwsFormatException,
    );
    final confirmed = transfer.confirmedOutgoing(
      sampleDay.add(const Duration(hours: 8)),
      1580,
    );
    expect(() => confirmed.post(b), throwsFormatException);
    expect(() => confirmed.postTransfer(b, 'a'), throwsFormatException);
    confirmed.forAccount('a').postTransfer(b, 'b');
    expect(
      (b.balance('a'), b.balance('b'), b.budgetStatus().spent),
      (28420, 1580, 0),
    );
    expect(jsonEncode(encodeBook(b)), isNot(contains('测试对象')));
  });

  test('a delayed notification cannot auto-post a reviewed crop under a different card and name', () {
    final crop = read('晴天书店\n¥17.20').single;
    final notice = PaymentReceipt(
      'e' * 32,
      'wx',
      sampleDay.add(const Duration(hours: 12, minutes: 2)),
      '晴天文创有限公司',
      1720,
      true,
      'approved',
    );
    expect(notice.canPost(b), isTrue);
    expect(notice.overlapsDetail(crop), isTrue);
    final entry = const Entry(
      0,
      '12:00',
      '晴天书店',
      1720,
      Kind.market,
      categoryId: 'market',
      note: '便签本',
      excludeBudget: true,
      account: 'b',
    );
    final reviewed = crop.reviewedImage(entry);
    expect(b.records, isEmpty);
    final posted = reviewed.post(b);
    expect((posted.note, posted.excludeBudget), ('便签本', true));
    expect(notice.canPost(b), isFalse);
    expect(notice.match(b)?.entry, posted);
    final later = read('晴天书店\n¥17.20').single
        .reviewedImage(entry.copy(time: '19:24'));
    expect(later.match(b)?.entry, posted);
    expect(later.processed(b), isFalse);
    final yesterday = read('晴天书店\n¥17.20').single
        .reviewedImage(entry.copy(day: -1));
    expect(yesterday.match(b), isNull);
    expect(() => reviewed.post(b), throwsFormatException);
    expect(
      (b.balance('a'), b.balance('b'), b.budgetStatus().spent),
      (30000, -1720, 0),
    );
  });

  if (!paymentCaptureEnabled) return;

  testWidgets(
    'masked merchants may use a known channel after individual confirmation only',
    (t) async {
      final f = PaymentFixture()..screen = true;
      f.images.add(
        '微信支付\n6月14日 10:14\n微信支付凭证\n付款金额\n¥19.60\n查看账单详情\n6月25日 15:16\n微信支付凭证\n付款金额\n¥6.00\n查看账单详情',
      );
      await _open(t, f);
      expect(find.text('微信支付'), findsNWidgets(2));
      expect(find.text('确认记入'), findsNWidgets(2));
      expect(f.ledger.book.records, isEmpty);
      await tapPayment(t, find.text('确认记入').first);
      final item = f.ledger.book.records.values.single;
      expect(
        (item.title, item.raw, item.time, item.account),
        ('微信支付', 1960, '10:14', ''),
      );
      expect(f.ledger.book.merchants, isEmpty);
      await tapPayment(t, find.text('忽略'));
      expect(f.ledger.saved, 1);
      expect(f.ledger.book.balance('c'), 9000);
      expect(find.text('已全部处理'), findsOneWidget);
    },
  );

  testWidgets(
    'picker results wait for the native unlock response and never trigger cleanup',
    (t) async {
      final f = PaymentFixture();
      await _open(t, f);
      final released = Completer<List<String>>();
      final calls = <String>[];
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(device, (
        call,
      ) async {
        calls.add(call.method);
        if (call.method == 'pickReceipts') return released.future;
        if (call.method == 'paymentRead') return {'rows': '[]'};
        return null;
      });
      await t.tap(id('payment-details'));
      await t.pump();
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpAndSettle();
      expect(find.text('京东商城'), findsNothing);
      expect(f.ledger.book.records, isEmpty);
      released.complete([_jd]);
      await t.pumpAndSettle();
      expect(find.text('京东商城'), findsOneWidget);
      expect(f.ledger.book.records, isEmpty);
      expect(calls.where((s) => s == 'pickReceipts'), hasLength(1));
      expect(calls, isNot(contains('semanticExtract')));
    },
  );

  testWidgets('a failed queue refresh leaves the screenshot review available', (
    t,
  ) async {
    final f = PaymentFixture()..failRead = true;
    f.images.add(_jd);
    await _open(t, f);
    expect(find.text('京东商城'), findsOneWidget);
    await tapPayment(t, find.text('补全信息'));
    await tapPayment(t, id('key-完成'));
    f.failRead = false;
    await tapPayment(t, find.text('确认记入'));
    expect(f.ledger.saved, 1);
    expect(f.ledger.book.records.values.single.raw, 1090);
    expect(find.text('已全部处理'), findsOneWidget);
  });

  testWidgets(
    'correct one amount, verify the printed month/day, and post two rows without leaving review',
    (t) async {
      final f = PaymentFixture();
      f.images.add('支付宝账单\n云朵食堂 -18.90\n12-24 08:55\n春日文具 -8.50\n12-23 07:50');
      await _open(t, f);
      expect(find.text('核对年份'), findsNothing);
      final date = find.text('2026? 12月24日 08:55');
      expect(date, findsOneWidget);
      expect(
        find.bySemanticsLabel(RegExp('推定年份为 2026 年，待确认，12月24日 08:55')),
        findsOneWidget,
      );
      await tapPayment(t, date);
      await tapPayment(t, id('key-9'));
      await tapPayment(t, id('key-完成'));
      expect(f.ledger.book.records, isEmpty);
      expect(date, findsNothing);
      expect(find.text('2026? 12月23日 07:50'), findsOneWidget);
      await tapPayment(t, find.text('确认记入').first);
      expect(f.ledger.saved, 1);
      await tapPayment(t, find.text('确认记入'));
      expect(f.ledger.saved, 2);
      expect(f.ledger.book.records.values.map((r) => (r.raw, r.day, r.time)), [
        (900, -5, '08:55'),
        (850, -6, '07:50'),
      ]);
      expect(find.text('已全部处理'), findsOneWidget);
    },
  );

  testWidgets(
    'picker cancellation leaves settings alone and opens no empty editor',
    (t) async {
      final f = PaymentFixture();
      await _open(t, f);
      expect(id('payment-details'), findsOneWidget);
      expect(id('detail-wx'), findsNothing);
      expect(find.text('手动补记'), findsNothing);
      expect(find.text('已全部处理'), findsNothing);
      expect(f.ledger.book.records, isEmpty);
    },
  );

  testWidgets(
    'editable screenshot result survives a blank image and a pending transfer; repeat is challenged',
    (t) async {
      final f = PaymentFixture();
      f.images.addAll([_jd, '', '微信转账\n转账12.00元\n待对方收款']);
      final previous = f.ledger.book.draft = {'title': '待记', 'amount': '3'};
      await _open(t, f);
      expect(find.text('京东商城'), findsOneWidget);
      expect(find.text('手动补记'), findsOneWidget);
      expect(find.text('核对转出'), findsNothing);
      expect(find.textContaining('缺日期'), findsOneWidget);
      await tapPayment(t, find.text('补全信息'));
      await tapPayment(t, id('key-完成'));
      expect(f.ledger.book.records, isEmpty);
      expect(f.ledger.book.draft, same(previous));
      await tapPayment(t, find.text('确认记入'));
      expect(f.ledger.book.records.values.single.raw, 1090);
      expect(f.ledger.saved, 1);
      expect(f.ledger.book.balance('c'), 9000);
      await tapPayment(t, find.text('忽略'));
      expect(find.text('已全部处理'), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      f.images.removeRange(1, f.images.length);
      await tapPayment(t, id('payment-details'));
      await tapPayment(t, find.text('补全信息'));
      await tapPayment(t, id('key-完成'));
      expect(find.text('疑似重复'), findsOneWidget);
      await tapPayment(t, find.text('确认记入'));
      await tapPayment(t, find.text('同一笔'));
      expect(f.ledger.book.records, hasLength(1));
      expect(f.ledger.book.draft, same(previous));
    },
  );

  testWidgets(
    'manual entry from unreadable image preserves a draft and posts once',
    (t) async {
      final f = PaymentFixture();
      f.images.add('');
      await _open(t, f);
      await tapPayment(t, find.text('手动补记'));
      await tapPayment(t, id('key-5'));
      await tapPayment(t, id('key-完成'));
      expect(f.ledger.book.records, isEmpty);
      await tapPayment(t, find.text('确认记入'));
      expect(f.ledger.book.records.values.single.raw, 500);
      expect(f.ledger.saved, 1);
    },
  );
}
