part of 'main.dart';

// Both tools use the same on-device model, but opt in independently.
enum _CleanupTool {
  speech('speechCleanup', ''),
  receipt('receiptCleanup', 'basic');

  const _CleanupTool(this.key, this.basic);
  final String key, basic;
  bool usesModel(Json prefs) => prefs[key] == 'local-v1';
  bool get voice => this == speech;
  SettingPage get page => voice ? SettingPage.speech : SettingPage.receipt;
  String get title => voice ? '语音整理' : '图片整理';

  String purpose(bool en) => voice
      ? en
            ? 'Audio is transcribed on this device'
            : '录音在本机转写'
      : en
      ? 'This device reads receipt text (OCR)'
      : '本机提取文字（OCR）';

  String summary(bool en) =>
      voice ? (en ? 'On device' : '本机转写') : (en ? 'On device' : '本机识别');

  String quick(bool en) => voice
      ? en
            ? 'Read amounts and payment details offline'
            : '离线识别金额和收支'
      : en
      ? 'Match amounts and merchants offline'
      : '离线匹配金额和商家';

  String local(bool en) => voice
      ? en
            ? 'Suggest merchants and purposes'
            : '提取商家和用途'
      : en
      ? 'Suggest categories for purchases'
      : '根据商品建议分类';

  String sharedData(bool en) => voice
      ? en
            ? 'Only the full transcript, including amounts'
            : '仅发送转写全文（含金额）'
      : en
      ? 'Only up to 3 merchant or product names per image'
      : '每张图最多发送 3 个商家或商品候选词';

  String disclosure(bool en) {
    final localOnly = voice
        ? en
              ? 'Audio and ledger stay on this device.'
              : '录音和账本不上传'
        : en
        ? 'Images, full text, amounts and ledger stay on this device.'
        : '原图、全文、金额和账本不上传';
    return '${sharedData(en)}\n$localOnly';
  }
}

extension _SpeechOptions on _OverviewState {
  bool get localSemantics => _CleanupTool.speech.usesModel(prefs);
  String get speechModeLabel => online.canCleanSpeech
      ? '在线'
      : localSemantics
      ? '端侧模型'
      : '快速整理';

  // The combined Settings row is a chooser. Only an expanded tool counts
  // as a visit, and a draft or a dedicated shortcut still opens its target.
  Future<void> openCleanupSettings() async {
    await cleanupSettings(null);
  }

  Future<void> openSpeechSettings() async {
    await speechSettings(returnToDraft: false);
  }

  // Reuse endpoint presets and stored keys. An independent profile never
  // changes which provider receives questions or turns on online replies.
  AiDestination _voicePreset(String id) {
    final saved = online.voiceProfile(id);
    final preset = _modes(_vendorType(id)).firstOrNull;
    return (
      providerId: id,
      title: saved.title,
      root: saved.root,
      model: saved.model.isNotEmpty
          ? saved.model
          : preset?.id ?? _modelNetworks[id] ?? '',
    );
  }

  void _setVoiceProfile(AiDestination? target) {
    online.selectVoice(target);
    setPreference('speechProvider', target?.providerId ?? '');
  }

  Future<void> _voiceCredentials(bool stored) => serviceSheet<void>(
    (ctx) => _CredentialSheet(this, stored, voice: true),
    bottom: 16,
  );

  Future<bool> speechSettings({bool returnToDraft = true}) =>
      cleanupSettings(_CleanupTool.speech, fromDraft: returnToDraft);

  Future<void> _chooseVoiceProvider(
    String action,
    _CleanupSession state,
    bool Function() current,
    VoidCallback selected,
  ) async {
    final target = online.speechDestination;
    final follow = online.speechFollowsAssistant;
    if (action == 'follow') {
      final last = prefs['speechLastProvider'];
      _setVoiceProfile(
        follow
            ? _voicePreset(
                last is String && providers.containsKey(last)
                    ? last
                    : target.providerId,
              )
            : null,
      );
    } else if (action == 'provider') {
      final picked = await _providerOptions(_vendorType(target.providerId));
      if (!current() || picked == null || target != online.speechDestination) {
        return;
      }
      final preset = picked == _vendorType(target.providerId)
          ? target
          : _voicePreset(picked);
      _setVoiceProfile(preset);
      final found = await savedKey(preset.root);
      if (!current()) return;
      if (!found || picked == 'custom') await _voiceCredentials(found);
    } else if (action == 'key' || action == 'online' && !state.stored) {
      await _voiceCredentials(state.stored);
    } else {
      final active = online.canCleanSpeech;
      await _pickModel(state.stored, voice: true);
      if (current() &&
          active &&
          online.canCleanSpeech &&
          online.speechDestination != target) {
        selected();
      }
    }
  }

  List<Widget> _voiceProviderRows(
    BuildContext ctx,
    _CleanupSession state,
    bool active,
    void Function(String) choose,
  ) {
    final target = online.speechDestination;
    final follow = online.speechFollowsAssistant;
    return [
      _ServiceRow(
        ctx.english ? 'Use assistant settings' : '跟随助手配置',
        () => choose('follow'),
        key: const Key('speech-follow'),
        on: follow,
        icon: Icons.link_rounded,
      ),
      if (!follow) ...[
        _ServiceRow(
          'AI 服务商',
          () => choose('provider'),
          key: const Key('speech-provider'),
          value: target.title,
          icon: Icons.dns_outlined,
        ),
        _ServiceRow(
          'API 密钥',
          () => choose('key'),
          key: const Key('speech-key'),
          value: ctx.uiLabel(
            state.checkingKey == _CleanupTool.speech
                ? '检查中'
                : state.keyFailed
                ? '重试'
                : state.stored
                ? '已保存'
                : '未设置',
          ),
          icon: Icons.key_rounded,
        ),
      ],
      if (active || !follow)
        _ServiceRow(
          '整理模型',
          () => choose('model'),
          key: const Key('speech-model'),
          value: target.model.isEmpty ? ctx.uiLabel('选择') : target.model,
          icon: Icons.auto_awesome_outlined,
        ),
    ];
  }
}

// One route and one local installation, with independent destinations and
// grants. Returning to a draft must never change the other input method.
class _CleanupSession {
  bool? installed, pendingLocal, pendingOnline;
  bool stored = false, keyFailed = false, actionBusy = false;
  _CleanupTool? checkingKey;
  String? savingChoice;
  int keyToken = 0;
}

extension _CleanupPreferences on _OverviewState {
  Future<bool?> _checkCleanupKey(String root) async {
    final String endpoint;
    try {
      endpoint = fixedRoot(root);
    } on ServiceFailure {
      return false;
    }
    try {
      return await device.invokeMethod<bool>('serviceToken', {
            'scope': 'chat:$endpoint',
            'operation': 'exists',
          }) ==
          true;
    } on MissingPluginException {
      return false;
    } on Exception {
      return null;
    }
  }

  Future<bool> cleanupSettings(
    _CleanupTool? initial, {
    bool fromDraft = false,
  }) async {
    assert(!fromDraft || initial != null);
    final draft = fromDraft ? initial : null;
    _CleanupTool? expanded = initial;
    final state = _CleanupSession();
    final anchors = {for (final item in _CleanupTool.values) item: GlobalKey()};
    // Keep the old rows only for the closing animation. Rebuilding them
    // with the other tool's credentials could show the wrong selection.
    final bodies = <_CleanupTool, Widget>{};
    var applied = false;
    var started = false;
    var revealPending = false;
    final ledger = book;
    AiDestination target(_CleanupTool item) =>
        item.voice ? online.speechDestination : online.receiptDestination;

    await preferenceScreen(draft?.title ?? SettingPage.cleanup.title, (
      ctx,
      refresh,
    ) {
      final en = ctx.english;
      bool alive() => mounted && identical(book, ledger) && ctx.mounted;
      bool visible() => alive() && ModalRoute.isCurrentOf(ctx) == true;

      Future<void> load(_CleanupTool item, {bool notifyStart = true}) async {
        final token = ++state.keyToken;
        final destination = target(item);
        state.checkingKey = item;
        state.keyFailed = false;
        state.stored = false;
        if (notifyStart && ctx.mounted) refresh();
        final ready = state.installed ?? await _semanticReady();
        if (!alive() || token != state.keyToken || expanded != item) return;
        state.installed = ready;
        final found = await _checkCleanupKey(destination.root);
        if (!alive() || token != state.keyToken || expanded != item) return;
        if (destination != target(item)) {
          unawaited(load(item));
          return;
        }
        state.checkingKey = null;
        state.keyFailed = found == null;
        state.stored = found == true;
        if (ctx.mounted) refresh();
      }

      if (initial != null && !started) {
        started = true;
        unawaited(load(initial, notifyStart: false));
      }

      void expand(_CleanupTool item) {
        if (state.actionBusy || !visible()) return;
        tick();
        if (expanded == item) {
          expanded = null;
          revealPending = false;
          state.keyToken++;
          state.checkingKey = null;
          state.keyFailed = false;
          state.stored = false;
          refresh();
          return;
        }
        expanded = item;
        revealPending = true;
        markSettingSeen(item.page);
        unawaited(load(item));
      }

      void selected() {
        applied = true;
        if (draft?.voice == true && visible()) Navigator.pop(ctx);
      }

      List<Widget> choices(_CleanupTool item) {
        final destination = target(item);
        final checking = state.checkingKey == item;
        final failed = !checking && state.keyFailed;
        final onlineRequested =
            state.pendingOnline ??
            (item.voice ? online.canCleanSpeech : online.canCleanReceipt);
        final ready =
            !checking && state.stored && validModelId(destination.model);
        final active = ready && onlineRequested;
        final provider = Uri.tryParse(destination.root)?.host ?? '';
        final independent = item.voice && !online.speechFollowsAssistant;
        final route = checking
            ? (en ? 'Checking API key…' : '正在检查密钥…')
            : failed
            ? (en ? 'Could not read API key · Tap to retry' : '暂时无法读取密钥，点此重试')
            : ready
            ? '$provider · ${destination.model}'
            : independent
            ? (state.stored
                  ? (en ? 'Choose a model' : '选择整理模型')
                  : (en ? 'Set up API key' : '配置 API 密钥'))
            : ctx.uiLabel('先配置助手 API');
        final local = state.pendingLocal ?? item.usesModel(prefs);
        final model = state.installed == false
            ? (en ? 'Get Qwen3 · 347 MB' : '下载 Qwen3 · 347 MB')
            : 'Qwen3';
        final basicSelected =
            !local && !active && !(checking && onlineRequested);

        Future<void> choose(String action) async {
          if (state.actionBusy ||
              !visible() ||
              item != expanded ||
              target(item) != destination) {
            return;
          }
          if (action == 'online' && checking) return;
          if (action == 'online' && failed) {
            await load(item);
            return;
          }
          if (action == 'follow' && item.voice) {
            await _chooseVoiceProvider(action, state, visible, selected);
            if (visible() && expanded == item) unawaited(load(item));
            return;
          }
          state.actionBusy = true;
          final offline = action == 'local' || action == 'basic';
          var reload = false;
          try {
            if (offline) {
              final installed = state.installed ?? await _semanticReady();
              if (!visible() || item != expanded) return;
              state.installed = installed;
              final ok = await _localCleanup(
                item,
                action,
                installed,
                onSaving: () {
                  if (!ctx.mounted) return;
                  state.pendingLocal = item.usesModel(prefs);
                  state.pendingOnline = item.voice
                      ? online.canCleanSpeech
                      : online.canCleanReceipt;
                  state.savingChoice = '${item.name}-$action';
                  refresh();
                },
              );
              if (ok && visible()) {
                if (action == 'local') state.installed = true;
                selected();
              }
            } else if (action == 'online' && ready) {
              if (active) {
                selected();
              } else if (await _allowCleanup(item, destination, visible)) {
                selected();
              } else if (visible() && expanded == item) {
                reload = target(item) != destination;
              }
            } else if (action == 'online' && !independent) {
              await assistantSettings(inside: true);
              reload = true;
            } else if (item.voice) {
              await _chooseVoiceProvider(action, state, visible, selected);
              reload = true;
            }
          } finally {
            state.actionBusy = false;
            state.savingChoice = null;
            state.pendingLocal = null;
            state.pendingOnline = null;
            if (ctx.mounted) refresh();
          }
          // Local choices never change a credential. Reflect only the
          // completed choice, without another round trip to the keystore.
          if (reload && visible() && expanded == item) {
            await load(item);
          }
        }

        final onlineTitle = item.voice
            ? '在线整理'
            : (en ? 'Online · Assistant API' : '在线整理 · 跟随助手');
        // An already connected voice provider can be selected immediately.
        // Keep its full disclosure here. Image sharing always asks separately.
        final scope = item.voice && ready
            ? item.disclosure(en)
            : item.sharedData(en);
        final detail = '$scope\n$route';
        final onlineKey = Key('${item.name}-online');
        return [
          if (item.voice) _SpeechPackRow(this),
          _PreferenceChoice(
            '快速整理',
            () => choose('basic'),
            basicSelected,
            detail: item.quick(en),
            icon: LucideIcons.zap,
            busy: state.savingChoice == '${item.name}-basic',
            key: Key('${item.name}-basic'),
          ),
          _PreferenceChoice(
            '端侧模型',
            () => choose('local'),
            local,
            detail: '${item.local(en)} · $model',
            icon: LucideIcons.sparkles,
            busy: state.savingChoice == '${item.name}-local',
            key: Key('${item.name}-local'),
          ),
          if (ready)
            _PreferenceChoice(
              onlineTitle,
              () => choose('online'),
              active,
              detail: detail,
              icon: LucideIcons.globe,
              key: onlineKey,
            )
          else
            _ServiceRow(
              onlineTitle,
              () => choose('online'),
              detail: detail,
              icon: LucideIcons.globe,
              busy: checking,
              chevron: !failed,
              trailing: failed
                  ? Icon(Icons.refresh_rounded, size: 19, color: ctx.link)
                  : null,
              key: onlineKey,
            ),
          if (item.voice) ..._voiceProviderRows(ctx, state, active, choose),
        ];
      }

      Widget group(_CleanupTool item) {
        if (draft != null) {
          return _Section.preferences(choices(item), title: item.purpose(en));
        }
        final open = expanded == item;
        if (open) {
          bodies[item] = Column(
            children: [
              if (ctx.classic)
                Divider(
                  indent: 50,
                  height: .5,
                  thickness: .5,
                  color: ctx.text.withValues(alpha: .10),
                ),
              _Section.preferences(choices(item), space: 0),
            ],
          );
        }
        void reveal() {
          if (!open) {
            bodies.remove(item);
            return;
          }
          if (!revealPending) return;
          revealPending = false;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            final section = anchors[item]?.currentContext;
            if (!visible() || section == null || expanded != item) return;
            final scroll = Scrollable.of(section).position;
            if (scroll.isScrollingNotifier.value) return;
            final height = section.size?.height ?? 0;
            Scrollable.ensureVisible(
              section,
              alignmentPolicy: height > scroll.viewportDimension
                  ? ScrollPositionAlignmentPolicy.explicit
                  : ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
              duration: _ControlMotion.of(
                ctx,
                _ControlMotion.fold,
                reduce: reduce,
              ),
              curve: _ControlMotion.curve,
            );
          });
        }

        return KeyedSubtree(
          key: anchors[item],
          child: _Section([
            Semantics(
              expanded: open,
              child: _ServiceRow(
                item.title,
                () => expand(item),
                detail: open ? item.purpose(en) : item.summary(en),
                value: open
                    ? ''
                    : item.voice
                    ? speechModeLabel
                    : receiptModeLabel,
                icon: item.voice ? LucideIcons.mic : LucideIcons.image,
                key: Key(item.voice ? 'cleanup-voice' : 'receipt-settings'),
                chevron: false,
                trailing: AnimatedRotation(
                  turns: open ? .5 : 0,
                  duration: _ControlMotion.of(
                    ctx,
                    _ControlMotion.fold,
                    reduce: reduce,
                  ),
                  curve: _ControlMotion.foldCurve,
                  child: Icon(
                    Icons.expand_more_rounded,
                    size: 22,
                    color: open ? ctx.link : ctx.secondary,
                  ),
                ),
              ),
            ),
            _Fold(
              open: open,
              reduce: reduce,
              onEnd: reveal,
              child: bodies[item] ?? const SizedBox.shrink(),
            ),
          ]),
        );
      }

      final active = expanded;
      Future<void> remove() async {
        if (state.actionBusy || !visible() || active == null) return;
        state.actionBusy = true;
        try {
          if (await _localCleanup(active, 'remove', true) && visible()) {
            state.installed = false;
            refresh();
          }
        } finally {
          state.actionBusy = false;
          if (ctx.mounted) refresh();
        }
      }

      return [
        if (draft != null)
          group(draft)
        else
          for (final item in _CleanupTool.values) group(item),
        if (active != null && state.installed == true)
          _Section.preferences([
            _ServiceRow(
              '移除端侧模型',
              remove,
              key: Key('${active.name}-remove'),
              value: 'Qwen3 · 347 MB',
              icon: Icons.delete_outline_rounded,
            ),
          ], title: en ? 'Shared by speech and images' : '语音与图片共用'),
      ];
    });
    return applied;
  }
}

extension _SharedCleanup on _OverviewState {
  Future<bool> _semanticReady() async {
    try {
      return await device.invokeMethod<bool>('semanticReady') == true;
    } on Exception {
      return false;
    }
  }

  Future<bool> _localCleanup(
    _CleanupTool tool,
    String mode,
    bool installed, {
    VoidCallback? onSaving,
  }) async {
    if (mode == 'remove') {
      final en = context.english;
      final effects = [
        if (localSemantics) en ? 'Voice will use quick cleanup.' : '语音将恢复快速整理。',
        if (localReceiptSemantics)
          en ? 'Receipts will use quick cleanup.' : '图片将恢复快速整理。',
      ];
      if (!await confirmAction(
        en ? 'Remove the shared model?' : '移除端侧模型？',
        effects.isEmpty
            ? (en ? 'Free up 347 MB.' : '释放约 347 MB 空间。')
            : effects.join(en ? ' ' : ''),
        action: en ? 'Remove' : '移除',
        danger: true,
      )) {
        return false;
      }
      if (!mounted) return false;
      try {
        if (await device.invokeMethod<bool>('semanticRemove') != true) {
          throw const FormatException();
        }
        if (!mounted) return false;
        if (_CleanupTool.values.any((item) => item.usesModel(prefs))) {
          change(() {
            for (final item in _CleanupTool.values) {
              if (item.usesModel(prefs)) prefs[item.key] = item.basic;
            }
          });
          unawaited(persist(settingsOnly: true));
        }
        return true;
      } on Exception {
        if (mounted) notice(en ? 'Could not remove model' : '移除失败');
      }
      return false;
    }
    if (mode == 'local' && !installed) {
      final source = await serviceSheet<String>(
        (ctx) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            serviceTitle('Qwen3 · 347 MB'),
            _ServiceRow(
              '下载模型',
              () => Navigator.pop(ctx, 'download'),
              key: const Key('semantic-download'),
              icon: Icons.download_rounded,
              detail: ctx.uiLabel('Hugging Face · 建议使用 Wi-Fi'),
            ),
            _ServiceRow(
              '从文件导入',
              () => Navigator.pop(ctx, 'file'),
              icon: Icons.folder_open_rounded,
              key: const Key('semantic-file'),
            ),
            _ServiceRow(
              '复制下载链接',
              () => Navigator.pop(ctx, 'url'),
              icon: Icons.link_rounded,
              key: const Key('semantic-url'),
            ),
          ],
        ),
      );
      if (!mounted || source == null) return false;
      if (source == 'url') {
        try {
          final url = await device.invokeMethod<String>('semanticUrl');
          if (url != null) {
            await Clipboard.setData(ClipboardData(text: url));
            if (mounted) notice(context.uiLabel('已复制模型下载链接'));
          }
        } on Exception {
          if (mounted) notice(context.uiLabel('无法复制链接'));
        }
        return false;
      }
      final ok = await serviceSheet<bool>(
        (ctx) => _SemanticDownload(file: source == 'file'),
      );
      if (!mounted || ok != true) {
        if (mounted && ok == false) {
          notice(
            context.uiLabel(source == 'file' ? '文件不匹配，请使用指定模型' : '下载失败，可从文件导入'),
          );
        }
        return false;
      }
    }
    if (!mounted) return false;
    onSaving?.call();
    return _savePreference(tool.key, mode == 'local' ? 'local-v1' : tool.basic);
  }
}

class _SemanticDownload extends StatefulWidget {
  const _SemanticDownload({required this.file});
  final bool file;
  @override
  State<_SemanticDownload> createState() => _SemanticDownloadState();
}

class _SemanticDownloadState extends State<_SemanticDownload> {
  Timer? poll;
  bool finished = false, checking = false;
  int progress = 0;
  @override
  void initState() {
    super.initState();
    poll = Timer.periodic(const Duration(milliseconds: 400), (_) async {
      if (checking || finished) return;
      checking = true;
      try {
        final n = await device.invokeMethod<int>('semanticProgress');
        if (mounted && n != null && n >= 0) setState(() => progress = n);
      } on Exception {
        /* Install reports its own result. */
      } finally {
        checking = false;
      }
    });
    start();
  }

  Future<void> start() async {
    bool? ok;
    try {
      ok = await device.invokeMethod<bool>(
        widget.file ? 'pickSemantic' : 'semanticInstall',
      );
    } on Exception {
      ok = false;
    }
    finished = true;
    if (mounted && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.pop(context, ok);
    }
  }

  @override
  void dispose() {
    poll?.cancel();
    if (!finished) {
      unawaited(device.invokeMethod<void>('semanticCancel').catchError((_) {}));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Qwen3 · $progress%',
                style: type(17, weight: semibold),
              ),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(context.uiLabel('取消')),
            ),
          ],
        ),
        LinearProgressIndicator(value: progress / 100),
      ],
    ),
  );
}
