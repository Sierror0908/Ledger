import 'dart:convert';

typedef ChatGptIdentity = ({String clientId, String subject});
typedef VerifiedGrant = ({ChatGptIdentity identity, String scope});

// Accept metadata only from the future OIDC verifier / secure credential store.
// No ledger permissions are acquired here.
class ChatGptSession {
  int _generation = 0;
  VerifiedGrant? _grant;
  bool _plan = false;

  void clear() {
    _generation++;
    _grant = null;
    _plan = false;
  }

  Future<bool> signIn(Future<VerifiedGrant?> Function() verify) async {
    clear();
    final attempt = _generation;
    final grant = await verify();
    if (attempt != _generation || grant == null) return false;
    if (grant.identity.clientId.isEmpty || grant.identity.subject.isEmpty) {
      return false;
    }
    _grant = grant;
    return true;
  }

  bool _authorized(ChatGptIdentity selected) {
    final grant = _grant;
    return grant != null &&
        grant.identity == selected &&
        grant.scope.split(' ').toSet().containsAll({
          'resource.invoke',
          'chatgpt.tokens.use.direct',
        });
  }

  bool enablePlan(ChatGptIdentity selected) => _plan = _authorized(selected);

  bool canInvoke(ChatGptIdentity selected) => _plan && _authorized(selected);

  Future<bool> refresh(Future<VerifiedGrant> Function() rotate) async {
    final previous = _grant;
    if (previous == null) return false;
    final enabled = _plan;
    clear();
    final attempt = _generation;
    final next = await rotate();
    if (attempt != _generation || next.identity != previous.identity) {
      return false;
    }
    _grant = next;
    _plan = enabled && _authorized(next.identity);
    return true;
  }
}

class ChatGptProtocol {
  static final models = Uri.https('api.openai.com', '/v1/models');
  static final responses = Uri.https('api.openai.com', '/v1/responses');

  static List<({String slug, String label})> catalog(
    Map<String, dynamic> body,
  ) {
    final items = body['models'];
    if (items is! List) throw const FormatException('Missing models');
    return [
      for (final item in items)
        if (item
            case {
              'visibility': 'list',
              'slug': String slug,
              'display_name': String label,
            }
            when slug.isNotEmpty && label.isNotEmpty)
          (slug: slug, label: label),
    ];
  }

  static Map<String, Object> request(
    String slug,
    String instructions,
    String text,
  ) => {
    'model': slug,
    'instructions': instructions,
    'input': [
      {'role': 'user', 'content': text},
    ],
    'store': false,
    'stream': true,
  };

  static Future<String> readText(Stream<List<int>> bytes) async {
    final result = StringBuffer();
    final data = <String>[];
    await for (final line
        in bytes.transform(utf8.decoder).transform(const LineSplitter())) {
      if (line.startsWith('data:')) {
        data.add(line.substring(5).trimLeft());
      }
      if (line.isNotEmpty || data.isEmpty) continue;
      dynamic event;
      try {
        event = jsonDecode(data.join('\n'));
      } on FormatException {
        throw const FormatException('Invalid response event');
      }
      data.clear();
      switch (event) {
        case {'type': 'response.output_text.delta', 'delta': String delta}:
          result.write(delta);
        case {
          'type': 'response.completed',
          'response': {'status': 'completed'},
        }:
          return result.toString();
        case {'type': 'response.failed' || 'response.incomplete' || 'error'}:
          throw const FormatException('Inference failed');
        case {'type': String type}
            when type != 'response.completed' &&
                type != 'response.output_text.delta':
          continue;
        default:
          throw const FormatException('Invalid response event');
      }
    }
    throw const FormatException('Interrupted inference');
  }
}
