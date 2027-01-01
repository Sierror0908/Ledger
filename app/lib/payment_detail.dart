import 'dart:convert';

import 'package:crypto/crypto.dart' show sha256;

import 'book.dart';

/// User-selected screenshots only. Keep the original settled-detail rules
/// for refunds and order matching. Other images go through the same local
/// parser and manual review as the ordinary screenshot editor.
abstract final class PaymentDetail {
  static final _blocked = RegExp(
    '筛选交易|查找交易|收支统计|账单列表|按住说话|聊天记录|公众号|服务号|https?://|'
    '密码|验证码|确认付款|立即付款|立即支付|待支付|待付款|处理中|支付中|申请中|未完成|未成功|'
    '交易关闭|已关闭|取消|撤销|失败|退款中|未支付|未付款|尚未到账|待对方|'
    '待收款|等待对方|待确认|未收款|退回|撤回|收款成功|收款码|二维码收款|'
    '已存入零钱|收到转账|转入|红包|还款|代付|转给我|充值|提现|手续费|'
    r'外币|汇率|美元|港币|港元|日元|欧元|英镑|韩元|[€£$₩]|USD|HKD|JPY|EUR|GBP|KRW',
    caseSensitive: false,
  );
  static final _signed = RegExp(
    r'^(支出|收入|[+-]):?¥?((?:\d{1,3}(?:,\d{3})+|\d{1,8})(?:\.\d{1,2})?)元?$',
  );
  static final _time = RegExp(
    r'^(20\d\d)[年./-](\d{1,2})[月./-](\d{1,2})日?\s*(\d{1,2}):(\d{2})(?::(\d{2}))?$',
  );
  static final _shopNoise = RegExp(
    r'[\x00-\x1f¥<>@:/\\]|\d{5,}|单号|订单|金额|方式|支付|付款|交易|账单|退款|银行卡|储蓄卡|信用卡|零钱|余额|当前状态|完成|成功|更多|帮助|优惠|折扣|广告|返回',
  );
  static String _digest(String value) =>
      sha256.convert(utf8.encode(value)).toString().substring(0, 32);

  static final _wx = RegExp(
    '微信支付|微信转账|微信账单|财付通|零钱通|(?:付款|支付)方式[:：]?零钱|交易单号[:：]?4200',
  );
  static final _ali = RegExp('支付宝|花呗|余额宝|蚂蚁金服');
  static final _transfer = RegExp('转账|转帐|转入|转出|转给|提现|充值|汇款');
  static final _refund = RegExp('退款|退回|退还|已退|退钱|撤销|冲正|原路返还');
  static final _unsettled = RegExp(
    '验证码|密码|按住说话|聊天记录|确认付款|立即付款|立即支付|待支付|待付款|支付中|付款中|处理中|'
    '未支付|未付款|未完成|未成功|已取消|取消支付|失败|已关闭|交易关闭|待对方|等待对方|待收款|待确认|未收款|未到账|尚未到账|撤回|还款',
  );
  static final _orderNumber = RegExp(
    r'(?:^|\n)(?:微信支付订单号|支付宝交易号|交易单号)[:：]?\s*(\d{16,36})(?=\s|$)',
  );

  static String _platform(String compact) {
    final wx = _wx.hasMatch(compact), ali = _ali.hasMatch(compact);
    if (wx == ali) return '';
    return wx ? 'wx' : 'ali';
  }

  static List<PaymentReceipt> supplement(
    LedgerBook book,
    String text, {
    required String Function() nonce,
  }) {
    final compact = text.replaceAll(RegExp(r'\s+'), '');
    final source = _platform(compact);
    final exact = parse(source, text, id: nonce());
    if (exact != null) return [exact];

    final rows = <PaymentReceipt>[];
    for (final hit in ReceiptScan.blocks(book, text, partial: true)) {
      final block = hit.text.replaceAll(RegExp(r'\s+'), '');
      if (_refund.hasMatch(block) || _unsettled.hasMatch(block)) continue;
      final channel = source.isEmpty ? _platform(block) : source;
      final transfer = hit.scan.transfer;
      final scan = transfer ? hit.scan.withTitle(book, '') : hit.scan;
      final draft = scan.draft;
      final order = _orderNumber.allMatches(hit.text).toList();
      final day = dateAt(draft.day);
      final time = draft.clock == null
          ? day
          : day.add(Duration(minutes: ReceiptMatch.minute(draft.clock!)));
      rows.add(
        PaymentReceipt(
          nonce(),
          channel,
          time,
          draft.title,
          draft.amount,
          false,
          '',
          detail: true,
          outgoing: transfer && !draft.income,
          orderId: channel.isNotEmpty && order.length == 1
              ? _digest('$channel|${order.single[1]}')
              : '',
          scan: scan,
        ),
      );
    }
    if (rows.isEmpty &&
        !_refund.hasMatch(compact) &&
        !_unsettled.hasMatch(compact)) {
      rows.add(
        PaymentReceipt(
          nonce(),
          source,
          today,
          '',
          0,
          false,
          '',
          detail: true,
          outgoing:
              _transfer.hasMatch(compact) &&
              !RegExp('转入|转给我|已存入零钱|收到转账').hasMatch(compact),
        ),
      );
    }
    return rows;
  }

  static PaymentReceipt? parse(
    String source,
    String text, {
    required String id,
  }) {
    if (!const {'wx', 'ali'}.contains(source) || text.length > 8192) {
      return null;
    }
    final lines = const LineSplitter()
        .convert(text)
        .map(
          (s) => s
              .trim()
              .replaceAll('：', ':')
              .replaceAll('￥', '¥')
              .replaceAll('，', ',')
              .replaceAll('．', '.')
              .replaceAll(RegExp('[−－]'), '-')
              .replaceAll('＋', '+'),
        )
        .where((s) => s.isNotEmpty)
        .toList();
    if (lines.length > 100 || lines.any((s) => s.length > 240)) return null;
    final fields = lines.map((s) => s.replaceAll(RegExp(r'\s+'), '')).toList();
    final joined = fields.join();
    if (_blocked.hasMatch(joined) ||
        source == 'wx' && joined.contains('支付宝') ||
        source == 'ali' && joined.contains('微信支付')) {
      return null;
    }
    final titles = RegExp('账单详情|交易详情|退款详情').allMatches(joined).length;
    if (titles > 1 ||
        titles == 0 &&
            !(source == 'wx' &&
                joined.contains('当前状态') &&
                joined.contains('交易单号'))) {
      return null;
    }

    String field(String keys) {
      final pattern = RegExp('^(?:$keys):?');
      for (final (i, line) in lines.indexed) {
        if (!pattern.hasMatch(line)) continue;
        final value = line.replaceFirst(pattern, '').trim();
        return value.isEmpty ? lines.elementAtOrNull(i + 1) ?? '' : value;
      }
      return '';
    }

    final refund = RegExp('退款成功|退款到账|已退款|已全额退款').hasMatch(joined);
    final transfer = RegExp('转账|转出|转给').hasMatch(joined);
    if (refund && transfer) return null;
    if (!refund && RegExp('退款状态|已退|部分退款|退款单号|申请退款中').hasMatch(joined)) {
      return null;
    }
    if (transfer && !RegExp('转账成功|转出成功|对方已收款').hasMatch(joined)) return null;
    if (!refund &&
        !transfer &&
        (!RegExp('支付成功|付款成功|交易成功|已支付').hasMatch(joined) ||
            !RegExp('付款方式|支付方式|交易单号|支付宝交易号|收款方全称').hasMatch(joined))) {
      return null;
    }

    int anchor = -1;
    int? fen;
    for (final (i, line) in fields.indexed) {
      final m = _signed.firstMatch(line);
      if (m == null) continue;
      final spoken = m[1] == '收入' || m[1] == '支出';
      if (anchor != -1 ||
          refund != (m[1] == '+' || m[1] == '收入') ||
          (spoken
              ? !line.endsWith('元')
              : !RegExp(r'\.\d{2}$').hasMatch(m[2]!))) {
        return null;
      }
      anchor = i;
      fen = parseAmount(m[2]!.replaceAll(',', ''));
    }
    if (fen == null || fen <= 0 || fen > maxUnits) return null;

    // Creation time is not payment time. The refund must have its own date.
    final date = field(refund ? '退款时间|到账时间' : '支付时间|付款时间|转账时间');
    final m = _time.firstMatch(!refund && date.isEmpty ? field('交易时间') : date);
    if (m == null) return null;
    final parts = [for (var i = 1; i <= 6; i++) int.parse(m[i] ?? '0')];
    final time = DateTime(
      parts[0],
      parts[1],
      parts[2],
      parts[3],
      parts[4],
      parts[5],
    );
    if (time.month != parts[1] ||
        time.day != parts[2] ||
        time.hour != parts[3] ||
        time.minute != parts[4] ||
        time.second != parts[5] ||
        dayOffset(time) > 0 ||
        dayOffset(time) < -5 * 366) {
      return null;
    }

    // Header above the signed amount is usually the storefront name.
    // Never retain a transfer recipient or a payment method / account number.
    String clean(String s) {
      final name = s.replaceFirst(RegExp(r'[>〉›》]+$'), '').trim();
      if (name.length < 2 ||
          name.length > 40 ||
          _shopNoise.hasMatch(name) ||
          !RegExp(r'[A-Za-z\u3400-\u9fff]').hasMatch(name)) {
        return '';
      }
      return name;
    }

    String merchant = '';
    if (!transfer) {
      if (anchor > 0) merchant = clean(lines[anchor - 1]);
      if (merchant.isEmpty) {
        merchant = clean(field('商户全称|商户名称|商家名称|收款方全称|收款方|交易对象'));
      }
    }
    final number = field('微信支付订单号|支付宝交易号|交易单号');
    final order = RegExp(r'^\d{16,36}$').hasMatch(number)
        ? _digest('$source|$number')
        : '';
    final refundNo = field('退款单号|退款订单号');
    final refundOrder = RegExp(r'^\d{16,36}$').hasMatch(refundNo)
        ? _digest('$source|refund|$refundNo')
        : '';
    // A purchase can have several partial refunds. A purchase ID or an
    // image nonce alone cannot distinguish a replay from a new credit.
    if (refund && refundOrder.isEmpty) return null;
    return PaymentReceipt(
      id,
      source,
      time,
      merchant,
      fen,
      false,
      '',
      detail: true,
      outgoing: transfer,
      refund: refund,
      orderId: refund ? refundOrder : order,
      purchaseOrder: refund ? order : '',
    );
  }
}
