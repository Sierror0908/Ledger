part of 'storage.dart';

// Read-only adapter for the public, plaintext v4 export. Source identifiers,
// preferences, network endpoints and artwork references never enter Ledger.
class ImportPreview {
  // Statement previews run in their own isolate. Reuse the complete v4
  // validator, including historical quotes, without applying the backup.
  static LedgerBook cungenStatement(String text) {
    final result = _inspectExport(text);
    if (!result.migrated) throw const FormatException();
    return result.book;
  }

  const ImportPreview(
    this.book, {
    this.counts,
    this.differences,
    this.summaryDifferences,
    this.notices = const [],
    this._pictures = const {},
  });
  final Map<String, String> _pictures;
  Future<void> _attachPictures(ImportedPictureDecoder? decoder) async {
    if (_pictures.isEmpty) return;
    if (decoder == null) {
      notices.add('${_pictures.length} 个账户图片在当前设备上无法读取。');
      return;
    }
    final converted = <String, String>{};
    for (final pair in _pictures.entries) {
      final account = book.card(pair.key);
      if (account == null) _cannot('账户图片引用失效。');
      final dimensions = _staticPicture(pair.value);
      final String png;
      try {
        png =
            converted[pair.value] ??
            await decoder(pair.value, dimensions.$1, dimensions.$2);
      } catch (_) {
        _cannot('无法解码一张自定义账户图片。');
      }
      if (png.isEmpty) _cannot('账户图片为空。');
      book.validateEmblem(png, replacing: account);
      account.emblem = png;
      converted[pair.value] = png;
    }
    notices.insert(
      math.max(0, notices.length - 1),
      '已保留 ${_pictures.length} 张自定义账户图片。',
    );
  }

  final LedgerBook book;
  final ({int expense, int income, int transfers, int methods, int debts})?
  counts;
  // Imported minus source, in the reporting currency's smallest unit.
  // Missing or indeterminate values are never reported as zero.
  // Per-entry rounding and six-place quotes are retained for reconciliation.
  final MigrationDifferences? differences;
  // Amounts the app actually displays after aggregating the precise values.
  final MigrationDifferences? summaryDifferences;
  final List<String> notices;
  String? get migrationNotes => migrated ? notices.join('\n') : null;
  bool get migrated => counts != null;
}

typedef MigrationDifferences = ({
  String currency,
  int? expense,
  int? income,
  int? net,
});

// UI code owns image decoding. Validate byte bounds and both RIFF and
// pixel dimensions before an untrusted WebP reaches the platform codec.
typedef ImportedPictureDecoder = Future<String> Function(
  String encoded,
  int width,
  int height,
);

(int, int) _staticPicture(String picture) {
  Never bad() => _cannot('自定义账户图片损坏、过大或格式不支持。');
  if (picture.length > 512 * 1024 ||
      picture.length < 40 ||
      picture.length % 4 != 0) {
    bad();
  }
  final bytes = base64Decode(picture);
  if (base64Encode(bytes) != picture) bad();
  int u16(int n) => bytes[n] | bytes[n + 1] << 8;
  int u24(int n) => u16(n) | bytes[n + 2] << 16;
  int u32(int n) => u24(n) | bytes[n + 3] << 24;
  String tag(int n) => String.fromCharCodes(bytes, n, n + 4);
  if (tag(0) != 'RIFF' || tag(8) != 'WEBP' || u32(4) + 8 != bytes.length) bad();
  (int, int)? header, actual;
  int at = 12;
  while (at + 8 <= bytes.length) {
    final name = tag(at), length = u32(at + 4);
    at += 8;
    if (at + length > bytes.length) bad();
    if (name == 'VP8X') {
      if (length != 10 || header != null || at != 20 || bytes[at] & 2 != 0) {
        bad();
      }
      header = (u24(at + 4) + 1, u24(at + 7) + 1);
    } else if (name == 'VP8 ') {
      if (actual != null || length < 10 || u24(at + 3) != 0x2a019d) bad();
      actual = (u16(at + 6) & 0x3fff, u16(at + 8) & 0x3fff);
    } else if (name == 'VP8L') {
      if (actual != null || length < 5 || bytes[at] != 0x2f) bad();
      final size = u32(at + 1);
      actual = ((size & 0x3fff) + 1, (size >> 14 & 0x3fff) + 1);
    } else if (name == 'ANIM' || name == 'ANMF') {
      bad();
    }
    at += length + (length & 1);
  }
  if (at != bytes.length ||
      actual == null ||
      header != null && header != actual ||
      actual.$1 < 1 ||
      actual.$1 > 512 ||
      actual.$2 < 1 ||
      actual.$2 > 512) {
    bad();
  }
  return actual;
}

class MigrationError extends FormatException {
  const MigrationError(super.message);
}

Never _cannot(String reason) => throw MigrationError(reason);

ImportPreview _inspectExport(String contents) {
  final text = contents.startsWith('\ufeff') ? contents.substring(1) : contents;
  final j = Library._readObject(text);
  if (j.containsKey('format')) return ImportPreview(decodeBook(j));
  if (!j.containsKey('cungen4') || j['version'] is! int || j['version'] != 4) {
    _cannot('请选择 Ledger 备份或存根 v4 的明文导出文件。');
  }
  try {
    _restoreDecimalTokens(j, text);
    return _Migration(j).load();
  } on MigrationError {
    rethrow;
  } on FormatException {
    _cannot('金额、日期或账目关联未通过校验。');
  } on TypeError {
    _cannot('导出文件中有格式不正确的字段。');
  } on ArgumentError {
    _cannot('导出文件中有无法识别的选项。');
  } on StateError {
    _cannot('导出文件中有不完整的关联。');
  }
}

// JSON's default double decoder can hide a fraction smaller than one minor
// unit. Walk the validated document's numeric tokens in source order, skipping
// quoted values, so precision and exponent limits apply to the original text.
class _Literal {
  const _Literal(this.token);
  final String token;
}

void _restoreDecimalTokens(Json root, String text) {
  int offset = 0;
  bool digit(int c) => c >= 48 && c <= 57;
  String? number() {
    while (offset < text.length) {
      final c = text.codeUnitAt(offset++);
      if (c == 34) {
        while (offset < text.length) {
          final next = text.codeUnitAt(offset++);
          if (next == 92) {
            offset++;
          } else if (next == 34) {
            break;
          }
        }
      } else if (c == 45 || digit(c)) {
        final start = offset - 1;
        while (offset < text.length) {
          final n = text.codeUnitAt(offset);
          if (!digit(n) &&
              n != 43 &&
              n != 45 &&
              n != 46 &&
              n != 69 &&
              n != 101) {
            break;
          }
          offset++;
        }
        if (offset - start > 64) _cannot('文件中有位数过长的数值。');
        return text.substring(start, offset);
      }
    }
    return null;
  }

  dynamic visit(dynamic value) {
    if (value is num) {
      final token = number();
      if (token == null || !value.isFinite || num.tryParse(token) != value) {
        _cannot('文件中有重复字段或无法读取的数值。');
      }
      return value is int ? value : _Literal(token);
    }
    if (value is List) {
      for (int i = 0; i < value.length; i++) {
        value[i] = visit(value[i]);
      }
    } else if (value is Json) {
      for (final k in value.keys) {
        value[k] = visit(value[k]);
      }
    }
    return value;
  }

  visit(root);
  if (number() != null) _cannot('文件中有重复的数值字段。');
}

BigInt _ten(int power) => BigInt.from(10).pow(power);

class _Ratio {
  const _Ratio(this.n, this.d);
  final BigInt n, d;
  factory _Ratio.read(dynamic value) {
    if (value is int) return _Ratio(BigInt.from(value), BigInt.one);
    if (value is! _Literal) _cannot('金额或报价的格式不正确。');
    final pieces = value.token.toLowerCase().split('e');
    final exponent = pieces.length == 2 ? int.parse(pieces[1]) : 0;
    if (exponent.abs() > 32) _cannot('金额或报价超出范围。');
    final decimal = pieces[0].split('.');
    final digits = decimal.length == 1 ? 0 : decimal[1].length;
    final scale = digits - exponent;
    final whole = BigInt.parse(decimal.join());
    return scale >= 0
        ? _Ratio(whole, _ten(scale))
        : _Ratio(whole * _ten(-scale), BigInt.one);
  }

  int round({int limit = maxUnits}) {
    final value = (n.abs() + d ~/ BigInt.two) ~/ d;
    if (value > BigInt.from(limit)) _cannot('金额或换算结果超出范围。');
    return value.toInt() * n.sign;
  }

  ExactMinor? precise(String unit) =>
      ExactMinor.fromRatio(n * _ten(places(unit)), d);

  int native(String unit, {bool opening = false, bool allowZero = false}) {
    final scaled = n * _ten(places(unit));
    final raw = _Ratio(scaled, d).round();
    final error = (scaled - BigInt.from(raw) * d).abs();
    // Some balances in v4 are the result of prior floating-point additions.
    // Permit only sub-millionth-of-a-minor-unit noise on those fields.
    if (error != BigInt.zero &&
        (!opening || error * BigInt.from(1000000) > d)) {
      _cannot('有一笔 $unit 金额超出 ${places(unit)} 位小数，未做截断。');
    }
    if (!opening && (raw < 0 || raw == 0 && !allowZero)) {
      _cannot('金额为零或方向不正确。');
    }
    return raw;
  }
}

typedef _Civil = ({int day, String time});

final _isoExport = RegExp(
  r'^(\d{4}-\d{2}-\d{2})(?:T([01]\d|2[0-3]):([0-5]\d)(?::[0-5]\d(?:\.\d{1,9})?)?(?:Z|[+-](?:(?:0\d|1[0-3]):[0-5]\d|14:00))?)?$',
);

_Civil _civilExport(dynamic value, {bool time = false}) {
  if (value is! String) _cannot('缺少记账日期。');
  final match = _isoExport.firstMatch(value);
  final day = match == null ? null : parseDate(match[1]!);
  if (match == null || day == null || time && match[2] == null) {
    _cannot('记账日期或时间无效。');
  }
  // Preserve the writer's civil day and wall clock across time zones.
  return (day: day, time: '${match[2] ?? "00"}:${match[3] ?? "00"}');
}

String _field(
  Json v,
  String name, {
  String? fallback,
  int max = 140,
  bool multiline = false,
}) {
  final text = v.containsKey(name) ? v[name] : fallback;
  if (text is! String ||
      text.length > max ||
      (fallback == null && text.trim().isEmpty) ||
      (multiline
              ? RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]')
              : RegExp(r'[\x00-\x1f\x7f]'))
          .hasMatch(text)) {
    _cannot('名称、编号或备注缺失或过长。');
  }
  return text.trim();
}

bool _flag(Json row, String name, {bool? fallback}) {
  final value = row.containsKey(name) ? row[name] : fallback;
  if (value is! bool) _cannot('导出文件缺少账本类型或开关值无效。');
  return value;
}

int _whole(Json row, String key, {int? fallback, int min = 0, int max = 9999}) {
  final value = row.containsKey(key) ? row[key] : fallback;
  if (value is! int || value < min || value > max) _cannot('账期、提醒天数或期数无效。');
  return value;
}

String _unit(Json row, [String key = 'currency']) {
  final code = _field(row, key, max: 12);
  if (!currencies.containsKey(code)) _cannot('文件含当前版本不支持的币种，未换算金额。');
  return code;
}

List<Json> _sourceList(Json row, String key, int limit) {
  final list = row[key];
  if (list is! List || list.length > limit || list.any((e) => e is! Json)) {
    _cannot('账目列表缺失、损坏或条目过多。');
  }
  return list.cast<Json>();
}

Json _object(dynamic value) {
  if (value is! Json) _cannot('导出文件中的账本或报价格式不正确。');
  return value;
}

class _ExportRates {
  _ExportRates(Json row) {
    base = _unit(row, 'base');
    date = _field(row, 'updatedAt', max: 48);
    _civilExport(date);
    final source = _object(row['toBase']);
    if (source.length > 100) _cannot('报价数量过多。');
    final raw = <String, _Ratio>{};
    for (final e in source.entries) {
      final value = _Ratio.read(e.value);
      if (value.n <= BigInt.zero) _cannot('文件中有非正数汇率。');
      if (currencies.containsKey(e.key)) raw[e.key] = value;
    }
    final cny = raw['CNY'];
    if (cny == null || raw[base] == null || raw[base]!.n != raw[base]!.d) {
      _cannot('缺少人民币换算依据或基准汇率无效。');
    }
    for (final e in raw.entries) {
      prices[e.key] = _Ratio(e.value.n * cny.d, e.value.d * cny.n);
    }
  }

  late final String base, date;
  final prices = <String, _Ratio>{};
  late final BookedRates? booked = prices.length == 1
      ? null
      : BookedRates({
          for (final code in prices.keys)
            if (code != 'CNY')
              code: Quote(
                micros(code),
                date,
                '历史',
                exactMicros: exactMicros(code),
              ),
        });
  int? convert(int amount, String unit) {
    if (unit == 'CNY') return amount;
    final price = prices[unit];
    if (price == null) return null;
    return _Ratio(
      BigInt.from(amount) * price.n * BigInt.from(100),
      price.d * _ten(places(unit)),
    ).round(limit: maxUnits * 100);
  }

  ExactMinor? exactCny(int raw, String unit) {
    if (unit == 'CNY') return null;
    final price = prices[unit];
    if (price == null) return null;
    return ExactMinor.fromRatio(
      BigInt.from(raw) * price.n * BigInt.from(100),
      price.d * _ten(places(unit)),
    );
  }

  ExactMinor? exactMicros(String code) {
    final q = prices[code]!;
    return ExactMinor.fromRatio(q.n * BigInt.from(1000000), q.d);
  }

  int micros(String code) {
    final q = prices[code]!;
    final result = _Ratio(q.n * BigInt.from(1000000), q.d).round();
    if (result <= 0) _cannot('有一项报价低于当前版本支持的精度。');
    return result;
  }
}

// Compare the actual Ledger totals to the source amounts, rounded once
// per total. This calculation only annotates the preview. Adding balancing
// entries or spreading one cent across payments would change the journal.
class _OriginalTotal {
  // Each input decimal has at most 64 digits and a 32-place exponent. This
  // scale covers products of two such decimals plus any currency unit shift.
  // Non-terminating cross rates use enclosing bounds, avoiding an unbounded
  // common denominator for thousands of distinct historical quotes.
  static final _scale = _ten(208);
  BigInt _units = BigInt.zero, _fraction = BigInt.zero;
  int _below = 0, _above = 0;
  bool _missing = false;

  void add(int raw, String unit, _ExportRates quote, String target) {
    if (raw == 0 || _missing) return;
    if (unit == target) {
      // A matching display unit still needs a frozen CNY price in Ledger.
      // Omitted prices are not rounding losses of the full payment.
      if (quote.prices[unit] == null) _missing = true;
      _units += BigInt.from(raw);
    } else {
      _add(BigInt.from(raw), BigInt.one, unit, quote, target);
    }
  }

  // A balance computed from transferred minor units may differ from the
  // export. Reintroduce only the source residue for the comparison.
  void residue(Account account, dynamic value, int raw, _ExportRates quote) {
    if (!account.track || !account.included || value is int) return;
    final exact = _Ratio.read(value);
    final remainder =
        exact.n * _ten(places(account.unit)) - BigInt.from(raw) * exact.d;
    if (remainder != BigInt.zero) {
      _add(remainder, exact.d, account.unit, quote, quote.base);
    }
  }

  void _add(
    BigInt n,
    BigInt d,
    String unit,
    _ExportRates quote,
    String target,
  ) {
    final from = quote.prices[unit], to = quote.prices[target];
    if (from == null || to == null) {
      _missing = true;
      return;
    }
    final numerator = n * from.n * to.d * _ten(places(target)) * _scale;
    final denominator = d * from.d * to.n * _ten(places(unit));
    final scaled = numerator ~/ denominator;
    _fraction += scaled;
    if (scaled * denominator != numerator) {
      if (numerator.isNegative) {
        _below++;
      } else {
        _above++;
      }
    }
  }

  int? difference(int imported) {
    if (_missing) return null;
    BigInt rounded(BigInt value) {
      final units = (value.abs() + _scale ~/ BigInt.two) ~/ _scale;
      return value.isNegative ? -units : units;
    }

    final exact = _units * _scale + _fraction;
    final original = rounded(exact - BigInt.from(_below));
    if ((_below != 0 || _above != 0) &&
        original != rounded(exact + BigInt.from(_above))) {
      return null;
    }
    final delta = BigInt.from(imported) - original;
    return delta.abs().isValidInt ? delta.toInt() : null;
  }
}

const _paymentKinds = <String, AccountType>{
  'savings': AccountType.bank,
  'credit': AccountType.credit,
  'wallet': AccountType.pocket,
  'appStore': AccountType.store,
  'virtualCard': AccountType.virtual,
  'cash': AccountType.cash,
  'debit': AccountType.debit,
  'transit': AccountType.transit,
  'other': AccountType.other,
};

const _debtKinds = <String, AccountType>{
  'consumer': AccountType.installment,
  'loan': AccountType.installment,
  'person': AccountType.debt,
};

const _costLabels = <String, String>{
  'food': 'food',
  'drink': 'coffee',
  'transport': 'train',
  'shopping': 'market',
  'housing': 'home',
  'digital': 'cloud',
  'daily': 'daily',
  'fun': 'music',
  'telecom': 'phone',
  'health': 'doctor',
  'learning': 'learning',
  'travel': 'trip',
  'sport': 'fitness',
  'social': 'gift',
  'game': 'game',
  'other': 'misc',
};
const _incomeLabels = <String, String>{
  'salary': 'pay',
  'side': 'freelance',
  'invest': 'interest',
  'bonus': 'bonus',
  'refund': 'refund',
  'redpacket': 'cash',
  'other': 'otherIncome',
};
const _subGroups = <String, String>{
  'ai': 'AI 工具',
  'dev': '开发',
  'video': '视频',
  'music': '音乐',
  'game': '游戏',
  'cloud': '云与存储',
  'hosting': '服务器与代理',
  'telecom': '通讯',
  'social': '社交',
  'tools': '效率',
  'learning': '学习',
  'other': '其他',
};

typedef _ClaimPart = ({Account claim, int raw, bool returning});

class _Migration {
  _Migration(this.source);
  final Json source;
  late final LedgerBook book;
  late final int since;
  late final _ExportRates current;
  late final String defaultRate;
  final snapshots = <String, _ExportRates>{};
  final methods = <String, Account>{}, debts = <String, Account>{};
  final debtDates = <String, int>{};
  final schedules = <String, Entry>{};
  final stopped = <String, int?>{};
  final frozenByReceipt = <String, _ExportRates>{};
  final portions = <String, List<_ClaimPart>>{};
  final receivables = <Account>[];
  final images = <String, String>{};
  final sourcePictures = <String, String>{};
  final referencedPictures = <String>{};
  final archived = <Account>{};
  final names = <String>{};
  final custom = <String, Category>{};
  final notes = <String>[];
  final receipts = <String>{};
  final templateIds = <String>{};
  final icons = <String>{};
  final originalExpenses = _OriginalTotal();
  final originalIncome = _OriginalTotal();
  final originalPosition = _OriginalTotal();
  int unknownPrices = 0,
      historical = 0,
      subCent = 0,
      splitExtras = 0,
      metadata = 0,
      unpricedAccounts = 0;
  int expense = 0, income = 0, transfers = 0;
  int next = 0;

  String id(String group) => '$group${++next}';
  String unique(Json row, Iterable<String> seen) {
    final key = _field(row, 'id', max: 160);
    if (seen.contains(key)) _cannot('发现重复编号，请检查原账本后再导出。');
    return key;
  }

  void allow(Json row, Set<String> keys, String section) {
    if (row.keys.any((k) => !keys.contains(k))) {
      _cannot('$section含暂不支持的字段，已停止导入。');
    }
  }

  String accountName(Json row) {
    final name = _field(row, 'name', max: 48);
    if (!names.add(name)) _cannot('账户或往来名称重复，请在原账本中区分后再导出。');
    return name;
  }

  int amount(
    Json row,
    String code, {
    String key = 'amount',
    bool zero = false,
    bool opening = false,
  }) => _Ratio.read(row[key]).native(code, opening: opening, allowZero: zero);
  int? day(Json row, String key) =>
      row.containsKey(key) ? _civilExport(row[key]).day : null;

  void readRates() {
    final extra = _object(source['cungen4']);
    allow(extra, {
      'book',
      'quotes',
      'defaultQuote',
      'required',
      'tx',
      'claims',
    }, '扩展数据');
    final flags = extra['required'];
    if (flags is! List ||
        !flags.contains('frozenFx') ||
        flags.length != flags.toSet().length ||
        flags.any((f) => f != 'frozenFx' && f != 'claims') ||
        flags.contains('claims') != extra.containsKey('claims')) {
      _cannot('这份备份需要不支持的扩展功能，未使用最新汇率替代历史报价。');
    }
    // Some plaintext v4 exports omit this opaque, unused source identifier.
    if (extra.containsKey('book')) _field(extra, 'book', max: 160);
    current = _ExportRates(_object(source['fx']));
    book.base = current.base;
    for (final code in current.prices.keys) {
      if (code == 'CNY') continue;
      book.rates[code] = Quote(
        current.micros(code),
        current.date,
        '迁移报价',
        exactMicros: current.exactMicros(code),
      );
    }
    final quotes = _object(extra['quotes']);
    if (quotes.length > 10000) _cannot('历史报价过多。');
    for (final e in quotes.entries) {
      if (e.key.isEmpty || e.key.length > 160) _cannot('历史报价编号无效。');
      snapshots[e.key] = _ExportRates(_object(e.value));
    }
    defaultRate = _field(extra, 'defaultQuote', max: 160);
    if (!snapshots.containsKey(defaultRate)) _cannot('找不到默认历史报价。');
    if (extra.containsKey('tx')) {
      final refs = _object(extra['tx']);
      if (refs.length > 150000) _cannot('历史报价引用过多。');
      for (final pair in refs.entries) {
        final item = _object(pair.value);
        allow(item, {'quote'}, '流水扩展');
        final match = snapshots[_field(item, 'quote', max: 160)];
        if (match == null) _cannot('流水引用的历史报价不存在。');
        frozenByReceipt[pair.key] = match;
      }
    }
    final settings = _object(source['settings']);
    if (settings['budget'] != null) {
      final unit = settings.containsKey('budgetCurrency')
          ? _unit(settings, 'budgetCurrency')
          : current.base;
      final budget = amount(settings, unit, key: 'budget', zero: true);
      book.budget = budget == 0
          ? 0
          : current.convert(budget, unit) ?? _cannot('缺少预算币种的报价。');
    }
  }

  String note(Json row, {int max = 1024}) =>
      _field(row, 'note', fallback: '', max: max, multiline: true);
  String combine(String first, String second, {int max = 1024}) {
    final joined = [first, second].where((e) => e.isNotEmpty).join('\n');
    if (joined.length > max) _cannot('备注过长，未截断内容。');
    return joined;
  }

  void readPictureTable() {
    if (!source.containsKey('accountPictures')) return;
    final table = _object(source['accountPictures']);
    if (table.length > 500) _cannot('账户图片过多。');
    int total = 0;
    for (final e in table.entries) {
      final value = e.value;
      if (!e.key.startsWith('custom:') ||
          e.key.length > 160 ||
          value is! String) {
        _cannot('账户图片编号无效。');
      }
      total += value.length;
      if (total > 8 * 1024 * 1024) _cannot('账户图片总大小超过 8 MB。');
      _staticPicture(value);
      sourcePictures[e.key] = value;
    }
  }

  void readIcon(Json row, Account account) {
    if (!row.containsKey('icon')) return;
    final icon = _field(row, 'icon', max: 160030, fallback: '');
    if (icon.isEmpty) return;
    if (icon.startsWith('custom:')) {
      final bytes = sourcePictures[icon];
      if (bytes == null) _cannot('账户引用的自定义图片不存在。');
      referencedPictures.add(icon);
      images[account.id] = bytes;
      return;
    }
    if (icon.startsWith('iVBOR') || icon.startsWith('data:image/png;base64,')) {
      final raw = icon.startsWith('data:') ? icon.substring(22) : icon;
      book.validateEmblem(raw);
      account.emblem = raw;
      return;
    }
    // Opaque asset names are not image data. Never fetch a remote image
    // or follow a filesystem path from the input.
    icons.add(account.id);
  }

  void readAccount(Json row) {
    allow(row, {
      'id',
      'name',
      'kind',
      'currency',
      'balance',
      'icon',
      'tail',
      'color1',
      'color2',
      'darkText',
      'dueDay',
      'limit',
      'mark',
      'region',
      'archived',
      'note',
    }, '账户');
    final key = unique(row, methods.keys);
    final kind = _paymentKinds[_field(row, 'kind')] ?? _cannot('有不支持的账户类型。');
    final unit = _unit(row);
    final track = row.containsKey('balance');
    final opening = track
        ? amount(row, unit, key: 'balance', opening: true)
        : 0;
    final account = Account(
      id('a'),
      accountName(row),
      opening,
      exactOpening: track ? _Ratio.read(row['balance']).precise(unit) : null,
      type: kind,
      unit: unit,
      track: track,
      included: track,
      tail: _field(row, 'tail', fallback: '', max: 4),
      note: note(row, max: 500),
      limit: row.containsKey('limit')
          ? amount(row, unit, key: 'limit', zero: true)
          : 0,
      dueDay: _whole(row, 'dueDay', fallback: 0, max: 31),
      style: methods.length % 8,
      icon: switch (kind) {
        AccountType.bank => 0,
        AccountType.credit => 3,
        AccountType.cash => 2,
        AccountType.store => 6,
        AccountType.virtual => 11,
        _ => 1,
      },
    );
    if (_flag(row, 'archived', fallback: false)) archived.add(account);
    readIcon(row, account);
    if (track && book.rate(unit) == null) unpricedAccounts++;
    originalPosition.residue(account, row['balance'], opening, current);
    methods[key] = account;
    book.accounts.add(account);
  }

  void readDebt(Json row) {
    allow(row, {
      'id',
      'name',
      'kind',
      'currency',
      'amount',
      'icon',
      'dueDay',
      'monthly',
      'dueDate',
      'note',
      'createdAt',
    }, '往来');
    final key = unique(row, debts.keys);
    if (methods.containsKey(key)) _cannot('账户与往来编号冲突。');
    final type = _debtKinds[_field(row, 'kind')] ?? _cannot('无法确认借贷方向。');
    final code = _unit(row);
    final principal = amount(row, code);
    final started = _civilExport(row['createdAt']).day;
    final due = day(row, 'dueDate');
    final monthly = row.containsKey('monthly')
        ? amount(row, code, key: 'monthly')
        : null;
    if (due != null && due < started) _cannot('到期日在借款日期之前。');
    final dueDay = _whole(row, 'dueDay', fallback: 0, max: 31);
    String memo = note(row, max: 500);
    if (monthly != null || due != null) {
      metadata++;
      if (monthly != null) {
        memo = combine(memo, '每月 ${cash(monthly, code)}', max: 500);
      }
      if (due != null) {
        memo = combine(memo, '到期 ${stamp(dateAt(due))}', max: 500);
      }
    }
    final a = Account(
      id('d'),
      accountName(row),
      type.claim ? principal : -principal,
      type: type,
      unit: code,
      principal: principal,
      origin: stamp(dateAt(started)),
      dueDay: dueDay,
      note: memo,
      icon: 3,
      style: 2,
    );
    readIcon(row, a);
    debts[key] = a;
    debtDates[key] = started;
    book.accounts.add(a);
  }

  Category category(String key, {bool incoming = false}) {
    final target = (incoming ? _incomeLabels : _costLabels)[key];
    if (target != null) return book.category(target)!;
    if (key.length > 48) _cannot('分类名称过长。');
    return custom.putIfAbsent('${incoming ? "i" : "e"}-$key', () {
      final c = Category(
        id('c'),
        key,
        incoming ? Kind.pay : Kind.home,
        income: incoming,
      );
      book.categories.add(c);
      return c;
    });
  }

  Account? bound(Json row, String key, String currency) {
    final account = _field(row, key, max: 160, fallback: '');
    if (account.isEmpty) return null;
    final result = methods[account];
    if (result == null) _cannot('流水或账单所用的账户不存在。');
    if (result.unit != currency) _cannot('流水币种与账户币种不一致，缺少明确的换算依据。');
    return result;
  }

  void readPlan(Json row) {
    allow(row, {
      'id',
      'service',
      'name',
      'amount',
      'currency',
      'cycle',
      'anchor',
      'methodId',
      'category',
      'status',
      'remindDays',
      'createdAt',
      'account',
      'endDate',
    }, '周期账单');
    final key = unique(row, schedules.keys);
    final unit = _unit(row);
    final value = amount(row, unit);
    final method = bound(row, 'methodId', unit);
    final anchor = _civilExport(row['anchor']).day;
    _civilExport(row['createdAt']);
    final status = _field(row, 'status');
    if (!{'active', 'paused', 'cancelled'}.contains(status)) {
      _cannot('有无法识别的账单状态。');
    }
    final end = day(row, 'endDate');
    if (status == 'cancelled') stopped[key] = end;
    final cycle = _object(row['cycle']);
    allow(cycle, {'unit', 'every'}, '周期');
    final count = _whole(cycle, 'every', min: 1);
    final (repeat, days) = switch ((_field(cycle, 'unit'), count)) {
      ('month', 1) => (Repeat.monthly, 0),
      ('month', 3) => (Repeat.quarterly, 0),
      ('month', 6) => (Repeat.halfYearly, 0),
      ('month', 12) || ('year', 1) => (Repeat.yearly, 0),
      ('week', 1) => (Repeat.weekly, 0),
      ('week', _) when count * 7 <= 9999 => (Repeat.daily, count * 7),
      ('day', 30) => (Repeat.every30Days, 0),
      ('day', _) => (Repeat.daily, count == 1 ? 0 : count),
      _ => _cannot('有无法准确表示的账单周期。'),
    };
    final group = _field(row, 'category', max: 48);
    final label = _subGroups[group] ?? group;
    final cat = category(switch (group) {
      'telecom' || 'learning' || 'game' => group,
      'video' || 'music' => 'fun',
      _ => 'digital',
    });
    final name = _field(row, 'name');
    final alias = _field(row, 'account', fallback: '');
    final full = alias.isEmpty ? name : '$name · $alias';
    final converted = current.convert(value, unit);
    final p = Entry(
      anchor,
      '07:00',
      full,
      converted ?? 0,
      cat.icon,
      id: id('p'),
      account: method?.id ?? '',
      unit: unit,
      nativeAmount: value,
      quoted: converted != null,
      flow: Flow.planned,
      categoryId: cat.id,
      subtype: label,
      repeat: repeat,
      everyDays: days,
      paused: status == 'paused',
      remind: false,
      auto: false,
      reminderLead: math.max(
        0,
        _whole(row, 'remindDays', fallback: -1, min: -1, max: 31),
      ),
    );
    final limit = end == null ? 0 : p.occurrenceCount(end);
    if (end != null && (limit < 1 || limit > 9999)) _cannot('账单截止日或期数无效。');
    final plan = p.copy(limit: limit);
    schedules[key] = plan;
    book.add(plan);
  }

  String charge(String subId, int day) {
    final p = schedules[subId];
    if (p == null) _cannot('流水引用的账单不存在。');
    final count = p.occurrenceCount(day);
    if (count == 0 ||
        p.occurrenceDay(count - 1) != day ||
        p.limit > 0 && count > p.limit) {
      _cannot('扣款日期与账单周期不一致，无法确定已扣期次。');
    }
    return '${p.id}@${stamp(dateAt(day))}';
  }

  void readClaims() {
    final extension = _object(source['cungen4']);
    if (!extension.containsKey('claims')) return;
    final claims = _object(extension['claims']);
    if (claims.length + book.accounts.length > 500) _cannot('账户与往来总数超过 500。');
    int count = 0;
    for (final claim in claims.entries) {
      if (claim.key.isEmpty || claim.key.length > 160) _cannot('待收编号无效。');
      final row = _object(claim.value);
      allow(row, {
        'kind',
        'party',
        'currency',
        'createdAt',
        'out',
        'back',
      }, '待收');
      final unit = _unit(row);
      final party = _field(row, 'party', max: 48);
      final kind = switch (_field(row, 'kind')) {
        'loan' => AccountType.loan,
        'advance' => AccountType.advance,
        _ => _cannot('未识别的待收类型。'),
      };
      if (!names.add(party)) _cannot('待收名称与另一个账户重复，请先区分名称。');
      final account = Account(
        id('d'),
        party,
        0,
        type: kind,
        unit: unit,
        style: 1,
        icon: 5,
        origin: stamp(dateAt(_civilExport(row['createdAt']).day)),
      );
      int principal = 0, repaid = 0;
      final seen = <String>{};
      for (final field in ['out', 'back']) {
        if (field == 'back' && !row.containsKey('back')) continue;
        final amounts = _object(row[field]);
        for (final part in amounts.entries) {
          if (!seen.add(part.key) ||
              part.key.isEmpty ||
              part.key.length > 160 ||
              ++count > 150000) {
            _cannot('待收关联重复或超出范围。');
          }
          final amount = part.value;
          if (amount is! String ||
              amount.length > 32 ||
              !RegExp(r'^\d+(?:\.\d+)?$').hasMatch(amount)) {
            _cannot('待收分摊金额无效。');
          }
          final raw = _Ratio.read(_Literal(amount)).native(unit);
          final back = field == 'back';
          if (back) {
            repaid += raw;
          } else {
            principal += raw;
          }
          if (principal > maxUnits || repaid > principal) {
            _cannot('待收本金或已收金额不一致。');
          }
          (portions[part.key] ??= []).add((
            claim: account,
            raw: raw,
            returning: back,
          ));
        }
      }
      if (principal <= 0) _cannot('待收缺少原始支出。');
      account.principal = principal;
      book.accounts.add(account);
      receivables.add(account);
    }
  }

  // A v4 transfer may store an automatically computed amount below the
  // target currency's smallest unit. Accept this only when it reproduces
  // the frozen cross-rate. Preserve the source decimal as an audit note.
  (int, String) transferValue(
    Json row,
    String from,
    String to,
    int sent,
    _ExportRates quote,
  ) {
    if (!row.containsKey('toAmount')) {
      if (from != to) _cannot('跨币种转账缺少到账金额。');
      return (sent, '');
    }
    final token = row['toAmount'];
    final raw = _Ratio.read(token);
    try {
      return (raw.native(to), '');
    } on MigrationError {
      final a = quote.prices[from], b = quote.prices[to];
      if (from == to ||
          a == null ||
          b == null ||
          raw.n <= BigInt.zero ||
          token is! _Literal) {
        rethrow;
      }
      final exactN = BigInt.from(sent) * a.n * b.d;
      final exactD = _ten(places(from)) * a.d * b.n;
      final diff = (exactN * raw.d - raw.n * exactD).abs();
      if (diff * _ten(places(to) + 6) > exactD * raw.d) rethrow;
      final rounded = _Ratio(raw.n * _ten(places(to)), raw.d).round();
      if (rounded < 1) rethrow;
      subCent++;
      return (rounded, '原始到账 ${token.token} $to');
    }
  }

  void readReceipt(Json row) {
    allow(row, {
      'id',
      'type',
      'amount',
      'currency',
      'category',
      'accountId',
      'time',
      'title',
      'createdAt',
      'chargeDate',
      'subId',
      'merchant',
      'note',
      'debtId',
      'toAccountId',
      'toAmount',
    }, '流水');
    final key = unique(row, receipts);
    receipts.add(key);
    final unit = _unit(row);
    var value = amount(row, unit);
    final flow = switch (_field(row, 'type')) {
      'income' => Flow.income,
      'expense' => Flow.expense,
      'transfer' => Flow.transfer,
      _ => _cannot('有无法判断收支方向的流水。'),
    };
    final moment = _civilExport(row['time'], time: true);
    _civilExport(row['createdAt']);
    final account = bound(row, 'accountId', unit);
    final tag = _field(row, 'category', max: 48);
    final merchant = _field(row, 'merchant', fallback: '');
    final label = _field(row, 'title', fallback: '');
    final sub = _field(row, 'subId', fallback: '', max: 160);
    final when = day(row, 'chargeDate');
    if ((sub.isEmpty) != (when == null) ||
        when != null && flow != Flow.expense) {
      _cannot('缺少已扣款的账单编号或期次。');
    }
    final occurrence = when == null ? '' : charge(sub, when);
    if (occurrence.isNotEmpty && book.linked.containsKey(occurrence)) {
      _cannot('同一账单期次出现多次扣款记录，请先核对原账本。');
    }
    final quote = frozenByReceipt.remove(key) ?? snapshots[defaultRate]!;
    if ((tag == 'lend' && flow != Flow.expense) ||
        (tag == 'lend-back' && flow != Flow.income) ||
        (tag == 'repay' || tag == 'transfer') && flow != Flow.transfer) {
      _cannot('流水类别与收付款方向冲突。');
    }
    final shares = portions.remove(key);
    if (shares != null) {
      if (account == null ||
          flow == Flow.transfer ||
          occurrence.isNotEmpty ||
          row.containsKey('toAccountId') ||
          row.containsKey('toAmount') ||
          row.containsKey('debtId')) {
        _cannot('待收缺少账户或与其他扣款关联冲突。');
      }
      final total = shares.fold<int>(0, (sum, p) => sum + p.raw);
      if (total > value) _cannot('待收分摊超过原流水金额。');
      if ((tag == 'lend' || tag == 'lend-back') && total != value) {
        _cannot('借出或归还金额与待收分摊不符。');
      }
      splitExtras += shares.length - (total == value ? 1 : 0);
      final cat = category(
        tag == 'lend' || tag == 'lend-back' ? 'other' : tag,
        incoming: flow == Flow.income,
      );
      for (final part in shares) {
        final claim = part.claim, back = part.returning;
        if (claim.unit != unit ||
            back != (flow == Flow.income) ||
            tag == 'lend' && claim.type != AccountType.loan) {
          _cannot('待收币种或收付款方向与原流水不符。');
        }
        final event = back
            ? 'settle'
            : claim.type == AccountType.loan
            ? 'lend'
            : 'advance';
        final title = label.isNotEmpty
            ? label
            : merchant.isNotEmpty
            ? merchant
            : claim.name;
        final converted = quote.convert(part.raw, unit);
        if (converted == null) unknownPrices++;
        book.add(
          Entry(
            moment.day,
            moment.time,
            title,
            converted ?? 0,
            cat.icon,
            id: id('x'),
            flow: Flow.transfer,
            account: back ? claim.id : account.id,
            to: back ? account.id : claim.id,
            link: '$event:${claim.id}',
            categoryId: event == 'advance' ? cat.id : '',
            unit: unit,
            nativeAmount: part.raw,
            targetUnit: unit,
            intoAmount: part.raw,
            quoted: converted != null,
            bookedRates: quote.booked,
            exactCny: event == 'advance'
                ? quote.exactCny(part.raw, unit)
                : null,
            note: note(row),
          ),
          captureQuote: false,
        );
        transfers++;
      }
      value -= total;
      if (value == 0) return;
    } else if (tag == 'lend' || tag == 'lend-back') {
      _cannot('借出或归还流水缺少对应的待收明细。');
    }
    final converted = quote.convert(value, unit);
    if (converted == null) unknownPrices++;
    final categoryId = flow == Flow.transfer
        ? ''
        : category(tag, incoming: flow == Flow.income).id;
    final cat = book.category(categoryId);
    String link = '', title = label.isNotEmpty ? label : merchant;
    Account? target;
    int? received;
    String exactNote = '';
    if (flow == Flow.transfer) {
      if (account == null ||
          row.containsKey('toAccountId') == row.containsKey('debtId')) {
        _cannot('转账缺少来源或无法确认收款账户。');
      }
      if (row.containsKey('debtId')) {
        final debtKey = _field(row, 'debtId', max: 160);
        target = debts[debtKey];
        if (target == null ||
            target.unit != unit ||
            tag != 'repay' ||
            moment.day < debtDates[debtKey]!) {
          _cannot('还款与本金、币种或日期无法对应。');
        }
        link = 'settle:${target.id}';
        if (title.isEmpty) title = '还款 · ${target.name}';
      } else {
        target = methods[_field(row, 'toAccountId', max: 160)];
        if (target == null || identical(target, account)) _cannot('转入与转出账户无效。');
        if (tag == 'repay') {
          if (!target.type.debtLike || target.unit != unit) {
            _cannot('还款目标或币种不一致。');
          }
          link = 'settle:${target.id}';
          if (title.isEmpty) title = '还款 · ${target.name}';
        }
      }
      (received, exactNote) = transferValue(
        row,
        unit,
        target.unit,
        value,
        quote,
      );
      if (unit == target.unit && value != received) _cannot('同币种转账两端金额不一致。');
      if (exactNote.isNotEmpty) {
        originalPosition.residue(target, row['toAmount'], received, current);
      }
      transfers++;
    } else {
      if (row.containsKey('toAccountId') ||
          row.containsKey('toAmount') ||
          row.containsKey('debtId')) {
        _cannot('普通收支含未识别的账户关联。');
      }
      if (flow == Flow.expense) {
        originalExpenses.add(value, unit, quote, current.base);
        expense++;
      } else {
        originalIncome.add(value, unit, quote, current.base);
        income++;
      }
    }
    if (title.isEmpty) {
      title = sub.isNotEmpty ? schedules[sub]!.title : cat?.name ?? '账户转账';
    }
    final memo = combine(
      combine(note(row), exactNote),
      merchant.isNotEmpty && merchant != title ? '商户 · $merchant' : '',
    );
    if (merchant.isNotEmpty && cat != null) {
      book.merchants.putIfAbsent(merchant, () => cat.id);
    }
    book.add(
      Entry(
        moment.day,
        moment.time,
        title,
        converted ?? 0,
        cat?.icon ?? Kind.train,
        id: id('x'),
        flow: flow,
        account: account?.id ?? '',
        to: target?.id ?? '',
        link: link,
        occurrence: occurrence,
        categoryId: categoryId,
        unit: unit,
        nativeAmount: value,
        intoAmount: received,
        targetUnit: target?.unit ?? 'CNY',
        quoted: converted != null,
        bookedRates: quote.booked,
        exactCny: flow == Flow.transfer ? null : quote.exactCny(value, unit),
        exactReceived: exactNote.isEmpty
            ? null
            : _Ratio.read(row['toAmount']).precise(target!.unit),
        note: memo,
      ),
      // The historical quote can be integral even when a different,
      // current quote happens to round to the same number of cents.
      captureQuote: false,
    );
  }

  void readTemplate(Json row) {
    allow(row, {
      'id',
      'name',
      'currency',
      'amount',
      'category',
      'methodId',
      'merchant',
    }, '随手记');
    templateIds.add(unique(row, templateIds));
    final code = _unit(row);
    final method = bound(row, 'methodId', code);
    final cat = category(_field(row, 'category', max: 48));
    final value = amount(row, code);
    final converted = current.convert(value, code);
    final e = Entry(
      since,
      '00:00',
      _field(row, 'name'),
      converted ?? 0,
      cat.icon,
      id: id('t'),
      account: method?.id ?? '',
      unit: code,
      nativeAmount: value,
      quoted: converted != null,
      categoryId: cat.id,
    );
    book.templates.add(QuickItem(e));
    if (row.containsKey('merchant')) {
      book.options['quick.shop.${e.id}'] = _field(
        row,
        'merchant',
        fallback: '',
      );
    }
  }

  void protectCycles() {
    for (final name in ['manualPaid', 'autoSkip']) {
      final marks = source[name];
      if (marks is! List || marks.isNotEmpty) {
        _cannot('存在未识别的已扣或跳过标记。为避免重复记账，已停止导入。');
      }
    }
    for (final pair in schedules.entries) {
      final p = pair.value;
      // Preserve the original anchor (e.g. the 31st), but do not present
      // pre-book or terminated occurrences as new outstanding charges.
      int count = p.occurrenceCount(since - 1);
      if (p.limit > 0) count = math.min(count, p.limit);
      if (stopped.containsKey(pair.key)) {
        if (p.limit == 0) _cannot('已取消的账单缺少截止日期。');
        count = p.limit;
      }
      if (count + historical > 150000 + book.linked.length) {
        _cannot('历史账单期次过多。');
      }
      for (int i = 0; i < count; i++) {
        final key = '${p.id}@${stamp(dateAt(p.occurrenceDay(i)))}';
        if (!book.linked.containsKey(key) && book.pausedAuto.add(key)) {
          historical++;
        }
      }
    }
  }

  late MigrationDifferences summaryDifferences;
  MigrationDifferences compareTotals(LedgerBook checked) {
    final base = checked.base;
    int out = 0, incoming = 0;
    final expenses = FenTotal(), income = FenTotal();
    for (final entry in checked.records.values) {
      if (entry.flow == Flow.expense) {
        out += entry.fen;
        expenses.add(entry, reporting: checked);
      }
      if (entry.flow == Flow.income) {
        incoming += entry.fen;
        income.add(entry, reporting: checked);
      }
    }
    for (final account in checked.accounts) {
      if (account.track && account.included) {
        originalPosition.add(
          checked.balance(account.id),
          account.unit,
          current,
          base,
        );
      }
    }
    final posted = checked.postedPosition();
    final differences = (
      currency: base,
      expense: originalExpenses.difference(checked.postedInBase(out)),
      income: originalIncome.difference(checked.postedInBase(incoming)),
      net: posted.missing.isEmpty
          ? originalPosition.difference(posted.net)
          : null,
    );
    final position = checked.position();
    summaryDifferences = (
      currency: base,
      expense: originalExpenses.difference(expenses.value),
      income: originalIncome.difference(income.value),
      net: position.missing.isEmpty
          ? originalPosition.difference(position.net)
          : null,
    );
    final changes = <String>[], unavailable = <String>[];
    void report(String label, int? delta) {
      if (delta == null) {
        unavailable.add(label);
      } else if (delta != 0) {
        changes.add(
          '$label${delta < 0 ? "少" : "多"} ${cash(delta.abs(), base)}',
        );
      }
    }

    report('累计支出', differences.expense);
    report('累计收入', differences.income);
    report('净资产', differences.net);
    final postingDiffers = changes.isNotEmpty;
    if (postingDiffers) {
      notes.add('按分逐笔相加与原报价合计相比，${changes.join('、')}。');
    }
    changes.clear();
    unavailable.clear();
    report('累计支出', summaryDifferences.expense);
    report('累计收入', summaryDifferences.income);
    report('净资产', summaryDifferences.net);
    if (changes.isNotEmpty) {
      notes.add('汇总显示与原报价合计相比，${changes.join('、')}。');
    } else if (postingDiffers && unavailable.isEmpty) {
      notes.add('保留换算尾数后，汇总与原报价合计一致。');
    }
    if (unavailable.isNotEmpty) {
      notes.add('${unavailable.join('、')}无法完整核对。');
    }
    return differences;
  }

  ImportPreview load() {
    allow(source, {
      'version',
      'isDemo',
      'since',
      'subs',
      'methods',
      'accountPictures',
      'debts',
      'txns',
      'fx',
      'settings',
      'manualPaid',
      'autoSkip',
      'quick',
      'cungen4',
    }, '文件');
    book = LedgerBook.blank(demo: _flag(source, 'isDemo'));
    since = _civilExport(source['since']).day;
    readRates();
    readPictureTable();
    book.categories.add(
      Category('otherIncome', '其他收入', Kind.pay, income: true),
    );
    book.category('cash')!.name = '红包';
    book.category('home')!.name = '居住';
    book.category('coffee')!.name = '咖啡饮品';
    book.category('interest')!.name = '理财';
    for (final row in _sourceList(source, 'methods', 500)) {
      readAccount(row);
    }
    for (final row in _sourceList(source, 'debts', 500)) {
      readDebt(row);
    }
    if (book.accounts.length > 500) _cannot('账户与往来总数超过 500。');
    readClaims();
    for (final row in _sourceList(source, 'subs', 2000)) {
      readPlan(row);
    }
    for (final row in _sourceList(source, 'txns', 150000)) {
      readReceipt(row);
    }
    for (final row in _sourceList(source, 'quick', 5000)) {
      readTemplate(row);
    }
    if (portions.isNotEmpty || frozenByReceipt.isNotEmpty) {
      _cannot('历史报价或待收指向不存在的流水。');
    }
    protectCycles();
    for (final c in archived) {
      c.archived = true;
    }
    for (final c in debts.values.followedBy(receivables)) {
      final raw = book.balance(c.id);
      if ((c.type.claim ? raw : -raw) < 0) _cannot('还款或收回金额超过本金。');
    }
    book.next = next + 1;
    // Run the full native backup validator before any preview can be accepted.
    final checked = decodeBook(encodeBook(book));
    checked.options['postDue'] = false;
    if (splitExtras > 0) {
      notes.add('原 ${receipts.length} 笔，拆分待收新增 $splitExtras 行。');
    }
    if (subCent > 0) notes.add('$subCent 笔汇兑有尾数，原值见备注。');
    if (schedules.isNotEmpty) {
      notes.add('已扣 ${checked.linked.length} 期。自动记账和提醒已关闭。');
    }
    final differences = compareTotals(checked);
    if (unknownPrices > 0 || unpricedAccounts > 0) {
      notes.add('$unknownPrices 笔流水、$unpricedAccounts 个账户缺少报价，仅保留原币金额。');
    }
    if (metadata > 0) notes.add('$metadata 笔月供或到期日保留在备注中。');
    if (icons.isNotEmpty) notes.add('${icons.length} 个图标改用本地图标。');
    if (custom.isNotEmpty) notes.add('${custom.length} 个未知分类保留原标识。');
    if (referencedPictures.length < sourcePictures.length) {
      notes.add('未使用的账户图片未导入。');
    }
    notes.add('不导入联网设置、权限和密钥。');
    return ImportPreview(
      checked,
      counts: (
        expense: expense,
        income: income,
        transfers: transfers,
        methods: methods.length,
        debts: debts.length + receivables.length,
      ),
      differences: differences,
      summaryDifferences: summaryDifferences,
      notices: notes,
      pictures: images,
    );
  }
}
