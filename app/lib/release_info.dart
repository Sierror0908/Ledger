part of 'services.dart';

// Store coordinates only, never a user-supplied URL or access token.
String? releaseRepository(String input) {
  final text = input.trim();
  final match = RegExp(
    r'^(?:https://github\.com/)?([a-z0-9-]+/[a-z0-9_.-]+?)(?:\.git|/releases(?:/latest)?)?/?$',
    caseSensitive: false,
  ).firstMatch(text);
  final name = match?[1];
  return name != null && repositoryName(name) ? name : null;
}

// The only supported preview train is dev.N. A stable release follows all
// builds of that same base version, even when N has multiple digits.
final _tagPattern = RegExp(
  r'^v?(\d{1,6})\.(\d{1,6})\.(\d{1,6})(?:-dev\.([1-9]\d{0,5}))?$',
);
bool validRelease(String tag) => _tagPattern.hasMatch(tag);
bool developmentRelease(String tag) => _tagPattern.firstMatch(tag)?[4] != null;

bool newerVersion(String found, String local) {
  final a = _tagPattern.firstMatch(found), b = _tagPattern.firstMatch(local);
  if (a == null || b == null) return false;
  for (var i = 1; i <= 3; i++) {
    final x = int.parse(a[i]!), y = int.parse(b[i]!);
    if (x != y) return x > y;
  }
  if (b[4] == null) return false;
  return a[4] == null || int.parse(a[4]!) > int.parse(b[4]!);
}

/// Only metadata crosses the native installer boundary, never an arbitrary URL.
class LedgerApk {
  const LedgerApk({
    required this.name,
    required this.size,
    required this.sha256,
  });

  final String name;
  final int size;
  final String sha256;

  Json toJson() => {'name': name, 'size': size, 'sha256': sha256};

  static final _officialTag = RegExp(
    r'^v(?:0|[1-9][0-9]{0,5})(?:\.(?:0|[1-9][0-9]{0,5})){2}(?:-dev\.[1-9][0-9]{0,5})?$',
  );
  static final _digest = RegExp(r'^[a-f0-9]{64}$');

  static LedgerApk? _checked(String repo, String tag, Object? asset) {
    if (repo != 'Sierror0908/Ledger' ||
        !_officialTag.hasMatch(tag) ||
        asset is! Json) {
      return null;
    }
    final name = 'Ledger-${tag.substring(1)}.apk';
    final size = asset['size'];
    final hash = asset['sha256'];
    if (asset['name'] != name ||
        size is! int ||
        size < 1024 * 1024 ||
        size > 256 * 1024 * 1024 ||
        hash is! String ||
        hash.length != 64 ||
        !_digest.hasMatch(hash)) {
      return null;
    }
    return LedgerApk(name: name, size: size, sha256: hash);
  }

  static LedgerApk? _github(String repo, String tag, Object? assets) {
    if (assets is! List || !_officialTag.hasMatch(tag)) return null;
    final name = 'Ledger-${tag.substring(1)}.apk';
    final url = 'https://github.com/$repo/releases/download/$tag/$name';
    LedgerApk? found;
    for (final asset in assets) {
      if (asset is! Json || asset['name'] != name) continue;
      final digest = asset['digest'];
      if (found != null ||
          asset['state'] != 'uploaded' ||
          asset['browser_download_url'] != url ||
          digest is! String ||
          digest.length != 71 ||
          !digest.startsWith('sha256:')) {
        return null;
      }
      found = _checked(repo, tag, {
        'name': name,
        'size': asset['size'],
        'sha256': digest.substring(7),
      });
      if (found == null) return null;
    }
    return found;
  }
}

class LedgerRelease {
  const LedgerRelease({
    required this.repo,
    required this.version,
    required this.url,
    required this.notes,
    this.apk,
  });

  final String repo, version, url, notes;
  final LedgerApk? apk;

  // Rebuild URLs from validated coordinates, even when restoring disk state.
  Json toJson() => {
    'repo': repo,
    'version': version,
    'notes': notes,
    if (developmentRelease(version)) 'prerelease': true,
    if (apk != null) 'apk': apk!.toJson(),
  };

  static bool _published(Json raw, String tag, bool development) {
    if (raw.containsKey('draft') && raw['draft'] != false) return false;
    if (developmentRelease(tag)) {
      return development &&
          raw['prerelease'] == true &&
          LedgerApk._officialTag.hasMatch(tag);
    }
    return !raw.containsKey('prerelease') || raw['prerelease'] == false;
  }

  // GitHub returns a list in publication order. Ignore unrelated previews
  // and malformed records rather than trusting the first tag in the feed.
  static Json _latestInFeed(Object? response) {
    if (response is! List) throw const ServiceFailure('版本列表无效');
    Json? best;
    for (final item in response.whereType<Json>()) {
      final tag = item['tag_name'];
      if (tag is! String ||
          !LedgerApk._officialTag.hasMatch(tag) ||
          !_published(item, tag, true)) {
        continue;
      }
      if (best == null || newerVersion(tag, best['tag_name'] as String)) {
        best = item;
      }
    }
    if (best == null) throw const ServiceFailure('没有可用版本');
    return best;
  }

  static LedgerRelease? fromJson(
    Map<String, dynamic> json, {
    bool development = false,
  }) {
    final repo = json['repo'];
    final version = json['version'];
    final notes = json['notes'];
    if (repo is! String ||
        !repositoryName(repo) ||
        version is! String ||
        !validRelease(version) ||
        notes is! String ||
        !_published(json, version, development)) {
      return null;
    }
    return LedgerRelease(
      repo: repo,
      version: version,
      url: 'https://github.com/$repo/releases/tag/$version',
      notes: _releaseNotes(notes),
      apk: LedgerApk._checked(repo, version, json['apk']),
    );
  }

  static LedgerRelease _github(
    String repo,
    Json json, {
    required bool development,
  }) {
    final tag = json['tag_name'];
    if (tag is! String || !validRelease(tag)) {
      throw const ServiceFailure('版本标签格式不正确');
    }
    if (!_published(json, tag, development)) {
      throw const ServiceFailure('没有可用版本');
    }
    return LedgerRelease(
      repo: repo,
      version: tag,
      url: 'https://github.com/$repo/releases/tag/$tag',
      notes: _releaseNotes(json['body']),
      apk: LedgerApk._github(repo, tag, json['assets']),
    );
  }
}

// Keep the first three actual changes. Parse text only, never resolve links,
// embeds or remote images. Older releases sometimes omit section headings.
String _releaseNotes(Object? value) {
  if (value is! String || value.isEmpty) return '';
  final body = value
      .substring(0, math.min(value.length, 16384))
      .replaceAll(RegExp(r'<!--[\s\S]*?(?:-->|$)'), '')
      .replaceAll(
        RegExp(
          r'<(script|style)\b[^>]*>[\s\S]*?(?:</\1>|$)',
          caseSensitive: false,
        ),
        '',
      );
  final doc = md.Document(
    encodeHtml: false,
    extensionSet: md.ExtensionSet.gitHubFlavored,
  );
  final intro = <String>[];
  final changes = <String>[];
  var lines = intro;
  var fenced = false;
  var skipSection = false;
  final attachments = RegExp(
    r'^#+\s*(?:下载|安装包|校验|附件|downloads?|assets?|checksums?|sha-?256)',
    caseSensitive: false,
  );
  final bullet = RegExp(r'^(?:[-+*•·]\s*|\d+[.)、]\s+)(?:\[[ xX]\]\s*)?');
  final link = RegExp(r'(?:https?://|www\.)[^\s<>]+', caseSensitive: false);
  final markup = RegExp(r'<[^>]*>|[\x00-\x1F\x7f\u202A-\u202E\u2066-\u2069]');
  final text = RegExp(r'[\p{L}\p{N}]', unicode: true);
  final version = RegExp(
    r'^(?:Ledger\s*)?v?\d+\.\d+\.\d+(?:-dev\.\d+)?$',
    caseSensitive: false,
  );
  for (final raw in const LineSplitter().convert(body)) {
    var line = raw.trim();
    if (line.startsWith('~~~') || line.startsWith('```')) {
      fenced = !fenced;
      continue;
    }
    if (fenced || line.isEmpty) continue;
    if (line.startsWith('#')) {
      skipSection = attachments.hasMatch(line);
      if (line.startsWith('###')) lines = changes;
      continue;
    }
    if (skipSection ||
        lines.length == 3 ||
        line.startsWith('|') ||
        line.startsWith('![')) {
      continue;
    }
    line = line
        .substring(0, math.min(line.length, 512))
        .replaceFirst(RegExp(r'^>+\s*'), '')
        .replaceFirst(bullet, '');
    try {
      final parts = doc.parseInline(line);
      if (parts.length == 1 &&
          parts.single is md.Element &&
          (parts.single as md.Element).tag == 'a') {
        continue;
      }
      line = parts
          .map((n) => n.textContent)
          .join()
          .replaceAll(markup, '')
          .replaceAll(link, '')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
    } catch (_) {
      continue;
    }
    if (!text.hasMatch(line) || version.hasMatch(line)) continue;
    final runes = line.runes.take(73).toList();
    if (runes.length > 72) line = '${String.fromCharCodes(runes.take(71))}…';
    if (!lines.contains(line)) lines.add(line);
    if (changes.length == 3) break;
  }
  return (changes.isEmpty ? intro : changes).join('\n');
}
