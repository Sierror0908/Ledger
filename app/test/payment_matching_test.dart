import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/statement_import.dart';
import 'package:ledger/storage.dart';

LedgerBook _personal() => LedgerBook.blank()
  ..accounts.addAll([Account('a', '卡甲', 10000), Account('b', '卡乙', 10000)])
  ..options.addAll({
    'payment.wx': true,
    'payment.ali': true,
    'payment.grant': 'authorized',
    'payment.wx.account': 'a',
    'payment.ali.account': 'b',
    'payment.auto': true,
  });

Json _row(String id, {String order = '', bool screen = false}) => {
  'id': id * 32,
  'time': sampleDay.add(const Duration(hours: 10)).millisecondsSinceEpoch,
  'source': 'wx',
  'fen': 1200,
  'name': '茶餐厅',
  'strict': true,
  'grant': 'authorized',
  if (order.isNotEmpty) 'orderId': order * 32,
  if (screen) 'screen': true,
};

void main() {
  setUp(() => setBookDay(sampleDay));
  test('仅日期手记与支付回执前后到达都先核对，不按午夜或不同账户忽略', () {
    final receipt = PaymentReceipt.read(_row('a'))!;
    const expense = Entry(
      0,
      '',
      '餐饮',
      1200,
      Kind.food,
      subtype: '餐饮',
      account: 'b',
    );
    final manualFirst = _personal()..add(expense);
    expect(receipt.canPost(manualFirst), isFalse);
    expect(receipt.match(manualFirst)?.reason, '同日 · 同额');
    final receiptFirst = _personal();
    expect(receipt.canPost(receiptFirst), isTrue);
    receipt.post(receiptFirst);
    expect(ReceiptMatch.find(receiptFirst, expense)?.reason, '同日 · 同额');
    expect(ReceiptMatch.find(receiptFirst, expense.copy(day: -1)), isNull);
  });
  test('本人转出仅待核对，改金额、换账户均不能隐式归类，订单重放也不再扣款', () {
    final b = _personal()..options['payment.screen'] = true;
    final raw = {..._row('c', screen: true, order: 'd'), 'outgoing': true};
    final row = PaymentReceipt.read(raw)!;
    final corrected = row.forAccount('b').edited(name: '', fen: 1180);
    expect(PaymentReceipt.read({...raw, 'outgoing': 'yes'}), isNull);
    expect((row.name, row.strict, row.category(b)), ('', false, null));
    for (final item in [row, corrected]) {
      expect(item.outgoing, isTrue);
      expect(item.canPost(b), isFalse);
      expect(item.reviewReason(b), contains('转出'));
      expect(() => item.post(b), throwsFormatException);
      expect(
        () => item.post(b, selected: b.category('market')),
        throwsFormatException,
      );
    }
    expect(b.records, isEmpty);
    final e = corrected.post(
      b,
      selected: b.category('market'),
      asExpense: true,
      observedFen: row.fen,
    );
    expect(
      (e.flow, e.title, e.raw, e.account),
      (Flow.expense, '微信转账', 1180, 'b'),
    );
    expect(b.balance('b'), 8820);
    expect(PaymentReceipt.read(_row('a', order: 'd'))!.processed(b), isTrue);
    expect(PaymentReceipt.read(_row('b'))!.canPost(b), isFalse);
    expect(b.merchants, isEmpty);
  });
  test('转出忽略后另一来源迟到，重启后仍核对，明确不同订单和不同平台不拦截', () async {
    final dir = await Directory.systemTemp.createTemp('ledger-transfer-');
    addTearDown(() => dir.delete(recursive: true));
    final first = Library(dir, clock: () => sampleDay);
    await first.open(target: false);
    final b = first.personal = _personal()..options['payment.screen'] = true;
    final outgoing = PaymentReceipt.read({
      ..._row('a', order: '1', screen: true),
      'outgoing': true,
    })!;
    outgoing.mark(b);
    expect(await first.save(), isTrue);
    final next = Library(dir, clock: () => sampleDay);
    await next.open(target: false);
    final saved = next.book;
    final ms = outgoing.time.millisecondsSinceEpoch;
    final delayed = PaymentReceipt.read({..._row('b'), 'time': ms + 120000})!;
    expect(delayed.processed(saved), isFalse);
    expect(delayed.canPost(saved), isFalse);
    expect(delayed.reviewReason(saved), contains('转出'));
    for (final row in [
      _row('c', order: '2'),
      {..._row('d'), 'source': 'ali'},
      {..._row('e'), 'fen': 1201},
      {..._row('f'), 'time': ms + 120001},
    ]) {
      expect(PaymentReceipt.read(row)!.canPost(saved), isTrue);
    }
    expect(saved.records, isEmpty);
    expect(saved.balance('a'), 10000);
    expect(jsonEncode(encodeBook(saved)), isNot(contains('payment.')));
  });
  test('转出核对会提示同额账户互转，不按收入核销', () {
    final b = _personal();
    final row = PaymentReceipt.read({..._row('c'), 'outgoing': true})!;
    b.postEntry(row.candidate(b).copy(flow: Flow.income));
    expect(row.match(b), isNull);
    final transfer = b.postEntry(
      const Entry(
        0,
        '10:01',
        '卡甲 → 卡乙',
        1200,
        Kind.market,
        account: 'a',
        to: 'b',
        flow: Flow.transfer,
      ),
    );
    expect(row.match(b)?.entry.id, transfer.id);
    expect(row.canPost(b), isFalse);
  });
  test('旧通知和支付页各自授权，仅明确的账户和支付金额可自动记入', () {
    final b = _personal();
    final notice = PaymentReceipt.read(_row('a'))!;
    final page = PaymentReceipt.read(_row('b', screen: true))!;
    expect(notice.canPost(b), isTrue);
    expect(page.canPost(b), isFalse);
    b.options.addAll({'payment.screen': true, 'payment.notifications': false});
    expect(page.canPost(b), isTrue);
    expect(notice.canPost(b), isFalse);
    final data = _row('b', screen: true);
    for (final override in [
      {'orderId': '原始订单号'},
      {'screen': 'true'},
      {'fen': 0},
    ]) {
      expect(PaymentReceipt.read({...data, ...override}), isNull);
    }
    for (final override in [
      {'name': '   '},
      {'strict': false},
      {'grant': 'old'},
      {'time': dateAt(-8).millisecondsSinceEpoch},
      {'time': dateAt(1).millisecondsSinceEpoch},
    ]) {
      expect(PaymentReceipt.read({...data, ...override})!.canPost(b), isFalse);
    }
    b.options.remove('payment.wx.account');
    expect(page.canPost(b), isFalse);
    expect(page.reviewReason(b), contains('未绑定'));
    expect(b.records, isEmpty);
  });

  test('同订单多来源、忽略、改账与删除在本机重启后仍防重，导出不包含回执摘要', () async {
    final dir = await Directory.systemTemp.createTemp('ledger-payment-');
    addTearDown(() => dir.delete(recursive: true));
    final first = Library(dir, clock: () => sampleDay);
    await first.open(target: false);
    final b = first.personal = _personal()..options['payment.screen'] = true;
    final notice = PaymentReceipt.read(_row('a', order: '1'))!;
    final page = PaymentReceipt.read(_row('b', screen: true, order: '1'))!;
    final edit = page.forAccount('b').edited(name: ' 东门茶餐厅 ', fen: 1200);
    expect((edit.id, edit.screen, edit.orderId), (page.id, true, page.orderId));
    expect(edit.canPost(b), isFalse);
    expect(page.edited(name: '餐厅', fen: 1200).canPost(b), isFalse);
    final entry = edit.post(b);
    expect((entry.title, entry.account), ('东门茶餐厅', 'b'));
    expect((b.balance('a'), b.balance('b')), (10000, 8800));
    expect(notice.processed(b), isTrue);
    expect(() => notice.post(b), throwsFormatException);
    final conflict = PaymentReceipt.read({
      ..._row('c', order: '1'),
      'fen': 999,
    })!;
    expect(conflict.orderConflict(b), isTrue);
    expect(conflict.processed(b), isFalse);
    expect(conflict.canPost(b), isFalse);
    expect(conflict.reviewReason(b), contains('订单'));
    conflict.mark(b);
    final ignored = PaymentReceipt.read(_row('d', order: '2'))!;
    ignored.mark(b);
    ignored.mark(b);
    expect(b.options['payment.seen'], [edit.id, conflict.id, ignored.id]);
    expect(await first.save(), isTrue);
    final next = Library(dir, clock: () => sampleDay);
    await next.open(target: false);
    final saved = next.book;
    expect(PaymentReceipt.posted(saved, saved.records[entry.id]!), isTrue);
    expect(notice.processed(saved), isTrue);
    expect(conflict.processed(saved), isTrue);
    expect(
      PaymentReceipt.read(_row('e', order: '2', screen: true))!
          .processed(saved),
      isTrue,
    );
    expect(saved.balance('b'), 8800);
    final backup = jsonEncode(encodeBook(saved));
    expect(backup, isNot(contains('payment.')));
    expect(backup, isNot(contains(page.orderId)));
    expect(saved.remove(saved.records[entry.id]!), isTrue);
    expect(saved.balance('b'), 10000);
    expect(notice.canPost(saved), isFalse);
    expect(() => edit.post(saved), throwsFormatException);
  });

  test('同一商家同一分钟不同订单可分别入账，跨平台或无订单号只提示核对', () {
    final b = _personal()..options['payment.screen'] = true;
    final first = PaymentReceipt.read(_row('a', order: '1'))!;
    final next = PaymentReceipt.read(_row('b', order: '2', screen: true))!;
    first.post(b);
    expect(next.canPost(b), isTrue);
    next.post(b);
    final unknown = PaymentReceipt.read(_row('c'))!;
    final ali = PaymentReceipt.read({
      ..._row('d', order: '1'),
      'source': 'ali',
    })!;
    for (final row in [unknown, ali]) {
      expect(row.processed(b), isFalse);
      expect(row.canPost(b), isFalse);
      expect(row.possibleDuplicate(b), isTrue);
    }
    expect(ali.match(b)?.reason, '账户不同');
    expect((b.balance('a'), b.balance('b')), (7600, 10000));
    expect(b.records.length, 2);
  });

  test('同额不同时段、不同账户且不同店的消费不会相互拦截，优先核对最接近的一笔', () {
    final b = _personal();
    final row = PaymentReceipt.read(_row('1'))!;
    final base = row.candidate(b);
    b.postEntry(base.copy(time: '17:10'));
    b.postEntry(base.copy(title: '书店', account: 'b'));
    b.postEntry(base.copy(flow: Flow.income));
    expect(row.canPost(b), isTrue);
    final quick = b.postEntry(
      base.copy(title: '餐饮', subtype: '餐饮', time: '09:59', account: 'b'),
    );
    expect(row.match(b)?.entry, quick);
    expect(row.match(b)?.reason, '账户不同');
    expect(row.canPost(b), isFalse);
    b.postEntry(base.copy(title: '早茶'));
    expect(row.possibleDuplicate(b), isTrue);
    expect(row.processed(b), isFalse);
    final best = b.postEntry(
      base.copy(title: '微信支付 - 茶 餐厅（东门）', time: '09:59'),
    );
    b.postEntry(base.copy(time: '10:02'));
    b.postEntry(base.copy(account: 'b'));
    expect(row.match(b)?.entry.id, best.id);
    expect(row.forAccount('b').match(b)?.entry.account, 'b');
    expect(row.canPost(b), isFalse);
  });

  test('按未扣期次核对，跨期、暂停、已跳过和无关同额账单不拦截', () {
    final b = _personal();
    final row = PaymentReceipt.read(_row('a'))!;
    final bill = row
        .candidate(b)
        .copy(flow: Flow.planned, repeat: Repeat.weekly);
    b.add(bill.copy(day: 3));
    b.add(bill.copy(paused: true));
    b.add(bill.copy(day: -7, limit: 1));
    b.add(bill.copy(plannedFlow: Flow.income));
    b.add(bill.copy(time: '13:00', title: '音乐会员'));
    b.add(bill.copy(title: '云空间', account: 'b'));
    final skipped = b.add(bill);
    b.pausedAuto.add(skipped.occurrenceKey);
    expect(row.canPost(b), isTrue);
    final weekly = b.add(bill.copy(day: -14, time: '07:00', auto: true));
    final due = row.pendingBill(b)!;
    expect((due.id, due.day), (weekly.id, 0));
    expect(row.canPost(b), isFalse);
    expect(row.reviewReason(b), contains('本期扣款'));
    final paid = b.confirm(due, time: '07:00')!;
    expect(row.pendingBill(b), isNull);
    expect(row.match(b)?.entry, paid);
    expect(row.canPost(b), isFalse);
    expect(b.balance('a'), 8800);
    expect(b.remove(paid), isTrue);
    expect(row.pendingBill(b)?.occurrenceKey, due.occurrenceKey);
    expect(b.balance('a'), 10000);
    expect(row.canPost(b), isFalse);
    expect(b.postDue(start: 0, clock: dateAt(1)), 0);
  });

  test('外币原价及折合估值并非实扣人民币，核对实际结算金额', () {
    final b = _personal()
      ..rates['USD'] = const Quote(7000000, '2026-12-29', '样例');
    final row = PaymentReceipt.read(_row('a'))!;
    b.postEntry(
      const Entry(
        0,
        '10:00',
        '茶餐厅',
        8400,
        Kind.food,
        nativeAmount: 1200,
        unit: 'USD',
        account: '',
      ),
    );
    b.add(
      const Entry(
        0,
        '10:00',
        '茶餐厅',
        8400,
        Kind.food,
        nativeAmount: 1200,
        unit: 'USD',
        account: '',
        flow: Flow.planned,
      ),
    );
    expect(row.canPost(b), isTrue);
    final plan = b.add(
      const Entry(
        0,
        '08:00',
        '茶餐厅',
        1190,
        Kind.food,
        nativeAmount: 170,
        unit: 'USD',
        account: 'a',
        flow: Flow.planned,
        settleCny: true,
      ),
    );
    expect(row.pendingBill(b)?.id, plan.id);
    expect(row.canPost(b), isFalse);
    final paid = b.confirm(plan, time: '08:00', settledFen: 1200)!;
    expect(row.match(b)?.entry, paid);
    expect(b.balance('a'), 8800);
    expect(PaymentReceipt.read({..._row('b'), 'fen': 1190})!.match(b), isNull);
    expect(PaymentReceipt.read({..._row('c'), 'fen': 170})!.match(b), isNull);
  });

  test('账单导入与自动记账双向核对，包括跨午夜和账单标题不同', () {
    const csv = '交易时间,交易对方,收/支,金额,账户\n2026-12-28 23:59:30,茶餐厅,支出,12.00,卡甲';
    final row = PaymentReceipt.read({
      ..._row('a'),
      'time': sampleDay.millisecondsSinceEpoch,
    })!;
    final b = _personal();
    final imported = StatementPreview.read(b, csv);
    expect(row.match(imported.book)?.entry.id, imported.entries.single.id);
    expect(row.canPost(imported.book), isFalse);
    final entry = row.post(b);
    final conflict = StatementPreview.read(b, csv.replaceFirst('茶餐厅', '餐饮'));
    expect(conflict.conflicts.single.match.entry.id, entry.id);
    conflict.resolve();
    expect(conflict.book.balance('a'), 8800);
    expect(row.processed(conflict.book), isTrue);
    expect(b.records.length, 1);
  });
}
