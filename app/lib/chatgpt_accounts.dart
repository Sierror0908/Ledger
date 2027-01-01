part of 'services.dart';

typedef ChatGptAccount = ({
  String label,
  String binding,
  bool signedIn,
  bool eligible,
});

// All registrations share one encrypted, atomic Keystore record. Preferences
// contain only a random session binding, never an email, subject or token.
class ChatGptAccounts {
  ChatGptAccounts({
    required this.read,
    required this.write,
    required this.browser,
    required this.verify,
    ChatGptHttp? transport,
    DateTime Function()? clock,
  }) : _network = _ChatGptNetwork(transport),
       _clock = clock ?? DateTime.now;
  final Future<String?> Function() read;
  final Future<bool> Function(String value) write;
  final Future<bool> Function(Uri uri) browser;
  final ChatGptSignature verify;
  final _ChatGptNetwork _network;
  final DateTime Function() _clock;
  int get _now => _clock().millisecondsSinceEpoch ~/ 1000;
  Future<void>? _queue;
  _LoginListener? _listener;
  final _blocked = <String>{};
  final _limited = <String>{};
  bool limited(String binding) => _limited.contains(binding);
  void resume(String binding) => _limited.remove(binding);
  static final _token = Uri.parse('$_issuer/api/accounts/oauth/token');

  // Serialise read/modify/write including rotating refresh grants. Never cache
  // cleartext credentials between calls, or hold the lock for a browser visit.
  Future<T> _locked<T>(Future<T> Function(Json) work) async {
    final previous = _queue;
    final done = Completer<void>();
    _queue = done.future;
    try {
      if (previous != null) await previous;
      final value = await read();
      final data = value == null
          ? <String, dynamic>{'accounts': <Json>[]}
          : jsonDecode(value) as Json;
      return await work(data);
    } finally {
      if (identical(_queue, done.future)) _queue = null;
      done.complete();
    }
  }

  Future<void> _save(Json data) async {
    if (!await write(jsonEncode(data))) {
      throw const ServiceFailure('设备密钥库保存失败，请重试');
    }
  }

  Iterable<Json> _items(Json data) => (data['accounts'] as List).cast<Json>();
  Json? _find(Json data, String binding) =>
      _items(data).where((a) => a['binding'] == binding).firstOrNull;
  bool _eligible(Json record) =>
      record['access_token'] != null &&
      (record['scope'] as String).split(' ').toSet().containsAll({
        'resource.invoke',
        'chatgpt.tokens.use.direct',
      });

  Future<List<ChatGptAccount>> accounts() => _locked(
    (data) async => [
      for (final (i, a) in _items(data).indexed)
        (
          label: '${a['email'] ?? 'ChatGPT'} · #${i + 1}',
          binding: a['binding'] as String,
          signedIn: a.containsKey('access_token'),
          eligible: _eligible(a) && !_blocked.contains(a['binding']),
        ),
    ],
  );

  void cancelLogin() => _listener?.cancel();
  void cancel() {
    cancelLogin();
    _network.cancel();
  }

  Future<String> login({
    String? existing,
    required void Function() check,
  }) async {
    if (_listener != null) throw const ServiceFailure('正在登录 ChatGPT');
    final listener = _listener = _LoginListener();
    void current() {
      check();
      if (listener.stopped.isCompleted) throw const ServiceCancelled();
    }

    try {
      final config = await _locked((data) async {
        current();
        final previous = existing == null ? null : _find(data, existing);
        if (existing != null && previous == null) throw _invalid;
        if (data['host'] == null) {
          data['host'] = _hostId();
          await _save(data);
        }
        return (
          host: data['host'] as String,
          client: previous?['client_id'] as String?,
          reconsent:
              previous != null &&
              previous['access_token'] != null &&
              !_eligible(previous),
        );
      });
      final server = listener.server = await HttpServer.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      current();
      final attempt = ChatGptAttempt(
        server.port,
        config.host,
        clientId: config.client,
        reconsent: config.reconsent,
      );
      if (!await browser(attempt.authorize)) {
        throw const ServiceFailure('无法打开系统浏览器');
      }
      final form = await listener
          .listen(attempt)
          .timeout(const Duration(minutes: 5));
      await server.close(force: true);
      current();
      final id = form['client_id']!;
      final tokens = await _network.object(_token, current, form: form);
      final claims = await _claims(tokens, id, attempt.nonce, current);
      return await _locked((data) async {
        current();
        final prior = existing == null ? null : _find(data, existing);
        if (data['host'] != config.host ||
            existing != null &&
                _blocked.contains(existing) &&
                prior?['access_token'] != null ||
            existing != null && prior == null ||
            prior != null &&
                (claims['sub'] != prior['subject'] ||
                    prior['client_id'] != id) ||
            prior == null && _items(data).any((a) => a['client_id'] == id)) {
          throw _invalid;
        }
        final record = prior ?? <String, dynamic>{};
        if (prior == null) (data['accounts'] as List).add(record);
        record.clear();
        record.addAll({
          'binding': _opaque(),
          'subject': claims['sub'],
          'client_id': id,
          if (claims['email'] is String) 'email': claims['email'],
        });
        _replace(record, tokens);
        await _save(data);
        return record['binding'] as String;
      });
    } on TimeoutException {
      throw const ServiceFailure('登录已超时，请重新开始');
    } on ServiceFailure {
      rethrow;
    } on SocketException {
      throw const ServiceFailure('本机回调不可用，请检查浏览器和设备限制');
    } catch (_) {
      throw _invalid;
    } finally {
      listener.cancel();
      _listener = null;
    }
  }

  Future<Json> _claims(
    Json tokens,
    String id,
    String? nonce,
    void Function() check,
  ) async {
    final keys = await _network.object(
      Uri.parse('$_issuer/.well-known/jwks.json'),
      check,
    );
    try {
      return await verifyChatGptId(
        tokens['id_token'] as String,
        keys,
        verify,
        clientId: id,
        nonce: nonce,
        now: _now,
      );
    } catch (_) {
      throw _invalid;
    }
  }

  void _replace(Json a, Json tokens) {
    final lifetime = tokens['expires_in'];
    final scope = tokens['scope'] ?? a['scope'];
    final access = tokens['access_token'];
    final refresh = tokens['refresh_token'];
    if (scope is! String ||
        !scope.split(' ').contains('openid') ||
        tokens['token_type']?.toString().toLowerCase() != 'bearer' ||
        lifetime is! int ||
        lifetime <= 0 ||
        access is! String ||
        !RegExp(r'^[!-~]+$').hasMatch(access) ||
        (refresh == null && scope.split(' ').contains('offline_access')) ||
        refresh != null && (refresh is! String || refresh.isEmpty)) {
      throw _invalid;
    }
    a.addAll({
      'scope': scope,
      'access_token': access,
      'refresh_token': ?refresh,
      'id_token': tokens['id_token'] ?? a['id_token'],
      'expires': _now + lifetime,
      'earliest': tokens['earliest_refresh_at'],
    });
  }

  void _forget(Json record) {
    record.removeWhere(
      (key, _) =>
          !const {'email', 'binding', 'client_id', 'subject'}.contains(key),
    );
  }

  Future<String> _access(String binding, void Function() check) => _locked((
    data,
  ) async {
    check();
    final a = _find(data, binding);
    if (a == null || _blocked.contains(binding) || a['access_token'] == null) {
      throw _again;
    }
    if (!_eligible(a)) throw const ServiceFailure('请授权 ChatGPT 套餐用量');
    final earliest = a['earliest'];
    if ((a['expires'] as int) <= _now + 90 &&
        (earliest is! int || earliest <= _now)) {
      if (a['refresh_token'] == null) throw _again;
      final id = a['client_id'] as String;
      // Finish storing a rotated token even if the user leaves the question.
      try {
        final tokens = await _network.object(
          _token,
          () {},
          form: {
            'grant_type': 'refresh_token',
            'refresh_token': a['refresh_token'] as String,
            'client_id': id,
            'resource': _resource,
          },
        );
        if (tokens['id_token'] != null) {
          final claims = await _claims(tokens, id, null, () {});
          if (claims['sub'] != a['subject']) throw _invalid;
        }
        _replace(a, tokens);
        await _save(data);
      } on ServiceFailure catch (e) {
        if (e == _again || e == _invalid) {
          _forget(a);
          await _save(data);
        }
        rethrow;
      }
    }
    check();
    if (_blocked.contains(binding) ||
        !_eligible(a) ||
        (a['expires'] as int) <= _now) {
      throw _again;
    }
    return a['access_token'] as String;
  });

  Future<bool> logout(String binding) {
    _blocked.add(binding);
    _limited.remove(binding);
    cancel();
    return _locked((data) async {
      final a = _find(data, binding);
      if (a == null) return true;
      final refresh = a['refresh_token'] as String?;
      var revoked = refresh == null;
      for (var attempt = 0; !revoked && attempt < 2; attempt++) {
        if (attempt > 0) {
          await Future<void>.delayed(const Duration(milliseconds: 500));
        }
        try {
          final status = await _network.send(
            Uri.parse('$_issuer/api/accounts/oauth/revoke'),
            () {},
            (status, stream) async {
              await stream.drain<void>();
              return status;
            },
            seconds: 6,
            form: {
              'client_id': a['client_id'] as String,
              'token': refresh!,
              'token_type_hint': 'refresh_token',
            },
          );
          revoked = status == 200;
          if (status < 500) break;
        } on ServiceFailure {
          /* Local sign-out is still required offline. */
        }
      }
      _forget(a);
      await _save(data);
      return revoked;
    });
  }

  Future<List<ChatGptModel>> models(
    String binding,
    void Function() check,
  ) async {
    final access = await _access(binding, check);
    final data = await _network.object(
      ChatGptProtocol.models,
      check,
      access: access,
    );
    final seen = <String>{};
    if (data['models'] is! List) throw const ServiceFailure('未收到 ChatGPT 模型列表');
    final choices = ChatGptProtocol.catalog(data)
        .where(
          (m) =>
              validModelId(m.slug) &&
              m.label.length <= 140 &&
              !resemblesApiKey(m.label) &&
              !_echoesKey(m.label, access) &&
              !_echoesKey(m.slug, access) &&
              seen.add(m.slug),
        )
        .toList();
    if (choices.isEmpty) throw const ServiceFailure('此账号暂无可用的 ChatGPT 模型');
    return choices;
  }

  Future<String> complete(
    String binding,
    String model,
    String instruction,
    String text,
    void Function() check, {
    required bool receipt,
    void Function(String)? preview,
  }) async {
    void current() {
      check();
      if (_blocked.contains(binding)) throw const ServiceCancelled();
      if (_limited.contains(binding)) throw _limit;
    }

    final access = await _access(binding, current);
    void safe(String value) {
      if (_echoesKey(value, access) || resemblesApiKey(value)) {
        throw const SecretInPrompt();
      }
    }

    safe(text);
    safe(model);
    try {
      return await _network.send(
        ChatGptProtocol.responses,
        current,
        (status, bytes) async {
          if (status != 200) throw await _network.error(status, bytes);
          final reply = await chatGptStream(
            bytes,
            preview: preview == null
                ? null
                : (partial) {
                    current();
                    safe(partial);
                    preview(partial);
                  },
          );
          safe(reply);
          return reply.trim().substring(
            0,
            math.min(10000, reply.trim().length),
          );
        },
        access: access,
        json: ChatGptProtocol.request(model, instruction, text),
        seconds: receipt ? 9 : 90,
      );
    } on ServiceFailure catch (e) {
      if (e == _limit) _limited.add(binding);
      rethrow;
    }
  }
}
