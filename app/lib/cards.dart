part of 'main.dart';

const _finishes = [
  (0xffc85960, 0xff762039, 0xffffc2a4),
  (0xff33957d, 0xff104d54, 0xffa0f1cf),
  (0xff567bc2, 0xff273862, 0xff88d9f0),
  (0xff52535b, 0xff18191f, 0xfff7f3ee),
  (0xff9072b5, 0xff4d3968, 0xfffee2ff),
  (0xff936140, 0xff513220, 0xffffdb93),
  (0xff287d9f, 0xff14396d, 0xff56dbd6),
  (0xffaf5a82, 0xff632f55, 0xffffc9cb),
];
const _bankIcons = [
  Icons.account_balance_rounded,
  Icons.account_balance_wallet_rounded,
  Icons.directions_transit_rounded,
  Icons.credit_card_rounded,
  Icons.savings_rounded,
  Icons.payments_rounded,
  Icons.storefront_rounded,
  Icons.work_rounded,
  Icons.phone_iphone_rounded,
  Icons.diamond_outlined,
  Icons.flight_rounded,
  Icons.bubble_chart_rounded,
  Icons.shopping_bag_rounded,
  Icons.home_rounded,
  Icons.coffee_rounded,
  Icons.landscape_rounded,
];

extension _CardManagement on _OverviewState {
  Future<String?> selectCurrency({String? current, bool base = false}) =>
      choice(
        '选择币种',
        currencies.entries
            .where((e) => !base || !coinIds.containsKey(e.key))
            .map((e) => (e.key, '${e.key}   ${e.value}')),
        current: current,
      );

  Future<bool> quote(String code) async {
    if (code == 'CNY') return true;
    final rate = LedgerRate(book, code, relativeTo: 'CNY');
    final result = await input(
      '手动报价 · $code',
      initial: rate.display(exact: true),
      note: '每 1 $code 折合多少人民币',
      hint: '人民币',
      numeric: true,
      max: 18,
      check: (s) => rate.parse(s) == null ? '请输入有效报价，最多六位小数' : null,
    );
    if (result == null || !mounted || !identical(rate.book, book)) return false;
    var saved = false;
    change(() => saved = rate.replace(result, DateTime.now()));
    if (!saved) notice('报价已变化或折合金额超出范围，请核对后重试');
    return saved;
  }

  Future<void> selectBase() async {
    if (classic) {
      await _chooseBase();
      return;
    }
    final code = await selectCurrency(current: book.base, base: true);
    if (code == null || !mounted) return;
    if (book.rate(code) == null && !await quote(code)) return;
    if (!mounted) return;
    if (!book.canValue(reporting: code)) {
      notice('按此币种折算会超出金额范围');
      return;
    }
    mutate(() => book.base = code);
  }

  bool _validBalance(Account proposed, Account? old, {int? balance}) =>
      (old == null || book.accounts.contains(old)) &&
      book.canValue(proposed: proposed, balanceAfter: balance);

  Future<Account?> editAccount({
    Account? old,
    AccountType? preset,
    String initialCurrency = "CNY",
  }) async {
    if (classic) {
      return createPass(
        old: old,
        preset: preset,
        initialCurrency: initialCurrency,
      );
    }
    String name = old?.name ?? '',
        number = old?.tail ?? '',
        note = old?.note ?? '';
    int color = old?.style ?? book.accounts.length % _finishes.length,
        icon = old?.icon ?? 0,
        amount = old?.opening ?? 0,
        dueDay = old?.dueDay ?? 0,
        ceiling = old?.limit ?? 0;
    String unit = old?.unit ?? initialCurrency;
    bool track = old?.track ?? true, include = old?.included ?? true;
    AccountType kind = old?.type ?? preset ?? AccountType.bank;
    String? error;
    final result = await panel<Account>(
      old == null ? '添加账户' : '编辑账户',
      (ctx) => StatefulBuilder(
        builder: (ctx, refresh) {
          final temp = Account(
            old?.id ?? '',
            book.accountLabel(name, kind, number, editing: old) ?? name,
            amount,
            type: kind,
            unit: unit,
            style: color,
            icon: icon,
            tail: number,
            track: track,
            included: include,
            note: note,
            limit: ceiling,
            dueDay: dueDay,
            origin: old?.origin ?? '',
            principal: old?.principal ?? 0,
          );
          final design = _AccountDesign(temp);
          void update(VoidCallback fn) {
            if (ctx.mounted) {
              refresh(() {
                error = null;
                fn();
              });
            }
          }

          return Column(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: CustomPaint(
                  painter: _CardFinish(design, color % 3),
                  child: Container(
                    height: 152,
                    padding: const EdgeInsets.all(17),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(design.symbol, size: 25, color: Colors.white),
                            const SizedBox(width: 9),
                            Expanded(
                              child: fitText(
                                name.isEmpty ? '账户名称' : temp.name,
                                type(18, color: Colors.white, weight: strong),
                                alignment: Alignment.centerLeft,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: fitText(
                                temp.subtitle,
                                type(12, color: Colors.white),
                              ),
                            ),
                          ],
                        ),
                        const Spacer(),
                        Text(
                          track
                              ? old == null
                                    ? '初始余额'
                                    : '当前余额'
                              : '不跟踪余额',
                          style: type(12, color: Colors.white70),
                        ),
                        const SizedBox(height: 6),
                        fitText(
                          hidden || !track
                              ? '••••'
                              : cash(
                                  old == null ? amount : book.balance(old.id),
                                  unit,
                                ),
                          type(28, weight: strong, color: Colors.white),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 13),
              _Input(
                '账户名称',
                (s) => update(() => name = s),
                initial: name,
                max: 32,
                key: const Key('card-name'),
              ),
              const SizedBox(height: 10),
              _Input(
                '尾号（选填）',
                (s) => update(() => number = s),
                initial: number,
                max: 4,
                numeric: true,
              ),
              const SizedBox(height: 15),
              Row(
                children: [
                  for (int i = 0; i < _finishes.length; i++)
                    Expanded(
                      child: GestureDetector(
                        onTap: () => update(() => color = i),
                        behavior: HitTestBehavior.opaque,
                        child: Center(
                          child: Container(
                            width: 29,
                            height: 29,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              gradient: LinearGradient(
                                colors: [
                                  Color(_finishes[i].$1),
                                  Color(_finishes[i].$2),
                                ],
                              ),
                            ),
                            child: i == color
                                ? const Icon(
                                    Icons.check_rounded,
                                    size: 17,
                                    color: Colors.white,
                                  )
                                : null,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              _Section([
                _Option('类型', () async {
                  final t = await choice(
                    '账户类型',
                    AccountType.values.map((k) => (k, k.label)),
                    current: kind,
                  );
                  if (t != null) {
                    update(() {
                      kind = t;
                      if (old == null) {
                        amount = kind.debtLike ? -amount.abs() : amount.abs();
                        icon = kind.debtLike
                            ? 3
                            : kind == AccountType.transit
                            ? 2
                            : kind == AccountType.bank
                            ? 0
                            : 1;
                      }
                    });
                  }
                }, value: kind.label),
                _Option('图标', () async {
                  final n = await panel<int>(
                    '账户图标',
                    (c) => Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (int i = 0; i < _bankIcons.length; i++)
                          ActionIcon(
                            _bankIcons[i],
                            '图标 ${i + 1}',
                            () => Navigator.pop(c, i),
                            fill: i == icon
                                ? c.accent.withValues(alpha: .14)
                                : c.surface,
                          ),
                      ],
                    ),
                  );
                  if (n != null) update(() => icon = n);
                }, leading: Icon(design.symbol, size: 20, color: design.top)),
                _Option(
                  '币种',
                  old == null
                      ? () async {
                          final code = await selectCurrency(current: unit);
                          if (code != null && code != unit) {
                            update(() {
                              unit = code;
                              amount = ceiling = 0;
                            });
                          }
                        }
                      : null,
                  value: unit,
                ),
                if (unit != 'CNY')
                  _Option(
                    '人民币报价',
                    () async {
                      await quote(unit);
                      update(() {});
                    },
                    value: book.rate(unit) == null
                        ? '待设置'
                        : rawUnits(book.rate(unit)!, 6),
                  ),
                if (track && old == null)
                  _Option(
                    kind.debtLike
                        ? '当前欠款'
                        : kind.claim
                        ? '应收金额'
                        : '初始余额',
                    () async {
                      final n = await amountPanel(
                        kind.debtLike
                            ? '当前欠款'
                            : kind.claim
                            ? '应收金额'
                            : '初始余额',
                        unit: unit,
                        initial: amount.abs(),
                        signed: !kind.debtLike && !kind.claim,
                      );
                      if (n != null) {
                        update(() => amount = kind.debtLike ? -n : n);
                      }
                    },
                    value: hidden ? '••••' : cash(amount.abs(), unit),
                    key: const Key('card-opening'),
                  ),
                if (kind.debtLike) ...[
                  _Option(
                    '信用额度',
                    () async {
                      final n = await amountPanel(
                        '信用额度',
                        unit: unit,
                        initial: ceiling,
                      );
                      if (n != null) update(() => ceiling = n);
                    },
                    value: hidden
                        ? '••••'
                        : ceiling == 0
                        ? '未设置'
                        : cash(ceiling, unit),
                  ),
                  _Option('还款日', () async {
                    final v = await panel<int>(
                      '每月还款日',
                      (ctx) => Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _MonthDays(
                            (day) => _DateNumber(
                              day,
                              selected: dueDay == day,
                              onPick: () => Navigator.pop(ctx, day),
                              key: Key('due-day-$day'),
                            ),
                          ),
                          _MenuItem(
                            '未设置',
                            () => Navigator.pop(ctx, 0),
                            selected: dueDay == 0,
                          ),
                        ],
                      ),
                    );
                    if (v != null) update(() => dueDay = v);
                  }, value: dueDay == 0 ? '未设置' : '每月 $dueDay 日'),
                ],
                _Option(
                  '跟踪余额',
                  () => update(() => track = !track),
                  flag: track,
                ),
                if (track)
                  _Option(
                    '计入净资产',
                    () => update(() => include = !include),
                    flag: include,
                  ),
              ]),
              _Input('备注（选填）', (v) => note = v, initial: note, max: 300),
              const SizedBox(height: 14),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text(error!, style: type(14, color: ctx.accent)),
                ),
              _Button(
                '保存',
                () {
                  name = name.trim();
                  number = number.trim();
                  final label = book.accountLabel(
                    name,
                    kind,
                    number,
                    editing: old,
                  );
                  if (label == null) {
                    refresh(() => error = name.isEmpty ? '请填写账户名称' : '账户名称已存在');
                    return;
                  }
                  if (number.isNotEmpty &&
                      !RegExp(r'^\d{4}$').hasMatch(number)) {
                    refresh(() => error = '尾号填四位数字或留空');
                    return;
                  }
                  Navigator.pop(
                    ctx,
                    Account(
                      old?.id ?? book.newId('a'),
                      label,
                      amount,
                      exactOpening: old?.unit == unit && old?.opening == amount
                          ? old?.exactOpening
                          : null,
                      type: kind,
                      unit: unit,
                      style: color,
                      icon: icon,
                      tail: number,
                      track: track,
                      included: include,
                      archived: old?.archived ?? false,
                      note: note.trim(),
                      limit: ceiling,
                      dueDay: dueDay,
                      origin: old?.origin ?? '',
                      principal: old?.principal ?? 0,
                      emblem: old?.emblem ?? '',
                      cardImage: old?.cardImage ?? '',
                      bank: old?.bank,
                      network: old?.network ?? CardNetwork.none,
                    ),
                  );
                },
                primary: true,
                fill: true,
                key: const Key('card-save'),
              ),
            ],
          );
        },
      ),
    );
    if (result == null || !mounted) return null;
    if (!_validBalance(result, old)) {
      notice('账户余额超出可折算范围');
      return null;
    }
    mutate(() {
      if (old == null) {
        book.accounts.add(result);
      } else {
        book.accounts[book.accounts.indexWhere((a) => a.id == old.id)] = result;
      }
    });
    return result;
  }

  Future<void> accountActions(Account a) async {
    final action = await panel<int>(
      a.name,
      (ctx) => Column(
        children: [
          _Section([
            _Option(
              '编辑账户',
              () => Navigator.pop(ctx, 0),
              key: const Key('account-edit-details'),
              icon: Icons.edit_outlined,
            ),
            if (a.track)
              _Option(
                '校正余额',
                () => Navigator.pop(ctx, 1),
                value: hidden || classic && covered(a)
                    ? '••••'
                    : cash(book.balance(a.id), a.unit),
                icon: Icons.tune_rounded,
              ),
            if (!a.archived)
              _Option(
                '转账',
                () => Navigator.pop(ctx, 2),
                icon: Icons.swap_horiz_rounded,
              ),
            _Option(
              '账户流水',
              () => Navigator.pop(ctx, 3),
              icon: Icons.receipt_long_outlined,
            ),
            _Option(
              a.archived ? '恢复账户' : '归档账户',
              () => Navigator.pop(ctx, 4),
              icon: Icons.archive_outlined,
            ),
            if (!book.hasLinks(a.id))
              _Option(
                '删除账户',
                () => Navigator.pop(ctx, 5),
                icon: Icons.delete_outline_rounded,
                danger: true,
              ),
          ], note: '归档保留历史和净资产设置'),
        ],
      ),
    );
    if (action == null || !mounted) return;
    switch (action) {
      case 0:
        await editAccount(old: a);
      case 1:
        if (classic) return adjustCard(a);
        final value = await amountPanel(
          '校正余额',
          unit: a.unit,
          initial: book.balance(a.id),
          signed: true,
          note: '不计入收支',
        );
        if (value == null || !mounted) return;
        Entry? e;
        change(() => e = book.correct(a.id, value));
        if (e != null) {
          notice('余额已校正', undo: () => change(() => book.remove(e!)));
        }
      case 2:
        await edit(startFlow: Flow.transfer, source: a.id);
      case 3:
        await browse(a.name, book.all.where((e) => e.involves(a.id)).toList());
      case 4:
        if (!a.archived &&
            book.plans.values.any(
              (e) => e.involves(a.id) && !e.paused && book.nextDue(e) != null,
            )) {
          notice('请先暂停或更改关联计划');
          return;
        }
        mutate(() {
          a.archived = !a.archived;
          if (account == a.id) account = null;
        });
      case 5:
        if (await confirmAction('删除账户？', a.name, action: '删除', danger: true)) {
          mutate(() {
            book.accounts.remove(a);
            if (account == a.id) account = null;
          });
        }
    }
  }

  Widget _managedAccount(BuildContext ctx, Account a, VoidCallback open) {
    final masked = hidden || classic && covered(a);
    String balance() {
      final n = book.balance(a.id);
      // A separate currency code is always visible. Some fonts lack the
      // lira and bitcoin glyphs. Avoid duplicate codes for other tokens.
      final showSymbol =
          a.unit != 'BTC' && a.unit != 'TRY' && !symbolOf(a.unit).endsWith(' ');
      return showSymbol
          ? cash(n, a.unit)
          : cash(n, a.unit).replaceFirst(symbolOf(a.unit), '');
    }

    final amount = !a.track
        ? (ctx.english ? 'Not tracked' : '未跟踪')
        : masked
        ? '••••'
        : balance();
    final info = [
      if (a.archived) ctx.english ? 'Archived' : '已归档',
      if (a.showTail)
        '${ctx.uiLabel(a.type.label)}  ·  ${a.tail}'
      else
        ctx.uiLabel(a.type.label),
    ].join(' · ');
    final name = Text(
      a.name,
      style: type(15.5, weight: semibold),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
    final detail = fitText(
      info,
      type(12.5, color: ctx.secondary),
      alignment: Alignment.centerLeft,
    );
    final value = fitText(
      amount,
      type(15.5, color: a.track ? ctx.text : ctx.secondary, weight: semibold),
      alignment: Alignment.centerRight,
    );
    final unit = Text(a.unit, style: type(12.5, color: ctx.secondary));
    return Semantics(
      button: true,
      excludeSemantics: true,
      onTap: open,
      label: [
        a.name,
        info,
        a.unit,
        if (masked && a.track)
          ctx.english ? 'Balance hidden' : '余额已隐藏'
        else
          amount,
      ].join('，'),
      child: GestureDetector(
        key: Key('manage-account-${a.id}'),
        onTap: open,
        behavior: HitTestBehavior.opaque,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 11, 10, 11),
          child: Row(
            children: [
              _AccountEmblem(a, 32),
              const SizedBox(width: 11),
              Expanded(
                child: LayoutBuilder(
                  builder: (ctx, box) {
                    final font = MediaQuery.textScalerOf(ctx).scale(15.5);
                    // Leave signed and high-precision amounts a full row on small
                    // screens. Never elide the sign or the least significant digits.
                    if (box.maxWidth < font * 14 || amount.length > 14) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          name,
                          const SizedBox(height: 3),
                          detail,
                          const SizedBox(height: 5),
                          Row(
                            children: [
                              unit,
                              const SizedBox(width: 8),
                              Expanded(child: value),
                            ],
                          ),
                        ],
                      );
                    }
                    return Row(
                      children: [
                        Expanded(
                          flex: 5,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [name, const SizedBox(height: 3), detail],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 4,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [value, const SizedBox(height: 3), unit],
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
              const SizedBox(width: 5),
              Icon(Icons.chevron_right_rounded, size: 18, color: ctx.secondary),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> accountsPage() => panel(
    context.uiLabel('账户管理'),
    (_) => ListenableBuilder(
      listenable: ledgerRevision,
      builder: (ctx, _) => Column(
        children: [
          _Section([
            for (final a in book.accounts)
              _managedAccount(ctx, a, () => accountActions(a)),
          ]),
          _Button(
            ctx.uiLabel('添加账户'),
            () => editAccount(),
            fill: true,
            icon: Icons.add_rounded,
          ),
        ],
      ),
    ),
  );
}
