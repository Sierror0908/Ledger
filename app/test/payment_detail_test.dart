import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/payment_detail.dart';
import 'package:ledger/services.dart' show paymentCaptureEnabled;

import 'payment_harness.dart';
import 'studio_harness.dart' show id;

PaymentReceipt? _detail(
  String text, {
  String key = 'a',
  String source = 'wx',
}) => PaymentDetail.parse(source, text, id: key * 32);

LedgerBook _book() => LedgerBook.blank()
  ..accounts.addAll([Account('a', '主卡', 100000), Account('b', '备用卡', 0)])
  ..options.addAll({
    'payment.wx.account': 'a',
    'payment.wx': true,
    'payment.auto': true,
    'payment.notifications': true,
    'payment.grant': 'approved',
  });

Future<void> _settings(WidgetTester t) async {
  await tapPayment(t, id('dock-search'));
  await t.enterText(id('global-query'), '自动记账');
  await t.pumpAndSettle();
  await tapPayment(t, id('action-自动记账'));
}

void main() {
  setUp(() => setBookDay(sampleDay));
  test('signed WeChat and Alipay details use settlement time and safe order digest', () {
    final row = _detail(samplePaymentDetail)!;
    expect((row.name, row.fen, row.clock, row.day), ('晴天书店', 1800, '11:23', 0));
    expect(row.orderId, '51ad62ef74bdf3e41cf7c3adafab6875');
    expect(row.canPost(_book()), isFalse);
    final ali = _detail(
      samplePaymentDetail
          .replaceFirst('-18.00', '支出：￥1,234.5元')
          .replaceFirst('支付时间 ', '付款时间\n')
          .replaceFirst('交易单号', '支付宝交易号'),
      source: 'ali',
    )!;
    expect((ali.fen, ali.source, ali.clock), (123450, 'ali', '11:23'));
    expect(ali.orderId, isNot(row.orderId));
    expect(
      _detail(samplePaymentDetail.replaceFirst('交易单号', '商户单号'))!.orderId,
      isEmpty,
    );
    expect(_detail(samplePaymentDetail, source: 'unknown'), isNull);
  });
  test('reject ambiguous totals, unsafe screens, credit direction, invalid dates and uncollected transfers', () {
    for (final text in [
      for (final extra in [
        '二维码收款',
        '聊天记录',
        '待对方收款',
        '验证码',
        '微信红包',
        '退款中',
        '支付失败',
        '−18.00',
        '交易关闭',
        '信用卡还款',
        'USD',
      ])
        '$samplePaymentDetail\n$extra',
      samplePaymentDetail.replaceFirst('-18.00', '+18.00'),
      samplePaymentDetail.replaceFirst('-18.00', '-18.0O'),
      samplePaymentDetail.replaceFirst('支付时间', '创建时间'),
      samplePaymentDetail.replaceFirst('12月29日', '02月31日'),
      samplePaymentDetail.replaceFirst('12月29日', '12月30日'),
      samplePaymentDetail.replaceFirst('支付成功', '转账待收款'),
      sampleRefundDetail.replaceFirst('+4.20', '-4.20'),
    ]) {
      expect(_detail(text), isNull, reason: text);
    }
  });
  test('weak same-price matches prompt without absorbing a different merchant or order', () {
    final b = _book();
    final a = _detail(samplePaymentDetail.replaceFirst('交易单号', '商户单号'))!;
    a.post(b);
    final other = _detail(
      samplePaymentDetail
          .replaceFirst('晴天书店', '雨天花店')
          .replaceFirst('11:23', '11:25'),
      key: 'b',
    )!;
    expect(other.processed(b), isFalse);
    expect(other.match(b), isNotNull);
    other.post(b);
    expect(b.balance('a'), 96400);
    final replay = _detail(samplePaymentDetail, key: 'c')!;
    expect(replay.processed(b), isTrue);
    final conflict = _detail(
      samplePaymentDetail.replaceFirst('18.00', '18.99'),
      key: 'd',
    )!;
    expect(conflict.postedOrder(b), isTrue);
    expect(() => conflict.post(b), throwsFormatException);
    expect(b.records, hasLength(2));
    expect(jsonEncode(encodeBook(b)), isNot(contains('420000248820261224001')));
  });
  test('merchant rules win over normalized suggestions including opt-out', () {
    final b = _book();
    final row = _detail(samplePaymentDetail.replaceFirst('晴天书店', '晴天 · 书店'))!;
    b.setMerchantRule('晴天书店', 'coffee');
    expect(row.merchantCategory(b)?.id, 'coffee');
    b.setMerchantRule('晴天 · 书店', MerchantMemory.off);
    expect(row.merchantCategory(b), isNull);
    b.setMerchantRule('晴天 · 书店', 'food');
    expect(row.merchantCategory(b)?.id, 'food');
  });
  test(
    'transfers enforce two active CNY accounts and do not retain recipients',
    () {
      final b = _book();
      final transfer = _detail(
        samplePaymentDetail
            .replaceFirst('晴天书店', '转账给测试收款方')
            .replaceFirst('支付成功', '转账成功')
            .replaceFirst('18.00', '100.00'),
      )!;
      expect((transfer.name, transfer.outgoing), ('', true));
      expect(() => transfer.post(b), throwsFormatException);
      expect(() => transfer.postTransfer(b, 'a'), throwsFormatException);
      b.card('b')!.archived = true;
      expect(() => transfer.postTransfer(b, 'b'), throwsFormatException);
      expect(b.records, isEmpty);
      b.card('b')!.archived = false;
      final entry = transfer.postTransfer(b, 'b');
      expect(
        (entry.flow, b.balance('a'), b.balance('b'), b.budgetStatus().spent),
        (Flow.transfer, 90000, 10000, 0),
      );
      expect(() => transfer.postTransfer(b, 'b'), throwsFormatException);
    },
  );
  test('the original order limits refund choices and reduces budget spending, never income', () {
    final b = _book();
    final original = _detail(
      samplePaymentDetail.replaceFirst('18.00', '100.00'),
    )!.post(b);
    final draft = _detail(
      sampleRefundDetail.replaceFirst('4.20', '40.00'),
      key: 'b',
    )!;
    expect(draft.account(b), isEmpty);
    expect(() => draft.postRefund(b, original), throwsFormatException);
    final refund = draft.forAccount('a');
    expect(refund.canPost(b), isFalse);
    expect(refund.category(b), isNull);
    expect(refund.purchases(b), [original]);
    expect(() => refund.post(b), throwsFormatException);
    expect(
      () => refund.edited(name: '', fen: 10001).postRefund(b, original),
      throwsFormatException,
    );
    final credit = refund.postRefund(b, original);
    expect(
      (credit.refundOf, b.balance('a'), b.budgetStatus().spent),
      (original.id, 94000, 6000),
    );
    expect(b.records.values.any((e) => e.income), isFalse);
    expect(() => refund.postRefund(b, original), throwsFormatException);
    final second = _detail(
      sampleRefundDetail
          .replaceFirst('4.20', '60.01')
          .replaceFirst('520000248820261224001', '520000248820261224002'),
      key: 'c',
    )!.forAccount('a');
    expect(() => second.postRefund(b, original), throwsFormatException);
    expect((b.refunded(original.id), b.balance('a')), (4000, 94000));
    second
        .edited(name: '', fen: 6000)
        .postRefund(b, original, observedFen: 6001);
    expect(
      (b.refunded(original.id), b.balance('a'), b.budgetStatus().spent),
      (10000, 100000, 0),
    );
  });

  test('a refund without its own reliable identifier is not a credit and a known different order cannot be picked', () {
    final b = _book();
    final original = _detail(samplePaymentDetail)!.post(b);
    for (final invalid in ['', '52000024O820261224001']) {
      expect(
        _detail(
          sampleRefundDetail.replaceFirst('520000248820261224001', invalid),
        ),
        isNull,
      );
    }
    final other = _detail(
      sampleRefundDetail.replaceFirst(
        '420000248820261224001',
        '420000248820261224009',
      ),
      key: 'c',
    )!.forAccount('b');
    expect(other.purchases(b), isEmpty);
    expect(() => other.postRefund(b, original), throwsFormatException);
    final first = _detail(sampleRefundDetail, key: 'e')!.forAccount('b');
    first.postRefund(b, original);
    final replay = _detail(sampleRefundDetail, key: 'f')!.forAccount('a');
    expect(() => replay.postRefund(b, original), throwsFormatException);
    expect(
      (b.refunded(original.id), b.balance('a'), b.balance('b')),
      (420, 98200, 420),
    );
  });
  test('same-source delayed receipt stays manual across changed names and cards without merging either purchase', () {
    final b = _book();
    final detail = _detail(samplePaymentDetail)!.forAccount('b');
    final notice = PaymentReceipt(
      'b' * 32,
      'wx',
      detail.time.add(const Duration(minutes: 2)),
      '晴天图书有限公司',
      1800,
      true,
      'approved',
    );
    expect(notice.canPost(b), isTrue);
    expect(notice.overlapsDetail(detail), isTrue);
    detail.post(b);
    expect(notice.canPost(b), isFalse);
    expect(notice.processed(b), isFalse);
    expect(notice.match(b)?.entry.account, 'b');
    expect((b.balance('a'), b.balance('b')), (100000, -1800));
  });

  if (!paymentCaptureEnabled) return;
  testWidgets(
    'previous auto entry matched by platform order is never posted by manual details again',
    (t) async {
      final f = PaymentFixture()..screen = true;
      f.queue.add(
        f.row('b', fen: 1800, order: _detail(samplePaymentDetail)!.orderId),
      );
      f.images.add(samplePaymentDetail);
      await f.start(t, configured: true);
      expect(f.ledger.book.balance('c'), 7200);
      await _settings(t);
      await tapPayment(t, id('payment-details'));
      await tapPayment(t, id('detail-wx'));
      expect(f.ledger.book.records, hasLength(1));
      expect(f.ledger.book.balance('c'), 7200);
      expect(id('payment-inbox'), findsNothing);
      expect(find.text('确认记入'), findsNothing);
    },
  );
  testWidgets(
    'upgrade keeps legacy queue for review and reuses system grant only after explicit consent',
    (t) async {
      final f = PaymentFixture()
        ..legacy = true
        ..notifications = true
        ..screen = true;
      f.queue.add(f.row('a', page: false));
      await f.start(t, configured: true);
      await _settings(t);
      expect(find.textContaining('升级后识别已暂停'), findsOneWidget);
      expect(id('payment-inbox'), findsOneWidget);
      expect(f.ledger.book.records, isEmpty);
      await tapPayment(t, id('payment.notifications'));
      await tapPayment(t, find.text('同意并开启').last);
      expect(f.calls, isNot(contains('paymentSettings')));
      expect(f.settings['screen'], false);
      expect(f.settings['notifications'], true);
      expect(f.settings['reviewedV2'], true);
      expect(f.ledger.book.options['payment.auto'], false);
      expect(f.ledger.book.options['payment.wx.account'], 'c');
      expect(f.queue, hasLength(1));
      expect(f.ledger.book.records, isEmpty);
    },
  );
  testWidgets(
    'adding details needs no special access and replay does not double charge',
    (t) async {
      final f = PaymentFixture();
      f.images.addAll([samplePaymentDetail, samplePaymentDetail]);
      await f.start(t);
      await _settings(t);
      await tapPayment(t, id('payment-details'));
      await tapPayment(t, id('detail-wx'));
      expect(find.text('晴天书店'), findsOneWidget);
      expect(f.ledger.book.records, isEmpty);
      await tapPayment(t, find.text('确认记入'));
      expect(f.ledger.book.records, hasLength(1));
      expect(f.ledger.saved, 1);
      expect(f.settings, isEmpty);
      expect(f.calls, everyElement('paymentRead'));
      expect(find.text('已全部处理'), findsOneWidget);
    },
  );
  testWidgets(
    'review a screenshot and refund continuously with one posted expense and one linked credit',
    (t) async {
      final f = PaymentFixture()..screen = true;
      f.images.addAll([samplePaymentDetail, sampleRefundDetail]);
      await f.start(t, configured: true);
      await _settings(t);
      await tapPayment(t, id('payment-details'));
      await tapPayment(t, id('detail-wx'));
      expect(f.ledger.book.records, isEmpty);
      await tapPayment(t, find.text('确认记入'));
      final original = f.ledger.book.records.values.single;
      expect(find.text('请选择到账账户'), findsOneWidget);
      await tapPayment(t, find.text('收款账户'));
      await tapPayment(t, find.text('饭卡').last);
      expect(find.text('请选择到账账户'), findsNothing);
      await tapPayment(t, find.text('原消费'));
      await tapPayment(t, id('refund-purchase-${original.id}'));
      await tapPayment(t, find.text('登记退款'));
      await tapPayment(t, find.text('确认退款'));
      final b = f.ledger.book;
      expect(
        (b.refunded(original.id), b.balance('c'), b.budgetStatus().spent),
        (420, 7620, 1380),
      );
      expect(f.ledger.saved, 2);
      expect(f.calls, everyElement('paymentRead'));
    },
  );
  testWidgets(
    'confirmed outgoing can be recorded as an internal transfer, never an expense',
    (t) async {
      final f = PaymentFixture()..screen = true;
      f.ledger.book.accounts.add(Account('s', '备用账户', 0));
      f.queue.add({...f.row('a'), 'outgoing': true});
      await f.start(t, configured: true);
      await tapPayment(t, id('home-payments'));
      await tapPayment(t, id('transfer-${'a' * 32}'));
      await tapPayment(t, find.text('备用账户').last);
      expect(find.textContaining('饭卡 → 备用账户'), findsOneWidget);
      await tapPayment(t, find.text('确认互转'));
      final b = f.ledger.book;
      expect(
        (b.balance('c'), b.balance('s'), b.records.values.single.flow),
        (7920, 1080, Flow.transfer),
      );
      expect(f.queue, isEmpty);
    },
  );
  testWidgets('hidden amounts suppress review, status details and shortcut', (
    t,
  ) async {
    final f = PaymentFixture()
      ..screen = true
      ..recent = 'unverifiedTransfer';
    f.ledger.preferences['hidden'] = true;
    f.queue.add(f.row('a', strict: false));
    await f.start(t, configured: true);
    await _settings(t);
    for (final key in ['payment-details', 'payment-recent', 'payment-inbox']) {
      expect(id(key), findsNothing);
    }
    expect(find.text('小满食堂'), findsNothing);
    expect(f.queue, hasLength(1));
  });
}
