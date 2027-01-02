import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';

Map<String, String> row(
  String title,
  String amount, {
  String account = '',
  String date = '',
  String flow = '支出',
  String category = '',
}) => {
  'title': title,
  'amount': amount,
  'flow': flow,
  'date': date,
  'account': account,
  'category': category,
};

void main() {
  late LedgerBook b;
  setUp(() {
    b = LedgerBook.blank()
      ..accounts.addAll([
        Account('wx', '微信钱包', 100000),
        Account('ali', '支付宝', 100000),
        Account('bank', '招商银行储蓄卡', 100000),
      ]);
  });
  List<IntakeDraft> decode(String input, List<Object?> output) =>
      SpeechStructured.decode(b, input, jsonEncode(output));
  void reject(String input, List<Object?> rows) {
    expect(() => decode(input, rows), throwsFormatException, reason: input);
    expect(b.records, isEmpty);
  }

  test('model spans distinguish two equal payments with no punctuation', () {
    const text = '昨天用微信早餐八块地铁八块';
    final drafts = decode(text, [
      row('早餐', '八块', date: '昨天', account: '微信', category: '餐饮'),
      row('地铁', '八块', date: '昨天', account: '微信', category: '交通'),
    ]);
    expect(
      drafts.map((d) => (d.amount, d.title, d.account, d.day, d.category?.id)),
      [(800, '早餐', 'wx', -1, 'food'), (800, '地铁', 'wx', -1, 'train')],
    );
    expect(b.records, isEmpty);
    expect(drafts.map((d) => d.transcript), everyElement(text));
  });
  test(
    'different dates, account cues, clocks and directions stay with their row',
    () {
      final drafts = decode('前天晚上七点半招行打车二十三块五毛，今天支付宝工资到账3600元', [
        row('打车', '二十三块五毛', date: '前天', account: '招行', category: '交通'),
        row(
          '工资',
          '3600元',
          flow: '收入',
          date: '今天',
          account: '支付宝',
          category: '工资',
        ),
      ]);
      expect(
        (
          drafts.first.day,
          drafts.first.clock,
          drafts.first.account,
          drafts.first.income,
          drafts.first.amount,
        ),
        (-2, '19:30', 'bank', false, 2350),
      );
      expect(
        (
          drafts.last.day,
          drafts.last.clock,
          drafts.last.account,
          drafts.last.income,
          drafts.last.amount,
        ),
        (0, null, 'ali', true, 360000),
      );
      expect(b.records, isEmpty);
    },
  );
  test(
    'explicit correction, discount, unit count, total and reversed noun order',
    () {
      for (final (text, title, quote, fen) in [
        ('点心原价30元优惠8元实付22元', '点心', '22元', 2200),
        ('打车不是二十一，是二十七块六毛', '打车', '二十七块六毛', 2760),
        ('快餐39块，不对，应该是四十九块八', '快餐', '四十九块八', 4980),
        ('买了两杯奶茶，合计16.50元', '奶茶', '16.50元', 1650),
        ('花了九块半买面包', '面包', '九块半', 950),
        ('在超市买了3斤苹果，付了1百2十3元4角5分', '苹果', '1百2十3元4角5分', 12345),
        ('十一块五', '', '十一块五', 1150),
      ]) {
        expect(
          decode(text, [row(title, quote)]).single.amount,
          fen,
          reason: text,
        );
      }
      final items = decode('地铁3元午饭18元一共21元', [
        row('地铁', '3元'),
        row('午饭', '18元'),
      ]);
      expect(items.map((e) => e.amount), [300, 1800]);
    },
  );
  test('unavailable and ambiguous accounts are never guessed', () {
    expect(
      decode('招商银行储蓄卡奶茶15', [
        row('奶茶', '15', account: '招商银行储蓄卡'),
      ]).single.account,
      'bank',
    );
    b.merchantRules['早餐'] = MerchantMemory.off;
    expect(
      decode('早餐15', [row('早餐', '15', category: '餐饮')]).single.category,
      isNull,
    );
    b.accounts.add(Account('other', '微信备用', 10000));
    expect(
      decode('微信奶茶15', [row('奶茶', '15', account: '微信')]).single.account,
      '',
    );
    expect(
      decode('现金奶茶15', [row('奶茶', '15', account: '现金')]).single.account,
      '',
    );
    expect(decode('奶茶15', [row('奶茶', '15')]).single.account, isNull);
    b.category('food')!.hidden = true;
    expect(
      decode('午餐15', [row('午餐', '15', category: '餐饮')]).single.category,
      isNull,
    );
  });
  test('reject unsupported operations, non-payments and invalid evidence', () {
    for (final (text, price) in [
      ('转给朋友40元', '40元'),
      ('从微信转到银行卡20元', '20元'),
      ('退款19元', '19元'),
      ('还款55元', '55元'),
      ('借给朋友100元', '100元'),
      ('失败82元', '82元'),
      ('打算买书19元', '19元'),
      ('咖啡12元还没付', '12元'),
      ('咖啡应付12元', '12元'),
      ('返现8元', '8元'),
      ('手表8美元', '8'),
      ('明天订餐50元', '50元'),
      ('大前天奶茶8元', '8元'),
      ('午餐负8元', '8元'),
      ('午餐大概25元', '25元'),
      ('早餐6.995元', '6.99'),
      ('余额还有1000元', '1000元'),
      ('咖啡原价25元', '25元'),
      ('咖啡25元优惠5元实付20元', '25元'),
      ('午饭10元不对是15元', '10元'),
      ('晚餐28元', '8元'),
      ('三块五毛', '三块'),
      ('早餐两份', '两'),
      ('买了三块巧克力', '三块'),
      ('订单号8899', '8899'),
      ('一共三笔30元', '30元'),
      ('晚上七点，早餐8元', '七'),
      ('花费0元', '0元'),
      ('12块到15块', '12块'),
      ('早餐8元午餐10元', '8元'),
    ]) {
      reject(text, [row('', price)]);
    }
  });
  test(
    'reject omitted, fabricated, reused or mismatched fields as a batch',
    () {
      const text = '早餐8元午饭18元';
      final a = row('早餐', '8元'), b = row('午饭', '18元');
      reject(text, [a, a]);
      reject(text, [b, a]);
      reject(text, [a, row('晚饭', '18元')]);
      reject(text, [a, row('午饭', '18元', date: '昨天')]);
      reject(text, [a, row('午饭', '18元', flow: '收入')]);
      reject(text, [a, row('午饭', '18元', category: '捏造')]);
      reject(text, [a, row('午饭', '18元', category: '工资')]);
      reject(text, [a, row('午饭', '18元', account: '支付宝')]);
      reject('早饭10元午饭10元合计21元', [row('早饭', '10元'), row('午饭', '10元')]);
      reject('早饭10元午饭10元合计20元晚饭30元', [
        row('早饭', '10元'),
        row('午饭', '10元'),
        row('', '20元'),
        row('晚饭', '30元'),
      ]);
      reject('午餐8元', [row('午餐', '8元'), row('午餐', '8元')]);
      reject('昨天早餐8元', [a]);
      reject('昨天早餐8元', [row('早餐', '8元', date: '今天')]);
      reject('微信早餐8元', [row('早餐', '8元', account: '支付宝')]);
      reject('工资到账8元', [row('工资', '8元')]);
    },
  );
  test('schema is closed and malformed output is never accepted', () {
    final sample = row('早饭', '8元');
    expect(SpeechStructured.fields.keys, unorderedEquals(sample.keys));
    for (final payload in [
      'plain text',
      'null',
      '{}',
      '[null]',
      '[]',
      jsonEncode(sample),
      jsonEncode([
        {...sample, 'amount': 8},
      ]),
      jsonEncode([
        {...sample, 'id': 'a'},
      ]),
      jsonEncode([Map.of(sample)..remove('date')]),
      jsonEncode([
        {...sample, 'title': '早\\n饭'},
      ]),
    ]) {
      expect(
        () => SpeechStructured.decode(b, '早饭8元', payload),
        throwsFormatException,
        reason: payload,
      );
    }
  });
}
