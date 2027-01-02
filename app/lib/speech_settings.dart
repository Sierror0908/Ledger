part of 'main.dart';

// Speech and receipt cleanup opt in to online processing independently.
enum _CleanupTool {
  speech('speechCleanup', ''),
  receipt('receiptCleanup', 'basic');

  const _CleanupTool(this.key, this.basic);
  final String key, basic;
  bool get voice => this == speech;
  SettingPage get page => voice ? SettingPage.speech : SettingPage.receipt;
  String get title => voice ? '语音整理' : '图片整理';

  String purpose(bool en) => voice
      ? en
            ? 'Transcribed on device. Say one entry at a time and review before saving.'
            : '录音在本机转写。一次说一笔，确认后才入账'
      : en
      ? 'Text read on device (OCR). Review drafts before saving.'
      : '本机提取文字（OCR），草稿确认后才入账';

  String summary(bool en) =>
      voice ? (en ? 'On device' : '本机转写') : (en ? 'On device' : '本机识别');

  String quick(bool en) => voice
      ? en
            ? 'Use offline rules for amounts and income or expenses'
            : '按本机规则识别金额和收支'
      : en
      ? 'Match amounts and merchants with offline rules'
      : '按本机规则匹配金额和商家';

  String sharedData(bool en) => voice
      ? en
            ? 'Sends the full transcript, including amounts'
            : '仅发送转写全文（含金额）'
      : en
      ? 'Sends filtered receipt text that may include personal information'
      : '发送筛选后的账单文字，可能含个人信息';

  String disclosure(bool en) {
    if (voice) {
      return en
          ? '${sharedData(en)}. Audio and ledger stay on this device.'
          : '${sharedData(en)}，不上传录音和账本。';
    }
    return en
        ? 'Sends filtered receipt text that may include amounts, dates, merchants, payment methods and personal information. Images and ledger stay on this device.\nFor images shared from another app, tap “Online” on the review screen to send text.'
        : '发送筛选后的账单文字，可能含金额、日期、消费对象、付款方式和个人信息。原图和账本不上传。\n从其他应用分享的图片，在核对页点「在线整理」才会发送文字。';
  }
}

extension _SpeechOptions on _OverviewState {
  String get speechModeLabel => online.canCleanSpeech ? '在线' : '快速整理';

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

// Returning to a draft must never change the other input method.
class _CleanupSession {
  bool? pendingOnline;
  bool stored = false, keyFailed = false, actionBusy = false;
  _CleanupTool? checkingKey;
  _CleanupTool? savingChoice;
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

      final compact = MediaQuery.sizeOf(ctx).height < 600;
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
        final basicSelected = !active && !(checking && onlineRequested);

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
          var reload = false;
          try {
            if (action == 'basic') {
              state.pendingOnline = onlineRequested;
              state.savingChoice = item;
              refresh();
              if (await _savePreference(item.key, item.basic) && visible()) {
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
            state.pendingOnline = null;
            if (ctx.mounted) refresh();
          }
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
          KeyedSubtree(
            key: anchors[item],
            child: _PreferenceChoice(
              '快速整理',
              () => choose('basic'),
              basicSelected,
              detail: compact
                  ? (en ? 'Offline rules' : '本机规则识别')
                  : item.quick(en),
              icon: LucideIcons.zap,
              busy: state.savingChoice == item,
              key: Key('${item.name}-basic'),
            ),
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
              _LegacyModelCleanup(this),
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
            // Reveal the first action without jumping past the group header
            // when the disclosure text wraps on compact screens.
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
          key: ValueKey(item),
          child: _Section([
            Semantics(
              expanded: open,
              child: _ServiceRow(
                item.title,
                () => expand(item),
                detail: open && !compact ? item.purpose(en) : item.summary(en),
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

      return [
        if (draft != null)
          group(draft)
        else
          for (final item in _CleanupTool.values) group(item),
      ];
    });
    return applied;
  }
}
