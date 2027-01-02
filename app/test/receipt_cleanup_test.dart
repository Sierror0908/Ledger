import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/receipt_cleanup.dart';
import 'package:ledger/services.dart';
import 'package:ledger/structured_intake.dart';

import 'book_test.dart' show basic;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late LedgerBook book;
  late OnlineServices online;
  late List<Json> sent;
  late String answer;
  late StructuredIntake session;
  var allow = true;
  const receipt =
      '支付成功\n实付 32.50\n商家：春山小店\n支付时间 2025年4月6日 12:34:56\n支付方式 测试银行卡(9381)';
  const valid =
      '[{"amount":2,"merchant":"春山小店","date":4,"method":5,"category":"餐饮","flow":"支出"}]';
  Future<List<ReceiptScan>?> run([String text = receipt]) =>
      session.image(ImageEvidence.fromOcr(text), permitted: () => allow);
  Json reply(String text) => {
    'choices': [
      {
        'message': {'content': text},
      },
    ],
  };

  setUp(() {
    setBookDay(sampleDay);
    book = basic();
    book.accounts.add(
      Account('secret-id', '我的专用卡', 0, bank: '测试银行', tail: '9381'),
    );
    book.categories.add(Category('private', '私人收藏', Kind.food));
    book.merchantRules['私人商户'] = 'private';
    allow = true;
    sent = [];
    answer = valid;
    online = OnlineServices(
      {'model.deepseek': 'deepseek-flash'},
      token: (_) async => 'mock-credential',
      transport: (url, headers, data) async {
        sent.add(data!);
        return reply(answer);
      },
    )..setAllowed(Online.chat, true);
    online.prefs['receiptCleanup'] = online.receiptScope;
    session = StructuredIntake(book, online);
  });
  tearDown(() {
    setBookDay(sampleDay);
  });

  test(
    'old, revoked and different destinations do not authorize OCR lines',
    () async {
      expect(online.canCleanReceipt, isTrue);
      expect(online.canCleanSpeech, isFalse);
      online.prefs['receiptCleanup'] = online.receiptDestination.consent;
      expect(await run(), isNull);
      online.prefs['receiptCleanup'] = online.receiptScope;
      online.prefs['model.deepseek'] = 'changed';
      expect(online.canCleanReceipt, isFalse);
      expect(await run(), isNull);
      online.prefs['model.deepseek'] = 'deepseek-flash';
      online.setAllowed(Online.chat, false);
      expect(online.prefs['receiptCleanup'], 'basic');
      online.setAllowed(Online.chat, true);
      expect(await run(), isNull);
      online.prefs.remove('receiptCleanup');
      online.prefs['speechCleanup'] = online.speechScope;
      expect(online.canCleanReceipt, isFalse);
      online.setAllowed(Online.chat, false);
      expect(online.prefs.containsKey('receiptCleanup'), isFalse);
      online.prefs['receiptCleanup'] = 'local-v1';
      online.setAllowed(Online.chat, false);
      expect(online.prefs['receiptCleanup'], 'basic');
      expect(sent, isEmpty);
    },
  );

  test('image request contains only approved evidence and no tools or ledger', () async {
    final result = await run(
      '$receipt\n备注：隐私小店\n电话13888888888\n验证码 527491\n订单号 925789123\n收货地址：中山路42号',
    );
    expect(result?.single.draft.amount, 3250);
    expect(result?.single.draft.title, '春山小店');
    expect(result?.single.draft.clock, '12:34');
    expect(book.records, isEmpty);
    final request = sent.single;
    expect(request.containsKey('tools'), isFalse);
    final messages = request['messages'] as List;
    expect(messages.first['content'], ImageStructured.instruction);
    expect(jsonDecode(messages.last['content']), {
      '账单': ImageStructured.prepare(receipt),
    });
    for (final secret in [
      '私人商户',
      '私人收藏',
      'secret-id',
      '我的专用卡',
      '9381',
      '隐私小店',
      '13888888888',
      '527491',
      '925789123',
      '中山路',
    ]) {
      expect(jsonEncode(request), isNot(contains(secret)));
    }
  });

  test('no inference for an unsafe or irrelevant image', () async {
    for (final text in [
      '未支付\n$receipt',
      '电话 12345678901',
      '',
      '交易失败\n实付5元',
      '转账给朋友 15元',
    ]) {
      expect(await run(text), isNull);
    }
    expect(sent, isEmpty);
  });

  test('model cannot invent facts, reuse lines, send commands or switch flow', () async {
    for (final invalid in [
      '[]',
      '春山小店',
      valid.replaceAll('春山', '远山'),
      valid.replaceAll('支出', '收入'),
      valid.replaceAll(':2,', ':999,'),
      valid.replaceAll('餐饮', '未知分类'),
      '${valid}extra',
      '[${valid.substring(1, valid.length - 1)},${valid.substring(1, valid.length - 1)}]',
    ]) {
      answer = invalid;
      expect(await run(), isNull, reason: invalid);
    }
    expect(book.records, isEmpty);
  });

  test('do not discard a quick payment or override a confirmed time', () async {
    final input = ReceiptInput(book, receipt);
    expect(input.reconcile(await run())?.single.draft.amount, 3250);
    expect(
      input.reconcile(await run(receipt.replaceFirst('32.50', '42.50'))),
      isNull,
    );
    expect(
      input.reconcile(await run(receipt.replaceFirst('12:34', '11:05'))),
      isNull,
    );
    expect(input.reconcile([]), isNull);
  });

  test(
    'structured online speech uses independent consent and no other data',
    () async {
      const words = '早餐八块';
      Future<IntakeDraft?> speech() =>
          session.speech(words, permitted: () => true);
      expect(await speech(), isNull);
      expect(sent, isEmpty);
      online.prefs['respondOnline'] = true;
      online.prefs['speechCleanup'] = online.speechScope;
      expect(await session.speech('早餐八块，地铁四元', permitted: () => true), isNull);
      expect(sent, isEmpty);
      const breakfast =
          '{"title":"早餐","amount":"八块","date":"","flow":"支出","account":"","category":"餐饮"}';
      answer = '[$breakfast]';
      expect((await speech())?.amount, 800);
      final messages = sent.single['messages'] as List;
      expect(messages.first['content'], SpeechStructured.instruction);
      expect(jsonDecode(messages.last['content']), {'转写': words});
      answer = '[$breakfast,$breakfast]';
      expect(await speech(), isNull);
      answer = '早餐8元，地铁4元';
      expect(await speech(), isNull);
      expect(book.records, isEmpty);
    },
  );

  test(
    'revocation before key lookup or during a request discards results',
    () async {
      final key = Completer<String?>();
      online = OnlineServices(
        online.prefs,
        token: (_) => key.future,
        transport: (_, _, body) async {
          sent.add(body!);
          book.touch();
          return reply(answer);
        },
      );
      session = StructuredIntake(book, online);
      final pending = run();
      allow = false;
      key.complete('dummy');
      expect(await pending, isNull);
      expect(sent, isEmpty);
      allow = true;
      expect(await run(), isNull);
      expect(sent, hasLength(1));
    },
  );

  test(
    'retired model preferences cannot authorize either online tool',
    () async {
      online.prefs['receiptCleanup'] = 'local-v1';
      online.prefs['speechCleanup'] = 'local-v1';
      expect(await run(), isNull);
      expect(await session.speech('咖啡五块', permitted: () => true), isNull);
      expect(sent, isEmpty);
    },
  );

  for (final reason in ['revoke', 'timeout', 'cancel']) {
    test('discard late transport responses on $reason', () async {
      final later = Completer<Json>();
      final started = Completer<void>();
      online = OnlineServices(
        online.prefs,
        token: (_) async => 'dummy',
        transport: (_, _, body) {
          started.complete();
          return later.future;
        },
      );
      session = StructuredIntake(
        book,
        online,
        deadline: const Duration(milliseconds: 100),
      );
      final pending = run();
      await started.future;
      if (reason == 'revoke') online.prefs['receiptCleanup'] = 'basic';
      if (reason == 'cancel') session.cancel();
      if (reason == 'timeout') {
        await Future<void>.delayed(const Duration(milliseconds: 150));
      }
      later.complete(reply(valid));
      expect(await pending, isNull);
      expect(book.records, isEmpty);
    });
  }
}
