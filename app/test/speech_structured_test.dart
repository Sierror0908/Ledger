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
  IntakeDraft decode(String input, List<Object?> output) =>
      SpeechStructured.decode(b, input, jsonEncode(output));
  void reject(String input, List<Object?> rows) {
    expect(() => decode(input, rows), throwsFormatException, reason: input);
    expect(b.records, isEmpty);
  }

  test(
    'accepts one expense or income with verified date, amount and account',
    () {
      const expense = '前天晚上七点半招行打车二十三块五毛';
      final ride = decode(expense, [
        row('打车', '二十三块五毛', date: '前天', account: '招行', category: '交通'),
      ]);
      expect(
        (
          ride.day,
          ride.clock,
          ride.account,
          ride.income,
          ride.amount,
          ride.category?.id,
        ),
        (-2, '19:30', 'bank', false, 2350, 'train'),
      );
      expect(ride.transcript, expense);
      final wage = decode('今天支付宝工资到账3600元', [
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
        (wage.day, wage.clock, wage.account, wage.income, wage.amount),
        (0, null, 'ali', true, 360000),
      );
      expect(b.records, isEmpty);
    },
  );

  test('refuses multiple transactions even when only one is returned', () {
    final breakfast = row('早餐', '8元'), train = row('地铁', '3元');
    reject('早餐8元', [breakfast, breakfast]);
    reject('早餐8元', [breakfast, train]);
    reject('早餐8元', [breakfast, null]);
    for (final text in [
      '早餐8元地铁3元',
      '早餐8元地铁8元',
      '早餐8元，地铁3元，总计11元',
      '昨天早餐8元，今天地铁3元',
      '两笔早餐8元',
      '兼职收入300元，晚上打车20元',
    ]) {
      expect(SpeechStructured.canAttempt(text), isFalse, reason: text);
      reject(text, [breakfast]);
    }
    reject('早餐8元地铁3元', [train]);
    reject('早餐8元，地铁3元，总计11元', [row('', '11元')]);
    reject('兼职收入300元，晚上打车20元', [row('打车', '20元')]);
    reject('昨天用微信早餐八块地铁八块', [
      row('早餐', '八块', date: '昨天', account: '微信', category: '餐饮'),
      row('地铁', '八块', date: '昨天', account: '微信', category: '交通'),
    ]);
  });
  test(
    'explicit correction, discount, unit count, total and reversed noun order',
    () {
      for (final (text, title, quote, fen) in [
        ('帮我记一笔早餐八块', '早餐', '八块', 800),
        ('点心原价30元优惠8元实付22元', '点心', '22元', 2200),
        ('打车不是二十一，是二十七块六毛', '打车', '二十七块六毛', 2760),
        ('快餐39块，不对，应该是四十九块八', '快餐', '四十九块八', 4980),
        ('买了两杯奶茶，合计16.50元', '奶茶', '16.50元', 1650),
        ('花了九块半买面包', '面包', '九块半', 950),
        ('在超市买了3斤苹果，付了1百2十3元4角5分', '苹果', '1百2十3元4角5分', 12345),
        ('十一块五', '', '十一块五', 1150),
      ]) {
        expect(SpeechStructured.canAttempt(text), isTrue, reason: text);
        expect(decode(text, [row(title, quote)]).amount, fen, reason: text);
      }
    },
  );
  test('unavailable and ambiguous accounts are never guessed', () {
    expect(
      decode('招商银行储蓄卡奶茶15', [row('奶茶', '15', account: '招商银行储蓄卡')]).account,
      'bank',
    );
    b.merchantRules['早餐'] = MerchantMemory.off;
    expect(decode('早餐15', [row('早餐', '15', category: '餐饮')]).category, isNull);
    b.accounts.add(Account('other', '微信备用', 10000));
    expect(decode('微信奶茶15', [row('奶茶', '15', account: '微信')]).account, '');
    expect(decode('现金奶茶15', [row('奶茶', '15', account: '现金')]).account, '');
    expect(decode('奶茶15', [row('奶茶', '15')]).account, isNull);
    b.category('food')!.hidden = true;
    expect(decode('午餐15', [row('午餐', '15', category: '餐饮')]).category, isNull);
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
      ('咖啡8元交易关闭', '8元'),
      ('咖啡8元支付超时', '8元'),
      ('咖啡8元交易处理中', '8元'),
      ('咖啡8元优惠8元实付0元', '8元'),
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
  test('rejects invented or mismatched fields for a single payment', () {
    for (final claim in [
      row('晚饭', '8元'),
      row('早餐', '8元', date: '昨天'),
      row('早餐', '8元', flow: '收入'),
      row('早餐', '8元', category: '捏造'),
      row('早餐', '8元', category: '工资'),
      row('早餐', '8元', account: '支付宝'),
    ]) {
      reject('早餐8元', [claim]);
    }
    reject('昨天早餐8元', [row('早餐', '8元')]);
    reject('昨天早餐8元', [row('早餐', '8元', date: '今天')]);
    reject('微信早餐8元', [row('早餐', '8元', account: '支付宝')]);
    reject('工资到账8元', [row('工资', '8元')]);
    reject('昨天想记一下荞麦凉面', [row('荞麦凉面', '18元', date: '昨天')]);
  });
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
