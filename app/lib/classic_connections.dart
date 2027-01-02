part of 'main.dart';

extension _ClassicConnections on _OverviewState {
  Future<T?> serviceSheet<T>(WidgetBuilder child, {double bottom = 12}) =>
      receiptPanel<T>(
        (ctx) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const _ReceiptGrip(dismissible: true),
            Flexible(
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(12, 4, 12, bottom),
                child: child(ctx),
              ),
            ),
          ],
        ),
      );

  Widget _sourceLink(
    BuildContext ctx,
    String title,
    String name,
    String url, {
    bool indent = true,
  }) => Semantics(
    link: true,
    child: GestureDetector(
      onTap: () => sourcePage(url),
      behavior: HitTestBehavior.opaque,
      child: Container(
        constraints: const BoxConstraints(minHeight: 34),
        padding: EdgeInsets.symmetric(horizontal: indent ? 10 : 0, vertical: 5),
        child: Row(
          children: [
            if (title.isNotEmpty) ...[
              Text(title, style: type(13, color: ctx.secondary)),
              const SizedBox(width: 11),
            ],
            Expanded(
              child: fitText(
                '$name ↗',
                type(13.5, color: ctx.secondary, weight: strong),
                alignment: Alignment.centerLeft,
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget serviceTitle(String title) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Text(
      title,
      textAlign: TextAlign.center,
      style: type(17.5, weight: FontWeight.w800),
    ),
  );

  void _applyNetwork(
    Iterable<Online> items,
    bool on, {
    bool automatic = false,
  }) {
    if (!mounted) return;
    tick();
    change(() {
      for (final item in items) {
        online.setAllowed(item, on);
        if (automatic && item == Online.updates) prefs['updatesAuto'] = on;
      }
    });
    unawaited(persist(settingsOnly: true));
  }

  Future<void> classicNetwork() => preferenceScreen('联网', (ctx, refresh) {
    final draft = _NetworkDraft(this);
    void commit() {
      unawaited(saveNetwork(draft));
      refresh();
    }

    return [
      ...networkGroups(ctx, draft, commit, () {
        draft.recommend();
        commit();
        tick();
      }, settings: refresh),
      if (Online.values.any(online.enabled) || brandStore?.enabled == true)
        TextButton(
          key: const Key('service-off'),
          onPressed: () {
            change(() {
              brandStore?.setEnabled(false);
              for (final service in Online.values) {
                online.setAllowed(service, false);
              }
            });
            unawaited(persist(settingsOnly: true));
            refresh();
          },
          child: Text(
            ctx.uiLabel('关闭全部联网功能'),
            style: type(14, color: ctx.secondary),
          ),
        ),
    ];
  });
}

extension _ClassicAbout on _OverviewState {
  Future<void> _chooseReleaseChannel() async {
    final current = _developmentUpdates;
    final dev = await serviceSheet<bool>(
      (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          serviceTitle(ctx.uiLabel('更新渠道')),
          for (final choice in [false, true])
            _PreferenceChoice(
              choice ? '开发版' : '稳定版',
              () => Navigator.pop(ctx, choice),
              choice == current,
              key: Key(choice ? 'channel-dev' : 'channel-stable'),
              detail: choice
                  ? (ctx.english
                        ? 'Includes previews. Features may change.'
                        : '提前体验新功能，可能不稳定')
                  : developmentRelease(appVersion)
                  ? (ctx.english
                        ? 'Wait for the next stable release. No downgrade.'
                        : '等下个正式版发布后更新')
                  : (ctx.english ? 'Only stable releases' : '只接收正式更新'),
            ),
        ],
      ),
    );
    if (!mounted || dev == null || dev == current) return;
    _resetReleaseState();
    setPreference('releaseChannel', dev ? 'dev' : 'stable');
  }

  Future<bool> _releaseSettings() async {
    final path = prefs['releaseRepo'] as String? ?? '';
    final custom = repositoryName(path) && path != projectRepo;
    final useCustom = await serviceSheet<bool>(
      (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          serviceTitle(ctx.uiLabel('更新来源')),
          _PreferenceChoice(
            '官方仓库',
            () => Navigator.pop(ctx, false),
            path == projectRepo,
            key: const Key('source-official'),
            detail: projectRepo,
          ),
          _PreferenceChoice(
            '自定义仓库',
            () => Navigator.pop(ctx, true),
            custom,
            key: const Key('source-custom'),
            detail: custom
                ? path
                : (ctx.english ? 'Public GitHub repository' : 'GitHub 公开仓库'),
          ),
        ],
      ),
    );
    if (!mounted || useCustom == null) return false;
    final en = context.english;
    final next = useCustom
        ? await input(
            en ? 'Custom repository' : '自定义仓库',
            initial: custom ? path : '',
            hint: en ? 'owner/repository or GitHub URL' : '所有者/仓库名 或 GitHub 链接',
            note: en
                ? 'Updates open on GitHub. Automatic checks turn off when the source changes.'
                : '通过 GitHub 下载。更换来源会关闭自动检查。',
            max: 200,
            check: (s) => releaseRepository(s) != null
                ? null
                : en
                ? 'Enter owner/repository'
                : '请输入所有者/仓库名',
          )
        : projectRepo;
    if (!mounted || next == null) return false;
    final name = releaseRepository(next);
    if (name == null) return false;
    final repo = name.toLowerCase() == projectRepo.toLowerCase()
        ? projectRepo
        : name;
    if (repo != path) {
      final wasAuto = _automaticUpdates;
      online.setAllowed(Online.updates, false);
      _resetReleaseState();
      setPreference('releaseRepo', repo);
      if (wasAuto) notice(en ? 'Automatic checks paused' : '自动检查已关闭');
    }
    return true;
  }

  Future<void> classicAbout() async {
    String result = '';
    bool busy = false;
    await preferenceScreen('关于', (ctx, refresh) {
      final repo = prefs['releaseRepo'] as String? ?? '';
      final configured = repositoryName(repo);
      final pending = _pendingRelease;
      final lastCheck = DateTime.tryParse('${prefs['success.updates']}')
          ?.toLocal();
      String status() {
        if (result.isNotEmpty) return result;
        if (!configured) {
          return ctx.english ? 'Select a GitHub repository' : '请先选择更新来源';
        }
        if (lastCheck == null) return '';
        final time =
            '${two(lastCheck.month)}/${two(lastCheck.day)} ${two(lastCheck.hour)}:${two(lastCheck.minute)}';
        return ctx.english ? 'Last checked $time' : '上次检查 $time';
      }

      Future<void> configure() async {
        if (busy) return;
        await _releaseSettings();
        if (ctx.mounted) {
          result = '';
          refresh();
        }
      }

      Future<void> versionCheck() async {
        if (busy) return;
        if (!configured) {
          final ready = await _releaseSettings();
          if (!ctx.mounted) return;
          refresh();
          if (!ready) return;
        }
        busy = true;
        refresh();
        try {
          result = await checkVersion(origin: ctx);
        } finally {
          busy = false;
          if (ctx.mounted) refresh();
        }
      }

      final name = studio ? 'Ledger G' : 'Ledger';
      return [
        Padding(
          padding: const EdgeInsets.only(top: 10, bottom: 26),
          child: Column(
            children: [
              SvgPicture.asset(
                'assets/ledger.svg',
                width: 88,
                height: 88,
                excludeFromSemantics: true,
              ),
              const SizedBox(height: 13),
              Text(name, style: type(24, weight: FontWeight.w700)),
              const SizedBox(height: 3),
              Text(appVersion, style: type(15, color: ctx.secondary)),
            ],
          ),
        ),
        _Section.preferences([
          _ServiceRow(
            '检查更新',
            versionCheck,
            icon: LucideIcons.refresh_cw,
            key: const Key('about-check'),
            busy: busy,
            detail: status(),
          ),
          if (pending != null)
            _ServiceRow(
              pending.apk == null ? '查看更新' : '下载更新',
              () => _presentRelease(pending),
              key: const Key('about-update'),
              icon: LucideIcons.download,
              value: pending.version,
            ),
          _ServiceRow(
            '更新渠道',
            busy
                ? null
                : () async {
                    await _chooseReleaseChannel();
                    if (!ctx.mounted) return;
                    result = '';
                    refresh();
                  },
            key: const Key('about-channel'),
            icon: LucideIcons.git_branch,
            value: _developmentUpdates ? '开发版' : '稳定版',
          ),
          _ServiceRow(
            '更新来源',
            configure,
            key: const Key('about-repository'),
            icon: LucideIcons.server,
            value: !configured
                ? '未设置'
                : repo == projectRepo
                ? '官方仓库'
                : '自定义仓库',
          ),
          if (repo == projectRepo)
            _ServiceRow(
              '国内镜像',
              openUpdateMirror,
              key: const Key('about-mirror'),
              icon: LucideIcons.cloud_download,
              value: ctx.english
                  ? 'Copy code $_mirrorCode'
                  : '复制提取码 $_mirrorCode',
            ),
        ]),
        _Section.preferences([
          _ServiceRow(
            '项目源码',
            () => sourcePage('https://github.com/$projectRepo'),
            key: const Key('about-source'),
            icon: LucideIcons.code_xml,
            value: 'GitHub',
          ),
          _ServiceRow(
            '开源许可',
            () => showLicensePage(
              context: ctx,
              applicationName: name,
              applicationVersion: appVersion,
            ),
            key: const Key('about-license'),
            hold: motionPage,
            icon: LucideIcons.scale,
            value: 'AGPL-3.0',
          ),
          _ServiceRow(
            '数据来源',
            () => serviceSheet<void>(
              (c) => Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  serviceTitle(c.uiLabel('数据来源')),
                  for (final (title, provider, url) in const [
                    (
                      '在线汇率',
                      'ExchangeRate-API',
                      'https://www.exchangerate-api.com/',
                    ),
                    ('虚拟币价', 'CoinGecko', 'https://www.coingecko.com/'),
                  ])
                    _ServiceRow(title, () => sourcePage(url), value: provider),
                ],
              ),
            ),
            key: const Key('about-providers'),
            icon: LucideIcons.database,
          ),
        ]),
      ];
    });
  }
}

const _regularMoney = [
  'CNY',
  'USD',
  'EUR',
  'GBP',
  'HKD',
  'TWD',
  'JPY',
  'KRW',
  'MYR',
  'CAD',
  'TRY',
];
const _regularCoins = ['USDT', 'USDC', 'BTC', 'ETH', 'SOL', 'BNB'];
String _moneyName(String code) => switch (code) {
  'CAD' => '加拿大元',
  'ETH' => '以太坊',
  _ => currencies[code] ?? code,
};
String _moneySymbol(String code) => symbolOf(code).trim();

extension _ClassicPrices on _OverviewState {
  Future<void> _priceScreen(
    String title,
    List<Widget> Function(BuildContext, VoidCallback) builder, {
    List<(String, String)> help = const [],
  }) async {
    VoidCallback? redraw;
    void notify() => redraw?.call();
    final observers = _priceObservers[online] ??= <VoidCallback>{};
    observers.add(notify);
    try {
      await preferenceScreen(title, (ctx, refresh) {
        redraw = refresh;
        return builder(ctx, refresh);
      }, help: help);
    } finally {
      observers.remove(notify);
    }
  }

  Future<void> classicRates() async {
    bool busy = false;
    await _priceScreen(
      SettingPage.rates.title,
      (ctx, refresh) {
        final active = [
          for (final s in [Online.fiat, Online.coins])
            if (online.enabled(s)) s,
        ];
        final waiting = busy || active.any(updating.contains);
        final updates = [
          for (final s in active)
            if (book.options['success.${s.name}'] case final String time) time,
        ]..sort();
        final shown = <String>{
          ..._regularMoney,
          ..._regularCoins,
          for (final account in book.accounts) account.unit,
          for (final e in book.rates.entries)
            if (e.value.manual) e.key,
          book.base,
        };
        final others = currencies.keys.where((key) => !shown.contains(key));
        final errors = [
          for (final s in active)
            if (book.options['issue.${s.name}'] case final String msg)
              '${s.label} · $msg',
        ];
        Future<void> request() async {
          if (waiting) return;
          busy = true;
          refresh();
          try {
            await Future.wait([for (final s in active) refreshQuotes(s)]);
          } finally {
            busy = false;
            if (ctx.mounted) refresh();
          }
        }

        Future<void> editCode(String unit) async {
          await editClassicRate(unit);
          if (ctx.mounted) refresh();
        }

        Widget row(String code) {
          final quote = LedgerRate(book, code);
          final extra = quote.manual ? ' · 手动' : '';
          return _ServiceRow(
            '${_moneyName(code)}  $code',
            () => editCode(code),
            key: Key('price-$code'),
            value: '${quote.display()}$extra',
          );
        }

        // Keep attribution with the prices even after access is revoked.
        // Sample and user-entered prices have no external provider.
        bool suppliedBy(Online feed, Iterable<String> codes) =>
            [...codes, book.base].any((code) {
              final quote = book.rates[code];
              return quote != null &&
                  !quote.manual &&
                  quote.from == feed.origin;
            });

        List<Widget> priceList(bool crypto, String title) {
          final codes = shown.where(
            (code) => code != book.base && coinIds.containsKey(code) == crypto,
          );
          final feed = crypto ? Online.coins : Online.fiat;
          final credit = suppliedBy(feed, codes);
          return [
            _Section(
              [for (final code in codes) row(code)],
              title: title,
              space: credit ? 2 : 15,
            ),
            if (credit) _quoteCredit(ctx, feed),
          ];
        }

        return [
          _Section(
            [
              _ServiceRow(
                '本位币',
                () async {
                  await _chooseBase();
                  if (ctx.mounted) refresh();
                },
                key: const Key('price-base'),
                icon: Icons.monetization_on_outlined,
                value: _moneyName(book.base),
              ),
              _ServiceRow(
                '报价来源',
                () async {
                  await _quoteSources();
                  if (ctx.mounted) refresh();
                },
                key: const Key('price-sources'),
                icon: Icons.language_rounded,
                value: switch (active.length) {
                  0 => '未开启',
                  1 => active.single.networkTitle,
                  _ => ctx.itemCount(active.length),
                },
              ),
              if (active.isNotEmpty)
                _ServiceRow(
                  '立即更新报价',
                  request,
                  key: const Key('price-refresh'),
                  icon: Icons.cloud_download_outlined,
                  busy: waiting,
                  detail: updates.isEmpty && ctx.english
                      ? 'Never updated'
                      : briefDate(updates.lastOrNull),
                  chevron: false,
                ),
            ],
            space: 18,
            note: errors.isEmpty ? null : errors.join('\n'),
          ),
          ...priceList(false, '1 单位折合${_moneyName(book.base)}'),
          ...priceList(true, '虚拟币'),
          if (others.isNotEmpty)
            _Section([
              _ServiceRow('更多币种', () async {
                await preferenceScreen(
                  '更多币种',
                  (m, again) => [
                    _Section([
                      for (final code in others)
                        _ServiceRow('${_moneyName(code)}  $code', () async {
                          await editCode(code);
                          if (m.mounted) again();
                        }, value: LedgerRate(book, code).display()),
                    ], title: '1 单位折合${_moneyName(book.base)}'),
                    for (final feed in [Online.fiat, Online.coins])
                      if (suppliedBy(feed, others)) _quoteCredit(m, feed),
                  ],
                );
                if (ctx.mounted) refresh();
              }, icon: Icons.currency_exchange_rounded),
            ]),
        ];
      },
      help: const [
        ('本位币', '汇总和预算按本位币显示。切换后，账户和账单仍保留原币种。'),
        ('手动报价', '点币种可改价或恢复在线报价。联网更新不覆盖手动报价，也不重算已入账金额。'),
      ],
    );
  }

  Widget _quoteCredit(BuildContext ctx, Online feed) => Padding(
    padding: const EdgeInsets.only(bottom: 9),
    child: feed == Online.fiat
        ? _sourceLink(
            ctx,
            '',
            'Rates By Exchange Rate API',
            'https://www.exchangerate-api.com/',
          )
        : _sourceLink(
            ctx,
            '',
            'Data provided by CoinGecko',
            'https://www.coingecko.com/en/api',
          ),
  );

  Future<void> _quoteSources() => _priceScreen('报价来源', (ctx, refresh) {
    return [
      for (final s in [Online.fiat, Online.coins]) ...[
        _Section.preferences(
          [
            _ServiceRow(
              s.networkTitle,
              () async {
                if (online.enabled(s)) {
                  _applyNetwork([s], false);
                } else {
                  await allow(s);
                }
                if (ctx.mounted) refresh();
              },
              key: Key('quote-source-${s.name}'),
              icon: s == Online.fiat
                  ? LucideIcons.arrow_right_left
                  : LucideIcons.coins,
              on: online.enabled(s),
            ),
            if (online.enabled(s))
              _ServiceRow(
                '手动更新',
                () async {
                  final result = await refreshQuotes(s);
                  if (ctx.mounted) {
                    refresh();
                    if (result != null) notice(result);
                  }
                },
                key: Key('quote-refresh-${s.name}'),
                busy: updating.contains(s),
                icon: Icons.refresh_rounded,
                value: briefDate(book.options['success.${s.name}']),
                chevron: false,
              ),
            if (s == Online.coins)
              _ServiceRow(
                'CoinGecko 密钥',
                () => configureToken('coingecko', 'CoinGecko'),
                key: const Key('quote-source-key'),
                icon: Icons.key_outlined,
                value: '可选',
                secondary: true,
              ),
          ],
          note: online.enabled(s)
              ? book.options['issue.${s.name}'] as String?
              : null,
          space: 2,
        ),
        _quoteCredit(ctx, s),
      ],
    ];
  });

  Future<void> _chooseBase() async {
    final fiat = <String>{
      ..._regularMoney,
      for (final c in currencies.keys)
        if (!coinIds.containsKey(c)) c,
    };
    final code = await serviceSheet<String>(
      (ctx) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          serviceTitle('本位币'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              '汇总和预算使用本位币，账户与账单保留原币。',
              style: type(13.2, height: 1.5, color: ctx.secondary),
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(height: 9),
          GestureDetector(
            onTap: () => sourcePage('https://www.exchangerate-api.com/'),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Text(
                '在线汇率   ExchangeRate-API ↗',
                textAlign: TextAlign.center,
                style: type(13.3, weight: semibold, color: ctx.secondary),
              ),
            ),
          ),
          for (final c in fiat)
            _ChoiceItem(
              '${_moneyName(c)}  $c',
              c == book.base
                  ? '现在用的'
                  : book.rate(c) == null
                  ? '填写汇率后可使用'
                  : '1 ${_moneyName(c)} = ¥${LedgerRate(book, c, relativeTo: 'CNY').display()}',
              c == book.base,
              () => Navigator.pop(ctx, c),
              key: Key('base-$c'),
              mark: Container(
                width: 39,
                height: 39,
                padding: const EdgeInsets.all(5),
                decoration: BoxDecoration(
                  color: ctx.surface,
                  border: Border.all(color: ctx.text.withValues(alpha: .08)),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Center(
                  child: fitText(_moneySymbol(c), type(18, weight: strong)),
                ),
              ),
            ),
        ],
      ),
    );
    if (!mounted || code == null || code == book.base) return;
    if (book.rate(code) == null) {
      await editClassicRate(code, relativeTo: 'CNY');
      if (!mounted || book.rate(code) == null) return;
    }
    if (!book.canValue(reporting: code)) {
      notice('折合金额超出范围，已保留原本位币');
      return;
    }
    mutate(() => book.base = code);
    notice('合计已改用${_moneyName(code)}（$code）');
  }

  Future<void> editClassicRate(String code, {String? relativeTo}) async {
    final q = LedgerRate(book, code, relativeTo: relativeTo);
    if (q.code == q.base || q.baseMicros == null) return;
    final cached = book.options['cached.${q.unit}'];
    final action = await serviceSheet<String>(
      (ctx) => _PriceKeypad(
        q,
        tick,
        restore: !q.manual || cached is! Json
            ? null
            : cached['from'] == '示例' || cached['from'] == '内置'
            ? '恢复原报价'
            : '恢复在线报价',
      ),
      bottom: 16,
    );
    if (!mounted || action == null) return;
    var ok = false;
    change(() {
      ok = action == 'restore'
          ? online.useOnline(book, q.unit)
          : q.replace(action, DateTime.now());
    });
    if (!ok) {
      notice(action == 'restore' ? '此报价已失效或折合金额超出范围' : '报价已变化，请重新填写');
      return;
    }
    notice(action == 'restore' ? '已恢复报价' : '已保存手动报价');
  }
}

class _PriceKeypad extends StatefulWidget {
  const _PriceKeypad(this.rate, this.tap, {this.restore});
  final LedgerRate rate;
  final VoidCallback tap;
  final String? restore;
  @override
  State<_PriceKeypad> createState() => _PriceKeypadState();
}

class _PriceKeypadState extends State<_PriceKeypad> {
  late final initial = widget.rate.display(exact: true);
  late String text = initial;
  bool selected = true;
  String? error;
  void press(String label) {
    final start = selected ? '' : text;
    var next = start;
    if (label == 'back') {
      if (start.isNotEmpty) next = start.substring(0, start.length - 1);
    } else if (label == '.') {
      if (start.contains('.')) return;
      next = start.isEmpty ? '0.' : '$start.';
    } else {
      next = start == '0' ? label : start + label;
    }
    final decimals = widget.rate.base == 'CNY' ? 6 : 12;
    final pieces = next.split('.');
    if (pieces.first.length > 14) return;
    if (pieces.length > 1 && pieces.last.length > decimals) {
      setState(() => error = '最多输入 $decimals 位小数');
      return;
    }
    widget.tap();
    setState(() {
      selected = false;
      text = next;
      error = null;
    });
  }

  void accept() {
    if (text == initial && initial.isNotEmpty) {
      Navigator.pop(context);
      return;
    }
    final proposal = widget.rate.parse(text);
    if (proposal == null) {
      setState(() => error = '请填写有效的正数报价');
      return;
    }
    if (!widget.rate.book.canValue(unit: widget.rate.unit, micros: proposal)) {
      setState(() => error = '折合金额超出范围，请核对报价');
      return;
    }
    Navigator.pop(context, text);
  }

  @override
  Widget build(BuildContext context) {
    final q = widget.rate;
    final h = (MediaQuery.sizeOf(context).height * .081).clamp(45.0, 59.0);
    Widget key(String label) => Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 5),
        child: Semantics(
          button: true,
          label: label == 'back' ? '退格' : label,
          child: Material(
            color: context.text.withValues(alpha: context.dark ? .085 : .065),
            borderRadius: BorderRadius.circular(20),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => press(label),
              key: Key('price-key-$label'),
              onLongPress: label == 'back'
                  ? () {
                      setState(() {
                        text = '';
                        selected = false;
                        error = null;
                      });
                    }
                  : null,
              child: SizedBox(
                height: h,
                child: Center(
                  child: label == 'back'
                      ? const Icon(Icons.backspace_outlined, size: 22)
                      : fitText(label, type(26, weight: strong)),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '1 ${_moneyName(q.code)} = ？ ${_moneyName(q.base)}',
          style: type(14, color: context.secondary),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 6),
        Center(
          child: GestureDetector(
            onTap: () => setState(() => selected = !selected),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 165),
              height: 74,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: selected && text.isNotEmpty
                    ? context.link.withValues(alpha: .115)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(14),
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: _moneySymbol(q.base),
                        style: type(27, weight: strong),
                      ),
                      TextSpan(
                        text: text.isEmpty ? '0' : text,
                        style: type(51, weight: FontWeight.w800, spacing: -1.3),
                      ),
                    ],
                  ),
                  key: const Key('price-entry'),
                ),
              ),
            ),
          ),
        ),
        if (error != null)
          Text(
            error!,
            textAlign: TextAlign.center,
            style: type(13, color: context.accent),
          ),
        const SizedBox(height: 13),
        for (final line in const [
          ['1', '2', '3'],
          ['4', '5', '6'],
          ['7', '8', '9'],
          ['.', '0', 'back'],
        ])
          Row(children: [for (final cell in line) key(cell)]),
        const SizedBox(height: 9),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 5),
          child: _ServiceButton('完成', accept, key: const Key('price-save')),
        ),
        if (widget.restore != null)
          GestureDetector(
            onTap: () => Navigator.pop(context, 'restore'),
            key: const Key('price-restore'),
            behavior: HitTestBehavior.opaque,
            child: Padding(
              padding: const EdgeInsets.only(top: 14, bottom: 5),
              child: Text(
                widget.restore!,
                textAlign: TextAlign.center,
                style: type(14, color: context.link, weight: semibold),
              ),
            ),
          ),
      ],
    );
  }
}

class _ServiceButton extends StatelessWidget {
  const _ServiceButton(this.title, this.tap, {this.busy = false, super.key});
  final String title;
  final VoidCallback? tap;
  final bool busy;
  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    enabled: !busy && tap != null,
    child: Material(
      color: context.text,
      borderRadius: BorderRadius.circular(28),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: busy ? null : tap,
        child: SizedBox(
          height: 55,
          child: Center(
            child: busy
                ? SizedBox.square(
                    dimension: 21,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: context.surface,
                    ),
                  )
                : fitText(
                    title,
                    type(16.5, weight: strong, color: context.surface),
                  ),
          ),
        ),
      ),
    ),
  );
}
