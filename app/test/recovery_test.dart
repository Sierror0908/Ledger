import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/period.dart';
import 'package:ledger/storage.dart';

Entry expense(int n, {String title = '午餐', int day = 0}) =>
    Entry(day, '10:20', title, n, Kind.food, account: '', categoryId: 'food');

Future<Directory> isolated() async {
  final dir = await Directory.systemTemp.createTemp('ledger-recovery-');
  addTearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });
  return dir;
}

Future<Library> personal(Directory dir, {DateTime Function()? clock}) async {
  final lib = Library(dir, clock: clock);
  await lib.open();
  if (lib.demo) expect(await lib.changeBook(false), isTrue);
  return lib;
}

void main() {
  setUp(() => setBookDay(sampleDay));
  tearDown(() => setBookDay(sampleDay));

  test('preference writes follow the real ledger snapshot scope', () async {
    final dir = await isolated();
    final lib = await personal(dir);
    expect(await lib.save(), isTrue);
    expect(lib.willSaveFull(prefsOnly: true), isFalse);

    lib.preferences.remove('saved.personal');
    expect(lib.willSaveFull(prefsOnly: true), isTrue);
    expect(await lib.save(prefsOnly: true), isTrue);
    expect(lib.willSaveFull(prefsOnly: true), isFalse);

    final first = lib.save();
    lib.book.add(expense(1500));
    expect(lib.willSaveFull(prefsOnly: true), isTrue);
    final second = lib.save(prefsOnly: true);
    expect(await first, isTrue);
    expect(await second, isTrue);
    expect(lib.willSaveFull(prefsOnly: true), isFalse);
    expect((await personal(dir)).book.records.values.single.raw, 1500);
  });

  test(
    'F58 restore totals split wallet accounts, claims, debts and archive',
    () async {
      final lib = await personal(await isolated());
      lib.book.accounts.addAll([
        Account('bank', '存款', 1000, type: AccountType.bank),
        Account('card', '信用卡', -50, type: AccountType.credit),
        Account('a', '垫付甲', 200, type: AccountType.advance),
        Account('b', '借入乙', -100, type: AccountType.debt),
        Account('c', '已停用', 0, archived: true),
      ]);
      final totals = await lib.sizeOf(false);
      expect(totals.accounts, 2);
      expect(totals.relations, 2);
      expect(totals.archived, 1);
      final sample = BookInventory(LedgerBook.showcase());
      expect(sample.accounts, 7);
      expect(sample.relations, 3);
    },
  );

  test('F58 checks record references, directions, types and duplicate identifiers without changing the original', () {
    final book = LedgerBook.blank()
      ..accounts.addAll([Account('a', '储蓄', 10000), Account('b', '现金', 900)]);
    book.rates['USD'] = const Quote(7100000, '2026-12-01', '手动');
    book.add(expense(1000, title: '带括号的 [测试] 和转义 " }').copy(account: 'a'));
    book.transfer('a', 'b', 1234);
    final p = book.add(
      expense(250).copy(flow: Flow.planned, repeat: Repeat.monthly),
    );
    book.confirm(p);
    book.templates.add(QuickItem(expense(123).copy(id: 'template')));
    final text = Library.export(book);
    expect(Library.export(Library.preview(text)), text);
    final cases = <void Function(Json)>[
      (j) => j['format'] = 'other',
      (j) => j['version'] = 1.0,
      (j) => j['demo'] = 'true',
      (j) => j['recordCount'] = 12,
      (j) => j['planCount'] = 18,
      (j) => j['budget'] = -1,
      (j) => j['entries'][0]['date'] = '2026-02-30',
      (j) => j['entries'][0]['time'] = '23:87',
      (j) => j['entries'][0]['original'] = -1,
      (j) => j['entries'][0]['category'] = 'missing',
      (j) => j['entries'][0]['category'] = 'pay',
      (j) => j['entries'][0]['account'] = 'missing',
      (j) => j['entries'][0]['id'] = 'a@2030-01-01',
      (j) => j['entries'][0]['id'] = j['entries'][1]['id'],
      (j) => j['entries'][1]['received'] = null,
      (j) => j['entries'][1].remove('received'),
      (j) => j['entries'][1]['targetUnit'] = 'USD',
      (j) => j['entries'][1]['to'] = 'a',
      (j) => j['entries'][1]['received'] = 1,
      (j) => j['entries'][2]['occurrence'] = 'date',
      (j) => j['entries'][0]['link'] = 'fee:no-transfer',
      (j) => j['entries'][0]['link'] = 'advance:a',
      (j) => j['plans'][0]['intent'] = 'planned',
      (j) => j['plans'][0]['cycle'] = 'biweekly',
      (j) => j['plans'][0]['id'] = j['entries'][0]['id'],
      (j) => j['templates'][0]['entry']['category'] = 'bad',
      (j) => j['categories'][0]['parent'] = j['categories'][0]['id'],
      (j) => j['categories'] = [],
      (j) => j['accounts'][1]['id'] = 'a',
      (j) => j['accounts'][0]['origin'] = '2026-04-31',
      (j) => j['caps']['missing'] = 100,
      (j) => j['merchants']['未知'] = 'missing',
      (j) => j['rates'][0]['date'] = '2026-02-31T00:00:00Z',
      (j) => j['rates'][0]['micros'] = 0,
      (j) => j['base'] = 'BTC',
      (j) => j['autoHolds'] = [p.occurrenceKey],
      (j) => j['skipped'] = ['bad'],
      (j) => j['skipped'] = ['x@2025-02-29'],
    ];
    for (int i = 0; i < cases.length; i++) {
      final j = jsonDecode(text) as Json;
      cases[i](j);
      expect(
        () => Library.preview(jsonEncode(j)),
        throwsFormatException,
        reason: 'case $i',
      );
    }
    final deepest = List.filled(30, '[').join() + List.filled(30, ']').join();
    expect(() => Library.preview(deepest), throwsFormatException);
    expect(Library.export(book), text);
  });

  test('historical postings survive deleting the original plan and fee links remain valid', () {
    final b = LedgerBook.blank()
      ..accounts.addAll([Account('a', '银行卡', 10000), Account('b', '钱包', 2000)]);
    final p = b.add(
      expense(300).copy(flow: Flow.planned, repeat: Repeat.monthly),
    );
    b.confirm(p);
    b.remove(p);
    final e = b.transfer('a', 'b', 1100);
    b.postEntry(e, previous: e, fee: 36);
    final claim = b.openObligation(
      name: '垫付',
      type: AccountType.loan,
      raw: 3000,
      unit: 'CNY',
      peer: b.accounts.first,
    );
    b.settle(claim, b.accounts.first, 600, fee: 11);
    final c = Library.preview(Library.export(b));
    expect(c.linked.length, 1);
    expect(c.balance('a'), b.balance('a'));
    expect(c.feeOf(e)?.raw, 36);
  });

  test('F58/59 demo cannot leak into personal unless explicitly imported, and undo survives a cold boot', () async {
    final dir = await isolated();
    var now = DateTime(2027, 4, 5);
    final lib = Library(dir, clock: () => now);
    await lib.open();
    final original = Library.export(lib.book);
    expect(await lib.changeBook(false), true);
    final b = lib.book;
    b.add(expense(100));
    b.add(expense(200));
    b.add(expense(300));
    b.draft = {'title': '未提交草稿'};
    b.options['questions'] = [
      {'ask': '私密问题'},
    ];
    lib.preferences['token'] = '示例密钥';
    expect(await lib.save(), true);
    final personalExport = Library.export(b);
    for (final word in ['私密问题', '未提交草稿', '示例密钥']) {
      expect(personalExport, isNot(contains(word)));
    }
    final candidate = Library.preview(original);
    expect(await lib.replace(candidate), isFalse);
    expect(lib.book.records.length, 3);
    expect(await lib.replace(candidate, allowSampleImport: true), isTrue);
    expect(lib.book.demo, isFalse);
    expect(candidate.demo, isTrue);
    expect(lib.book.records.length, candidate.records.length);
    now = now.add(const Duration(days: 4));
    final reopened = await personal(dir, clock: () => now);
    final undo = await reopened.restorePreview('before-import');
    expect(undo.on(-4).sum(Flow.expense), 600);
    expect(undo.draft?['title'], '未提交草稿');
    expect(undo.options.containsKey('questions'), isFalse);
    expect(await reopened.replace(undo), isTrue);
    expect(
      (await reopened.restores())
          .where((s) => s.startsWith('before-import'))
          .length,
      2,
    );
    final cold = await personal(dir, clock: () => now);
    expect(Library.export(cold.book), personalExport);
    expect(await cold.changeBook(true), isTrue);
    expect(Library.export(cold.book), original);
    expect(await cold.restores(automatic: true), isEmpty);
    expect(() => cold.restorePreview('before-import'), throwsFormatException);
  });

  test('F60 uses ledger changes, not launches, drafts, local chat or settings; only one file per changed day', () async {
    final dir = await isolated();
    var now = DateTime(2027, 1, 2, 9);
    final lib = await personal(dir, clock: () => now);
    lib.preferences['backup'] = true;
    expect(await lib.save(), true);
    expect(await lib.restores(automatic: true), isEmpty);
    lib.book.add(expense(550));
    expect(await lib.save(), true);
    expect(await lib.restores(automatic: true), ['auto-2027-01-02']);
    lib.book.add(expense(900));
    lib.book.draft = {'title': '只保存在本机'};
    lib.book.options['questions'] = [
      {'reply': '助手回答'},
    ];
    expect(await lib.save(), true);
    final point = (await lib.points()).single;
    expect(point.count, 2);
    final bytes = await File('${dir.path}/${point.name}.json').readAsString();
    expect(bytes, isNot(contains('只保存在本机')));
    expect(bytes, isNot(contains('助手回答')));
    now = DateTime(2027, 1, 3);
    final cold = await personal(dir, clock: () => now);
    cold.book.options['postDue'] = true;
    cold.book.options.remove('questions');
    cold.book.draft = null;
    cold.preferences['theme'] = 'dark';
    cold.book.newId();
    cold.book.touch();
    expect(await cold.save(), true);
    expect(await cold.restores(automatic: true), ['auto-2027-01-02']);
    expect(await cold.changeBook(true), true);
    expect(await cold.restores(), isEmpty);
    expect(await cold.changeBook(false), true);
    cold.book.add(expense(800));
    expect(await cold.save(), true);
    expect(await cold.restores(automatic: true), [
      'auto-2027-01-03',
      'auto-2027-01-02',
    ]);
    final prev = await cold.restorePreview('auto-2027-01-02');
    expect(prev.records.length, 2);
    expect(prev.on(-1).sum(Flow.expense), 1450);
  });

  test('F60 daily, weekly and monthly retention does not evict safety or manual copies', () async {
    final dir = await isolated();
    var now = DateTime(2026, 7, 14);
    final lib = await personal(dir, clock: () => now);
    lib.preferences['backup'] = true;
    lib.book.add(expense(200));
    expect(await lib.createPoint(), true);
    expect(await lib.replace(LedgerBook.blank()), true);
    final list = <String>[];
    for (int i = 0; i < 204; i++) {
      now = DateTime(2026, 7, 15 + i);
      lib.book.budget = 500 + i;
      lib.book.touch();
      expect(await lib.save(), true);
      list.add('auto-${stamp(now)}');
    }
    final names = await lib.restores();
    final auto = await lib.restores(automatic: true);
    expect(names.where((e) => e.startsWith('manual-')).length, 1);
    expect(names.contains('before-import'), true);
    expect(auto.take(7), list.reversed.take(7));
    expect(auto.length, inInclusiveRange(11, 17));
    expect(auto.last, isNot(list.first));
    final saved = names.firstWhere((s) => s.startsWith('manual-'));
    expect((await lib.restorePreview(saved)).records.length, 1);
    expect(await lib.deletePoint(saved), true);
    expect(await lib.deletePoint('../personal'), false);
    expect(await File('${dir.path}/personal.json').exists(), true);
    final future = DateTime(now.year, now.month, now.day + 7);
    expect(
      Library.retained(['auto-${stamp(future)}', ...list], now),
      contains('auto-${stamp(future)}'),
    );
  }, timeout: const Timeout(Duration(seconds: 60)));

  test(
    'F59 failed staging keeps original and does not poison the write queue',
    () async {
      final dir = await isolated();
      final lib = await personal(dir);
      lib.book.add(expense(123));
      expect(await lib.save(), true);
      final before = await File('${dir.path}/personal.json').readAsString();
      final blocked = Directory('${dir.path}/before-import.next.json');
      await blocked.create();
      expect(await lib.replace(LedgerBook.blank()), false);
      expect(await File('${dir.path}/personal.json').readAsString(), before);
      expect(lib.book.records.length, 1);
      await blocked.delete();
      final busy = Directory('${dir.path}/personal.next.json');
      await busy.create();
      expect(await lib.replace(LedgerBook.blank()), false);
      expect(await File('${dir.path}/personal.json').readAsString(), before);
      lib.book.add(expense(35));
      expect(await lib.save(), false);
      expect(lib.failed, isTrue);
      await busy.delete();
      expect(await lib.save(prefsOnly: true), true);
      expect(lib.failed, isFalse);
      final cold = await personal(dir);
      expect(cold.book.records.length, 2);
      expect(await cold.replace(LedgerBook.blank()), true);
      expect((await cold.restorePreview('before-import')).records.length, 2);
    },
  );

  test('F60 full disk during auto copy preserves committed ledger, retries next save', () async {
    final dir = await isolated();
    final lib = await personal(dir, clock: () => sampleDay);
    lib.preferences['backup'] = true;
    lib.book.add(expense(300));
    final busy = Directory('${dir.path}/auto-${stamp(sampleDay)}.next.json');
    await busy.create();
    expect(await lib.save(), false);
    expect(await lib.restores(automatic: true), isEmpty);
    expect(lib.failedStage, WriteStage.backup);
    expect((await personal(dir)).book.records.length, 1);
    await busy.delete();
    expect(await lib.save(), true);
    expect(await lib.restores(automatic: true), hasLength(1));
  });

  test('damaged book cannot be overwritten on startup and is quarantined before confirmed rescue', () async {
    final dir = await isolated();
    final lib = await personal(dir);
    lib.book.add(expense(123));
    lib.preferences['backup'] = true;
    expect(await lib.save(), true);
    final file = File('${dir.path}/personal.json');
    const damaged = '{"badFile":';
    await file.writeAsString(damaged);
    final next = Library(dir);
    await expectLater(next.open(), throwsFormatException);
    expect(next.fault, LibraryFault.book);
    expect(await next.save(), false);
    expect(await next.recover(LedgerBook()), false);
    expect(await file.readAsString(), damaged);
    final point = (await next.points()).single;
    expect(await next.recover(await next.restorePreview(point.name)), true);
    final preserved = await dir
        .list()
        .where((f) => f.uri.pathSegments.last.startsWith('damaged-personal-'))
        .single;
    expect(await (preserved as File).readAsString(), damaged);
    expect((await personal(dir)).book.records.values.single.raw, 123);
  });

  test('corrupt settings recovery keeps both books and resumes offline with values hidden', () async {
    final dir = await isolated();
    final lib = await personal(dir);
    lib.book.add(expense(810));
    expect(await lib.save(), true);
    final file = File('${dir.path}/preferences.json');
    await file.writeAsString('{"demo":"bad"}');
    final reopened = Library(dir);
    await expectLater(reopened.open(), throwsFormatException);
    expect(reopened.fault, LibraryFault.settings);
    expect(await reopened.recoverPreferences(target: false), true);
    final restored = await personal(dir);
    expect(restored.preferences['hidden'], true);
    expect(restored.book.records.length, 1);
    expect(await restored.changeBook(true), true);
    expect(restored.book.demo, true);
  });

  test('large file keeps the device calendar in the worker and snapshot writes stay ordered', () async {
    final dir = await isolated();
    final b = LedgerBook.blank();
    setBookDay(DateTime(2028, 2, 29));
    for (int i = 0; i < 1300; i++) {
      b.add(expense(10 + i, day: i - 800));
    }
    final restored = await Library.readPreview(Library.export(b));
    expect(restored.on(0).single.raw, 810);
    final lib = await personal(dir, clock: () => DateTime(2028, 2, 29));
    expect(await lib.replace(restored), true);
    lib.book.add(expense(98));
    final first = lib.save();
    lib.book.add(expense(99));
    final second = lib.save();
    expect(await first, true);
    expect(await second, true);
    final cold = await personal(dir, clock: () => DateTime(2028, 3, 1));
    expect(cold.book.on(-1).sum(Flow.expense), 1007);
  });
}
