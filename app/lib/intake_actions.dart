part of 'main.dart';

extension _IntakeActions on _ComposerState {
  Future<void> correctSpeech(String text) async {
    final corrected = await owner.reviewTranscript(text);
    if (mounted && corrected != null && corrected.trim().isNotEmpty) {
      await dictateEntry(transcript: corrected);
    }
  }

  // Keep the keypad usable while the model reads the original utterance.
  // A suggestion is scoped to this draft and expires on the first edit.
  Future<void> refineEntry() async {
    final draft = recognition;
    final text = draft?.transcript;
    if (draft == null || text == null || owner.hidden || busy || reviewing) {
      return;
    }
    if (!owner.online.canCleanSpeech) {
      displayIntake(() => speechResult = draft.quickBatch);
      return;
    }
    final epoch = owner.privacyEpoch.value;
    final source = book;
    final stamp = owner.prefs['speechCleanup'];
    final token = ++speechGeneration;
    bool current() =>
        mounted &&
        !done &&
        !busy &&
        speechGeneration == token &&
        identical(book, source) &&
        identical(recognition, draft) &&
        epoch == owner.privacyEpoch.value &&
        !owner.hidden &&
        owner.prefs['speechCleanup'] == stamp &&
        ModalRoute.of(context)?.isCurrent == true;
    if (!current()) return;
    speechRequest?.cancel();
    final request = speechRequest = StructuredIntake(book, owner.online);
    displayIntake(() {
      refining = true;
      refinementError = null;
      speechResult = null;
    });
    final proposed = await request.speech(text, permitted: current);
    if (!mounted || speechGeneration != token) return;
    final visible = current();
    displayIntake(() {
      refining = false;
      if (!visible) return;
      speechResult = proposed ?? draft.quickBatch;
      refinementError = proposed == null ? '未能整理' : null;
    });
    if (visible &&
        proposed != null &&
        proposed.length > 1 &&
        !touched &&
        spoken &&
        draftable) {
      await reviewSpoken(proposed);
    }
  }

  Future<void> reviewSpoken(List<IntakeDraft> drafts) async {
    if (busy || done || owner.hidden || !identical(speechResult, drafts)) {
      return;
    }
    if (drafts.length == 1) {
      applyIntake(drafts.single, voice: true);
      return;
    }
    final posted = await owner.reviewBatch(spoken: drafts);
    if (!posted || !mounted || done) return;
    // The batch has been booked. Never leave the original voice draft ready
    // for another submission or remove an unrelated saved manual draft.
    if (spoken && !touched && draftable) {
      done = true;
      Navigator.pop(context);
    } else {
      displayIntake(() {
        speechResult = null;
        recognition = null;
      });
    }
  }

  Widget intakeActions(BuildContext ctx) {
    final draft = recognition!;
    final text = draft.transcript;
    final incomplete = amount.isEmpty && draft.incomplete;
    final prompt = speechResult;
    final choosing = incomplete && draft.candidates.isNotEmpty;
    if (owner.hidden ||
        this.unit != 'CNY' ||
        (text == null && !incomplete) ||
        (!incomplete && !replaceAmount && amount.isNotEmpty)) {
      return const SizedBox.shrink();
    }
    Future<void> configureSpeech() async {
      if (await owner.speechSettings() && mounted) {
        displayIntake(() {
          refinementError = null;
        });
        await refineEntry();
      }
    }

    return SizedBox(
      height: 46,
      child: Row(
        children: [
          const SizedBox(width: 8),
          Expanded(
            child: text != null && !choosing && prompt == null
                ? Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => correctSpeech(text),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          text,
                          style: type(14, color: ctx.secondary),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  )
                : SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        if (prompt != null)
                          TextButton.icon(
                            key: const Key('intake-suggest'),
                            onPressed: () => reviewSpoken(prompt),
                            icon: Icon(
                              Icons.auto_awesome_rounded,
                              size: 16,
                              color: ctx.link,
                            ),
                            label: Text(
                              prompt.length > 1
                                  ? (ctx.english
                                        ? 'Review ${prompt.length} entries'
                                        : '核对 ${prompt.length} 笔')
                                  : '${ctx.english ? "Use" : "填入"} · ${prompt.single.title} ${cash(prompt.single.amount, "CNY")}',
                              style: type(
                                15,
                                weight: semibold,
                                color: ctx.link,
                              ),
                            ),
                          ),
                        if (choosing)
                          for (final n in draft.candidates)
                            TextButton(
                              key: Key('intake-price-$n'),
                              onPressed: () => refresh(() {
                                final item = draft.items[n];
                                if (item != null &&
                                    title.isEmpty &&
                                    flow == Flow.expense &&
                                    pickedShop == null) {
                                  title = item.title;
                                  suggestNote(item.note);
                                  if (item.category != null) {
                                    cat = item.category!;
                                  }
                                  expandedCategory = null;
                                }
                                enterAmount(rawUnits(n, 2));
                                replaceAmount = true;
                              }),
                              child: Text(
                                draft.items[n] == null
                                    ? cash(n, 'CNY')
                                    : '${draft.items[n]!.title} ¥${rawUnits(n, 2)}',
                                style: type(
                                  15,
                                  weight: semibold,
                                  color: ctx.link,
                                ),
                              ),
                            ),
                        if (text == null && draft.candidates.isEmpty)
                          Center(
                            child: Text(
                              '未读到实付金额',
                              style: type(14, color: ctx.secondary),
                            ),
                          ),
                      ],
                    ),
                  ),
          ),
          if (text != null) ...[
            if (refining)
              const SizedBox.square(
                dimension: 14,
                child: CircularProgressIndicator(strokeWidth: 1.5),
              )
            else if (refinementError != null ||
                (draft.items.isEmpty &&
                    (incomplete ||
                        (!draft.recognizedShop && draft.category == null))))
              IconButton(
                tooltip: ctx.uiLabel(refinementError ?? '语音整理'),
                key: const Key('entry-cleanup'),
                onPressed: configureSpeech,
                icon: Icon(
                  refinementError != null
                      ? Icons.error_outline_rounded
                      : Icons.auto_awesome_outlined,
                  size: 19,
                  color: ctx.link,
                ),
              ),
            TextButton(
              onPressed: () => correctSpeech(text),
              child: Text(
                ctx.uiLabel('改文字'),
                style: type(14, weight: semibold, color: ctx.link),
              ),
            ),
          ],
          const SizedBox(width: 4),
        ],
      ),
    );
  }
}
