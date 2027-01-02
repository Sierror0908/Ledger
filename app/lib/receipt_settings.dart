part of 'main.dart';

extension _ReceiptOptions on _OverviewState {
  bool get localReceiptSemantics => _CleanupTool.receipt.usesModel(prefs);
  String get receiptModeLabel => online.canCleanReceipt
      ? '在线'
      : localReceiptSemantics
      ? '端侧模型'
      : '快速整理';

  Future<void> receiptSettings({bool fromDraft = false}) async {
    await cleanupSettings(_CleanupTool.receipt, fromDraft: fromDraft);
  }
}

// Both tools use the same network permission, but never share payload consent.
extension _CleanupConsent on _OverviewState {
  // A key or the other tool's grant never authorizes this destination.
  Future<bool> _allowCleanup(
    _CleanupTool item,
    AiDestination target,
    bool Function() current,
  ) async {
    final enabled = online.enabled(Online.chat);
    final en = context.english;
    final host = Uri.tryParse(target.root)?.host ?? '';
    // Voice already displays the full scope and selected endpoint at the
    // choice. Receipt filtering has a separate confirmation even when online.
    if (!item.voice || !enabled) {
      final ok = await confirmAction(
        item.voice
            ? (en ? 'Allow online speech cleanup?' : '允许语音在线整理？')
            : (en ? 'Allow online receipt cleanup?' : '允许图片在线整理？'),
        [
          '$host · ${target.model}',
          item.disclosure(en),
          if (!enabled)
            en
                ? 'This enables network access for the assistant.'
                : '同时允许 AI 助手联网。',
        ].join('\n'),
        action: en ? 'Allow' : '允许',
      );
      if (!ok || !current()) return false;
    }
    if (!await _hasCredential(target) ||
        !current() ||
        target !=
            (item.voice
                ? online.speechDestination
                : online.receiptDestination) ||
        enabled != online.enabled(Online.chat)) {
      return false;
    }
    final consent = target.consent;
    change(() {
      if (!enabled) online.setAllowed(Online.chat, true);
      if (item.voice) {
        final follows =
            online.speechFollowsAssistant && target == online.assistant;
        online.selectVoice(follows ? null : target);
      }
      prefs[item.key] = consent;
    });
    unawaited(persist(settingsOnly: true));
    return true;
  }
}
