part of 'main.dart';

extension _Capture on _OverviewState {
  Future<String?> dictate() async {
    var active = true, stopping = false, missing = false;
    speechProgress.value = null;
    String? trouble;
    final value = await serviceSheet<String>(
      (ctx) => StatefulBuilder(
        builder: (ctx, rebuild) {
          bool current() => ctx.mounted && ModalRoute.isCurrentOf(ctx) == true;
          // Keep the existing sheet and the form underneath. Installing is
          // never consent to start a recording or request a permission.
          if (missing) return _SpeechPackPanel(this, installed: false);
          if (active) {
            active = false;
            WidgetsBinding.instance.addPostFrameCallback((_) async {
              if (!current()) return;
              try {
                final text = await device.invokeMethod<String>('dictate');
                if (!ctx.mounted || !current()) return;
                if (text != null && text.trim().isNotEmpty) {
                  Navigator.pop(ctx, text);
                  return;
                }
                trouble = '没听清，再说一次';
              } on PlatformException catch (e) {
                if (e.code == 'speechMissing') {
                  if (current()) rebuild(() => missing = true);
                  return;
                }
                trouble = e.message ?? '请改用键盘输入';
              } on MissingPluginException {
                trouble = '请改用键盘输入';
              }
              if (current()) {
                rebuild(() {
                  stopping = false;
                });
              }
            });
          }
          return ValueListenableBuilder(
            valueListenable: speechProgress,
            builder: (context, text, _) {
              final ready = text != null && trouble == null;
              final title = trouble != null
                  ? ctx.uiLabel(trouble!)
                  : text == null
                  ? ctx.uiLabel('准备离线语音…')
                  : text.isEmpty
                  ? online.canCleanSpeech
                        ? (ctx.english
                              ? 'Speak one or more entries'
                              : '可以连续说多笔收支')
                        : ctx.uiLabel('请说一笔收支')
                  : hidden
                  ? ctx.uiLabel('金额已隐藏')
                  : text;
              return Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        IconButton(
                          tooltip: ctx.uiLabel('取消'),
                          icon: const Icon(Icons.close_rounded),
                          onPressed: () => Navigator.pop(ctx),
                        ),
                        Expanded(
                          child: Text(
                            online.canCleanSpeech
                                ? (ctx.english
                                      ? 'Offline · Online cleanup'
                                      : '本机识别 · 在线整理')
                                : (ctx.english
                                      ? 'Offline recognition'
                                      : '本机识别'),
                            textAlign: TextAlign.center,
                            style: type(14, color: ctx.secondary),
                          ),
                        ),
                        const SizedBox(width: 48),
                      ],
                    ),
                    Icon(Icons.graphic_eq_rounded, size: 42, color: ctx.link),
                    const SizedBox(height: 14),
                    Text(
                      title,
                      style: type(18, weight: strong),
                      textAlign: TextAlign.center,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (trouble == null && (text ?? '').isEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        online.canCleanSpeech
                            ? (ctx.english
                                  ? 'Lunch 25 yuan, metro 4 yuan'
                                  : '午餐 25 元，地铁 4 块')
                            : ctx.english
                            ? 'Taxi 36 yuan yesterday'
                            : '昨天打车 36 块，用微信',
                        style: type(14, color: ctx.secondary),
                      ),
                    ],
                    const SizedBox(height: 20),
                    Row(
                      children: [
                        Expanded(
                          child: _Button(
                            '键盘输入',
                            () => Navigator.pop(ctx, ''),
                            fill: true,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: _Button(
                            trouble != null
                                ? '重试'
                                : stopping
                                ? '识别中'
                                : '说好了',
                            trouble != null
                                ? () {
                                    speechProgress.value = null;
                                    rebuild(() {
                                      active = true;
                                      trouble = null;
                                    });
                                  }
                                : !ready || stopping
                                ? null
                                : () async {
                                    rebuild(() => stopping = true);
                                    try {
                                      await device.invokeMethod<void>(
                                        'finishDictation',
                                      );
                                    } on Exception {
                                      if (ctx.mounted && current()) {
                                        Navigator.pop(ctx);
                                      }
                                    }
                                  },
                            fill: true,
                            primary: true,
                            key: const Key('voice-finish'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            },
          );
        },
      ),
    );
    if (missing) return null;
    try {
      await device.invokeMethod<void>('cancelDictation');
    } on Exception {
      /* already stopped */
    }
    if (!mounted) return null;
    speechProgress.value = null;
    if (value == '') {
      return input(
        context.uiLabel('一句话记账'),
        confirmLabel: context.uiLabel('填入草稿'),
        hint: context.english ? 'Taxi 36 yuan yesterday' : '昨天打车 36 块，用微信',
        max: 280,
      );
    }
    return value;
  }

  Future<IntakeDraft?> spokenDraft({
    String? transcript,
    bool keepAmount = false,
    ModalRoute<dynamic>? editor,
  }) async {
    final original = book;
    final epoch = privacyEpoch.value;
    bool current() =>
        mounted && identical(original, book) && privacyEpoch.value == epoch;
    String? text = transcript ?? await dictate();
    while (current() && text != null && text.trim().isNotEmpty) {
      final phrase = text;
      try {
        final next = IntakeDraft.parse(book, phrase, review: true);
        if (keepAmount && next.incomplete) {
          throw const FormatException('请确认一笔实付金额');
        }
        return next;
      } on MultipleSpeechEntries catch (error) {
        final acknowledged = await serviceSheet<bool>(
          (ctx) => Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  ctx.uiLabel(error.message),
                  textAlign: TextAlign.center,
                  style: type(18, weight: strong),
                ),
                const SizedBox(height: 20),
                _Button(
                  '知道了',
                  () => Navigator.pop(ctx, true),
                  primary: true,
                  fill: true,
                ),
              ],
            ),
          ),
        );
        if (!mounted ||
            acknowledged != true ||
            !current() ||
            editor?.isCurrent == false) {
          return null;
        }
        // Close only the originating editor and read-only pages. Normal
        // disposal preserves an unfinished manual draft.
        Navigator.of(context).popUntil(
          (route) =>
              route.isFirst ||
              (route != editor &&
                  !_OverviewState._readOnlyRoutes.contains(
                    route.settings.name,
                  )),
        );
        if (tab != 0 && ModalRoute.isCurrentOf(context) == true) navigate(0);
        return null;
      } on FormatException catch (error) {
        final correction = await serviceSheet<String>(
          (ctx) => Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  ctx.uiLabel(error.message),
                  style: type(18, weight: strong),
                ),
                const SizedBox(height: 10),
                Text(
                  hidden || !current() ? ctx.uiLabel('金额已隐藏') : phrase,
                  style: type(16, color: ctx.secondary),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Expanded(
                      child: _Button(
                        '重说',
                        () => Navigator.pop(ctx, 'retry'),
                        fill: true,
                      ),
                    ),
                    if (!hidden && current()) ...[
                      const SizedBox(width: 12),
                      Expanded(
                        child: _Button(
                          '改文字',
                          () => Navigator.pop(ctx, 'edit'),
                          fill: true,
                          primary: true,
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        );
        if (!current() || correction == null) return null;
        text = correction == 'retry'
            ? await dictate()
            : await reviewTranscript(phrase);
      }
    }
    return null;
  }

  Future<void> quickVoice({String? transcript}) async {
    final draft = await spokenDraft(transcript: transcript);
    if (mounted && draft != null) await openIntake(draft, voice: true);
  }

  Future<void> openIntake(IntakeDraft d, {bool voice = false}) async {
    final preferred = d.account ?? book.options['recent'];
    final card =
        PaymentReceipt.usable(book.card(preferred ?? '')) &&
            book.card(preferred ?? '')?.unit == 'CNY'
        ? preferred as String
        : '';
    final c =
        d.category ??
        _receiptCategories(
          book,
          d.income,
        ).where((c) => c.id == (d.income ? 'cash' : 'misc')).firstOrNull ??
        _receiptCategories(book, d.income).firstOrNull;
    if (c == null) {
      notice('请先添加分类');
      return;
    }
    await edit(
      date: d.day,
      template: Entry(
        d.day,
        d.clock ?? clockTime(),
        d.title,
        d.amount,
        c.icon,
        note: d.note,
        account: card,
        categoryId: c.id,
        subtype: c.name,
        flow: d.income ? Flow.income : Flow.expense,
      ),
      voice: voice,
      captureTime: d.clock,
      recognition: d,
    );
  }
}
