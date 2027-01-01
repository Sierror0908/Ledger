import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/services.dart';

typedef Data = Map<String, dynamic>;
const issuer = 'https://auth.openai.com';
const full = 'openid offline_access resource.invoke chatgpt.tokens.use.direct';
final rejected = throwsA(isA<ServiceFailure>());
String segment(Data data) =>
    base64Url.encode(utf8.encode(jsonEncode(data))).replaceAll('=', '');
String jwt(String nonce, {Data overrides = const {}, String alg = 'RS256'}) =>
    '${segment({'alg': alg, 'kid': 'test'})}.${segment({'iss': issuer, 'aud': 'issued', 'nonce': nonce, 'exp': 5000, 'sub': 'user', ...overrides})}.AQ';
const keys = {
  'keys': [
    {'kid': 'test', 'kty': 'RSA', 'n': 'AQ', 'e': 'Aw'},
  ],
};
Stream<List<int>> split(String text) =>
    Stream.fromIterable(utf8.encode(text).map((b) => [b]));
const delta = 'data: {"type":"response.output_text.delta","delta":"好"}\r\n\r\n';
const end =
    'data: {"type":"response.completed","response":{"status":"completed"}}\n\n';

class Fixture {
  String? vault;
  int now = 1000;
  int refreshes = 0;
  String scope = full;
  String response = '$delta$delta$end';
  bool rejectRefresh = false;
  bool signature = true;
  bool offline = false;
  final urls = <Uri>[];
  final browsers = <Uri>[];
  final auth = <String?>[];
  final requests = <Data>[];
  final callbacks = <Future<void>>[];
  Future<void> callback(Uri url) async {
    final p = url.queryParameters;
    final uri = Uri.parse(p['redirect_uri']!);
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    try {
      for (final state in ['wrong', p['state']!]) {
        final req = await client.getUrl(
          uri.replace(
            queryParameters: {
              'state': state,
              'code': 'demo+code',
              if (p['client_id'] == 'dynamic_agent_client')
                'client_id': 'issued',
            },
          ),
        );
        final res = await req.close();
        expect(res.statusCode, state == 'wrong' ? 400 : 200);
        await res.drain<void>();
      }
    } finally {
      client.close(force: true);
    }
  }

  ChatGptAccounts session() => ChatGptAccounts(
    read: () async => vault,
    write: (v) async {
      vault = v;
      return true;
    },
    clock: () => DateTime.fromMillisecondsSinceEpoch(now * 1000),
    browser: (url) async {
      browsers.add(url);
      callbacks.add(callback(url));
      return true;
    },
    verify: (data) async => signature,
    transport: (url, headers, body) async {
      urls.add(url);
      auth.add(headers['Authorization']);
      if (url.path == '/.well-known/jwks.json') {
        return (200, split(jsonEncode(keys)));
      }
      if (url.path == '/api/accounts/oauth/token') {
        final form = Uri.splitQueryString(body!);
        expect(form['client_id'], 'issued');
        expect(form['resource'], 'https://api.openai.com/v1');
        if (form['grant_type'] == 'refresh_token') {
          refreshes++;
          expect(form.containsKey('scope'), false);
          if (rejectRefresh) return (400, split('{"error":"invalid_grant"}'));
        } else {
          final p = browsers.last.queryParameters;
          expect(form['code'], 'demo+code');
          expect(p['redirect_uri'], form['redirect_uri']);
          expect(
            p['code_challenge'],
            base64Url
                .encode(
                  sha256.convert(ascii.encode(form['code_verifier']!)).bytes,
                )
                .replaceAll('=', ''),
          );
        }
        return (
          200,
          split(
            jsonEncode({
              'scope': scope,
              'access_token': 'demo-access-$refreshes',
              'refresh_token': 'demo-refresh-$refreshes',
              'expires_in': 3600,
              'token_type': 'Bearer',
              if (form['grant_type'] != 'refresh_token')
                'id_token': jwt(browsers.last.queryParameters['nonce']!),
            }),
          ),
        );
      }
      if (url.path == '/api/accounts/oauth/revoke') {
        expect(Uri.splitQueryString(body!)['token'], 'demo-refresh-$refreshes');
        return (offline ? 503 : 200, split(''));
      }
      if (url.path == '/v1/models') {
        return (
          200,
          split(
            jsonEncode({
              'models': [
                for (final slug in ['z', 'b', 'hidden'])
                  {
                    'visibility': slug == 'hidden' ? 'hide' : 'list',
                    'slug': slug,
                    'display_name': 'Model $slug',
                  },
              ],
            }),
          ),
        );
      }
      if (url.path == '/v1/responses') {
        requests.add(jsonDecode(body!) as Data);
        return (200, split(response));
      }
      throw StateError('unexpected transport');
    },
  );
  Future<String> login(ChatGptAccounts accounts, {String? existing}) async {
    final binding = await accounts.login(check: () {}, existing: existing);
    await Future.wait(callbacks);
    return binding;
  }
}

void main() {
  test('single-use callback rejects ambiguous, foreign, declined and substituted grants', () {
    for (final value in [
      '&state=bad',
      '&error=access_denied',
      '&client_id=dynamic_agent_client',
      '&iss=https://example.org',
      '&client_id=other',
    ]) {
      final a = ChatGptAttempt(4321, 'host', clientId: 'issued');
      expect(
        () => a.exchange(
          Uri.parse('${a.redirect}?code=x&state=${a.state}$value'),
        ),
        rejected,
      );
    }
    final a = ChatGptAttempt(4321, 'host');
    final uri = Uri.parse(
      '${a.redirect}?code=x&state=${a.state}&client_id=issued',
    );
    expect(() => a.exchange(uri.replace(port: 5555)), rejected);
    expect(() => a.exchange(uri.replace(path: '/other')), rejected);
    expect(() => a.exchange(uri.replace(host: 'localhost')), rejected);
    expect(a.exchange(uri)['client_id'], 'issued');
    expect(() => a.exchange(uri), rejected);
    final b = ChatGptAttempt(4321, 'host');
    expect(
      () => b.exchange(Uri.parse('${b.redirect}?state=${b.state}&code=x')),
      rejected,
    );
  });

  test(
    'OIDC binds signature, client, issuer, expiration, nonce and subject',
    () async {
      Future<Data> check(String token, {bool valid = true}) => verifyChatGptId(
        token,
        keys,
        (_) async => valid,
        clientId: 'issued',
        nonce: 'ok',
        now: 1000,
      );
      expect((await check(jwt('ok')))['sub'], 'user');
      await expectLater(check(jwt('ok'), valid: false), rejected);
      await expectLater(check(jwt('ok', alg: 'none')), rejected);
      for (final bad in <Data>[
        {'iss': 'foreign'},
        {'aud': 'other'},
        {'exp': 1000},
        {'nbf': 2000},
        {'nonce': 'wrong'},
        {'sub': ''},
        {'azp': 'other'},
        {
          'aud': ['issued', 'x'],
        },
      ]) {
        await expectLater(check(jwt('ok', overrides: bad)), rejected);
      }
    },
  );

  test('loopback, restart, serialized rotation, catalog, SSE, sign-out and reauthorization', () async {
    final f = Fixture();
    final binding = await f.login(f.session());
    expect(f.urls.map((u) => u.host).toSet(), {'auth.openai.com'});
    expect(f.browsers.single.queryParameters['agent_name_hint'], 'Ledger');
    final accounts = f.session();
    f.now += 3550;
    final prefs = <String, dynamic>{
      'provider': 'chatgpt',
      'chatgpt.binding': binding,
      'model.chatgpt': 'z',
      'allow.chat': true,
    };
    final service = OnlineServices(
      prefs,
      chatGpt: accounts,
      token: (_) => throw StateError('API key accessed'),
    );
    final catalogs = await Future.wait([service.models(), service.models()]);
    expect(catalogs.first, ['z', 'b']);
    expect(f.refreshes, 1);
    expect(f.auth.last, 'Bearer demo-access-1');
    final shown = <String>[];
    expect(
      await service.answerOnline(
        {'test': 'mock'},
        permitted: () => true,
        onText: shown.add,
      ),
      '好好',
    );
    expect(shown, ['好', '好好']);
    expect(f.urls.last.toString(), 'https://api.openai.com/v1/responses');
    expect(f.requests.single['model'], 'z');
    expect(f.requests.single['store'], false);
    expect(f.requests.single['stream'], true);
    expect(f.requests.single.containsKey('messages'), false);
    expect(jsonEncode(prefs), isNot(contains('demo-access')));
    expect(await accounts.logout(binding), true);
    expect(f.vault, isNot(contains('demo-refresh')));
    expect(f.vault, isNot(contains('demo-access')));
    expect(f.vault, isNot(contains('id_token')));
    await expectLater(service.models(), rejected);
    final next = await f.login(accounts, existing: binding);
    expect(next, isNot(binding));
    final p = f.browsers.last.queryParameters;
    expect(p['client_id'], 'issued');
    expect(p.containsKey('agent_name_hint'), false);
    expect(
      p['ext_agent_host_id'],
      f.browsers.first.queryParameters['ext_agent_host_id'],
    );
    expect(p['nonce'], isNot(f.browsers.first.queryParameters['nonce']));
  });

  test(
    'missing plan scopes and failed signature never permit models',
    () async {
      final f = Fixture()..signature = false;
      final a = f.session();
      await expectLater(f.login(a), rejected);
      expect(await a.accounts(), isEmpty);
      f.signature = true;
      f.scope = 'openid offline_access';
      final binding = await f.login(a);
      await expectLater(a.models(binding, () {}), rejected);
      expect(f.urls.any((u) => u.host == 'api.openai.com'), false);
      f.scope = full;
      final renewed = await f.login(a, existing: binding);
      expect(f.browsers.last.queryParameters['prompt'], 'consent');
      expect((await a.models(renewed, () {})).first.label, 'Model z');
    },
  );

  test(
    'lost grant and invalid refresh fail closed; local logout works offline',
    () async {
      for (final revoked in [true, false]) {
        final f = Fixture();
        final a = f.session();
        final binding = await f.login(a);
        f.now += 3600;
        f.scope = 'openid offline_access';
        f.rejectRefresh = revoked;
        await expectLater(a.models(binding, () {}), rejected);
        expect((await a.accounts()).single.eligible, false);
        expect(f.urls.any((u) => u.host == 'api.openai.com'), false);
        if (revoked) expect(f.vault, isNot(contains('demo-refresh')));
        f.offline = true;
        expect(await a.logout(binding), revoked);
        expect(f.vault, isNot(contains('demo-refresh')));
      }
    },
  );

  test(
    'API key, account, model and revoked consent are separate destinations',
    () async {
      final f = Fixture();
      final accounts = f.session();
      final binding = await f.login(accounts);
      final prefs = <String, dynamic>{
        'provider': 'chatgpt',
        'chatgpt.binding': binding,
        'model.chatgpt': 'z',
        'allow.chat': true,
      };
      final service = OnlineServices(prefs, chatGpt: accounts);
      final scope = service.reviewScope;
      prefs['chat.review'] = prefs['receiptCleanup'] = prefs['speechCleanup'] =
          scope;
      prefs['respondOnline'] = true;
      expect(
        service.canCleanReceipt && service.canCleanSpeech && service.canPropose,
        true,
      );
      prefs['chatgpt.binding'] = 'another';
      expect(
        service.canCleanReceipt || service.canCleanSpeech || service.canPropose,
        false,
      );
      prefs['provider'] = 'openai';
      prefs['model.openai'] = 'z';
      expect(service.reviewScope, isNot(scope));
      prefs['provider'] = 'chatgpt';
      prefs['chatgpt.binding'] = binding;
      await expectLater(
        service.answerOnline({}, permitted: () => false),
        rejected,
      );
      service.setAllowed(Online.chat, false);
      await expectLater(service.answerOnline({}), rejected);
      expect(f.requests, isEmpty);
    },
  );

  test('a streamed limit pauses usage until explicit resumption', () async {
    final f = Fixture();
    final a = f.session();
    final binding = await f.login(a);
    final service = OnlineServices({
      'allow.chat': true,
      'provider': 'chatgpt',
      'chatgpt.binding': binding,
      'model.chatgpt': 'z',
    }, chatGpt: a);
    f.response =
        '${delta}data: {"type":"response.failed","response":{"error":{"code":"subscription_sharing_usage_limit_exceeded"}}}\n\n';
    await expectLater(service.answerOnline({}), rejected);
    expect(a.limited(binding), true);
    f.response = '$delta$end';
    await expectLater(service.answerOnline({}), rejected);
    expect(f.requests.length, 1);
    a.resume(binding);
    expect(await service.answerOnline({}), '好');
  });

  test(
    'partial SSE is never committed on error, interruption or limit',
    () async {
      for (final tail in [
        '',
        'data: {"type":"response.incomplete"}\n\n',
        'data: {"type":"error"}\n\n',
        'data: {"type":"response.failed","response":{"error":{"code":"subscription_sharing_usage_limit_exceeded"}}}\n\n',
      ]) {
        await expectLater(chatGptStream(split('$delta$tail')), rejected);
      }
    },
  );
}
