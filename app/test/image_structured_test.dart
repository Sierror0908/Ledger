import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';

void main() {
  late LedgerBook book;
  setUp(() {
    setBookDay(sampleDay);
    book = LedgerBook.blank()..accounts.add(Account('w', '零钱', 7000));
  });
  tearDown(() => setBookDay(sampleDay));

  Map<String, Object> item(
    int amount, {
    String merchant = '',
    String category = '',
    int date = 0,
    int method = 0,
    String flow = '支出',
  }) => {
    'amount': amount,
    'merchant': merchant,
    'flow': flow,
    'date': date,
    'method': method,
    'category': category,
  };

  List<ReceiptScan> read(String ocr, List<Object> output) =>
      ImageStructured.decodePrepared(
        book,
        ImageStructured.prepare(ocr),
        jsonEncode(output),
      );

  test('one receipt combines source rows, never persisting the OCR input', () {
    const ocr =
        '支付成功\n商户名称：晨光茶坊\n实付金额\n￥19.20\n支付时间 2026年12月23日 17:22\n付款方式：零钱\n订单号：789432001';
    final prepared = ImageStructured.prepare(ocr);
    expect(prepared, contains('4: ¥19.20'));
    expect(prepared, isNot(contains('789432001')));
    final hit = read(ocr, [
      item(4, merchant: '晨光茶坊', date: 5, method: 6, category: '餐饮'),
    ]).single;
    expect(hit.draft.amount, 1920);
    expect(hit.draft.title, '晨光茶坊');
    expect(hit.draft.day, dayOffset(DateTime(2026, 12, 23)));
    expect(hit.draft.clock, '17:22');
    expect(hit.draft.account, 'w');
    expect(hit.draft.category?.id, 'food');
    expect(hit.hasDate, true);
    expect(hit.inferredYear, false);
    expect(hit.draft.transcript, isNull);
    expect(book.records, isEmpty);
    expect(book.balance('w'), 7000);
  });

  test('journal supports multiple fields per row and one price per transaction', () {
    const ocr =
        '本月支出 ¥128.75\n12-26 08:34 白云面馆 -¥28.75\n工资到账 +1,200.00 12-25 09:41\n合计 1,171.25';
    final rows = read(ocr, [
      item(2, merchant: '白云面馆', date: 2, category: '餐饮'),
      item(3, merchant: '工资', date: 3, flow: '收入', category: '工资'),
    ]);
    expect(rows.map((r) => r.draft.amount), [2875, 120000]);
    expect(rows.map((r) => r.draft.income), [false, true]);
    expect(rows.map((r) => r.draft.clock), ['08:34', '09:41']);
    expect(rows.last.draft.category?.id, 'pay');
    expect(rows.every((r) => r.inferredYear), true);
    expect(() => read(ocr, [item(1)]), throwsFormatException);
    expect(() => read(ocr, [item(4)]), throwsFormatException);
  });

  test('one line may show original price, discount and actual settlement', () {
    final hit = read('常青书店 原价¥30.00 实付¥21.60 优惠¥8.40', [
      item(1, merchant: '常青书店', category: '学习'),
    ]).single;
    expect(hit.draft.amount, 2160);
    expect(hit.hasDate, false);
    expect(hit.hasTime, false);
  });

  test(
    'numbered filtered evidence omits identifiers and sensitive continuations',
    () {
      const ocr =
          '商户名称:河畔茶坊\n实付¥17.50\n商户单号：614523\n电话 138 1234 5678\n'
          '验证码 5634\n备注\n夜市小吃店\n收货地址:星海路36号\n客户账户:30742881\n'
          '订单号\n-229.00\n付款方式：示例银行储蓄卡(5566)\n15:17\n'
          '支付流水号 31-45-67-80\n药房 13812345678\nuser@example.org';
      final prepared = ImageStructured.prepare(ocr);
      for (final secret in [
        '614523',
        '138',
        '5634',
        '夜市',
        '星海',
        '30742881',
        '229.00',
        '5566',
        '31-45',
        'example.org',
      ]) {
        expect(prepared, isNot(contains(secret)), reason: secret);
      }
      expect(prepared, contains('12: 付款方式:示例银行储蓄卡'));
      expect(prepared, contains('13: 15:17'));
      expect(() => read(ocr, [item(11)]), throwsFormatException);
      expect(
        () => read(ocr, [item(2, merchant: '夜市小吃店')]),
        throwsFormatException,
      );
    },
  );

  test('rejects failed, pending, refunded, transfer, foreign and ambiguous payments', () {
    for (final unsafe in [
      '未支付',
      '支付中',
      '支 付 失 败',
      '退款成功',
      '待确认',
      '转账成功',
      'JPY',
      '港元',
      'USD',
      '€',
      '未完成',
    ]) {
      final ocr = '晨光面馆 -17.00\n$unsafe';
      expect(ImageStructured.prepare(ocr), isEmpty, reason: unsafe);
      expect(() => read(ocr, [item(1)]), throwsFormatException);
    }
    for (final ocr in [
      '实付 11.00 19.00',
      '订单号 -12.00',
      '总支出¥120',
      '合计\n-56.88',
      '合计实付 ¥98.00',
      '支付成功\n+98.00',
      '晨光茶店 -50.00\n未\n支付',
      '晨光茶店 -50.00\nUS\nD',
      '支付成功\n0.00',
      '支付成功\n银行卡号\n-199.00',
      '+0.00',
      '-0.009',
      '普通文字',
      '',
    ]) {
      expect(ImageStructured.prepare(ocr), isEmpty, reason: ocr);
    }
    final oversized = 'x' * 17000;
    expect(ImageStructured.prepare('实付¥13.50\n$oversized'), isEmpty);
  });

  test('links a nearby payment heading but does not reuse a masked card', () {
    book.accounts.add(Account('other', '工资卡', 0, bank: '测试银行', tail: '8888'));
    const ocr = '支付成功\n山谷茶坊\n¥89.35\n付款方式 测试银行储蓄卡(1234)';
    final hit = read(ocr, [item(3, merchant: '山谷茶坊', method: 4)]).single;
    expect(hit.draft.amount, 8935);
    expect(hit.draft.account, isEmpty);
    expect(ImageStructured.prepare(ocr), isNot(contains('1234')));
    expect(ImageStructured.prepare('支付成功\n订单号 12345\n¥89.35'), isEmpty);
  });

  test(
    'headers do not swallow a real row, and user rules outrank a suggestion',
    () {
      book.setMerchantRule('云间饭店', 'daily');
      const ocr = '本月\n云间饭店 -19.00\n星河茶坊 -19.00';
      final entries = read(ocr, [
        item(2, merchant: '云间饭店', category: '餐饮'),
        item(3, merchant: '星河茶坊', category: '咖啡'),
      ]);
      expect(entries.first.draft.category?.id, 'daily');
      expect(entries.last.draft.category?.id, 'coffee');
    },
  );

  test(
    'rejects invented, crossed, repeated or incompatible references atomically',
    () {
      const ocr = '甲咖啡 -18.00\n2026-12-20 11:22\n乙面馆 -36.00\n2026-12-21 12:43';
      final ok = item(1, merchant: '甲咖啡', date: 2);
      for (final rows in <List<Object>>[
        [],
        [ok, ok],
        [ok, item(3, merchant: '甲咖啡')],
        [item(1, merchant: '乙面馆')],
        [item(1, merchant: '火星书店')],
        [item(1, method: 2)],
        [item(1, date: 4)],
        [item(1, flow: '收入')],
        [item(2)],
        [item(0)],
        [item(9)],
        [item(1, category: '工资')],
        [item(1, category: '不存在')],
        [
          {...ok, 'amount': 18.01},
        ],
        [
          {...ok, 'amount': '1'},
        ],
        [
          {...ok, 'account': 'w'},
        ],
        [ok, item(3, date: 2)],
      ]) {
        expect(
          () => read(ocr, rows),
          throwsFormatException,
          reason: rows.toString(),
        );
      }
      expect(
        () => read('实付 12.50\n2026-02-31 10:30', [item(1, date: 2)]),
        throwsFormatException,
      );
      expect(
        () => read('实付 12.50\n2099-01-01 10:30', [item(1, date: 2)]),
        throwsFormatException,
      );
      expect(book.records, isEmpty);
    },
  );

  test('date and local time may be on adjacent rows of one receipt', () {
    const ocr = '付款成功\n三角咖啡 ¥19.50\n2026年08月31日\n下午3:23';
    final scan = read(ocr, [item(2, merchant: '三角咖啡', date: 3)]).single;
    expect(scan.draft.amount, 1950);
    expect(scan.draft.clock, '15:23');
    expect(dateAt(scan.draft.day), DateTime(2026, 8, 31));
  });

  test(
    'malformed evidence or JSON yields a generic error, not raw evidence',
    () {
      final valid = jsonEncode([item(1)]);
      for (final rows in [
        '1: 实付 3.50\n1: 实付 3.50',
        '2: 面馆\n1: 实付 3.50',
        '0: 实付 3.50',
        '实付 3.50',
        '1: 订单号 -3.50',
        '1: 合计 -3.50',
        '1: 实付 3.50\n2: 支付失败',
      ]) {
        expect(
          () => ImageStructured.decodePrepared(book, rows, valid),
          throwsFormatException,
        );
      }
      for (final bad in [
        '{',
        '[]',
        '[null]',
        '[{}]',
        '[123]',
        'foo',
        'x' * 16385,
      ]) {
        expect(
          () => ImageStructured.decodePrepared(book, '1: 实付 3.50', bad),
          throwsA(
            isA<FormatException>().having((e) => e.source, 'source', isNull),
          ),
        );
      }
    },
  );
}
