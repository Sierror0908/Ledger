part of 'main.dart';

// This pack transcribes audio. It does not select or install a cleanup model.
extension _SpeechPack on _OverviewState {
  Future<bool> _speechPackReady() async {
    try {
      return await device.invokeMethod<bool>('speechReady') == true;
    } on Exception {
      return false;
    }
  }

  Future<void> speechPackSettings() async {
    final installed = await _speechPackReady();
    if (mounted) await _offerSpeechPack(installed: installed);
  }

  Future<void> _offerSpeechPack({bool installed = false}) =>
      serviceSheet<void>((_) => _SpeechPackPanel(this, installed: installed));
}

Future<Map<String, dynamic>?> _speechTask() =>
    device.invokeMapMethod<String, dynamic>('speechDownloadStatus');

// Only a visible, foreground page watching an active transfer needs updates.
class _SpeechPackRow extends StatefulWidget {
  const _SpeechPackRow(this.owner, {this.network = false});
  final _OverviewState owner;
  final bool network;

  @override
  State<_SpeechPackRow> createState() => _SpeechPackRowState();
}

class _SpeechPackRowState extends State<_SpeechPackRow>
    with WidgetsBindingObserver {
  Timer? poll;
  bool current = false;
  int revision = 0;
  String? phase;
  int progress = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = ModalRoute.isCurrentOf(context) ?? true;
    if (current == visible) return;
    current = visible;
    unawaited(refresh());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) =>
      unawaited(refresh());

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    poll?.cancel();
    super.dispose();
  }

  Future<void> refresh() async {
    final stamp = ++revision;
    poll?.cancel();
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (!current ||
        (lifecycle != null && lifecycle != AppLifecycleState.resumed)) {
      return;
    }
    Map<String, dynamic>? task;
    try {
      task = await _speechTask();
    } on Exception {
      // Older hosts only expose the final installed state.
    }
    if (!mounted || stamp != revision) return;
    final state =
        task?['phase'] ??
        (await widget.owner._speechPackReady() ? 'done' : 'idle');
    if (!mounted || stamp != revision) return;
    final value = task?['progress'];
    final percent = value is num ? (value.clamp(0, 1) * 100).floor() : 0;
    if (phase != state || progress != percent) {
      setState(() {
        phase = state;
        progress = percent;
      });
    }
    if (const {
      'queued',
      'retry',
      'downloading',
      'verifying',
      'installing',
    }.contains(state)) {
      poll = Timer(const Duration(seconds: 1), refresh);
    }
  }

  @override
  Widget build(BuildContext context) {
    final en = context.english;
    final label = switch (phase) {
      null => '',
      'done' => en ? 'Installed' : '已安装',
      'failed' => en ? 'Retry' : '重试',
      'paused' => en ? 'Resume · $progress%' : '继续下载 · $progress%',
      'queued' => en ? 'Queued' : '等待下载',
      'retry' => en ? 'Retry pending' : '等待重试',
      'downloading' => en ? 'Downloading · $progress%' : '正在下载 · $progress%',
      'verifying' => en ? 'Verifying · $progress%' : '正在校验 · $progress%',
      'installing' => en ? 'Installing · $progress%' : '正在安装 · $progress%',
      _ when widget.network => en ? 'Download or import' : '下载或导入',
      _ => en ? 'Install' : '安装',
    };
    final key = Key(widget.network ? 'net-speech-pack' : 'speech-pack');
    final title = context.uiLabel('语音识别包');
    final manage = widget.owner.speechPackSettings;
    return widget.network && !widget.owner.classic
        ? _Option(
            title,
            manage,
            key: key,
            icon: Icons.mic_none_rounded,
            value: label,
          )
        : _ServiceRow(
            title,
            manage,
            key: key,
            icon: LucideIcons.mic,
            value: label,
          );
  }
}

class _SpeechPackPanel extends StatefulWidget {
  const _SpeechPackPanel(this.owner, {required this.installed});
  final _OverviewState owner;
  final bool installed;

  @override
  State<_SpeechPackPanel> createState() => _SpeechPackPanelState();
}

class _SpeechPackPanelState extends State<_SpeechPackPanel>
    with WidgetsBindingObserver {
  late bool installed = widget.installed;
  String? action, failure, failedSource, ticket, phase;
  Timer? poll;
  int revision = 0;
  bool cancelling = false;
  int? cancelledStart;
  bool get current =>
      mounted &&
      widget.owner.mounted &&
      ModalRoute.isCurrentOf(context) == true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (!installed) unawaited(readStatus());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    poll?.cancel();
    if (state == AppLifecycleState.resumed &&
        !installed &&
        !cancelling &&
        (ticket != null || action == null)) {
      unawaited(readStatus());
    }
  }

  void schedulePoll() {
    poll?.cancel();
    if (ticket == null || action == null || cancelling) return;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != null && lifecycle != AppLifecycleState.resumed) {
      return;
    }
    poll = Timer(const Duration(milliseconds: 800), readStatus);
  }

  Future<void> readStatus() async {
    final stamp = ++revision;
    try {
      final status = await _speechTask();
      if (!mounted || !widget.owner.mounted || stamp != revision) return;
      if (status != null) {
        renderStatus(status);
      } else if (ticket != null) {
        // A cancellation from the notification also removes the pending task.
        setState(() {
          action = ticket = phase = failure = failedSource = null;
        });
      }
    } on Exception {
      if (mounted && stamp == revision) schedulePoll();
    }
  }

  void renderStatus(Map<dynamic, dynamic> status) {
    final id = status['ticket'];
    final source = status['source'];
    final state = status['phase'];
    if (id is! String ||
        (source != 'download' && source != 'github') ||
        state is! String) {
      return;
    }
    final percent = status['progress'];
    if (percent is num) {
      widget.owner.speechPackProgress.value = percent.clamp(0, 1).toDouble();
    }
    if (state == 'done') {
      finish(true, null, announce: action != null);
      return;
    }
    if (state == 'failed' || state == 'paused') {
      final error = status['error'];
      setState(() {
        failure = state == 'paused'
            ? 'paused'
            : error == 'speechArchive'
            ? 'verify'
            : error is String && error.isNotEmpty
            ? error
            : 'speechDownload';
        failedSource = source as String;
        ticket = id;
        phase = action = null;
      });
      return;
    }
    if (ticket != id || phase != state) {
      setState(() {
        action = source as String;
        ticket = id;
        phase = state;
        failure = failedSource = null;
      });
    }
    schedulePoll();
  }

  void close() {
    poll?.cancel();
    revision++;
    // A picked document is tied to this Activity's grant. Downloads have
    // their own scheduled lifetime and stop only on an explicit cancellation.
    if (action == 'import') {
      unawaited(
        device.invokeMethod<void>('speechCancelInstall').catchError((_) {}),
      );
    }
    action = null;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    close();
    super.dispose();
  }

  Future<void> cancel() async {
    if (!current || cancelling) return;
    final id = ticket;
    if (id == null && action != 'import') cancelledStart = revision;
    revision++;
    poll?.cancel();
    setState(() => cancelling = true);
    bool stopped = false;
    try {
      final result = await device.invokeMethod<Object?>(
        'speechCancelInstall',
        id,
      );
      stopped = id == null || result == true;
    } on Exception {
      stopped = false;
    }
    if (!mounted) return;
    setState(() {
      cancelling = false;
      if (stopped) action = ticket = failure = failedSource = phase = null;
    });
    if (!stopped) await readStatus();
  }

  Future<void> install(String method) async {
    if (!current || action != null || installed || cancelling) return;
    final stamp = ++revision;
    widget.owner.speechPackProgress.value = 0;
    setState(() {
      action = method;
      failure = phase = ticket = failedSource = null;
    });
    try {
      final reply = await device.invokeMethod<Object?>('speechInstall', method);
      // A tap can precede the platform reply assigning this job its ticket.
      if (stamp == cancelledStart &&
          reply is Map &&
          reply['ticket'] is String) {
        await device.invokeMethod<Object?>(
          'speechCancelInstall',
          reply['ticket'],
        );
        return;
      }
      if (!mounted || !widget.owner.mounted || stamp != revision) return;
      if (reply is Map) {
        renderStatus(reply);
      } else {
        finish(reply == true, null);
      }
    } on PlatformException catch (e) {
      if (!mounted || stamp != revision) return;
      if (e.code == 'busy' && method != 'import') {
        finish(false, 'busy');
        await readStatus();
      } else {
        finish(
          false,
          e.code == 'speechArchive' && method != 'import' ? 'verify' : e.code,
        );
      }
    } on Exception {
      if (mounted && stamp == revision) finish(false, 'unavailable');
    }
  }

  void finish(bool ok, String? error, {bool announce = true}) {
    poll?.cancel();
    setState(() {
      installed = ok;
      failure = error;
      failedSource = error == null ? null : action;
      action = phase = ticket = null;
    });
    if (ok && announce && current) {
      final message = widget.owner.holdVoice
          ? (context.english ? 'Installed. Hold + to speak.' : '已安装，按住＋说话')
          : (context.english
                ? 'Installed. Tap the mic to speak.'
                : '已安装，点麦克风说话');
      Navigator.pop(context);
      widget.owner.notice(message);
    }
  }

  Future<void> remove() async {
    if (!current || action != null || !installed) return;
    final en = context.english;
    final confirmed = await widget.owner.confirmAction(
      en ? 'Remove speech pack?' : '移除语音识别包？',
      en ? 'Reinstall to use voice entry again.' : '再次使用语音记账时需重新安装。',
      action: en ? 'Remove' : '移除',
      danger: true,
    );
    if (!confirmed || !current) return;
    setState(() {
      action = 'remove';
      failure = null;
    });
    bool ok = false;
    try {
      ok = await device.invokeMethod<bool>('speechRemove') == true;
    } on Exception {
      ok = false;
    }
    if (!mounted) return;
    setState(() {
      installed = !ok;
      action = null;
      failure = ok ? null : 'remove';
    });
  }

  String errorText(String code, bool en) => switch (code) {
    'speechArchive' =>
      en
          ? 'Invalid speech pack. Choose the original Ledger ZIP.'
          : '识别包无效，请选择 Ledger 发布的 ZIP',
    'verify' =>
      en ? 'Verification failed. Retry or switch sources.' : '校验失败，可重试或换个来源',
    'paused' => en ? 'Interrupted' : '任务已中断',
    'speechStorage' => en ? 'Not enough storage' : '存储空间不足',
    'speechDownload' =>
      en ? 'Download failed. Retry or switch sources.' : '下载失败，可重试或换个来源',
    'speechImport' => en ? 'Cannot read this file' : '无法读取文件，请重新选择',
    'busy' => en ? 'Busy. Try again later.' : '正在使用，请稍后再试',
    'remove' => en ? 'Could not remove speech pack' : '移除失败，请重试',
    _ => en ? 'Could not install speech pack' : '安装失败，请重试',
  };

  @override
  Widget build(BuildContext context) {
    final en = context.english;
    final working = action != null && action != 'remove';
    final paused = failure == 'paused';
    final resume = paused
        ? ' · ${(widget.owner.speechPackProgress.value * 100).floor()}%'
        : '';
    return PopScope<Object?>(
      onPopInvokedWithResult: (popped, _) {
        if (popped) close();
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          widget.owner.serviceTitle(context.uiLabel('语音识别包')),
          Text(
            en ? 'X-ASR · Offline Chinese and English' : 'X-ASR · 中英文离线识别',
            style: type(14, color: context.secondary),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 12),
          if (failure != null)
            Padding(
              padding: const EdgeInsets.all(10),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  '${errorText(failure!, en)}$resume',
                  textAlign: TextAlign.center,
                  style: type(
                    14,
                    color: paused
                        ? context.secondary
                        : Theme.of(context).colorScheme.error,
                  ),
                ),
              ),
            ),
          if (working)
            ValueListenableBuilder<double>(
              valueListenable: widget.owner.speechPackProgress,
              builder: (ctx, value, _) {
                final label = switch (phase) {
                  'queued' => en ? 'Waiting to download' : '等待下载',
                  'retry' => en ? 'Waiting to retry' : '等待重试',
                  'verifying' => en ? 'Verifying' : '正在校验',
                  'installing' => en ? 'Installing' : '正在安装',
                  _ when action == 'download' => en ? 'ModelScope' : '魔搭',
                  _ when action == 'github' => 'GitHub',
                  _ => en ? 'Importing' : '正在导入',
                };
                return Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      Text(
                        '$label · ${(value * 100).floor()}%',
                        style: type(16, weight: semibold),
                      ),
                      const SizedBox(height: 12),
                      LinearProgressIndicator(
                        key: const Key('speech-pack-progress'),
                        value: value,
                      ),
                      if (ticket != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          en
                              ? 'Download and installation continue in the background.'
                              : '离开后仍会在后台下载并安装',
                          textAlign: TextAlign.center,
                          style: type(14, color: ctx.secondary),
                        ),
                      ],
                    ],
                  ),
                );
              },
            )
          else if (installed)
            _ServiceRow(
              en ? 'Remove speech pack' : '移除语音识别包',
              remove,
              key: const Key('speech-pack-remove'),
              icon: Icons.delete_outline_rounded,
              busy: action == 'remove',
              chevron: false,
            )
          else ...[
            _ServiceRow(
              switch (failedSource) {
                'download' when paused => en ? 'Resume ModelScope' : '继续魔搭下载',
                'download' => en ? 'Retry ModelScope' : '重试魔搭下载',
                _ => en ? 'ModelScope · Recommended' : '魔搭下载 · 推荐',
              },
              () => install('download'),
              detail: en ? '~128 MiB · Auto-install' : '约 128 MiB · 后台安装',
              key: const Key('speech-pack-download'),
              icon: Icons.download_rounded,
            ),
            _ServiceRow(
              switch (failedSource) {
                'github' when paused => en ? 'Resume GitHub' : '继续 GitHub 下载',
                'github' => en ? 'Retry GitHub' : '重试 GitHub 下载',
                _ => en ? 'GitHub · Alternate' : 'GitHub 备用下载',
              },
              () => install('github'),
              detail: en ? '124 MiB · Auto-install' : '124 MiB · 后台安装',
              key: const Key('speech-pack-github'),
              icon: Icons.cloud_download_outlined,
            ),
            _ServiceRow(
              en ? 'Import ZIP' : '导入 ZIP',
              () => install('import'),
              detail: en
                  ? 'Original Ledger ZIP · Do not unzip'
                  : '仅限 Ledger 语音包，无需解压',
              key: const Key('speech-pack-import'),
              icon: Icons.folder_open_rounded,
            ),
          ],
          if (working && action != 'import') ...[
            TextButton(
              key: const Key('speech-pack-background'),
              onPressed: () => Navigator.pop(context),
              child: Text(en ? 'Continue in background' : '后台继续'),
            ),
            const SizedBox(height: 8),
          ],
          if (working || (ticket != null && failure != null))
            TextButton(
              key: const Key('speech-pack-cancel'),
              onPressed: cancelling ? null : cancel,
              child: Text(
                action == 'import'
                    ? context.uiLabel('取消')
                    : working
                    ? (en ? 'Cancel download' : '取消下载')
                    : (en ? 'Discard download' : '清除下载任务'),
              ),
            ),
          if (!working && ticket != null) const SizedBox(height: 8),
          if (!working)
            TextButton(
              key: const Key('speech-pack-later'),
              onPressed: action == 'remove'
                  ? null
                  : () => Navigator.pop(context),
              child: Text(
                installed ? context.uiLabel('完成') : (en ? 'Not now' : '稍后'),
              ),
            ),
        ],
      ),
    );
  }
}
