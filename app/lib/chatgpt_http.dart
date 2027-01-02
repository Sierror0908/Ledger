part of 'services.dart';

typedef ChatGptModel = ({String slug, String label});
typedef ChatGptHttp = Future<(int, Stream<List<int>>)> Function(
  Uri url,
  Map<String, String> headers,
  String? body,
);

const _limit = ServiceFailure('已达 ChatGPT 套餐或应用限额，请在 AI 助手中管理用量');
const _again = ServiceFailure('ChatGPT 授权已失效，请重新登录');
const _offline = ServiceFailure('无法连接 OpenAI，请检查网络后重试');

ServiceFailure _failure(int status, dynamic code) {
  switch (code) {
    case 'subscription_sharing_usage_limit_exceeded':
      return _limit;
    case 'subscription_sharing_usage_unavailable':
    case 'subscription_sharing_user_unavailable':
      return const ServiceFailure('ChatGPT 暂时无法核对用量或账号，请稍后重试');
    case 'subscription_sharing_user_not_eligible':
      return const ServiceFailure('此账号或工作区不能使用 ChatGPT 套餐');
    case 'subscription_sharing_unsupported_capability':
      return const ServiceFailure('此模型或请求不受 ChatGPT 套餐支持');
  }
  return switch (status) {
    401 => const ServiceFailure('ChatGPT 身份或授权无效，请检查账号并重新登录'),
    403 => const ServiceFailure('OpenAI 拒绝访问，请检查地区、工作区和套餐权限'),
    429 => const ServiceFailure('ChatGPT 请求受限，请检查用量或稍后重试'),
    _ => ServiceFailure('OpenAI 请求未成功 · HTTP $status'),
  };
}

// Only final, completed text may be stored or interpreted as a ledger action.
Future<String> chatGptStream(
  Stream<List<int>> bytes, {
  void Function(String)? preview,
}) async {
  final data = <String>[];
  final output = StringBuffer();
  await for (final line
      in bytes.transform(utf8.decoder).transform(const LineSplitter())) {
    if (line.startsWith('data:')) data.add(line.substring(5).trimLeft());
    if (line.isNotEmpty || data.isEmpty) continue;
    final event = jsonDecode(data.join('\n')) as Json;
    data.clear();
    switch (event['type']) {
      case 'response.output_text.delta':
        output.write(event['delta'] as String);
        if (output.length <= 10000) preview?.call(output.toString());
      case 'response.completed':
        if (event['response']?['status'] != 'completed' ||
            output.toString().trim().isEmpty) {
          throw const ServiceFailure('ChatGPT 未返回完整文本');
        }
        return output.toString();
      case 'response.incomplete':
        throw const ServiceFailure('ChatGPT 回复不完整，已丢弃');
      case 'response.failed':
      case 'error':
        final code =
            event['response']?['error']?['code'] ??
            event['error']?['code'] ??
            event['code'];
        if (code is String && code.startsWith('subscription_sharing_')) {
          throw _failure(503, code);
        }
        throw const ServiceFailure('ChatGPT 生成失败，已丢弃未完成的回复');
      case null:
        throw const FormatException();
    }
  }
  throw const ServiceFailure('ChatGPT 回复中断，已丢弃未完成的回复');
}

class _ChatGptNetwork {
  _ChatGptNetwork(this.transport);
  final ChatGptHttp? transport;
  final clients = <HttpClient>{};
  void cancel() {
    for (final client in clients) {
      client.close(force: true);
    }
  }

  Future<T> send<T>(
    Uri url,
    void Function() check,
    Future<T> Function(int, Stream<List<int>>) parse, {
    String? access,
    Map<String, String>? form,
    Json? json,
    int seconds = 25,
  }) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    clients.add(client);
    Future<T> perform() async {
      final headers = {
        if (access != null) 'Authorization': 'Bearer $access',
        'Accept': json == null ? 'application/json' : 'text/event-stream',
        if (form != null) 'Content-Type': 'application/x-www-form-urlencoded',
        if (json != null) 'Content-Type': 'application/json',
      };
      final body = form != null
          ? Uri(queryParameters: form).query
          : json != null
          ? jsonEncode(json)
          : null;
      late final int status;
      late final Stream<List<int>> stream;
      check();
      if (transport != null) {
        (status, stream) = await transport!(url, headers, body);
      } else {
        final request = await client.openUrl(
          body == null ? 'GET' : 'POST',
          url,
        );
        check();
        request.followRedirects = false;
        headers.forEach(request.headers.set);
        if (body != null) request.add(utf8.encode(body));
        final response = await request.close();
        status = response.statusCode;
        stream = response;
      }
      var count = 0;
      final result = await parse(
        status,
        stream.map((chunk) {
          check();
          count += chunk.length;
          if (count > 3 * 1024 * 1024) {
            throw const ServiceFailure('OpenAI 响应过大');
          }
          return chunk;
        }),
      );
      check();
      return result;
    }

    try {
      return await perform().timeout(Duration(seconds: seconds));
    } on ServiceFailure {
      rethrow;
    } on IOException {
      throw _offline;
    } on TimeoutException {
      throw const ServiceFailure('OpenAI 请求超时');
    } catch (_) {
      throw const ServiceFailure('OpenAI 响应格式无效');
    } finally {
      clients.remove(client);
      client.close(force: true);
    }
  }

  Future<Json> object(
    Uri url,
    void Function() check, {
    String? access,
    Map<String, String>? form,
  }) => send(
    url,
    check,
    (status, bytes) async {
      if (status != 200) throw await error(status, bytes);
      return jsonDecode(await utf8.decoder.bind(bytes).join()) as Json;
    },
    access: access,
    form: form,
  );

  Future<ServiceFailure> error(int status, Stream<List<int>> bytes) async {
    dynamic code;
    try {
      final data = jsonDecode(await utf8.decoder.bind(bytes).join());
      final error = data['error'];
      code = error is String ? error : error['code'];
    } on ServiceFailure {
      rethrow;
    } catch (_) {}
    if (const {
      'invalid_grant',
      'invalid_refresh_token',
      'token_expired',
      'refresh_token_expired',
      'refresh_token_invalidated',
      'refresh_token_reused',
    }.contains(code)) {
      return _again;
    }
    return _failure(status, code);
  }
}
