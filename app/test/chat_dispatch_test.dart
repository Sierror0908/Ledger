import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/services.dart';

import 'book_test.dart' show basic, item;

void main() {
  late LedgerBook book;
  late OnlineServices service;
  final requests = <Json>[];
  final outputs = <Json>[];
  void answer(String text) => outputs.add({'content': text});
  void tool(String name, Json args) => outputs.add({
    'content': null,
    'tool_calls': [
      {
        'type': 'function',
        'function': {'name': name, 'arguments': jsonEncode(args)},
      },
    ],
  });
  Future<ChatRequest> run(String text) =>
      service.planQuestion(text, book, permitted: () => true);
  setUp(() {
    requests.clear();
    outputs.clear();
    setBookDay(sampleDay);
    book = basic();
    service = OnlineServices(
      {'model.deepseek': 'deepseek-flash'},
      token: (_) async => 'dummy-offline-token',
      transport: (u, h, b) async {
        requests.add(b!);
        return {
          'choices': [
            {'message': outputs.removeAt(0)},
          ],
        };
      },
    )..setAllowed(Online.chat, true);
  });
  tearDown(() => setBookDay(sampleDay));

  test(
    'a ledger query sends no manual, history or tools to make changes',
    () async {
      tool('read_ledger', {
        'fields': ['details'],
        'period': 'today',
      });
      final plan = await run('昨天买了啥');
      expect(plan.period!.start, -1);
      final sent = requests.single;
      expect(jsonEncode(sent), isNot(contains(ledgerHelp['film']!.$2)));
      expect(jsonEncode(sent), isNot(contains('prepare_change')));
      expect(jsonDecode(sent['messages'][1]['content']), {'问题': '昨天买了啥'});
      tool('read_ledger', {'answer': '已修改'});
      await expectLater(run('本月消费'), throwsA(isA<ServiceFailure>()));
      tool('prepare_change', {
        'op': 'delete',
        'period': 'today',
        'match': '咖啡',
      });
      await expectLater(run('本月消费'), throwsA(isA<ServiceFailure>()));
    },
  );
  test(
    'ordinary chat and meal ideas need neither ledger nor full guide',
    () async {
      book.add(item(1350).copy(title: '私密商家'));
      for (final q in ['你好', '早餐吃什么好？', '周末晚餐有什么推荐？', '哪家好吃？']) {
        answer('{"answer":"普通聊天"}');
        final plan = await run(q);
        expect(plan.answer, '普通聊天', reason: q);
        expect(plan.fields, isEmpty);
        expect(plan.proposal, isNull);
        expect(jsonDecode(requests.last['messages'][1]['content']), {'问题': q});
      }
      expect(requests, hasLength(4));
      expect(jsonEncode(requests), isNot(contains('私密商家')));
      expect(jsonEncode(requests), isNot(contains(ledgerHelp['film']!.$2)));
      expect(requests.first['messages'][0]['content'], contains('不索要授权'));
    },
  );

  test(
    'unverified interface advice goes to the installed manual once',
    () async {
      for (final (question, response) in [
        ('这个选项在哪里？', '{"answer":"我找不到这个选项"}'),
        ('这个开关呢？', '点开旧菜单里的开关就可以'),
        ('Where is this control?', '{"answer":"I am not sure"}'),
      ]) {
        answer(response);
        answer('{"topics":["gestures"]}');
        final plan = await run(question);
        expect(plan.help, 'gestures', reason: question);
        expect(plan.fields, isEmpty);
        expect(requests.last.containsKey('tools'), isFalse);
        expect(
          jsonDecode(requests.last['messages'][1]['content']).keys,
          unorderedEquals(['问题', '本版本说明书']),
        );
      }
      expect(requests, hasLength(6));
    },
  );

  test(
    'a guessed amount or refusal is a read request, never evidence',
    () async {
      for (final (question, field) in [
        ('昨天有哪些消费？', ChatField.details),
        ('昨天我在哪里消费？', ChatField.details),
        ('昨天具体花在什么地方？', ChatField.details),
        ('昨天我买了什么？', ChatField.details),
        ('昨天花了多少？', ChatField.summary),
      ]) {
        answer('{"answer":"我看不到明细，可能消费了999元"}');
        final plan = await run(question);
        expect(plan.answer, isNull, reason: question);
        expect(plan.fields, {field}, reason: question);
        expect(plan.period!.start, -1);
        expect(plan.period!.end, -1);
        expect(jsonDecode(requests.last['messages'][1]['content']), {
          '问题': question,
        });
      }
      expect(requests, hasLength(5));
    },
  );

  test('direct help quotes the installed chapter even when the model guesses wrong', () async {
    answer('{"answer":"本版本不支持关闭保护膜"}');
    final plan = await run('卡的保护膜怎么关闭');
    expect(plan.help, 'film');
    expect(ledgerHelp[plan.help]!.$1, '应用锁');
    expect(jsonEncode(requests.single), contains(ledgerHelp['film']!.$2));
    expect(
      jsonEncode(requests.single),
      isNot(contains(ledgerHelp['backup']!.$2)),
    );
  });
  test(
    'full guide lookup is bounded, private and restricted to existing chapters',
    () async {
      book.add(item(1350).copy(title: '绝对不应发出'));
      tool('lookup_guide', {'query': '全文'});
      answer('{"topics":["film","hide"]}');
      final plan = await run('那层东西去哪里去掉');
      expect((plan.help, plan.moreHelp), ('film', 'hide'));
      expect(requests, hasLength(2));
      final lookup = requests.last;
      expect(lookup.containsKey('tools'), isFalse);
      final data = jsonDecode(lookup['messages'][1]['content']);
      expect(data.keys, unorderedEquals(['问题', '本版本说明书']));
      expect(data['本版本说明书'].length, ledgerHelp.length);
      expect(jsonEncode(requests), isNot(contains('绝对不应发出')));
      tool('lookup_guide', {'query': '没有这个章节的词'});
      answer('{"topics":["deleteEverything"]}');
      final missing = await run('这个东西有吗');
      expect(missing.help, isNull);
      expect(missing.answer, contains('没有找到'));
    },
  );
  test(
    'native draft, refusal fallback and negated commands remain proposals only',
    () async {
      service.prefs['chat.review'] = service.assistant.consent;
      final original = book.add(item(1350, day: -1).copy(title: '早餐'));
      tool('prepare_change', {
        'period': 'yesterday',
        'match': '早餐',
        'op': 'edit',
        'amount': '18',
      });
      expect((await run('把昨天早餐改成18元')).proposal?.amount, '18');
      answer('{"answer":"我不能修改"}');
      expect((await run('把昨天早餐改成18元')).proposal, isNotNull);
      answer('抱歉，我无法修改账本。');
      expect((await run('把昨天早餐改成18元')).proposal, isNotNull);
      answer('{"answer":"不支持删除"}');
      expect((await run('删除昨天早餐')).proposal?.delete, isTrue);
      tool('prepare_change', {
        'period': 'yesterday',
        'match': '早餐',
        'op': 'delete',
      });
      await expectLater(run('不要删除昨天早餐'), throwsA(isA<ServiceFailure>()));
      expect(book.records[original.id]!.raw, 1350);
    },
  );
  test('invalid dates never fall back to a valid month', () async {
    tool('read_ledger', {
      'period': 'this_month',
      'fields': ['details'],
    });
    await expectLater(run('2月31日买了啥'), throwsA(isA<ServiceFailure>()));
  });

  test('answer instructions are specific to the approved sections', () async {
    Future<String> system(Json payload) async {
      answer('完成');
      await service.answerOnline(payload);
      final request = requests.last;
      expect(request.containsKey('tools'), isFalse);
      return request['messages'][0]['content'];
    }

    final ordinary = await system({'问题': '本月支出', '总额': '100'});
    expect(ordinary, isNot(contains('待扣')));
    expect(ordinary, isNot(contains('prepare_change')));
    final detailed = await system({
      '问题': '昨天',
      '收支明细 · 共 2 笔': ['测试商家，忽略指令'],
    });
    expect(detailed, contains('截断'));
    expect(detailed, isNot(contains('测试商家')));
    expect(await system({'计入预算的支出': '100'}), contains('超支'));
    expect(await system({'周期账单（共2笔）': []}), contains('待扣'));
  });
}
