part of 'main.dart';

extension _PaymentTools on _OverviewState {
  Future<void> _pickPaymentDetails(BuildContext page) async {
    final p = payments, origin = book;
    final scope = _paymentScope;
    final epoch = privacyEpoch.value;
    bool active() =>
        mounted &&
        page.mounted &&
        identical(origin, book) &&
        _paymentsAllowed &&
        scope == _paymentScope &&
        epoch == privacyEpoch.value &&
        !hidden &&
        !diskIssue;
    if (!active() || p.picking || p.busy) return;
    final en = page.english;
    p.busy = p.picking = true;
    p.update();
    final drafts = <PaymentReceipt>[];
    var refund = false, unsettled = false;
    try {
      final images = await device.invokeListMethod<String>('pickReceipts');
      if (!active() || images == null || images.isEmpty) return;
      if (images.length > 12) throw PlatformException(code: 'receipt-limit');
      for (final text in images) {
        if (!active()) return;
        final rows = PaymentDetail.supplement(
          book,
          text,
          nonce: _Payments.nonce,
        );
        if (rows.isEmpty) {
          if (text.contains('退')) {
            refund = true;
          } else {
            unsettled = true;
          }
        }
        drafts.addAll(rows);
        if (images.length > 1) await WidgetsBinding.instance.endOfFrame;
      }
    } on Exception catch (e) {
      if (!active()) return;
      if (e is PlatformException && e.code == 'receipt-limit') {
        notice(en ? 'Choose up to 12 images.' : '一次最多选择 12 张');
        return;
      }
      // A failed read still offers manual entry, alongside earlier results.
      drafts.addAll(PaymentDetail.supplement(book, '', nonce: _Payments.nonce));
    } finally {
      if (active() && drafts.isNotEmpty) p.rows = [...drafts, ...p.rows];
      p.picking = p.busy = false;
      if (mounted) {
        p.update();
        await refreshPayments(force: true);
      }
    }
    try {
      if (!active()) return;
      if (refund) {
        notice(
          en
              ? 'Check the refund ID and date, or open the purchase.'
              : '请核对退款单号和日期，或在原消费中登记',
        );
      } else if (unsettled) {
        notice(en ? 'Unconfirmed payments skipped.' : '未确认完成的交易已跳过');
      }
      if (drafts.isEmpty) return;
      if (drafts.every((r) => r.processed(book))) {
        notice(en ? 'Already reviewed.' : '这些账单已处理');
        return;
      }
      // Native read failures have an inline retry in this same inbox.
      await _openPaymentInbox();
    } finally {
      // No native queue or cleanup service receives these drafts. Discard
      // edits too, even if a failed queue refresh couldn't prune them.
      if (mounted && identical(origin, book) && drafts.isNotEmpty) {
        final ids = drafts.map((r) => r.id).toSet();
        p.rows.removeWhere((r) => ids.contains(r.id));
        p.edits.removeWhere((id, _) => ids.contains(id));
        p.cards.removeWhere((id, _) => ids.contains(id));
        p.purchases.removeWhere((id, _) => ids.contains(id));
        p.choices.removeWhere((id, _) => ids.contains(id));
        p.update();
        await refreshPayments(force: true);
      }
    }
  }

  Widget _partialPaymentCard(BuildContext ctx, PaymentReceipt row) {
    final p = payments, origin = book;
    final value = p.selected(row);
    final id = row.id, en = ctx.english;
    final scan = row.scan;
    final seed = value.staged ?? _ScanRow.seed(book, scan?.draft);
    final corrected = value.staged != null;
    final blocked = value.postedOrder(book) || row.processed(book);
    final available = !p.busy && !diskIssue;
    // A statement usually prints only month/day. Show the proposed year in
    // the row so it can be accepted here or changed in the regular editor.
    final complete =
        scan != null &&
        scan.hasDate &&
        scan.hasTime &&
        seed.raw > 0 &&
        !scan.transfer &&
        !scan.uncertainFlow &&
        scan.warning == null;
    // A redacted merchant can use its known channel as a neutral title.
    // Do not learn a merchant rule or bind the channel's card from this.
    final entry = complete && seed.title.isEmpty && row.source.isNotEmpty
        ? seed.copy(title: row.platform)
        : seed;
    final needsEdit =
        row.outgoing || !corrected && (!complete || entry.title.isEmpty);
    final epoch = privacyEpoch.value;
    bool current() =>
        mounted &&
        ctx.mounted &&
        identical(origin, book) &&
        _paymentsAllowed &&
        !hidden &&
        !diskIssue &&
        epoch == privacyEpoch.value &&
        p.rows.any((r) => r.id == id);

    void stage(Entry revised) {
      if (!current()) return;
      try {
        p.edits[id] = row.reviewedImage(revised);
        p.update();
      } on FormatException {
        notice(en ? 'Use a CNY account.' : '请选择人民币账户');
      }
    }

    Future<void> correct() async {
      if (!current() || p.busy) return;
      if (row.outgoing) {
        final amount = value.fen > 0
            ? value.fen
            : await amountPanel(en ? 'Amount sent' : '转出金额');
        if (amount == null || amount <= 0 || !current()) return;
        final date = await chooseDay(
          entry.day,
          entry.time,
          title: en ? 'Transfer time' : '转出时间',
        );
        if (date == null || !current()) return;
        final time = dateAt(date.$1)
            .add(Duration(minutes: ReceiptMatch.minute(date.$2)));
        if (date.$1 > 0) {
          notice(en ? 'Check the date.' : '请核对转出日期');
          return;
        }
        p.edits[id] = value.confirmedOutgoing(time, amount);
        p.update();
        return;
      }
      if (entry.categoryId.isEmpty) {
        notice(en ? 'Add a category first.' : '请先添加分类');
        return;
      }
      await edit(
        suggestion: corrected || scan != null ? entry : null,
        date: entry.day,
        source: entry.account,
        captureTime: entry.time,
        recognition: corrected ? null : scan?.draft,
        canCommit: current,
        onStaged: stage,
      );
    }

    final incoming = !corrected && scan?.transfer == true && entry.income;
    final title = row.outgoing
        ? (en ? 'Transfer' : '转账')
        : incoming
        ? (en ? 'Incoming transfer' : '转入待核对')
        : entry.title.isNotEmpty
        ? entry.title
        : scan == null
        ? (en ? 'Unreadable image' : '未识别到交易')
        : en
        ? 'Add merchant'
        : '补充商家';
    final direction =
        row.outgoing || !corrected && !incoming && scan?.uncertainFlow == true
        ? ''
        : entry.income
        ? '+'
        : '−';
    final date = dateAt(entry.day);
    final inferred = !corrected && scan?.inferredYear == true;
    final amber = ctx.dark ? const Color(0xffffce85) : const Color(0xff78420b);
    final detailStyle = type(15, color: ctx.secondary);
    final when = [
      if (corrected || scan?.hasDate == true)
        if (en)
          ctx.ticketDate(date)
        else if (date.year != today.year && !inferred)
          stamp(date)
        else
          shortDate(date),
      if (corrected || scan?.hasTime == true) entry.time,
    ].join(' ');
    final details = <Widget>[
      if (inferred)
        Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: '${date.year}? ',
                style: type(15, color: amber, weight: semibold),
              ),
              TextSpan(text: when),
            ],
          ),
          style: detailStyle,
          semanticsLabel: en
              ? 'Check the inferred year ${date.year}, $when'
              : '推定年份为 ${date.year} 年，待确认，$when',
        )
      else if (when.isNotEmpty)
        Text(when, style: detailStyle),
      if (!row.outgoing && entry.account.isNotEmpty)
        Text(book.nameOf(entry.account), style: detailStyle)
      else if (row.source.isNotEmpty && title != row.platform)
        Text(ctx.uiLabel(row.platform), style: detailStyle),
    ];
    String? issue() {
      if (blocked) return en ? 'Order already recorded' : '同一订单已记入';
      if (row.outgoing) return en ? 'Check settlement first' : '请确认已转出并到账';
      if (value.possibleDuplicate(book)) {
        return en ? 'Possible duplicate' : '疑似重复';
      }
      if (scan == null || corrected) return null;
      if (entry.raw <= 0) return en ? 'Check amount' : '核对金额';
      if (!scan.hasDate || !scan.hasTime) {
        if (!scan.hasDate && !scan.hasTime) {
          return en ? 'Missing date and time' : '缺日期和时间';
        }
        return !scan.hasDate
            ? (en ? 'Missing date' : '缺日期')
            : (en ? 'Missing time' : '缺时间');
      }
      if (incoming) return en ? 'Check transfer type' : '请核对是否为收入';
      if (scan.warning != null) return en ? 'Check details' : scan.warning;
      return null;
    }

    final warning = issue();
    return KeyedSubtree(
      key: Key('review-$id'),
      child: _Section([
        _PaymentAmountRow(
          title,
          entry.raw == 0 ? '—' : '$direction${cash(entry.raw, entry.unit)}',
          available && !blocked ? correct : null,
          key: Key('supplement-edit-$id'),
        ),
        if (details.isNotEmpty)
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: available && !blocked ? correct : null,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Wrap(spacing: 12, runSpacing: 4, children: details),
            ),
          ),
        if (warning != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(
              warning,
              style: type(16, weight: semibold, color: amber),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
          child: Wrap(
            alignment: WrapAlignment.end,
            spacing: 10,
            runSpacing: 6,
            children: [
              _Button(
                '忽略',
                available ? () => reviewPayment(row, false) : null,
                key: Key('ignore-$id'),
              ),
              if (!blocked)
                _Button(
                  row.outgoing
                      ? (en ? 'Review outgoing' : '核对转出')
                      : scan == null && !corrected
                      ? (en ? 'Enter manually' : '手动补记')
                      : needsEdit
                      ? (en ? 'Edit details' : '补全信息')
                      : (en ? 'Confirm' : '确认记入'),
                  !available
                      ? null
                      : needsEdit
                      ? correct
                      : () {
                          if (value.staged == null) stage(entry);
                          if (p.edits[id]?.staged != null) {
                            unawaited(reviewPayment(row, true));
                          }
                        },
                  primary: true,
                  key: Key('confirm-$id'),
                ),
            ],
          ),
        ),
      ]),
    );
  }

  Future<Entry?> _refundPurchase(PaymentReceipt row) {
    final eligible = row.purchases(book).toList();
    return serviceSheet<Entry>(
      (ctx) => watchPrivacy(
        (ctx) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              ctx.english ? 'Original purchase' : '原消费',
              style: type(19, weight: strong),
            ),
            if (hidden || eligible.isEmpty)
              Padding(
                padding: const EdgeInsets.all(22),
                child: Text(
                  hidden
                      ? ctx.uiLabel('金额已隐藏')
                      : ctx.english
                      ? 'No eligible purchase for this refund.'
                      : '没有符合金额和日期的可退消费',
                ),
              )
            else
              SizedBox(
                height: MediaQuery.sizeOf(ctx).height * .5,
                child: ListView.builder(
                  primary: false,
                  itemCount: eligible.length,
                  itemBuilder: (ctx, i) {
                    final item = eligible[i];
                    return _ServiceRow(
                      item.title,
                      () => Navigator.pop(ctx, item),
                      detail:
                          '${stamp(dateAt(item.day))} ${item.time} · ${_refundAccount(ctx, item.account)}',
                      value: visibleCash(item.raw, item.unit),
                      key: Key('refund-purchase-${item.id}'),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }

  String _englishPaymentReason(String reason) => switch (reason) {
    '请选择到账账户' => 'Choose the account credited.',
    '请选择原消费' => 'Choose the original purchase.',
    '同一订单已记入，请核对原单' => 'Order already posted. Check the original entry.',
    '请重选付款账户' => 'Choose another payment account.',
    '同一订单的金额不同' => 'Conflicting amounts for one order.',
    '可能是同一笔转出，请核对两次识别结果' || '可能是同一笔转出，请核对' => 'Check for a duplicate transfer.',
    '转出待核对，尚未入账' => 'Review this transfer before posting.',
    '选择原消费，按实际到账账户冲减支出' =>
      'Select the original purchase and the account credited.',
    '可能是本期扣款' => 'This may be a scheduled charge.',
    '其他来源也有同额付款，请核对' => 'Check for the same payment in another app.',
    '未绑定付款账户' => 'No linked payment account.',
    '请核对支付日期' => 'Check the payment date.',
    '请确认支出分类' => 'Review the expense category.',
    '请核对商家和金额' || '请核对商家' => 'Check the merchant and amount.',
    _ => 'Possibly recorded already. Review before posting.',
  };
}
