part of 'services.dart';

// The OSS registration flow is distinct from a dashboard client / App Link.
// Bind only on IPv4 loopback. Never export the listener as an Android intent.
const _issuer = 'https://auth.openai.com';
const _resource = 'https://api.openai.com/v1';
const _dynamic = 'dynamic_agent_client';
const _callback = '/auth/callback';
const _invalid = ServiceFailure('ChatGPT 身份校验失败，请重新登录');
final _random = math.Random.secure();
String _opaque() => base64Url
    .encode(List.generate(32, (_) => _random.nextInt(256)))
    .replaceAll('=', '');

String _hostId() {
  final bytes = List.generate(16, (_) => _random.nextInt(256));
  bytes[6] = bytes[6] & 15 | 64;
  bytes[8] = bytes[8] & 63 | 128;
  final s = bytes.map((v) => v.toRadixString(16).padLeft(2, '0')).join();
  return 'urn:uuid:${s.substring(0, 8)}-${s.substring(8, 12)}-${s.substring(12, 16)}-${s.substring(16, 20)}-${s.substring(20)}';
}

class ChatGptAttempt {
  ChatGptAttempt(int port, this.hostId, {this.clientId, this.reconsent = false})
    : redirect = Uri.http('127.0.0.1:$port', _callback);
  final String state = _opaque(), nonce = _opaque(), verifier = _opaque();
  final String hostId;
  final String? clientId;
  final bool reconsent;
  final Uri redirect;
  bool _used = false;

  Uri get authorize => Uri.parse('$_issuer/api/accounts/authorize').replace(
    queryParameters: {
      'client_id': clientId ?? _dynamic,
      if (clientId == null) 'agent_name_hint': 'Ledger',
      if (clientId != null && reconsent) 'prompt': 'consent',
      'ext_agent_host_id': hostId,
      'response_type': 'code',
      'redirect_uri': redirect.toString(),
      'scope': 'openid profile email offline_access resource.invoke chatgpt.tokens.use.direct',
      'resource': _resource,
      'state': state,
      'nonce': nonce,
      'code_challenge_method': 'S256',
      'code_challenge': base64Url
          .encode(sha256.convert(ascii.encode(verifier)).bytes)
          .replaceAll('=', ''),
    },
  );

  Map<String, String> exchange(Uri result) {
    final fields = result.queryParametersAll;
    if (_used ||
        result.origin != redirect.origin ||
        result.path != _callback ||
        result.hasFragment ||
        result.userInfo.isNotEmpty ||
        fields.values.any((values) => values.length != 1) ||
        fields['state']?.single != state) {
      throw _invalid;
    }
    _used = true;
    final p = result.queryParameters;
    if (p.containsKey('error')) {
      throw ServiceFailure(
        p['error'] == 'access_denied'
            ? '已取消 ChatGPT 授权'
            : 'OpenAI 未批准此次授权，请检查账号及工作区权限',
      );
    }
    final id = p['client_id'] ?? clientId;
    final code = p['code'];
    if (p.containsKey('iss') && p['iss'] != _issuer ||
        id == null ||
        id == _dynamic ||
        !validServiceKey(id) ||
        clientId != null && id != clientId ||
        code == null ||
        code.isEmpty) {
      throw _invalid;
    }
    return {
      'grant_type': 'authorization_code',
      'client_id': id,
      'code': code,
      'code_verifier': verifier,
      'redirect_uri': redirect.toString(),
      'resource': _resource,
    };
  }
}

class _LoginListener {
  HttpServer? server;
  final stopped = Completer<void>();
  void cancel() {
    if (!stopped.isCompleted) stopped.complete();
    server?.close(force: true);
  }

  Future<Map<String, String>> listen(ChatGptAttempt attempt) async {
    await for (final request in server!) {
      final response = request.response;
      response.headers
        ..contentType = ContentType.text
        ..set('Cache-Control', 'no-store')
        ..set('Referrer-Policy', 'no-referrer')
        ..set('Content-Security-Policy', "default-src 'none'");
      if (request.method != 'GET' ||
          request.headers.value('host') != attempt.redirect.authority ||
          request.uri.path != _callback ||
          request.uri.queryParameters['state'] != attempt.state) {
        response.statusCode = HttpStatus.badRequest;
        await response.close();
        continue;
      }
      response.write('Ledger 已收到回调，请返回应用查看结果。');
      await response.close();
      return attempt.exchange(request.requestedUri);
    }
    throw const ServiceCancelled();
  }
}

typedef ChatGptSignature = Future<bool> Function(Map<String, Uint8List> fields);

Future<Json> verifyChatGptId(
  String jwt,
  Json keys,
  ChatGptSignature verify, {
  required String clientId,
  required String? nonce,
  required int now,
}) async {
  final parts = jwt.split('.');
  if (parts.length != 3 ||
      parts.any((p) => !RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(p))) {
    throw _invalid;
  }
  Json decode(String part) =>
      jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(part))))
          as Json;
  final header = decode(parts.first);
  if (header['alg'] != 'RS256' ||
      header['kid'] is! String ||
      header.containsKey('crit')) {
    throw _invalid;
  }
  final matches = (keys['keys'] as List).whereType<Json>().where(
    (k) =>
        k['kid'] == header['kid'] &&
        k['kty'] == 'RSA' &&
        (k['use'] ?? 'sig') == 'sig' &&
        (k['alg'] ?? 'RS256') == 'RS256',
  );
  if (matches.length != 1) throw _invalid;
  final key = matches.single;
  if (!await verify({
    'input': Uint8List.fromList(ascii.encode('${parts.first}.${parts[1]}')),
    'signature': base64Url.decode(base64Url.normalize(parts.last)),
    for (final field in ['n', 'e'])
      field: base64Url.decode(base64Url.normalize(key[field] as String)),
  })) {
    throw _invalid;
  }
  final claims = decode(parts[1]);
  final aud = claims['aud'];
  final multiple = aud is List && aud.length > 1;
  if (claims['iss'] != _issuer ||
      !(aud == clientId || aud is List && aud.contains(clientId)) ||
      (multiple || claims.containsKey('azp')) && claims['azp'] != clientId ||
      claims['exp'] is! int ||
      (claims['exp'] as int) <= now ||
      claims.containsKey('nbf') && (claims['nbf'] as int) > now ||
      claims['sub'] is! String ||
      (claims['sub'] as String).isEmpty ||
      nonce != null && claims['nonce'] != nonce) {
    throw _invalid;
  }
  return claims;
}
