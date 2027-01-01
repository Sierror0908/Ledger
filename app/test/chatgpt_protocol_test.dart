import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/chatgpt_protocol.dart';

void main() {
  const alice = (clientId: 'a', subject: 'one');
  const other = (clientId: 'b', subject: 'one');
  const full = (
    identity: alice,
    scope: 'resource.invoke chatgpt.tokens.use.direct',
  );
  const limited = (identity: alice, scope: 'openid resource.invoke');
  final session = ChatGptSession();
  setUp(session.clear);

  test('login alone and wrong registration cannot invoke', () async {
    await session.signIn(() async => full);
    expect(session.canInvoke(alice), isFalse);
    expect(session.enablePlan(alice), isTrue);
    expect(session.canInvoke(other), isFalse);
    await session.signIn(() async => limited);
    expect(session.enablePlan(alice), isFalse);
  });

  test('failed and cancelled login discard prior consent', () async {
    await session.signIn(() async => full);
    session.enablePlan(alice);
    expect(await session.signIn(() async => null), isFalse);
    expect(session.canInvoke(alice), isFalse);
    await expectLater(
      session.signIn(() async => throw StateError('mock')),
      throwsStateError,
    );
    expect(session.enablePlan(alice), isFalse);
  });

  test('rotation checks scopes and cannot revive logout', () async {
    await session.signIn(() async => full);
    session.enablePlan(alice);
    await session.refresh(() async => limited);
    expect(session.canInvoke(alice), isFalse);
    final pending = Completer<VerifiedGrant>();
    final result = session.refresh(() => pending.future);
    session.clear();
    pending.complete(full);
    expect(await result, isFalse);
    expect(session.enablePlan(alice), isFalse);
  });

  test('model labels are distinct from request slugs', () {
    final choices = ChatGptProtocol.catalog({
      'models': [
        {'slug': 'a', 'display_name': 'A', 'visibility': 'hide'},
        {'slug': 'b', 'display_name': 'B', 'visibility': 'list'},
      ],
    });
    expect(choices.single, (slug: 'b', label: 'B'));
    final body = ChatGptProtocol.request(choices.single.slug, 'mock', 'hello');
    expect(
      body.keys,
      unorderedEquals(['model', 'instructions', 'input', 'store', 'stream']),
    );
    expect(body['store'], false);
    expect(body['stream'], true);
  });

  test('partial output requires completed event across byte boundaries', () async {
    Future<String> read(String end) => ChatGptProtocol.readText(
      Stream<List<int>>.fromIterable(
        utf8
            .encode(
              'data: {"type":"response.output_text.delta","delta":"好"}\n\n$end',
            )
            .map((byte) => [byte]),
      ),
    );
    for (final end in [
      '',
      'data: {"type":"response.failed"}\n\n',
      'data: {"type":"response.incomplete"}\n\n',
      'data: [DONE]\n\n',
    ]) {
      await expectLater(read(end), throwsFormatException);
    }
    expect(
      await read(
        'data: {"type":"response.completed","response":{"status":"completed"}}\n\n',
      ),
      '好',
    );
  });
}
