import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/statement_export.dart';
import 'package:ledger/statement_import.dart';

void main() {
  setUp(() => setBookDay(sampleDay));
  test(
    'Chinese and English Ledger CSV preserve native totals across periods',
    () async {
      final source = StatementPreview.read(
        LedgerBook.blank(),
        'date,time,type,title,amount,currency,budgeted\n'
        '2025-12-31,23:58,expense,小店,12,CNY,No\n'
        '2026-01-01,,income,收入,12.31,USD,\n'
        '2026-03-01,00:00,expense,书店,1500,JPY,Yes',
      ).book;
      for (final en in [true, false]) {
        final csv = utf8.decode(
          await StatementExport(
            source,
            english: en,
          ).encode(StatementFormat.csv),
        );
        final p = StatementPreview.read(LedgerBook.blank(), csv);
        expect(
          p.entries.map(
            (e) => (e.day, e.time, e.unit, e.raw, e.income, e.excludeBudget),
          ),
          unorderedEquals(
            source.records.values.map(
              (e) => (e.day, e.time, e.unit, e.raw, e.income, e.excludeBudget),
            ),
          ),
        );
        expect(StatementPreview.read(source, csv).duplicates, 3);
        expect(
          StatementPreview.read(decodeBook(encodeBook(p.book)), csv).entries,
          isEmpty,
        );
      }
    },
  );

  test(
    'date-only purchases do not collapse against another row in the same file',
    () {
      for (final rows in [
        '2026-01-01 01:01,expense,店,22\n2026-01-01,expense,店,22',
        '2026-01-01,expense,店,22\n2026-01-01 01:01,expense,店,22',
      ]) {
        final csv = 'date,type,title,amount\n$rows';
        final p = StatementPreview.read(LedgerBook.blank(), csv);
        expect(p.entries, hasLength(2));
        expect(p.entries.where((e) => e.dateOnly), hasLength(1));
        expect(
          StatementPreview.read(decodeBook(encodeBook(p.book)), csv).duplicates,
          2,
        );
      }
    },
  );

  test('wallet transaction IDs survive overlapping statements and renamed merchants', () {
    const wx = '交易时间,交易类型,交易对方,商品,收/支,金额（元）,支付方式,当前状态,交易单号,商户单号,备注\n';
    const pay =
        '2026-01-01 12:30:10,商户消费,小店,,支出,¥12.34,卡,支付成功,101234567890123456,100001,/';
    const ali =
        '交易时间,交易分类,交易对方,对方账号,商品说明,收/支,金额,收/付款方式,交易状态,交易订单号,商家订单号,备注,\n'
        '2026-01-02 12:30:10,餐饮,小店,,,支出,12.34,卡,交易成功,101234567890123456,100001,,';
    final renamed = pay.replaceFirst('小店', '店名更新');
    final p = StatementPreview.read(LedgerBook.blank(), '$wx$pay\n$renamed');
    expect(p.entries.single.raw, 1234);
    expect(p.duplicates, 1);
    expect(
      jsonEncode(encodeBook(p.book)),
      isNot(contains('101234567890123456')),
    );
    final b = decodeBook(encodeBook(p.book));
    expect(StatementPreview.read(b, '$wx$renamed').duplicates, 1);
    final revised = pay.replaceFirst('¥12.34', '¥12.35');
    expect(StatementPreview.read(b, '$wx$revised').skipped, {
      StatementSkip.order: 1,
    });
    final other = StatementPreview.read(b, ali);
    expect(other.entries.single.raw, 1234);
    expect(
      StatementPreview.read(
        other.book,
        ali.replaceFirst('小店', '新名称'),
      ).duplicates,
      1,
    );
    final another = renamed.replaceFirst(
      '101234567890123456',
      '101234567890123457',
    );
    expect(StatementPreview.read(b, '$wx$another').entries, hasLength(1));
    final pending = pay.replaceFirst('支付成功', '');
    expect(StatementPreview.read(b, '$wx$pending').skipped, {
      StatementSkip.pending: 1,
    });
  });

  test('ambiguous fields, amounts and operation names cannot silently change balances', () {
    final b = LedgerBook.blank()..accounts.add(Account('a', '卡', 10000));
    const row = {
      'date': '2026-01-01',
      'type': 'expense',
      'title': '小店',
      'amount': '22',
      'account': '卡',
    };
    final p = StatementPreview.read(
      b,
      jsonEncode([
        {...row, '金额(元)': 22, 'currency': 'USD'},
        {...row, 'currency': 'CNY', '币种': 'USD'},
        {...row, '实付金额': 5},
        {...row, '收/支': '收入'},
        {...row, 'status': 'success', '交易状态': '已撤销'},
        {...row, 'type': 'income', 'title': '退款'},
        {...row, 'title': '信用卡还款'},
        {...row, 'title': '转账'},
        {...row, 'title': '退款规则手册', '实付金额': '22.00'},
      ]),
    );
    expect(p.entries.single.raw, 2200);
    expect(p.book.balance('a'), 7800);
    expect(b.balance('a'), 10000);
    expect(p.skipped, {
      StatementSkip.currency: 2,
      StatementSkip.amount: 1,
      StatementSkip.direction: 1,
      StatementSkip.pending: 1,
      StatementSkip.refund: 1,
      StatementSkip.debt: 1,
      StatementSkip.transfer: 1,
    });
    const csv =
        'date,type,title,amount,note\n'
        '2026-01-01,expense,店,1,234.00\n'
        '2026-01-01,expense,店,"1,234.00",测试\n'
        '2026-01-01,expense,店,1,"234.00"';
    final checked = StatementPreview.read(b, csv);
    expect(checked.entries.map((e) => e.raw), [123400, 100]);
    expect(checked.skipped, {StatementSkip.structure: 1});
  });
}
