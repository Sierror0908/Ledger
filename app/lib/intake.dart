part of 'book.dart';

/// Interprets one user-supplied sentence. No disk writes, posting or network.
class IntakeDraft {
  const IntakeDraft({
    required this.amount,
    required this.day,
    required this.title,
    required this.account,
    required this.category,
    required this.income,
    this.note = '',
    this.clock,
    this.approximate = false,
    this.candidates = const [],
    this.items = const {},
    this.transcript,
    this.recognizedShop = false,
  });
  final int amount, day;
  final String title, note;
  final String? account, clock;
  final Category? category;
  final bool income;
  // A partial draft has no amount (zero) until the person fills it in.
  // Never persist the recognition text or alternative numbers.
  final List<int> candidates;
  final Map<int, IntakeDraft> items;
  final String? transcript;
  final bool approximate, recognizedShop;
  bool get incomplete => amount == 0;

  /// Offer a batch only when every price has its own independently verified
  /// item. A leading day can qualify the whole list. A trailing account or
  /// an ambiguous price still requires the single-entry chooser.
  List<IntakeDraft>? get quickBatch {
    if (!incomplete ||
        items.length < 2 ||
        items.length != candidates.length ||
        items.values.first.day != day ||
        items.values.any((d) => d.account != null || d.income) ||
        items.values.skip(1).any((d) => d.day != 0)) {
      return null;
    }
    return [
      for (final d in items.values)
        IntakeDraft(
          amount: d.amount,
          day: day,
          clock: d.clock,
          title: d.title,
          account: null,
          category: d.category,
          income: false,
          note: d.note,
        ),
    ];
  }

  /// OCR never supplies posting instructions. Require a payment cue or a
  /// uniquely labelled amount and ignore order IDs, card numbers and totals.
  static IntakeDraft paymentImage(
    LedgerBook book,
    String raw, {
    bool review = false,
  }) {
    final lines = raw
        .split(RegExp(r'[\r\n]+'))
        .map(
          (v) => v
              .replaceAll(RegExp(r'[ \t]'), '')
              .replaceAll('：', ':')
              .replaceAll('。', '.')
              .replaceAll('￥', '¥'),
        )
        .where((s) => s.isNotEmpty)
        .toList();
    final text = lines.join('\n');
    if (RegExp(
      '退款|退回|转账|还款|已撤销|失败|待支付|待付款|支付中|付款中|未支付|收款成功|已收款|美元|日元|港币|USD|HKD|JPY|EUR|\\x24',
      caseSensitive: false,
    ).hasMatch(text)) {
      throw const FormatException('请手动确认交易类型');
    }
    final explicit = RegExp(
      r'(?:实际支付|实付金额|实付|支付金额|付款金额|扣款金额|实际付款)[:\s]*[-¥]*\s*(\d{1,8}(?:,\d{3})*(?:\.\d{1,2})?)(?![\d.])',
    );
    final currency = RegExp(r'(?:¥|-)\s*(\d{1,8}(?:,\d{3})*\.\d{2})(?![\d.])');
    final plain = RegExp(r'^(\d{1,8}\.\d{2})元?$', multiLine: true);
    final found = explicit.hasMatch(text)
        ? explicit
        : currency.hasMatch(text)
        ? currency
        : plain;
    final amounts = found
        .allMatches(text)
        .map((m) => parseAmount(m[1]!.replaceAll(',', '')))
        .toSet();
    final plausible = amounts
        .whereType<int>()
        .where((n) => n > 0 && n <= maxUnits)
        .toList();
    final trusted =
        found == explicit ||
        RegExp('支付成功|付款成功|交易成功|已支付|支付方式|交易时间|付款方式|已付款').hasMatch(text);
    final certain = trusted && amounts.length == 1 && plausible.length == 1;
    if (!certain && (!review || !trusted)) {
      throw const FormatException('没找到唯一实付金额');
    }
    final stamp = RegExp(
      r'(20\d\d)[年\-./](\d{1,2})[月\-./](\d{1,2})日?(?:\s*([01]?\d|2[0-3]):([0-5]\d))?',
    ).firstMatch(text);
    int day = 0;
    String? clock;
    if (stamp != null) {
      final date = parseDate(
        '${stamp[1]}-${stamp[2]!.padLeft(2, '0')}-${stamp[3]!.padLeft(2, '0')}',
      );
      if (date == null || date > 0) throw const FormatException('请核对截图日期');
      day = date;
      if (stamp[4] != null) clock = '${stamp[4]!.padLeft(2, '0')}:${stamp[5]}';
    }
    var merchant =
        RegExp(r'(?:商户全称|商户名称|商家名称|收款方|商家|商户)[:\s]*([^\n]{2,40})')
            .firstMatch(text)?[1] ??
        '';
    if (merchant.isEmpty) {
      for (final s in {
        ...book.merchantRules.keys,
        ...book.merchants.keys,
        ...book.shops.names,
        ...starterShopCategories.keys,
      }) {
        if (s.length > merchant.length && text.contains(s)) merchant = s;
      }
    }
    if (RegExp(r'\d{6,}|[¥:]|红包|支付方式|订单|交易时间').hasMatch(merchant)) {
      merchant = '';
    }
    final matches = book.usable
        .where(
          (c) =>
              PaymentReceipt.usable(c) &&
              c.name.isNotEmpty &&
              text.contains(c.name),
        )
        .toList();
    return IntakeDraft(
      amount: certain ? plausible.single : 0,
      candidates: certain ? const [] : plausible.take(6).toList(),
      day: day,
      title: merchant,
      category: book.suggestMerchant(merchant),
      account: matches.length == 1 ? matches.single.id : '',
      clock: clock,
      income: false,
    );
  }

  // Resolve mixed forms (1百2十3) as a single numeral. Truncated or
  // malformed place values must not silently become a different price.
  static String? _spoken(String raw) {
    const digits = '零一二三四五六七八九';
    final text = raw
        .replaceAll('两', '二')
        .replaceAll('〇', '零')
        .replaceAllMapped(
          RegExp('[$digits]'),
          (m) => digits.indexOf(m[0]!).toString(),
        );
    if (!RegExp('[十百千万]').hasMatch(text)) return text;
    const units = {'十': 10, '百': 100, '千': 1000};
    var total = 0, group = 0, last = 10000;
    var tail = '';
    for (final c in text.split('')) {
      if (c == '万') {
        if (total != 0 || tail.length > 5) return null;
        total = (group + (int.tryParse(tail) ?? 0)) * 10000;
        if (total == 0) return null;
        last = 10000;
        group = 0;
      } else if (units[c] case final unit?) {
        if (unit >= last || tail.length > 2) return null;
        final count = tail.isEmpty && unit == 10 ? 1 : int.tryParse(tail);
        if (count == null || count == 0 || count > 9) return null;
        group += count * unit;
        last = unit;
      } else {
        tail += c;
        continue;
      }
      tail = '';
    }
    if (tail.length > 4 || (last > 10 && tail.length == 1 && tail != '0')) {
      return null;
    }
    final ones = int.tryParse(tail) ?? 0;
    if (ones >= last) return null;
    return (total + group + ones).toString();
  }

  /// An assistant may shorten the description, never change a payment.
  IntakeDraft refined(LedgerBook book, String sentence) {
    final other = IntakeDraft.parse(book, sentence);
    if (recognizedShop && other.title != title) return this;
    if (other.amount != amount ||
        other.income != income ||
        other.account != account ||
        other.day != day ||
        other.title.isEmpty ||
        other.title.length > title.length) {
      return this;
    }
    return IntakeDraft(
      amount: amount,
      day: day,
      title: other.title,
      note: note,
      account: account,
      category: category ?? other.category,
      income: income,
      clock: clock,
      approximate: approximate,
      recognizedShop: recognizedShop,
      transcript: transcript,
    );
  }

  // Small models can copy an example or invent a plausible merchant. They
  // may only point to a span in this utterance, never choose an amount.
  IntakeDraft? suggestedTitle(LedgerBook book, String reply) {
    final phrase = transcript;
    if (phrase == null || recognizedShop || income || reply.length > 60) {
      return null;
    }
    final word = reply.trim().replaceAll(RegExp(r'^[「“"]|[」”。"]$'), '');
    if (word.length < 2 ||
        word.length > 16 ||
        word == title ||
        !phrase.toLowerCase().contains(word.toLowerCase()) ||
        RegExp(
          r'[\d¥￥]|今天|昨天|前天|晚上|下午|花了|买了|付款|支付宝|微信|银行|实付|[一二三四五六七八九十百千万](块|元|点|毛)',
        ).hasMatch(word)) {
      return null;
    }
    final parsed = IntakeDraft.parse(book, '$word 1元');
    if (parsed.amount != 100 ||
        parsed.income ||
        parsed.account != null ||
        parsed.day != 0 ||
        parsed.clock != null ||
        parsed.title.isEmpty) {
      return null;
    }
    return IntakeDraft(
      amount: amount,
      day: day,
      clock: clock,
      title: parsed.title,
      note: note,
      account: account,
      category: category ?? parsed.category,
      income: income,
      approximate: approximate,
      transcript: phrase,
      candidates: candidates,
      recognizedShop: parsed.recognizedShop,
    );
  }

  // Attach a label only when *every* clause independently parses and
  // agrees with the corresponding candidate. Never combine two purchases.
  static Map<int, IntakeDraft> _items(
    LedgerBook book,
    String input,
    List<int> prices,
  ) {
    if (prices.length < 2 ||
        RegExp('原价|实际|折扣|优惠|不是|不对|说错|减免|合计|到账|收入|工资').hasMatch(input)) {
      return const {};
    }
    const digit = r'[0-9零〇一二两三四五六七八九]';
    final end = RegExp(
      '((?:块钱?|元)(?:$digit{1,2}(?:[毛角]$digit?)?分?钱?)?)(?:[，、,。]|然后|还|又|和)*',
    );
    final parts = <String>[];
    var i = 0;
    for (final m in end.allMatches(input)) {
      final stop = m.start + m[1]!.length;
      parts.add(input.substring(i, stop));
      i = m.end;
    }
    if (input.substring(i).trim().isNotEmpty) parts.add(input.substring(i));
    if (parts.length != prices.length) return const {};
    final items = <int, IntakeDraft>{};
    try {
      for (final (idx, line) in parts.indexed) {
        final item = IntakeDraft.parse(book, line);
        if (item.amount != prices[idx] ||
            item.title.isEmpty ||
            item.income ||
            item.title.length > 8 ||
            item.category == null) {
          return const {};
        }
        items[item.amount] = item;
      }
    } on FormatException {
      return const {};
    }
    return Map.unmodifiable(items);
  }

  /// Speech and image drafts share saved merchant rules and visible categories.
  static Category? categoryHint(
    LedgerBook book,
    String suggested, {
    required bool income,
    String original = '',
  }) {
    Category? category = book.suggestMerchant(suggested, income: income);
    if (category == null && !book.merchantRules.containsKey(suggested)) {
      for (final c in book.categories) {
        if (c.income == income &&
            !c.hidden &&
            c.name.length > 1 &&
            (original.isEmpty ? suggested : original).contains(c.name) &&
            book.category(c.parent)?.hidden != true) {
          category = c;
          break;
        }
      }
      for (final word in hints.entries) {
        if (category != null) break;
        if (original.contains(word.key) || suggested.contains(word.key)) {
          final c = book.category(word.value);
          if (c != null && !c.hidden && c.income == income) category = c;
        }
      }
    }
    return category;
  }

  static const hints = <String, String>{
    '早餐': 'food',
    '早饭': 'food',
    '午饭': 'food',
    '午餐': 'food',
    '晚餐': 'food',
    '晚饭': 'food',
    '外卖': 'food',
    '吃饭': 'food',
    '咖啡': 'coffee',
    '奶茶': 'coffee',
    '骑车': 'train',
    '打车': 'train',
    '打了个车': 'train',
    '点外卖': 'food',
    '餐厅': 'food',
    '面馆': 'food',
    '拌面': 'food',
    '生鲜': 'daily',
    '汉堡': 'food',
    '牛肉面': 'food',
    '地铁': 'train',
    '公交': 'train',
    '交通': 'train',
    '出租车': 'train',
    '超市': 'market',
    '购物': 'market',
    '房租': 'home',
    '话费': 'phone',
    '电影': 'music',
    '工资': 'pay',
    '奖金': 'bonus',
  };
  static IntakeDraft parse(
    LedgerBook book,
    String input, {
    bool review = false,
  }) {
    var text = _SpeechIntent.prepare(input);
    text = text
        .replaceAll('我今天在', '今天在')
        .replaceAll(
          RegExp(r'嗯+|呃+|然后|就是说|(?:帮我|给我)?记(?:一笔|一下|个账)呗?|帮忙记一下|记一下|刚刚|刚才'),
          '',
        );
    text = text
        .replaceAll('昨儿个', '昨天')
        .replaceAll('昨儿', '昨天')
        .replaceAll('昨日', '昨天')
        .replaceAll('今儿', '今天')
        .replaceAll('昨晚', '昨天晚上')
        .replaceAll('昨夜', '昨天晚上')
        .replaceAll('昨早', '昨天早上')
        .replaceAll('今早', '今天早上')
        .replaceAll('今晚', '今天晚上')
        .replaceAll('前晚', '前天晚上');
    final days = RegExp('前天|昨天|今天').allMatches(text).toList();
    if (days.length > 1) throw const FormatException('请确认日期');
    final day = text.contains('前天')
        ? -2
        : text.contains('昨天')
        ? -1
        : 0;
    text = text.replaceAll(RegExp('前天|昨天|今天'), '');
    final timing = _SpeechClock.read(text);
    text = timing.rest;
    text = text
        .replaceFirst(RegExp('^我(?:呢|啊|在)?'), '')
        .replaceFirst(RegExp(r'(?:吧|啊|呢|呀|了|[。！!，,])+$'), '')
        .replaceAll(RegExp(r'帮我|记一笔|一下'), '');
    final cards = book.usable
        .where((a) => a.unit == 'CNY' && !a.type.receivableOrDebt)
        .toList();
    const aliases = {
      '招行': '招商银行',
      '工行': '工商银行',
      '建行': '建设银行',
      '农行': '农业银行',
      '中行': '中国银行',
      '交行': '交通银行',
    };
    final hits = <String>{};
    for (final a in cards) {
      final words = {
        a.name,
        if (a.name.contains('微信')) '微信',
        if (a.name.contains('支付宝')) '支付宝',
        for (final x in aliases.entries)
          if (a.name.contains(x.value) || a.name.contains(x.key)) x.key,
      };
      for (final word in words) {
        if (word.isNotEmpty && text.contains(word)) hits.add(word);
      }
    }
    final ordered = hits.toList()..sort((a, b) => b.length.compareTo(a.length));
    String? card;
    if (ordered.isNotEmpty) {
      final key = ordered.first;
      final matches = cards
          .where(
            (a) => a.name.contains(key) || a.name.contains(aliases[key] ?? key),
          )
          .toList();
      card = matches.length == 1 ? matches.single.id : '';
      text = text.replaceAll(
        RegExp('(?:使用|用|从)?${RegExp.escape(key)}(?:支付|付款|卡)?'),
        ' ',
      );
      if (ordered.any((w) => text.contains(w))) {
        throw const FormatException('请只说一个付款账户');
      }
    } else if (RegExp('银行卡|银行|信用卡|招行|工行|农行|建行|微信|支付宝|现金|储蓄卡|工资卡|卡号|(?<!订单)尾号')
        .hasMatch(text)) {
      card = '';
      text = text.replaceAll(
        RegExp('(?:从|用)?(微信|支付宝|现金|招行|工行|建行|农行|信用卡|银行卡|储蓄卡|工资卡)(支付|付款|卡)?'),
        ' ',
      );
    }
    final names = {
      ...book.merchantRules.keys,
      ...book.merchants.keys,
      ...book.shops.names,
      ...starterShopCategories.keys,
    };
    String shop = '';
    final lowerText = text.toLowerCase();
    final space = RegExp(r'\s+');
    for (final n in names) {
      if (n.length > shop.length &&
          lowerText.contains(n.toLowerCase().replaceAll(space, ''))) {
        shop = n;
      }
    }
    if (shop.isNotEmpty) {
      text = text.replaceFirst(
        RegExp(RegExp.escape(shop.replaceAll(space, '')), caseSensitive: false),
        ' ',
      );
    }
    if (shop.isEmpty) {
      for (final alt in const {
        '瑞幸': '瑞幸咖啡',
        '库迪': '库迪咖啡',
        '滴滴': '滴滴出行',
        'kfc': '肯德基',
        '麦记': '麦当劳',
        '肯德鸡': '肯德基',
        '瑞信咖啡': '瑞幸咖啡',
        'luckin': '瑞幸咖啡',
        'starbucks': '星巴克',
      }.entries) {
        if (lowerText.contains(alt.key) && names.contains(alt.value)) {
          shop = alt.value;
          text = text.replaceFirst(RegExp(alt.key, caseSensitive: false), ' ');
          break;
        }
      }
    }
    final money = _SpokenMoney.read(text);
    final income = _SpeechIntent.isIncome('$shop ${money.text}');
    final price = money.price;
    final valid = price != null;
    if (!valid && !review) {
      throw const FormatException('请确认一笔实付金额');
    }
    final several = !valid && money.count > 1;
    var suggested = several
        ? ''
        : shop.isNotEmpty
        ? shop
        : money.label;
    if (suggested.length > 60) {
      if (!review) throw const FormatException('请精简商家名称');
      suggested = '';
    }
    final category = several
        ? null
        : categoryHint(book, suggested, income: income, original: text);
    final choices = money.candidates;
    return IntakeDraft(
      amount: price ?? 0,
      transcript: review ? input : null,
      recognizedShop: shop.isNotEmpty && suggested.isNotEmpty,
      clock: timing.clock,
      approximate: timing.approximate,
      candidates: choices,
      items: !valid && choices.length == money.count
          ? _items(book, input, choices)
          : const {},
      day: day,
      title: suggested,
      note: valid && shop.isNotEmpty && !income ? money.product : '',
      account: card,
      category: category,
      income: income,
    );
  }
}

/// Scope and direction are evaluated separately from number recognition.
/// Unsupported instructions stay in the same editable retry sheet as refunds.
abstract final class _SpeechIntent {
  // These actions need a counterparty, another account or the original order.
  static final _otherFlow = RegExp(
    r'退(?:款|回|了|货|给|还|钱|到|掉|单)|返还|返款|报销|垫付|'
    r'借(?:出|款|给|了|入|贷)|还(?:款|钱|债|我|给|了|清|信用卡|贷款|房贷|车贷)|'
    r'转(?:账|帐|给|入|出|到|了|钱|款)|汇款|提现|取现|存款|充值到账|'
    r'refund|transfer|withdraw|repay|borrow',
    caseSensitive: false,
  );
  static final _unsupported = RegExp(
    r'美元|港币|港元|日元|欧元|美金|英镑|美刀|[$€£]|USD|HKD|JPY|EUR|GBP|dollars?|euros?|'
    r'[两二三四五六七八九十2-9]笔|明天|后天|上周|上个|[0-9零〇一二两三四五六七八九十](?:月|号|日)|tomorrow',
    caseSensitive: false,
  );
  static final _unpaid = RegExp(
    r'失败|撤销|取消|作废|免费|拒绝|被拒|'
    r'(?:没有?|未|待|不用|无需|不必)(?:能|能给)?(?:成功|完成|付|支付|买|扣|花|收款|到账|给|打款|转)|'
    r'(?:想|准备|打算|计划|我要)(?:买|花|支付|付)|预计|预算|报价|'
    r'failed|pending|cancelled|unpaid|not\s+paid',
    caseSensitive: false,
  );
  static final _english = RegExp(
    r'\b(day before yesterday|yesterday|today|received|earned|salary|bonus|income|paid|spent|yuan|rmb|cny)\b',
    caseSensitive: false,
  );

  static String prepare(String input) {
    if (input.trim().isEmpty || input.length > 280) {
      throw const FormatException('请说一笔收支');
    }
    final words = input.replaceAllMapped(
      _english,
      (m) => switch (m[0]!.toLowerCase()) {
        'day before yesterday' => '前天',
        'yesterday' => '昨天',
        'today' => '今天',
        'received' => '收到',
        'earned' => '赚了',
        'salary' => '工资',
        'bonus' => '奖金',
        'income' => '收入',
        'paid' || 'spent' => '付了',
        _ => '元',
      },
    );
    final text = words
        .replaceAll(RegExp(r'(?<=\d)\s+(?=\d)'), ',')
        .replaceAll(RegExp(r'\s+'), '')
        .replaceAll('，', ',');
    if (_otherFlow.hasMatch(text) || _unsupported.hasMatch(text)) {
      throw const FormatException('这笔请手动填写');
    }
    if (_unpaid.hasMatch(text) || _unpaid.hasMatch(input)) {
      throw const FormatException('请核对付款状态');
    }
    return text;
  }

  static bool isIncome(String text) {
    // Account names have already been removed. Receiving a parcel or a
    // receipt alone says nothing about receiving money.
    final cashIn = RegExp(
      r'工资(?!卡)|收入|奖金|薪水|薪资|挣了|到账|进账|赚了|收款|'
      r'收到了?\s*(?:人民币)?(?:[¥￥0-9]|[^,。]{0,9}(?:红包|货款|稿费|现金|报酬|佣金))',
    ).hasMatch(text);
    final cashOut = RegExp('支出|花了|消费|付款|支付|扣了|扣款|实付|付了|运费|邮费').hasMatch(text);
    if (cashIn && cashOut || !cashIn && !cashOut && text.contains('收到')) {
      throw const FormatException('请确认收支方向');
    }
    return cashIn;
  }
}

/// Remove non-price spans before composing amounts. Keep separators in place
/// so removing an order number or a merchant can never join two prices.
class _SpokenMoney {
  const _SpokenMoney(this.text, this.price, this.count, this.candidates);
  final String text;
  final int? price;
  final int count;
  final List<int> candidates;

  static const _digits = '0-9零〇一二两三四五六七八九十百千万';
  static final _numbers = RegExp('[$_digits]+');
  static final _quantity = RegExp(
    '[$_digits]+(?:[.点][$_digits]+)?'
    r'(?:杯|份|碗|瓶|罐|包(?!子)|箱|斤|公斤|千克|克|毫升|升|公里|千米|米|站|小时|分钟|趟|顿|盒|件|张|台|辆|个人|袋|单|个(?!月)|折|ml|kg|km|gb|tb)(?:半(?!价))?',
    caseSensitive: false,
  );
  static final _identifier = RegExp(
    '(?:订单编?号|快递单号|单号|(?:订单)?尾号|卡号|编号|手机号|验证码|取件码)(?:是|为|[:：])?[a-zA-Z0-9-]*[$_digits]+',
  );
  static final _model = RegExp(
    r'(?:iphone|ipad|mate|pixel|galaxy|(?<![a-z])[a-z]{1,3}|小米|红米|华为|荣耀|苹果|三星)\d+(?:pro|max|plus|ultra)?(?![\d.块元角毛分])',
    caseSensitive: false,
  );
  static final _pieces = RegExp(
    '(买了?|吃了?|拿了?|订了?|和|再加)[$_digits]+块'
    '(?![$_digits]|钱|半|[的给买在用]|左右|多|[早午晚][餐饭]|夜宵|宵夜|话费)(?=[\u4e00-\u9fff])',
  );
  static final _vague = RegExp(
    r'[二两三四五六七八九]{2}[十百千]|十[一二三四五六七八九]{2}|[十百千万]几|几[十百千万块元]|好几|'
    r'[-−负][¥￥]?[0-9零〇一二两三四五六七八九十百千万]|'
    r'[0-9零〇一二两三四五六七八九十百千万]+(?:块|元)?多|大概|差不多|左右|大约|约莫|不到|将近',
  );
  static final _price = RegExp(
    r'(?<![\d.])(?:'
    r'(?:(\d+)(?:块钱?|元钱?)[,、]?)?(?:(\d)[毛角]钱?(?:(\d)分?)?|(\d{1,2})分)钱?(?!钟|巾|衣|笔)'
    r'|(\d+)(?:块钱?|元钱?)(\d{1,2}|半)'
    r')(?![\d.元块角毛分])',
  );
  static final _decimal = RegExp(r'(\d+)点(\d+)');
  static final _amount = RegExp(r'\d+(?:\.\d+)?');

  static _SpokenMoney read(String input) {
    var text = input
        .replaceAll('一共', '总共')
        .replaceAll(_identifier, ' ')
        .replaceAll(_model, ' ')
        .replaceAll(_quantity, '')
        .replaceAllMapped(_pieces, (m) => m[1]!);
    var uncertain = _vague.hasMatch(text);
    text = text
        .replaceAllMapped(_numbers, (m) {
          final n = IntakeDraft._spoken(m[0]!);
          if (n == null) uncertain = true;
          return n ?? ' ';
        })
        .replaceAllMapped(_decimal, (m) => '${m[1]}.${m[2]}')
        .replaceAllMapped(_price, (m) {
          if (m[5] != null) return '${m[5]}.${m[6] == '半' ? '5' : m[6]}';
          final fen = m[4]?.padLeft(2, '0') ?? '${m[2]}${m[3] ?? '0'}';
          return '${m[1] ?? '0'}.$fen';
        });

    final matches = _amount.allMatches(text).toList();
    final amounts = matches.map((m) => parseAmount(m[0]!)).toList();
    if (uncertain ||
        amounts.isEmpty ||
        amounts.any((a) => a == null || a <= 0 || a > maxUnits)) {
      return _SpokenMoney(text, null, matches.length, const []);
    }
    final parts = [
      for (var i = 0; i < matches.length; i++)
        text
            .substring(i == 0 ? 0 : matches[i - 1].end, matches[i].start)
            .trim(),
    ];
    final selected = _select(parts);
    // A rate, voucher or remaining balance is never itself a payment.
    // A separate, explicitly stated total can still be used.
    if (_notTotal.hasMatch(text) &&
        (selected == null || !_settled.hasMatch(parts[selected]))) {
      return _SpokenMoney(text, null, matches.length, const []);
    }
    return _SpokenMoney(
      text,
      selected == null ? null : amounts[selected],
      amounts.length,
      selected == null && amounts.length > 1
          ? amounts.cast<int>().toSet().take(6).toList()
          : const [],
    );
  }

  static final _notTotal = RegExp(
    r'单价|每[^,。]{0,3}\d|各(?:花|付|收)?了?\d|半价|(?:优惠|抵扣|满减|代金)券|'
    r'(?:余额|额度|还剩|还差|剩下|尚欠)(?:还有|有|为|是)?\d',
  );
  static final _settled = RegExp(
    r'(?:实付|实际(?:花|支付|付|付款)|最后(?:付|支付|花)|只花|(?:合计|总共|总计|总价)(?:花|付|支付)?)(?:了|金额)?(?:是|为)?[:：¥￥]*$',
  );
  static final _reference = RegExp(
    r'(?:原价|标价|定价|优惠券?|省|减免|满|减|每[^0-9,。]{0,3}|各|单价|立减|折扣|余额|不是)(?:了|金额)?(?:是|为)?[:：¥￥]*$',
  );
  static final _correction = RegExp(
    r'(?:不对|说错了?|改成|改为)[,。]*(?:应该|应当)?是?[:：¥￥]*$',
  );

  // Only an explicit revision of one amount, or one settlement against
  // reference prices, can settle a conflict. A later "实付" on a separate
  // purchase must never win by position alone.
  static int? _select(List<String> parts) {
    if (parts.length == 1) {
      return _reference.hasMatch(parts.single) ? null : 0;
    }
    if (parts.length == 2 &&
        (_correction.hasMatch(parts.last) ||
            parts.first.endsWith('不是') &&
                RegExp(r'^(?:块钱?|元)?[,。]*是$').hasMatch(parts.last))) {
      return 1;
    }
    final targets = [
      for (final (i, p) in parts.indexed)
        if (_settled.hasMatch(p)) i,
    ];
    if (targets.length != 1) return null;
    final target = targets.single;
    for (var i = 0; i < parts.length; i++) {
      if (i == target || _reference.hasMatch(parts[i])) continue;
      if (i == 0 &&
          target > 1 &&
          RegExp(r'^(?:块钱?|元)?[,。]*(?:优惠|立减|省|减)').hasMatch(parts[1])) {
        continue;
      }
      return null;
    }
    return target;
  }

  // A short, explicit product can go in the editable note. Never copy a
  // transcript or an identifier into the note.
  String get product {
    final verb = RegExp('买[了的]?(?:个|杯|盒|根)?').firstMatch(text);
    if (verb == null) return '';
    // The shop or a model may sit between the verb and the item. Don't
    // backtrack into a classifier (买了杯 <shop> 12元) to invent a note.
    final tail = text
        .substring(verb.end)
        .trimLeft()
        .replaceFirst(RegExp('^的'), '');
    final item = tail
        .split(RegExp(r'[\d\s,，。¥￥]|实付|原价|优惠|花了|花费|总共|合计|支付|付了|扣了|刷卡|不对|实际'))
        .first
        .replaceFirst(RegExp('[啊呢呀吧]+\$'), '');
    return RegExp(r'^[\u4e00-\u9fffA-Za-z]{1,18}$').hasMatch(item) ? item : '';
  }

  String get label => text
      .replaceAll(
        RegExp(
          r'\s+|\d+(?:\.\d+)?|[。,.，、¥￥:：]|帮我|记一笔|花费|消费|买了杯|买了|打完折|每人|只花了?|花掉了|花了|实际付款|实际|实付|原价|优惠|标价|最后|一共|合计|支付|块钱?|元|收到了?|付款|收入|进账|支出|付了|在|到账|赚了|扣了|扣款|不对|不是|应该是|说错了?',
        ),
        '',
      )
      .replaceFirst(
        RegExp(r'^(?:买了?个?(?!菜)|那个|这个|刚|的|花了|点了?[份个]?|付了|在|呢|我)+'),
        '',
      )
      .replaceFirst(RegExp(r'(?:一共|实际|总共|合计|花|用了|元|块|钱|毛|呢|啊|吧|了|是)+$'), '');
}

/// Extract times before normalising Chinese numerals, so “十一点多”
/// cannot compete with “五十二块九”. A bare “九点五元” is still money.
class _SpeechClock {
  const _SpeechClock(this.rest, this.clock, this.approximate);
  final String rest;
  final String? clock;
  final bool approximate;
  static const _num = r'[0-9零〇一二两三四五六七八九十]+';
  static final _part = RegExp(r'凌晨|清晨|早上|上午|中午|下午|傍晚|晚上|夜里|夜间');
  static final _time = RegExp(
    '($_num)(?:[:：]([0-5][0-9])|点(?:(半|一刻|三刻|多钟?|钟|左右)|($_num)分(?!钱)|(?=[^0-9零〇一二两三四五六七八九十元块]|\$)))',
  );
  static int _read(String s) =>
      int.tryParse(s) ?? int.tryParse(IntakeDraft._spoken(s) ?? "") ?? -1;

  static _SpeechClock read(String text) {
    String? clock;
    var approximate = false;
    final period = _part.firstMatch(text)?[0];
    final result = text.replaceAllMapped(_time, (m) {
      if (clock != null) throw const FormatException('请确认时间');
      var hour = _read(m[1]!);
      final minute = m[2] != null
          ? _read(m[2]!)
          : m[4] != null
          ? _read(m[4]!)
          : switch (m[3]) {
              '半' => 30,
              '一刻' => 15,
              '三刻' => 45,
              _ => 0,
            };
      if (hour < 0 || hour > 23 || minute < 0 || minute > 59) {
        throw const FormatException('请确认时间');
      }
      if (hour >= 1 &&
          hour < 12 &&
          (const {'下午', '晚上', '夜里', '夜间', '傍晚'}.contains(period) ||
              period == '中午' && hour < 6)) {
        hour += 12;
      }
      if (hour == 12 && period == '凌晨') hour = 0;
      approximate = const {'多', '多钟', '左右'}.contains(m[3]);
      clock =
          '${hour.toString().padLeft(2, "0")}:${minute.toString().padLeft(2, "0")}';
      return ' ';
    });
    return _SpeechClock(
      result.replaceAll(_part, '').replaceAll('呢', '').trim(),
      clock,
      approximate,
    );
  }
}
