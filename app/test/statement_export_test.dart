import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/statement_export.dart';
import 'package:ledger/storage.dart';

LedgerBook fixture() {
  final book = LedgerBook.blank()
    ..accounts.add(Account('card', '主卡', 500000))
    ..accounts.add(Account('cash', '现金', 1000))
    ..categories.add(Category('meal', '午餐', Kind.food, parent: 'food'))
    ..draft = {'note': 'DRAFT-PRIVATE'}
    ..options['token'] = 'SECRET-PRIVATE';
  final meal = book.add(
    const Entry(
      -3,
      '09:31',
      '小店, "东门"',
      2500,
      Kind.food,
      id: 'purchase',
      account: 'card',
      categoryId: 'meal',
      note: '多行\n备注 <&>',
    ),
  );
  book.refund(meal, 550, day: 0, time: '08:21', account: 'cash');
  book.add(
    const Entry(
      0,
      '08:32',
      '工资',
      50000,
      Kind.pay,
      account: 'card',
      flow: Flow.income,
      categoryId: 'pay',
    ),
  );
  book.postEntry(
    const Entry(
      0,
      '08:34',
      '转入现金',
      6000,
      Kind.home,
      id: 'transfer',
      account: 'card',
      to: 'cash',
      flow: Flow.transfer,
    ),
    fee: 50,
  );
  book.add(
    const Entry(
      0,
      '08:35',
      '=SUM(1,2)',
      123,
      Kind.home,
      account: '',
      note: '  @test',
      excludeBudget: true,
    ),
  );
  book.add(
    const Entry(
      -33,
      '18:01',
      '日元',
      0,
      Kind.home,
      unit: 'JPY',
      nativeAmount: 1500,
      account: '',
    ),
  );
  book.add(
    const Entry(
      2,
      '16:30',
      'PENDING-ONLY',
      300,
      Kind.home,
      account: '',
      flow: Flow.planned,
    ),
  );
  return book;
}

Map<String, String> unzip(Uint8List bytes) => {
  for (final f in ZipDecoder().decodeBytes(bytes, verify: true).files)
    f.name: utf8.decode(f.content),
};

void main() {
  setUp(() => setBookDay(DateTime(2027, 1, 2)));
  tearDown(() => setBookDay(sampleDay));

  test('CSV uses frozen civil dates, actual amounts, quoted fields and protected text', () async {
    final book = fixture();
    final source = StatementExport(book);
    book.accounts.first.name = 'CHANGED';
    book.categories.last.name = 'CHANGED';
    setBookDay(sampleDay);
    final bytes = await source.encode(StatementFormat.csv);
    expect(bytes.take(3), [0xef, 0xbb, 0xbf]);
    final csv = utf8.decode(bytes);
    expect(
      csv,
      contains(
        '2026-12-30,09:31,"支出","小店, ""东门""",25.00,"CNY","主卡","餐饮","午餐","多行\n备注 <&>"',
      ),
    );
    expect(csv, contains('2027-01-02,08:21,"退款","小店, ""东门""",5.50,"CNY","现金"'));
    expect(csv, contains('"转入现金",60.00,"CNY","主卡",,,"",,"现金",60.00,"CNY"'));
    expect(csv, contains('"手续费"'));
    expect(csv, contains('1500,"JPY"'));
    expect(csv, contains("'=SUM(1,2)"));
    expect(csv, contains("'  @test"));
    expect(csv, endsWith('\r\n'));
    for (final value in ['CHANGED', 'PENDING-ONLY', 'PRIVATE']) {
      expect(csv, isNot(contains(value)));
    }
  });

  test(
    'summary links to populated months, currencies and refunds stay separate',
    () async {
      final workbook = unzip(
        await StatementExport(fixture()).encode(StatementFormat.excel),
      );
      final index = workbook['xl/workbook.xml']!;
      expect(
        index,
        stringContainsInOrder(['汇总', '2027-01', '2026-12', '2026-11']),
      );
      final totals = workbook['xl/worksheets/sheet1.xml']!;
      expect(totals, contains('location="&apos;2027-01&apos;!A1"'));
      expect(
        totals,
        stringContainsInOrder([
          '2027-01',
          'CNY',
          '<v>5</v>',
          '<v>500.00</v>',
          '<v>1.73</v>',
          '<v>5.50</v>',
          '<v>503.77</v>',
          '2026-12',
          '<v>-25.00</v>',
          '2026-11',
          'JPY',
          '<v>-1500</v>',
        ]),
      );
      final jan = workbook['xl/worksheets/sheet2.xml']!;
      expect(jan, contains('topLeftCell="B2"'));
      expect(jan, contains('autoFilter ref="A1:S6"'));
      expect(jan, contains('=SUM(1,2)'));
      expect(jan, isNot(contains('<f>')));
      expect(workbook['xl/worksheets/sheet3.xml'], contains('&lt;&amp;&gt;'));
      expect(workbook.values.join(), isNot(contains('PRIVATE')));
      expect(workbook.values.join(), isNot(contains('PENDING-ONLY')));
    },
  );

  test('year and single-sheet grouping keep every posting once', () async {
    final source = StatementExport(fixture(), english: true);
    for (final grouping in [SheetGrouping.year, SheetGrouping.all]) {
      final workbook = unzip(
        await source.encode(StatementFormat.excel, grouping: grouping),
      );
      final names = workbook['xl/workbook.xml']!;
      expect(
        names,
        stringContainsInOrder(
          grouping == SheetGrouping.year
              ? ['Summary', '2027', '2026']
              : ['Summary', 'Entries'],
        ),
      );
      final sheets = workbook.entries.where(
        (e) =>
            e.key.startsWith('xl/worksheets/') &&
            !e.key.endsWith('/sheet1.xml'),
      );
      expect(sheets, hasLength(grouping == SheetGrouping.year ? 2 : 1));
      expect(
        sheets.fold<int>(
          0,
          (n, x) => n + RegExp('<row ').allMatches(x.value).length - 1,
        ),
        7,
      );
    }
  });

  test(
    'posted foreign subscriptions keep the actual debit and original price',
    () async {
      final book = LedgerBook.blank()
        ..accounts.add(Account('a', '人民币卡', 10000));
      final plan = book.add(
        const Entry(
          0,
          '14:22',
          '会员',
          4500,
          Kind.cloud,
          flow: Flow.planned,
          account: 'a',
          unit: 'JPY',
          nativeAmount: 1000,
          settleCny: true,
        ),
      );
      expect(book.confirm(book.nextDue(plan)!, settledFen: 4555), isNotNull);
      final csv = utf8.decode(
        await StatementExport(book).encode(StatementFormat.csv),
      );
      expect(csv, stringContainsInOrder(['45.55,"CNY","人民币卡"', '1000,"JPY"']));
      final backup = utf8.decode(await Library.portableBytes(book));
      expect(backup, await Library.exportChecked(book));
      expect(
        Library.preview(backup).records.values.single.billPrice?.raw,
        1000,
      );
    },
  );

  test('JSON keeps the restorable plans and omits local data', () async {
    final b = fixture();
    final text = utf8.decode(await Library.portableBytes(b));
    expect(text, isNot(contains('PRIVATE')));
    expect(text, await Library.exportChecked(b));
    final restored = Library.preview(text);
    expect(restored.records.length, b.records.length);
    expect(restored.plans.length, b.plans.length);
  });
}
