part of 'main.dart';

extension _ReceiptOptions on _OverviewState {
  String get receiptModeLabel => online.canCleanReceipt ? '在线' : '快速整理';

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
    // The previous receipt grant covered only a handful of names. It can
    // explain a new prompt, but must never authorize the broader OCR payload.
    final renewingReceipt = !item.voice && prefs[item.key] == target.consent;
    if (!item.voice || !enabled) {
      final ok = await confirmAction(
        item.voice
            ? (en ? 'Allow online speech cleanup?' : '允许语音在线整理？')
            : (en ? 'Allow online receipt cleanup?' : '允许图片在线整理？'),
        [
          '$host · ${target.model}',
          if (renewingReceipt)
            en
                ? 'Receipt cleanup now sends more than names. Please review the change.'
                : '图片整理要发送的内容已超出商家或商品名称，请重新确认。',
          item.disclosure(en),
          if (item.voice)
            en
                ? 'Say one entry at a time. Review the draft before saving.'
                : '一次记一笔，多笔请分开说。草稿确认后才入账。'
          else
            en
                ? 'Review one or more drafts before saving.'
                : '整理成一笔或多笔草稿，确认后才入账。',
          if (!enabled)
            en
                ? 'This enables network access for the assistant.'
                : '同时允许 AI 助手联网。',
        ].join('\n'),
        action: en ? 'Allow' : '允许',
      );
      if (!ok || !current()) return false;
    }
    if (!await savedKey(target.root) ||
        !current() ||
        target !=
            (item.voice
                ? online.speechDestination
                : online.receiptDestination) ||
        enabled != online.enabled(Online.chat)) {
      return false;
    }
    final consent = item.voice ? target.consent : online.receiptScope;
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
