part of 'main.dart';

/// Available only on upgrades that still have a private model copy. The
/// offline dictation pack is separate and is never part of this cleanup.
class _LegacyModelCleanup extends StatefulWidget {
  const _LegacyModelCleanup(this.owner);
  final _OverviewState owner;
  @override
  State<_LegacyModelCleanup> createState() => _LegacyModelCleanupState();
}

class _LegacyModelCleanupState extends State<_LegacyModelCleanup> {
  bool available = false, busy = false;
  @override
  void initState() {
    super.initState();
    check();
  }

  Future<void> check() async {
    try {
      final found = await device.invokeMethod<bool>('semanticReady');
      if (mounted && found == true) setState(() => available = true);
    } on Exception {
      // No legacy storage on this platform.
    }
  }

  Future<void> remove() async {
    if (busy) return;
    final owner = widget.owner;
    final en = context.english;
    setState(() => busy = true);
    try {
      final ok = await owner.confirmAction(
        en ? 'Remove the old model?' : '清理旧版整理模型？',
        en
            ? 'Deletes the app’s old model copy and cache. Your original files, speech pack and ledger are kept.'
            : '只清理应用内的旧模型副本和缓存。保留原文件、语音识别包和账本。',
        action: en ? 'Remove' : '清理',
        danger: true,
      );
      if (!ok || !mounted || !owner.mounted) return;
      if (await device.invokeMethod<bool>('semanticRemove') != true) {
        throw const FormatException();
      }
      if (mounted) setState(() => available = false);
    } on Exception {
      if (owner.mounted) {
        owner.notice(en ? 'Cleanup failed. Try again.' : '清理失败，请重试');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!available) return const SizedBox.shrink();
    return TextButton(
      key: const Key('legacy-model-remove'),
      onPressed: busy ? null : remove,
      child: Text(context.english ? 'Remove old cleanup model' : '清理旧版整理模型'),
    );
  }
}
