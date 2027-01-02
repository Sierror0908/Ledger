part of 'main.dart';

/// Keep the switches local until the user confirms. In particular, moving a
/// switch must not start a download or revoke an existing manual permission.
class _NetworkDraft {
  _NetworkDraft(_OverviewState host)
    : permissions = {
        for (final id in Online.values) id: host.online.enabled(id),
      },
      download = host.brandStore?.enabled ?? false,
      wifiOnly = host.brandStore?.wifiOnly ?? true,
      refreshRates =
          host.online.enabled(Online.fiat) || host.online.enabled(Online.coins)
          ? host.prefs['ratesAuto'] == true
          : host.prefs['network.autoRates'] != false,
      checkUpdates = host._automaticUpdates;
  final Map<Online, bool> permissions;
  bool download, wifiOnly, refreshRates, checkUpdates;
  bool get prices => permissions[Online.fiat]! || permissions[Online.coins]!;
  // Older versions could retain permission for manual version checks.
  // Count only switches the person can actually see as enabled.
  int get enabledCount =>
      (download ? 1 : 0) +
      (checkUpdates ? 1 : 0) +
      permissions.entries
          .where((e) => e.key != Online.updates && e.value)
          .length;
  bool get offline => enabledCount == 0;

  void recommend() {
    download = wifiOnly = refreshRates = checkUpdates = true;
    permissions[Online.fiat] = permissions[Online.icons] = true;
  }

  void apply(_OverviewState host) {
    final prefs = host.prefs;
    final cache = host.brandStore;
    if (cache != null) {
      prefs['brandAsked'] = true;
      if (download != cache.enabled ||
          (download && wifiOnly != cache.wifiOnly)) {
        cache.setEnabled(download, wifiOnly: wifiOnly);
      }
    }
    for (final item in permissions.entries) {
      if (item.key != Online.updates &&
          item.value != host.online.enabled(item.key)) {
        host.online.setAllowed(item.key, item.value);
      }
    }
    prefs['network.autoRates'] = refreshRates;
    prefs['ratesAuto'] = prices && refreshRates;
    final wasAuto =
        host.online.enabled(Online.updates) && prefs['updatesAuto'] == true;
    if (checkUpdates != wasAuto) {
      if (checkUpdates && !repositoryName(prefs['releaseRepo'] ?? '')) {
        prefs['releaseRepo'] = projectRepo;
      }
      host.online.setAllowed(Online.updates, checkUpdates);
      prefs['updatesAuto'] = checkUpdates;
    }
    prefs[_Setup.network.confirmed] = true;
  }
}

extension _NetworkTitle on Online {
  String get networkTitle => this == Online.coins ? '数字资产报价' : label;
}

extension _NetworkSetup on _OverviewState {
  List<Widget> networkGroups(
    BuildContext ctx,
    _NetworkDraft draft,
    VoidCallback changed,
    VoidCallback recommended, {
    VoidCallback? settings,
    bool showShortcut = true,
  }) {
    Widget option(
      String id,
      String title,
      IconData icon,
      bool value,
      ValueChanged<bool> update, {
      bool active = true,
      String detail = '',
      bool child = false,
    }) {
      final row = _ServiceRow(
        title,
        active
            ? () {
                tick();
                update(!value);
                changed();
              }
            : null,
        icon: child ? null : icon,
        on: active && value,
        key: Key('net-$id'),
        detail: ctx.uiLabel(detail),
      );
      if (!child) return row;
      return Padding(
        padding: const EdgeInsets.only(left: 36),
        child: AnimatedOpacity(
          opacity: active ? 1 : .94,
          duration: reduce ? Duration.zero : const Duration(milliseconds: 150),
          child: row,
        ),
      );
    }

    Widget service(Online id, IconData icon, {String detail = ''}) => option(
      id.name,
      id.networkTitle,
      icon,
      draft.permissions[id]!,
      (value) => draft.permissions[id] = value,
      detail: detail,
    );
    final repo = prefs['releaseRepo'];
    final applied =
        settings != null &&
        (brandStore == null || draft.download && draft.wifiOnly) &&
        draft.checkUpdates &&
        draft.permissions[Online.icons]! &&
        draft.permissions[Online.fiat]! &&
        draft.refreshRates;
    final iconsAndUpdates = <Widget>[
      if (brandStore != null) ...[
        option(
          'brands',
          '品牌图标',
          LucideIcons.image,
          draft.download,
          (value) => draft.download = value,
          detail: settings != null || brandStore!.count > 0
              ? '关闭后仍可用已缓存图标'
              : '关闭时显示首字或简图',
        ),
        option(
          'wifi',
          '仅用 Wi-Fi 下载',
          LucideIcons.wifi,
          draft.wifiOnly,
          (value) => draft.wifiOnly = value,
          active: draft.download,
          child: true,
        ),
      ],
      service(Online.icons, LucideIcons.search, detail: '搜索时发送关键词或域名'),
      option(
        'updates',
        '自动检查更新',
        LucideIcons.download,
        draft.checkUpdates,
        (value) => draft.checkUpdates = value,
        detail: repo is String && repositoryName(repo) && repo != projectRepo
            ? repo
            : '',
      ),
    ];
    final fiat = service(Online.fiat, LucideIcons.arrow_right_left);
    final coins = service(Online.coins, LucideIcons.coins);
    final automatic = option(
      'refresh',
      '自动更新报价',
      LucideIcons.refresh_cw,
      draft.refreshRates,
      (value) => draft.refreshRates = value,
      active: draft.prices,
    );
    final chat = option(
      'chat',
      '允许 AI 联网',
      LucideIcons.sparkles,
      draft.permissions[Online.chat]!,
      (value) => draft.permissions[Online.chat] = value,
      detail: '问答与在线整理共用，账本另行授权',
    );
    return [
      if (showShortcut)
        TextButton(
          key: const Key('net-recommend'),
          onPressed: applied ? null : recommended,
          style: TextButton.styleFrom(
            minimumSize: const Size.fromHeight(48),
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
          ),
          child: OverflowBar(
            alignment: MainAxisAlignment.spaceBetween,
            spacing: 8,
            overflowSpacing: 2,
            children: [
              Semantics(
                liveRegion: true,
                child: Text(
                  ctx.uiLabel(applied ? '已应用推荐设置' : '使用推荐设置'),
                  style: type(
                    15,
                    color: applied ? ctx.secondary : ctx.link,
                    weight: semibold,
                  ),
                ),
              ),
              Text(
                ctx.uiLabel('图标、更新与法币汇率'),
                style: type(13, color: ctx.secondary),
              ),
            ],
          ),
        ),
      if (settings == null) ...[
        _Section.preferences([...iconsAndUpdates, fiat, automatic], space: 9),
        _Section.preferences([coins, chat], title: '可选服务', space: 8),
      ] else ...[
        _Section.preferences(iconsAndUpdates, title: '图标与更新'),
        _Section.preferences([fiat, coins, automatic], title: '汇率与币价'),
        _Section.preferences([chat]),
        _Section.preferences(
          [
            _SpeechPackRow(this, network: true),
            if (brandStore != null)
              _BrandSelector<int>(
                cache: brandStore!,
                select: (c) => c.count,
                builder: (context, count, _) => _ServiceRow(
                  '图标缓存',
                  () async {
                    await manageBrands();
                    settings();
                  },
                  key: const Key('net-brand-cache'),
                  icon: LucideIcons.hard_drive,
                  value: context.itemCount(count),
                ),
              ),
          ],
          title: '本机资源',
          space: 6,
        ),
      ],
    ];
  }

  Future<void> saveNetwork(_NetworkDraft choices) async {
    change(() => choices.apply(this));
    await persist(settingsOnly: true);
    if (mounted) unawaited(refreshOnline());
  }

  Future<void> networkSetup({bool firstLaunch = false}) async {
    if (firstLaunch) {
      final choice = await receiptPanel<_NetworkDraft>(
        (_) => _WelcomeSheet(this),
      );
      if (!mounted) return;
      if (choice == null) {
        setPreference('setup.network.seen', true);
      } else {
        prefs['setup.network.seen'] = true;
        // Apply immediately. Do not hold the first lesson behind disk I/O.
        unawaited(saveNetwork(choice));
      }
      return;
    }
    var choices = _NetworkDraft(this);
    final accepted = await receiptPanel<bool>(
      (ctx) => StatefulBuilder(
        builder: (ctx, redraw) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const _ReceiptGrip(dismissible: true),
              serviceTitle(ctx.uiLabel('联网选项')),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Column(
                    children: networkGroups(
                      ctx,
                      choices,
                      () => redraw(() {}),
                      () {
                        choices = _NetworkDraft(this)..recommend();
                        Navigator.pop(ctx, true);
                      },
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 12, 18, 16),
                child: Row(
                  children: [
                    Expanded(
                      child: _Button(
                        '取消',
                        () => Navigator.pop(ctx, false),
                        fill: true,
                        key: const Key('net-later'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: _Button(
                        '保存',
                        () => Navigator.pop(ctx, true),
                        fill: true,
                        primary: true,
                        key: const Key('net-save'),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
    if (!mounted) return;
    if (accepted != true) return;
    await saveNetwork(choices);
  }
}

/// No permission or download is requested by presenting this sheet.
/// Only an explicit tap on one of the two access rows can open a system dialog.
class _WelcomeSheet extends StatefulWidget {
  const _WelcomeSheet(this.owner);
  final _OverviewState owner;
  @override
  State<_WelcomeSheet> createState() => _WelcomeSheetState();
}

class _WelcomeSheetState extends State<_WelcomeSheet> {
  late final choices = _NetworkDraft(widget.owner)..recommend();
  bool network = false, touched = false;
  bool speechInstalled = false;
  String? busy;
  final allowed = <String, bool>{};

  Future<void> request(String key) async {
    if (busy != null || allowed[key] == true) return;
    setState(() => busy = key);
    bool? ok;
    try {
      if (key == 'mic') {
        ok = await device.invokeMethod<bool>('microphoneAccess', true) == true;
        speechInstalled = true;
      } else {
        ok = (await widget.owner._reminderCall('request'))?['granted'] == true;
        if (ok == true && widget.owner.mounted) {
          widget.owner.setPreference('bill.enabled', true);
          unawaited(widget.owner._synchronizeBills());
        }
      }
    } on PlatformException catch (e) {
      if (key == 'mic' && e.code == 'speechMissing') {
        if (mounted &&
            widget.owner.mounted &&
            ModalRoute.isCurrentOf(context) == true) {
          await widget.owner.speechPackSettings();
          if (mounted && widget.owner.mounted) {
            speechInstalled = await widget.owner._speechPackReady();
          }
        }
      } else {
        ok = false;
      }
    } on MissingPluginException {
      ok = false;
    } finally {
      if (mounted) {
        final result = ok;
        setState(() {
          // Deferring an optional download isn't a microphone denial.
          if (result == null) {
            allowed.remove(key);
          } else {
            allowed[key] = result;
          }
          busy = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext ctx) {
    final en = ctx.english;
    final motion = widget.owner.reduce
        ? Duration.zero
        : const Duration(milliseconds: 270);
    void choose(_NetworkDraft? result) {
      if (busy == null && ModalRoute.isCurrentOf(ctx) == true) {
        Navigator.pop(ctx, result);
      }
    }

    Widget row(String id, String title, IconData icon, String detail) {
      final granted = allowed[id] == true;
      return _ServiceRow(
        title,
        busy == null && !granted ? () => request(id) : null,
        icon: icon,
        key: Key('allow-$id'),
        detail: detail,
        // Keep duplicate taps blocked without animating under the pack sheet.
        busy: busy == id && ModalRoute.isCurrentOf(ctx) == true,
        chevron: false,
        trailing: granted
            ? Icon(Icons.check_circle_rounded, color: ctx.positive, size: 23)
            : Text(
                allowed[id] == false
                    ? (en ? 'Retry' : '重试')
                    : (en ? 'Allow' : '允许'),
                style: type(15, color: ctx.link, weight: semibold),
              ),
      );
    }

    final title = network
        ? (en ? 'Connected services' : '联网选项')
        : (en ? 'Welcome to Ledger' : '欢迎使用 Ledger');
    final body = network
        ? widget.owner.networkGroups(
            ctx,
            choices,
            () => setState(() => touched = true),
            () {},
            showShortcut: false,
          )
        : [
            _Section.preferences([
              row(
                'mic',
                en ? 'Voice entries' : '语音记账',
                LucideIcons.mic,
                speechInstalled
                    ? (en
                          ? 'Microphone · only while recording'
                          : '麦克风 · 按住说话时使用')
                    : (en
                          ? 'Microphone · needs a speech pack'
                          : '麦克风 · 需另装语音识别包'),
              ),
              row(
                'notifications',
                en ? 'Bill reminders' : '账单提醒',
                LucideIcons.bell,
                en ? 'Notifications for upcoming bills' : '通知 · 提醒即将到期的账单',
              ),
            ], space: 8),
          ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const _ReceiptGrip(dismissible: true),
        Flexible(
          child: AnimatedSize(
            alignment: Alignment.topCenter,
            duration: motion,
            curve: Curves.easeOutCubic,
            child: AnimatedSwitcher(
              duration: motion,
              switchInCurve: Curves.easeOutCubic,
              transitionBuilder: (c, a) => FadeTransition(
                opacity: a,
                child: SlideTransition(
                  position: Tween<Offset>(
                    begin: const Offset(.045, 0),
                    end: Offset.zero,
                  ).animate(a),
                  child: c,
                ),
              ),
              child: SingleChildScrollView(
                key: ValueKey(network),
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Padding(
                        padding: const EdgeInsets.only(
                          left: 6,
                          top: 4,
                          bottom: 12,
                        ),
                        child: Icon(
                          network
                              ? LucideIcons.globe
                              : LucideIcons.receipt_text,
                          color: ctx.link,
                          size: 33,
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Text(
                        title,
                        style: type(26, weight: strong, color: ctx.text),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(6, 8, 6, 18),
                      child: Text(
                        network
                            ? (en
                                  ? 'Only the selected services will connect.'
                                  : '只开启所选服务，账本保留在本机')
                            : (en
                                  ? 'Optional. You can allow access later.'
                                  : '权限按需开启，也可以稍后再选'),
                        style: type(14, color: ctx.secondary, height: 1.4),
                      ),
                    ),
                    ...body,
                  ],
                ),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 6),
          child: Column(
            children: [
              _Button(
                network
                    ? (touched
                          ? (en ? 'Save selection' : '保存选择')
                          : ctx.uiLabel('使用推荐设置'))
                    : (en ? 'Continue' : '继续'),
                busy != null
                    ? null
                    : () {
                        if (network) {
                          choose(choices);
                        } else {
                          setState(() => network = true);
                        }
                      },
                key: Key(
                  network
                      ? (touched ? 'net-save' : 'net-recommend')
                      : 'welcome-next',
                ),
                primary: true,
                fill: true,
              ),
              if (network) ...[
                const SizedBox(height: 8),
                TextButton(
                  key: const Key('net-offline'),
                  onPressed: () => choose(_NetworkDraft(widget.owner)),
                  child: Text(
                    en ? 'Use offline' : '离线使用',
                    style: type(15, color: ctx.secondary),
                  ),
                ),
              ] else
                const SizedBox(height: 12),
            ],
          ),
        ),
      ],
    );
  }
}
