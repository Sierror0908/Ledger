import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/main.dart' show decodeImportedPicture, device, Ledger;
import 'package:material_ui/material_ui.dart' hide Flow;

import 'bills_test.dart' show hit, by;

import 'package:ledger/period.dart';
import 'package:ledger/storage.dart';
import 'package:ledger/statement_import.dart';

import 'recovery_test.dart' show isolated, personal, expense;

// Synthetic cases only. No exported user or demonstration data is bundled.
const _day = '2028-02-01T00:00:00.000';
const _time = '2028-02-01T08:35:00.000+08:00';
Json _rates(double usd) => {
  'base': 'CNY',
  'updatedAt': _day,
  'source': '测试报价',
  'toBase': {'CNY': 1, 'USD': usd},
};

Json _row(
  String key,
  String type,
  String category,
  double amount, {
  String account = 'card',
  String currency = 'CNY',
}) => {
  'id': key,
  'type': type,
  'amount': amount,
  'currency': currency,
  'time': _time,
  'createdAt': _time,
  'accountId': account,
  'category': category,
};

Json _fixture() => {
  'version': 4,
  'isDemo': false,
  'since': _day,
  'cungen4': {
    'book': 'local-test',
    'required': ['frozenFx'],
    'defaultQuote': 'archive',
    'quotes': {
      'archive': {..._rates(7.125), 'kind': 'legacy'},
    },
  },
  'settings': {
    'network': true,
    'aiOn': true,
    'privateValue': '账本外私有字段',
    'notifyAsked': true,
    'autoRecord': true,
    'budgetCurrency': 'CNY',
    'budget': 123.45,
  },
  'fx': _rates(8),
  'methods': [
    {
      'id': 'card',
      'name': '北门测试卡',
      'currency': 'CNY',
      'kind': 'savings',
      'balance': 900.0000000000001,
      'tail': '2345',
    },
    {
      'id': 'dollars',
      'name': '旅行测试卡',
      'currency': 'USD',
      'kind': 'wallet',
      'balance': 1.0,
    },
    {'id': 'plain', 'name': '不跟踪余额', 'currency': 'CNY', 'kind': 'wallet'},
  ],
  'debts': [
    {
      'id': 'borrow',
      'name': '图书分期',
      'kind': 'loan',
      'currency': 'CNY',
      'amount': 30.0,
      'monthly': 10.0,
      'dueDay': 1,
      'createdAt': _day,
    },
  ],
  'subs': [
    {
      'id': 'rental',
      'service': 'bookclub',
      'name': '借阅',
      'account': '图书馆',
      'currency': 'CNY',
      'amount': 3.2,
      'cycle': {'unit': 'day', 'every': 13},
      'methodId': 'card',
      'category': 'learning',
      'anchor': '2028-01-19',
      'createdAt': '2028-01-19',
      'status': 'active',
      'remindDays': 3,
    },
    {
      'id': 'unused',
      'service': 'unused',
      'name': '档案整理',
      'currency': 'CNY',
      'amount': 1.0,
      'cycle': {'unit': 'month', 'every': 1},
      'methodId': 'plain',
      'category': 'tools',
      'anchor': '2028-01-25',
      'createdAt': '2028-01-25',
      'endDate': '2028-02-26',
      'status': 'cancelled',
    },
  ],
  'txns': [
    {
      ..._row('posted', 'expense', 'learning', 3.2),
      'subId': 'rental',
      'chargeDate': _day,
      'title': '借阅费',
    },
    {
      ..._row('remit', 'transfer', 'transfer', 17.0),
      'toAccountId': 'dollars',
      'toAmount': 2.0,
    },
    {
      ..._row(
        'income',
        'income',
        'side',
        1.23,
        account: 'dollars',
        currency: 'USD',
      ),
      'merchant': '店 1',
    },
    {..._row('repayment', 'transfer', 'repay', 10.0), 'debtId': 'borrow'},
  ],
  'quick': [
    {
      'id': 'tip',
      'name': '代取',
      'amount': 2.0,
      'currency': 'CNY',
      'methodId': 'card',
      'category': 'daily',
      'merchant': '东门 24H',
    },
  ],
  'manualPaid': [],
  'autoSkip': [],
};

Future<ImportPreview> _load(Json source) =>
    Library.importPreview(jsonEncode(source));

Json _claims() {
  final source = _fixture();
  final extra = source['cungen4'] as Json;
  extra['required'].add('claims');
  extra['quotes']['newer'] = {..._rates(8), 'kind': 'recorded'};
  extra['tx'] = {
    'remit': {'quote': 'newer'},
    'income': {'quote': 'newer'},
  };
  extra['claims'] = {
    'credit-test': {
      'kind': 'loan',
      'party': '临时借出',
      'currency': 'CNY',
      'createdAt': _time,
      'out': {'cash-out': '12.75'},
      'back': {'return': '7.25'},
    },
    'partial': {
      'kind': 'advance',
      'party': '实验室垫付',
      'currency': 'CNY',
      'createdAt': _time,
      'out': {'supplies': '9.50'},
    },
  };
  source['txns'][1]['toAmount'] = 2.125;
  source['txns'].addAll([
    _row('cash-out', 'expense', 'lend', 12.75),
    _row('return', 'income', 'lend-back', 7.25),
    _row('supplies', 'expense', 'shopping', 14.75),
    {
      ..._row('early', 'expense', 'learning', 3.2),
      'subId': 'rental',
      'chargeDate': '2028-02-14',
    },
  ]);
  return source;
}

// A single transparent pixel. Simple Huffman symbols are all zero.
String _testPicture() => base64Encode([
  ...ascii.encode('RIFF'),
  20,
  0,
  0,
  0,
  ...ascii.encode('WEBPVP8L'),
  8,
  0,
  0,
  0,
  47,
  0,
  0,
  0,
  0,
  136,
  136,
  8,
]);

class _PreviewLibrary extends Library {
  _PreviewLibrary() : super(Directory('.')) {
    sample = LedgerBook.blank(demo: true)..add(expense(400));
  }
  int replacements = 0;
  @override
  Future<bool> save({bool prefsOnly = false}) async => true;
  @override
  Future<bool> replace(
    LedgerBook replacement, {
    bool allowSampleImport = false,
  }) async {
    sample = replacement;
    replacements++;
    return true;
  }
}

// File parsers can run in a worker isolate outside the widget tester clock.
Future<void> _waitForPreview(WidgetTester t, Finder title) async {
  for (int n = 0; n < 100 && title.evaluate().isEmpty; n++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await t.pump(const Duration(milliseconds: 50));
  }
  await t.pumpAndSettle();
  expect(title, findsOneWidget);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => setBookDay(DateTime(2028, 2, 1)));
  tearDown(() => setBookDay(sampleDay));

  test(
    'v4 with no source ID retains quotes and separates restore from append',
    () async {
      final data = _fixture()..['isDemo'] = true;
      data['cungen4'].remove('book');
      data['txns'].add(_row('credit', 'income', 'refund', 2.75));
      final text = '\ufeff${jsonEncode(data)}';
      final restored = await Library.importPreview(text);
      expect(restored.book.demo, isTrue);
      expect(restored.book.records, hasLength(5));
      expect(restored.counts?.transfers, 2);
      final b = LedgerBook.blank()..accounts.add(Account('a', '北门测试卡', 10000));
      final batch = await previewStatement(b, text);
      expect(batch.fromSample, true);
      expect(batch.book.demo, false);
      expect(batch.book.balance('a'), 10000);
      expect(batch.book.plans, isEmpty);
      expect(
        batch.book.records.values.every((e) => e.occurrence.isEmpty),
        true,
      );
      expect(batch.skipped, {
        StatementSkip.debt: 1,
        StatementSkip.transfer: 1,
        StatementSkip.refund: 1,
      });
      expect(batch.entries, hasLength(2));
      expect(batch.unbound, 2);
      final foreign = batch.entries.singleWhere((e) => e.unit == 'USD');
      expect((foreign.raw, foreign.fen), (123, 876));
      expect(foreign.bookedRates, isNotNull);
      expect(foreign.exactCny, isNotNull);
      final persisted = decodeBook(encodeBook(batch.book));
      expect(StatementPreview.read(persisted, text).duplicates, 2);
      expect(b.records, isEmpty);
      data['cungen4']['book'] = false;
      await expectLater(_load(data), throwsA(isA<MigrationError>()));
    },
  );

  test('common CSV and JSON variants preserve civil dates, minor units and direction', () {
    final b = LedgerBook.blank();
    const csv =
        '\ufeffpreamble,export\r\n"Date";"Type";"Amount";"Currency";"Title";"Budgeted"\r\n'
        '2027/1/2;Expense;"1,230.05";USD;Museum;No\r\n'
        '2027/1/2;Expense;"1,230.05";USD;Museum;No\r\n'
        '2027-01-03T00:00:00.123456+08:00;Income;230;JPY;Tip;Yes\r\n'
        '2027-01-04;Transfer;10.00;USD;Fund;No\r\n'
        '2027-01-04;Refund;10.00;USD;Return;No\r\n'
        '2027-01-04;Expense;2.05;JPY;Food;Yes\r\n'
        '2027-02-29;Income;10.00;CNY;Other;Yes';
    final batch = StatementPreview.read(b, csv);
    expect(batch.entries, hasLength(3));
    expect(batch.entries.first.dateOnly, true);
    expect(batch.entries.first.excludeBudget, true);
    expect(batch.entries.first.raw, 123005);
    expect(batch.entries.last.raw, 230);
    expect(batch.entries.last.time, '00:00');
    expect(batch.entries.last.income, true);
    expect(batch.skipped, {
      StatementSkip.date: 1,
      StatementSkip.amount: 1,
      StatementSkip.transfer: 1,
      StatementSkip.refund: 1,
    });
    final persisted = decodeBook(encodeBook(batch.book));
    expect(persisted.records.values.where((e) => e.dateOnly), hasLength(2));
    expect(StatementPreview.read(persisted, csv).duplicates, 3);
    final tsv = StatementPreview.read(
      b,
      '日期\t时间\t商户名称\t收支类型\t交易金额(元)\n2027年1月2日\t7:08\t测试食堂\t支出\t-8.90',
    );
    expect((tsv.entries.single.time, tsv.entries.single.fen), ('07:08', 890));
    final data = {
      'date': '2027-1-2',
      'type': 'expense',
      'amount': 12.3,
      'title': '测试',
      'currency': 'CNY',
    };
    final json = StatementPreview.read(
      b,
      jsonEncode({
        'records': [
          data,
          {...data, 'category': '还款'},
          {...data, 'status': '待支付'},
          {...data, 'time': '24:09'},
          {...data, 'currency': 'UNKNOWN'},
        ],
      }),
    );
    expect(json.entries.single.fen, 1230);
    expect(json.skipped, {
      StatementSkip.debt: 1,
      StatementSkip.pending: 1,
      StatementSkip.date: 1,
      StatementSkip.currency: 1,
    });
  });

  test('explicit import recognizes v4 and leaves recovery and native export strict', () async {
    final data = _fixture();
    final original = jsonEncode(data);
    final preview = await Library.importPreview('\ufeff$original');
    final b = preview.book;
    expect(preview.migrated, isTrue);
    expect(preview.differences, (
      currency: 'CNY',
      expense: 0,
      income: 0,
      net: 0,
    ));
    expect(preview.migrationNotes, isNot(contains('原报价合计')));
    expect(preview.migrationNotes, contains('关闭'));
    expect(
      (b.records.length, b.plans.length, b.accounts.length, b.budget),
      (4, 2, 4, 12345),
    );
    final home = b.accounts[0], travel = b.accounts[1], debt = b.accounts.last;
    expect((home.opening, b.balance(home.id)), (90000, 86980));
    expect((travel.opening, b.balance(travel.id)), (100, 423));
    expect((debt.principal, b.outstanding(debt)), (3000, 2000));
    expect(b.accounts[2].track, isFalse);
    expect((b.position().net, b.position().debts), (88364, 2000));
    expect(
      b.records.values.every((e) => e.day == 0 && e.time == '08:35'),
      isTrue,
    );
    expect((b.all.sum(Flow.expense), b.all.sum(Flow.income)), (320, 876));
    expect(b.convert(123, 'USD'), 984);
    expect(b.options['postDue'], isFalse);
    expect(b.options['quick.shop.${b.templates.single.entry.id}'], '东门 24H');
    expect(b.linked.length, 1);
    final p = b.plans.values.first;
    expect((p.everyDays, b.nextDue(p)!.day), (13, 13));
    expect(b.nextDue(b.plans.values.last), isNull);
    expect(b.plans.values.every((p) => !p.remind && !p.auto), isTrue);
    expect(b.postDue(start: firstDay, clock: DateTime(2029)), 0);
    expect(b.confirm(p.copy(day: 0)), isNull);
    expect(() => Library.preview(original), throwsFormatException);
    await expectLater(
      Library.readPreview(original, local: true),
      throwsFormatException,
    );
    final exported = await Library.exportChecked(b);
    expect((jsonDecode(exported) as Json)['format'], 'ledger.book');
    for (final word in [
      '账本外私有字段',
      'notifyAsked',
      'autoRecord',
      'cungen4',
      'sourceCode',
    ]) {
      expect(exported, isNot(contains(word)));
    }
    final native = await Library.importPreview(exported);
    expect(native.migrated, isFalse);
    expect(native.differences, isNull);
    expect(Library.export(native.book), exported);
    expect(native.book.linked, b.linked);
  });

  test(
    'preview compares sums of cents with the frozen unrounded amounts',
    () async {
      final data = _fixture();
      for (int n = 0; n < 4; n++) {
        data['txns'].add(
          _row(
            'tiny$n',
            'expense',
            'other',
            .01,
            account: 'dollars',
            currency: 'USD',
          ),
        );
      }
      // 4 x 7.125 fen rounds to 29 fen only when summed before rounding.
      final preview = await _load(data);
      expect(preview.differences, (
        currency: 'CNY',
        expense: -1,
        income: 0,
        net: 0,
      ));
      expect(preview.migrationNotes, contains('累计支出少 ¥0.01'));
      expect(preview.summaryDifferences, (
        currency: 'CNY',
        expense: 0,
        income: 0,
        net: 0,
      ));
      expect(preview.book.all.postedSum(Flow.expense), 348);
      expect(preview.book.all.sum(Flow.expense), 349);
      expect(preview.book.records.length, 8);
      expect(
        preview.book.records.values
            .where((e) => e.unit == 'USD' && e.flow == Flow.expense)
            .map((e) => e.fen),
        [7, 7, 7, 7],
      );
      // Keep the digits that jsonDecode alone would lose at the half-cent.
      final below = jsonEncode(data)
          .replaceFirst('7.125', '7.124999999999999999999999');
      final precise = await Library.importPreview(below);
      expect(precise.differences!.expense, 0);
      expect(precise.summaryDifferences!.expense, 0);
      expect(precise.book.all.sum(Flow.expense), 348);
      data['cungen4']['quotes']['archive']['toBase']['USD'] = 7.5;
      data['txns'].add(
        _row('tip', 'income', 'side', .01, account: 'dollars', currency: 'USD'),
      );
      final positive = await _load(data);
      expect(positive.differences, (
        currency: 'CNY',
        expense: 2,
        income: 1,
        net: 0,
      ));
      expect(positive.migrationNotes, contains('累计支出多 ¥0.02、累计收入多 ¥0.01'));
      expect(positive.summaryDifferences, (
        currency: 'CNY',
        expense: 0,
        income: 0,
        net: 0,
      ));
    },
  );

  test('net comparison uses exact transfer residues, balance signs and current quotes', () async {
    final j = _claims();
    j['txns'][1]['amount'] = 17.06;
    j['txns'][1]['toAmount'] = 2.1325;
    final preview = await _load(j);
    expect(preview.differences!.net, -2);
    expect(preview.summaryDifferences!.net, 0);
    expect(preview.migrationNotes, contains('净资产少 ¥0.02'));
    final transfer = preview.book.records.values.singleWhere(
      (e) => e.targetUnit == 'USD',
    );
    expect((transfer.raw, transfer.received), (1706, 213));
    expect(transfer.note, contains('2.1325 USD'));
    // Two negative one-cent balances, one archived. Each becomes -8 fen,
    // while their original sum converted at the current quote is -15 fen.
    final cards = _fixture();
    cards['methods'][1]['balance'] = -3.24;
    cards['methods'].add({
      'id': 'other-credit',
      'name': '另一张卡',
      'currency': 'USD',
      'kind': 'credit',
      'balance': -.01,
      'archived': true,
    });
    cards['fx']['toBase']['USD'] = 7.5;
    final negative = await _load(cards);
    expect(negative.differences!.net, -1);
    expect(negative.summaryDifferences!.net, 0);
    expect(
      negative.book.accounts
          .where((a) => a.unit == 'USD')
          .map((a) => negative.book.balance(a.id)),
      [-1, -1],
    );
    // Even the source's tiny opening-balance residue can decide a tie.
    final precise = _fixture();
    precise['fx']['toBase']['USD'] = 7.5;
    precise['methods'][0]['balance'] = 899.9999999999999;
    final valuation = await _load(precise);
    expect(valuation.differences!.net, 1);
    expect(valuation.summaryDifferences!.net, 0);
  });

  test(
    'comparison uses the reporting currency and does not invent missing prices',
    () async {
      final source = _fixture();
      source['fx']['base'] = 'USD';
      source['fx']['toBase'] = {'USD': 1, 'CNY': .125};
      final preview = await _load(source);
      expect(preview.differences, (
        currency: 'USD',
        expense: -5,
        income: -13,
        net: 0,
      ));
      expect(preview.migrationNotes, contains(r'累计支出少 $0.05'));
      expect(preview.summaryDifferences, (
        // Each entry now keeps the original target price. This removes
        // the present-day cross-quote error from the actual report.
        currency: 'USD', expense: 0, income: 0, net: 0,
      ));
      source['cungen4']['quotes']['archive']['toBase'].remove('USD');
      final noCrossRate = await _load(source);
      expect(noCrossRate.differences!.income, isNull);
      expect(noCrossRate.differences!.expense, isNull);
      expect(noCrossRate.differences!.net, 0);
      expect(noCrossRate.summaryDifferences!.income, isNull);
      expect(noCrossRate.summaryDifferences!.expense, isNull);
      final missing = _fixture();
      missing['cungen4']['quotes']['archive']['toBase'].remove('USD');
      final archived = await _load(missing);
      expect(archived.differences, (
        currency: 'CNY',
        expense: 0,
        income: null,
        net: 0,
      ));
      expect(archived.migrationNotes, contains('累计收入无法完整核对'));
      missing['fx']['toBase'].remove('USD');
      final unpriced = await _load(missing);
      expect(unpriced.differences!.net, isNull);
      expect(unpriced.summaryDifferences!.net, isNull);
      expect(unpriced.migrationNotes, contains('净资产无法完整核对'));
    },
  );

  test('bad values or associations never replace a live book or create restore points', () async {
    final dir = await isolated();
    final lib = await personal(dir, clock: () => DateTime(2028, 2, 1));
    lib.book.add(expense(50));
    expect(await lib.save(), isTrue);
    final file = File('${dir.path}/personal.json');
    final before = await file.readAsString();
    final invalid = <void Function(Json)>[
      (v) => v['version'] = 3,
      (v) => v['isDemo'] = 'false',
      (v) => v['since'] = '2028-02-31',
      (v) => v['cungen4']['required'] = ['frozenFx', 'unsupported'],
      (v) => v['cungen4']['defaultQuote'] = 'missing',
      (v) => v['cungen4']['quotes']['archive']['toBase']['USD'] = 0.0,
      (v) => v['fx']['toBase'].remove('CNY'),
      (v) => v['settings']['budget'] = -1,
      (v) => v['settings']['budgetCurrency'] = '???',
      (v) => v['methods'][0]['balance'] = 900.0001,
      (v) => v['methods'][0]['name'] = '',
      (v) => v['methods'][0]['id'] = 'dollars',
      (v) => v['methods'][1]['name'] = '北门测试卡',
      (v) => v['methods'][1]['currency'] = 'BTC',
      (v) => v['methods'][1]['kind'] = 'unsupported',
      (v) => v['methods'][1]['icon'] = 'iVBOR123456',
      (v) => v['txns'][0]['time'] = '2028-02-01T28:00:00',
      (v) => v['txns'][0]['createdAt'] = '2027-02-29',
      (v) => v['txns'][0]['id'] = 'income',
      (v) => v['txns'][0]['chargeDate'] = '2028-02-02',
      (v) => v['txns'][0]['subId'] = 'lost',
      (v) => v['txns'][0].remove('chargeDate'),
      (v) => v['txns'][0]['currency'] = 'USD',
      (v) => v['txns'][0]['accountId'] = 'missing',
      (v) => v['txns'][0]['amount'] = 3.201,
      (v) => v['txns'][0]['amount'] = -3.2,
      (v) => v['txns'][0]['amount'] = '3.20',
      (v) => v['txns'][0]['amount'] = 0,
      (v) => v['txns'][0]['unknownFee'] = 2.5,
      (v) => v['txns'][1].remove('toAmount'),
      (v) => v['txns'][1]['toAccountId'] = 'card',
      (v) => v['txns'][1]['toAccountId'] = 'plain',
      (v) => v['txns'][1]['toAmount'] = 0,
      (v) => v['txns'][2]['toAccountId'] = 'card',
      (v) => v['txns'][3]['debtId'] = 'bad',
      (v) => v['txns'][3]['amount'] = 30.01,
      (v) => v['debts'][0]['kind'] = 'unclear',
      (v) => v['debts'][0]['amount'] = -123,
      (v) => v['subs'][0]['amount'] = 3.215,
      (v) => v['subs'][0]['methodId'] = 'dollars',
      (v) => v['subs'][0]['cycle']['every'] = 0,
      (v) => v['subs'][0]['status'] = 'unknown',
      (v) => v['subs'][0]['anchor'] = '2028-13-01',
      (v) => v['quick'][0]['methodId'] = 'bad',
      (v) => v['quick'][0]['amount'] = 0,
      (v) => v['txns'].add({...v['txns'][0] as Json, 'id': 'same-period'}),
    ];
    for (int i = 0; i < invalid.length; i++) {
      final j = _fixture();
      invalid[i](j);
      await expectLater(
        _load(j),
        throwsFormatException,
        reason: 'malformed case $i',
      );
    }
    final precise = jsonEncode(_fixture())
        .replaceFirst('"amount":3.2', '"amount":3.20000000000000000000001');
    await expectLater(Library.importPreview(precise), throwsFormatException);
    expect(await file.readAsString(), before);
    expect(await lib.restores(), isEmpty);
    expect(lib.book.records.length, 1);
  });

  test('migrate once, restart with currency and links intact and restore the previous book', () async {
    final dir = await isolated();
    final now = DateTime(2028, 2, 1);
    final lib = await personal(dir, clock: () => now);
    lib.preferences.addAll({'network': false, 'token': '本机内容', 'backup': true});
    lib.book.add(expense(880));
    lib.book.draft = {'title': '临时编辑'};
    expect(await lib.save(), isTrue);
    final preview = await _load(_fixture());
    expect(await lib.replace(preview.book), isTrue);
    final next = await personal(dir, clock: () => DateTime(2028, 2, 3));
    expect(next.preferences['network'], isFalse);
    expect(next.preferences['token'], '本机内容');
    expect(next.book.records.length, 4);
    expect(next.book.on(-2).sum(Flow.expense), 320);
    expect(next.book.linked.length, 1);
    expect(next.book.options['postDue'], isFalse);
    final auto = await next.restorePreview('auto-2028-02-01');
    expect(auto.linked, next.book.linked);
    final rollback = await next.restorePreview('before-import');
    expect(rollback.records.length, 1);
    expect(rollback.draft?['title'], '临时编辑');
    expect(await next.replace(rollback), isTrue);
    expect(
      (await personal(dir, clock: () => now)).book.on(0).sum(Flow.expense),
      880,
    );
  });

  test('images are local, dimension checked, and demo imports require explicit approval', () async {
    const png =
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';
    final fixture = _fixture()..['isDemo'] = true;
    fixture['methods'][0]['icon'] = 'data:image/png;base64,$png';
    fixture['methods'][1]['icon'] = 'https://example.invalid/image';
    final b = (await _load(fixture)).book;
    expect(b.accounts[0].emblem, png);
    expect(b.accounts[1].emblem, isEmpty);
    expect(Library.export(b), isNot(contains('example.invalid')));
    final lib = await personal(
      await isolated(),
      clock: () => DateTime(2028, 2, 1),
    );
    expect(await lib.replace(b), isFalse);
    expect(await lib.replace(b, allowSampleImport: true), isTrue);
    expect(lib.book.demo, isFalse);
    expect(lib.book.records.length, 4);
    expect(lib.book.postDue(start: firstDay, clock: DateTime(2029)), 0);
  });

  test('recorded FX, a verified sub-cent transfer, early posting and a partial advance reconcile without duplicate flows', () async {
    final preview = await _load(_claims());
    final b = preview.book;
    expect(b.records.length, 9);
    expect(preview.differences, (
      currency: 'CNY',
      expense: 0,
      income: 0,
      net: 4,
    ));
    expect(preview.migrationNotes, contains('净资产多 ¥0.04'));
    expect((b.all.sum(Flow.expense), b.all.sum(Flow.income)), (1165, 984));
    expect(b.balance(b.accounts.first.id), 84635);
    expect(b.balance(b.accounts[1].id), 436);
    expect(b.linked.length, 2);
    expect(stamp(dateAt(b.nextDue(b.plans.values.first)!.day)), '2028-02-27');
    final single = b.records.values.singleWhere((e) => e.targetUnit == 'USD');
    expect(single.note, contains('2.125 USD'));
    expect(single.received, 213);
    expect(preview.counts!.transfers, 5);
    expect(preview.counts!.debts, 3);
    final loan = b.accounts.singleWhere((a) => a.type == AccountType.loan);
    final advance = b.accounts.singleWhere(
      (a) => a.type == AccountType.advance,
    );
    expect(b.outstanding(loan), 550);
    expect(b.outstanding(advance), 950);
    expect(b.postedPosition().net, 87623);
    expect(b.position().net, 87619);
    expect(preview.summaryDifferences!.net, 0);
    final cold = Library.preview(await Library.exportChecked(b));
    expect(cold.linked.length, 2);
    expect(cold.records[single.id]!.note, single.note);
    expect(cold.records[single.id]!.received, single.received);
    expect(cold.balance(loan.id), 550);
    expect(cold.balance(advance.id), 950);
    expect(cold.postDue(start: firstDay, clock: DateTime(2029)), 0);
    expect(cold.position().net, b.position().net);
    final settlement = b.records.values.singleWhere(
      (e) => e.settlementId == loan.id,
    );
    b.reversePayment(settlement);
    expect(b.outstanding(loan), 1275);
    expect(b.balance(b.accounts.first.id), 83910);
    expect(b.position().net, cold.position().net);
  });

  test('refuse missing references, over-allocated shares, unverifiable fractions and unrecognized marks', () async {
    for (final mutate in <void Function(Json)>[
      (j) => j['cungen4']['tx']['remit']['quote'] = 'missing',
      (j) => j['cungen4']['tx']['unknown'] = {'quote': 'newer'},
      (j) => j['cungen4']['claims']['partial']['out']['supplies'] = '14.76',
      (j) => j['cungen4']['claims']['partial']['out']['supplies'] = '1.005',
      (j) => j['cungen4']['claims']['partial']['out']['unknown'] = '0.25',
      (j) => j['cungen4']['claims']['partial']['currency'] = 'USD',
      (j) => j['cungen4']['claims']['credit-test']['back']['return'] = '19.00',
      (j) => j['cungen4']['claims']['credit-test'].remove('back'),
      (j) => j['cungen4']['claims']['credit-test']['out']['cash-out'] = '7.80',
      (j) => j['cungen4']['claims']['credit-test']['back']['cash-out'] = '1.00',
      (j) => j['txns'][1]['toAmount'] = 2.124,
      (j) => j['txns'][1]['toAmount'] = 0.0001,
      (j) => j['txns'][4]['type'] = 'income',
      (j) => j['manualPaid'] = ['unrecognized'],
      (j) => j['autoSkip'] = ['unrecognized'],
    ]) {
      final j = _claims();
      mutate(j);
      await expectLater(_load(j), throwsFormatException);
    }
  });

  test('bounded static WebP is decoded to PNG and no original asset key is exported', () async {
    final source = _fixture();
    final picture = _testPicture();
    source['methods'][0]['icon'] = 'custom:sample';
    source['accountPictures'] = {'custom:sample': picture};
    final preview = await Library.importPreview(
      jsonEncode(source),
      decodePicture: decodeImportedPicture,
    );
    final image = preview.book.accounts.first.emblem;
    expect(image, startsWith('iVBOR'));
    final saved = await Library.exportChecked(preview.book);
    expect(saved, isNot(contains('custom:sample')));
    expect(Library.preview(saved).accounts.first.emblem, image);
    for (final invalid in [
      'broken',
      base64Encode(base64Decode(picture)..[4] = 200),
      base64Encode(base64Decode(picture)..[22] = 3),
      base64Encode(base64Decode(picture)..[12] = 0x41),
    ]) {
      source['accountPictures']['custom:sample'] = invalid;
      await expectLater(_load(source), throwsFormatException);
    }
    source.remove('accountPictures');
    await expectLater(_load(source), throwsFormatException);
  });

  test(
    'credit repayments retain their transfer direction and settlement link',
    () async {
      final j = _fixture();
      j['methods'].add({
        'id': 'line',
        'kind': 'credit',
        'name': '学生卡',
        'currency': 'CNY',
        'balance': -15,
      });
      j['txns'].add({
        ..._row('clear', 'transfer', 'repay', 12.0),
        'toAccountId': 'line',
      });
      final b = (await _load(j)).book;
      final line = b.accounts.singleWhere((a) => a.type == AccountType.credit);
      expect(b.outstanding(line), 300);
      final payment = b.records.values.singleWhere(
        (e) => e.settlementId == line.id,
      );
      final net = b.position().net;
      b.reversePayment(payment);
      expect((b.outstanding(line), b.position().net), (1500, net));
      j['txns'].last['toAccountId'] = 'plain';
      await expectLater(_load(j), throwsFormatException);
    },
  );

  for (final restore in [false, true]) {
    final task = restore ? '从备份恢复' : '导入数据';
    testWidgets(
      '$task selects its own file and writes only after confirmation',
      (t) async {
        final lib = _PreviewLibrary();
        lib.book.accounts.add(Account('a', '卡甲', 10000));
        final backup = LedgerBook.blank(demo: true)
          ..add(expense(800, title: '备份里的晚餐'));
        final picked = <String>[];
        final messenger = t.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(device, (call) async {
          if (call.method == 'pickBackup') {
            picked.add(call.method);
            return Library.export(backup);
          }
          if (call.method == 'pickStatement') {
            picked.add(call.method);
            return '交易时间,交易对方,收/支,金额,账户\n2028-02-01 09:03:04,咖啡店,支出,9.90,卡甲';
          }
          return null;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(device, null));
        await t.pumpWidget(Ledger(library: lib));
        await t.pumpAndSettle();
        await hit(t, by('dock-search'));
        await hit(t, find.text('全部设置'));
        await hit(t, find.text('数据与备份'));
        expect(find.text('图片识别'), findsNothing);
        expect(find.text('导入数据'), findsOneWidget);
        expect(find.text('追加账单'), findsNothing);
        expect(by('backup-prompt'), findsNothing);
        expect(find.text('CSV · JSON'), findsOneWidget);
        expect(find.text('Excel · CSV · JSON'), findsOneWidget);
        expect(
          find.descendant(
            of: by('backup-restore'),
            matching: find.text('替换账本'),
          ),
          findsOneWidget,
        );
        for (final accept in [false, true]) {
          final count = picked.length;
          await hit(t, find.text(task));
          if (!restore) {
            expect(picked, hasLength(count));
            expect(by('backup-prompt'), findsOneWidget);
            await hit(t, by('import-file'));
          }
          await _waitForPreview(
            t,
            find.text(restore ? '恢复到示例账本？' : '导入到示例账本？'),
          );
          expect(picked.last, restore ? 'pickBackup' : 'pickStatement');
          if (restore) {
            expect(find.textContaining('将替换流水、账户'), findsOneWidget);
            expect(find.text('现有'), findsOneWidget);
            expect(find.text('备份'), findsOneWidget);
          } else {
            expect(find.textContaining('新增 1 笔'), findsOneWidget);
          }
          expect(lib.replacements, 0);
          expect(lib.book.records.values.single.title, '午餐');
          expect(lib.book.balance('a'), 10000);
          await hit(t, find.text(accept ? (restore ? '替换账本' : '导入') : '取消'));
        }
        expect(picked, hasLength(2));
        expect(lib.replacements, 1);
        if (restore) {
          expect(lib.book.records.values.single.title, '备份里的晚餐');
          expect(lib.book.accounts, isEmpty);
        } else {
          expect(
            lib.book.records.values.map((e) => e.title),
            unorderedEquals(['午餐', '咖啡店']),
          );
          expect(lib.book.balance('a'), 9010);
        }
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox.shrink());
        await t.pumpAndSettle();
      },
    );
  }

  testWidgets(
    'import retries a backup, invalid file and empty statement before JSON',
    (t) async {
      final lib = _PreviewLibrary();
      lib.book.accounts.add(Account('a', '卡甲', 10000));
      final files = [
        Library.export(lib.book),
        'not a supported statement',
        '{"transactions":[{"type":"转账","title":"内部调拨"}]}',
        '{"transactions":[{"date":"2028-02-01","time":"09:03",'
            '"type":"收入","amount":"9.90","title":"补贴","account":"卡甲"}]}',
      ];
      final messenger = t.binding.defaultBinaryMessenger;
      var picks = 0;
      messenger.setMockMethodCallHandler(device, (call) async {
        if (call.method == 'pickBackup') fail('Must not start a restore');
        if (call.method == 'pickStatement') return files[picks++];
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(device, null));
      await t.pumpWidget(Ledger(library: lib));
      await t.pumpAndSettle();
      await hit(t, by('dock-search'));
      await hit(t, find.text('全部设置'));
      await hit(t, find.text('数据与备份'));
      await hit(t, by('backup-append'));
      for (final error in ['这是完整账本备份', '文件格式不匹配', '没有可导入的流水']) {
        await hit(t, by('import-file'));
        await _waitForPreview(t, find.text(error));
        expect(find.textContaining('未更改账本'), findsOneWidget);
        if (picks == 1) {
          expect(find.textContaining('「从备份恢复」'), findsOneWidget);
          expect(by('backup-prompt'), findsNothing);
        } else {
          expect(by('backup-prompt'), findsOneWidget);
        }
        expect(lib.replacements, 0);
        expect(lib.book.records.values.single.title, '午餐');
        expect(lib.book.balance('a'), 10000);
      }
      await hit(t, by('import-file'));
      await _waitForPreview(t, find.text('导入到示例账本？'));
      expect(lib.replacements, 0);
      expect(lib.book.balance('a'), 10000);
      await hit(t, find.text('导入'));
      expect(picks, files.length);
      expect(lib.replacements, 1);
      expect(lib.book.records, hasLength(2));
      expect(lib.book.balance('a'), 10990);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpAndSettle();
    },
  );

  testWidgets(
    'file preview fits narrow screens and cannot replace until affirmative confirmation',
    (t) async {
      final lib = _PreviewLibrary();
      final source = _fixture()..['isDemo'] = true;
      source['cungen4']['quotes']['archive']['toBase']['USD'] = 8.0;
      source['txns'][1]['toAmount'] = 2.125;
      final data = jsonEncode(source);
      final messenger = t.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        device,
        (call) async => call.method == 'pickBackup' ? data : null,
      );
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 646);
      t.platformDispatcher.textScaleFactorTestValue = 1.2;
      addTearDown(() {
        t.view.reset();
        t.platformDispatcher.clearAllTestValues();
        messenger.setMockMethodCallHandler(device, null);
        device.setMethodCallHandler(null);
      });
      await t.pumpWidget(Ledger(library: lib));
      await t.pumpAndSettle();
      await hit(t, by('dock-search'));
      await hit(t, find.text('全部设置'));
      await hit(t, find.text('数据与备份'));
      for (final verdict in ['取消', '迁移']) {
        await hit(t, find.text('从备份恢复'));
        final title = find.text('迁移到示例账本？');
        await _waitForPreview(t, title);
        expect(find.text('存根 v4'), findsOneWidget);
        expect(find.textContaining('将替换原有 1 笔流水'), findsOneWidget);
        expect(find.text('4 笔流水'), findsOneWidget);
        expect(find.textContaining('自动记账和提醒已关闭'), findsOneWidget);
        expect(find.textContaining('净资产多 ¥0.04'), findsOneWidget);
        expect(lib.replacements, 0);
        expect(lib.book.records.length, 1);
        await hit(t, find.text(verdict));
        expect(t.takeException(), isNull);
      }
      expect(lib.replacements, 1);
      expect(lib.book.records.length, 4);
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpAndSettle();
    },
  );

  testWidgets(
    'import conflict review switches each row independently and cancels without writing',
    (t) async {
      final lib = _PreviewLibrary();
      lib.book.accounts.add(Account('a', '卡甲', 10000));
      lib.book.add(
        Entry(
          0,
          '12:30',
          '咖啡店',
          1800,
          Kind.food,
          account: 'a',
          categoryId: 'food',
        ),
      );
      const csv =
          '交易时间,交易对方,收/支,金额,账户\n'
          '2028-02-01 10:20:00,午餐,支出,4.00,\n'
          '2028-02-01 12:30:00,咖啡店,支出,18.00,卡甲';
      final messenger = t.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        device,
        (call) async => call.method == 'pickStatement' ? csv : null,
      );
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 646);
      t.platformDispatcher.textScaleFactorTestValue = 1.2;
      addTearDown(() {
        t.view.reset();
        t.platformDispatcher.clearAllTestValues();
        messenger.setMockMethodCallHandler(device, null);
        device.setMethodCallHandler(null);
      });
      bool selected(String key) =>
          t
              .widget<Semantics>(
                find
                    .ancestor(of: by(key), matching: find.byType(Semantics))
                    .first,
              )
              .properties
              .selected ==
          true;
      await t.pumpWidget(Ledger(library: lib));
      await t.pumpAndSettle();
      await hit(t, by('dock-search'));
      await hit(t, find.text('全部设置'));
      await hit(t, find.text('数据与备份'));

      await hit(t, by('backup-append'));
      expect(find.text('保留已有流水，先预览查重。'), findsOneWidget);
      expect(find.text('CSV、JSON 或存根 v4 明文备份'), findsOneWidget);
      await hit(t, by('import-file'));
      await _waitForPreview(t, find.text('核对 2 笔相似流水'));
      expect(find.byType(SegmentedButton<bool>), findsNothing);
      expect(selected('import-conflict-0-match'), isTrue);
      expect(selected('import-conflict-1-match'), isTrue);
      await hit(t, by('import-conflict-0-keep'));
      expect(selected('import-conflict-0-keep'), isTrue);
      expect(selected('import-conflict-1-match'), isTrue);
      await hit(t, by('import-review-cancel'));
      expect(find.text('导入到示例账本？'), findsNothing);
      expect(lib.replacements, 0);
      expect(lib.book.records, hasLength(2));
      expect(lib.book.balance('a'), 8200);
      expect(t.takeException(), isNull);

      await hit(t, by('backup-append'));
      await hit(t, by('import-file'));
      await _waitForPreview(t, find.text('核对 2 笔相似流水'));
      expect(selected('import-conflict-0-match'), isTrue);
      expect(selected('import-conflict-1-match'), isTrue);
      await hit(t, by('import-conflict-0-keep'));
      expect(selected('import-conflict-0-keep'), isTrue);
      expect(selected('import-conflict-1-match'), isTrue);
      await hit(t, by('import-conflict-1-keep'));
      expect(selected('import-conflict-0-keep'), isTrue);
      expect(selected('import-conflict-1-keep'), isTrue);
      await hit(t, by('import-conflict-0-match'));
      expect(selected('import-conflict-0-match'), isTrue);
      expect(selected('import-conflict-0-keep'), isFalse);
      expect(selected('import-conflict-1-keep'), isTrue);
      expect(selected('import-conflict-1-match'), isFalse);
      await hit(t, by('import-review-continue'));
      await _waitForPreview(t, find.text('导入到示例账本？'));
      expect(find.text('新增 1 笔 · 重复 1 笔'), findsOneWidget);
      expect(lib.replacements, 0);
      expect(lib.book.records, hasLength(2));
      expect(lib.book.balance('a'), 8200);
      await hit(t, find.text('导入'));
      expect(lib.replacements, 1);
      expect(lib.book.records, hasLength(3));
      expect(
        lib.book.records.values.where((e) => e.title == '午餐'),
        hasLength(1),
      );
      expect(
        lib.book.records.values.where((e) => e.title == '咖啡店'),
        hasLength(2),
      );
      expect(lib.book.balance('a'), 6400);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpAndSettle();
    },
  );

  testWidgets(
    'import conflict review fits English narrow screen without overflow',
    (t) async {
      final lib = _PreviewLibrary();
      lib.preferences['language'] = 'en';
      lib.book.accounts.add(Account('a', 'Card A', 10000));
      lib.book.add(
        Entry(
          0,
          '12:30',
          'Coffee',
          1800,
          Kind.food,
          account: 'a',
          categoryId: 'food',
        ),
      );
      const csv =
          'Date,Title,Type,Amount,Account\n'
          '2028-02-01 10:20:00,午餐,Expense,4.00,\n'
          '2028-02-01 12:30:00,Coffee,Expense,18.00,Card A';
      final messenger = t.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        device,
        (call) async => call.method == 'pickStatement' ? csv : null,
      );
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 646);
      t.platformDispatcher.textScaleFactorTestValue = 1.2;
      addTearDown(() {
        t.view.reset();
        t.platformDispatcher.clearAllTestValues();
        messenger.setMockMethodCallHandler(device, null);
        device.setMethodCallHandler(null);
      });
      await t.pumpWidget(Ledger(library: lib));
      await t.pumpAndSettle();
      await hit(t, by('dock-search'));
      await hit(t, find.text('All settings'));
      await hit(t, find.text('Data & backups'));
      await hit(t, by('backup-append'));
      expect(
        find.text('Keeps existing entries. Preview duplicates first.'),
        findsOneWidget,
      );
      expect(find.text('CSV, JSON or plain Cungen v4'), findsOneWidget);
      await hit(t, by('import-file'));
      await _waitForPreview(t, find.text('Review 2 possible matches'));
      expect(find.byType(SegmentedButton<bool>), findsNothing);
      expect(find.text('Match'), findsNWidgets(2));
      expect(find.text('Keep both'), findsNWidgets(2));
      await hit(t, by('import-conflict-0-keep'));
      await hit(t, by('import-conflict-0-match'));
      await hit(t, by('import-review-cancel'));
      expect(lib.replacements, 0);
      expect(lib.book.records, hasLength(2));
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpAndSettle();
    },
  );
}
