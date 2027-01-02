part of 'main.dart';

// Only bounded, validated static WebP bytes reach this decoder. Re-encode
// without source metadata and keep each photo below our PNG storage limit.
Future<String> decodeImportedPicture(
  String encoded,
  int width,
  int height,
) async {
  final scale = math.min(1, 160 / math.max(width, height));
  final codec = await ui.instantiateImageCodec(
    base64Decode(encoded),
    targetWidth: math.max(1, (width * scale).round()),
    targetHeight: math.max(1, (height * scale).round()),
    allowUpscaling: false,
  );
  try {
    if (codec.frameCount != 1) throw const FormatException('仅支持静态图');
    final frame = await codec.getNextFrame();
    try {
      final bytes = await frame.image.toByteData(
        format: ui.ImageByteFormat.png,
      );
      if (bytes == null) throw const FormatException('图片无法读取');
      return base64Encode(
        bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
      );
    } finally {
      frame.image.dispose();
    }
  } finally {
    codec.dispose();
  }
}

enum _StatementInput { file, prompt }

enum _StatementIssue {
  backup,
  unreadable,
  encoding,
  format,
  size,
  invalid,
  empty,
}

class _StatementTotals extends StatelessWidget {
  const _StatementTotals(this.totals);
  final Map<String, ({int paid, int earned})> totals;
  @override
  Widget build(BuildContext context) {
    Widget cell(String value, {bool header = false}) => Expanded(
      child: fitText(
        value,
        type(
          header ? 13 : 15,
          weight: header ? semibold : strong,
          color: header ? context.secondary : context.text,
        ),
        alignment: Alignment.centerRight,
      ),
    );
    Widget line(
      String unit,
      String out,
      String incoming, {
      bool header = false,
    }) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          SizedBox(
            width: 44,
            child: fitText(
              unit,
              type(13, color: context.secondary),
              alignment: Alignment.centerLeft,
            ),
          ),
          cell(out, header: header),
          const SizedBox(width: 8),
          cell(incoming, header: header),
        ],
      ),
    );
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 11),
      margin: const EdgeInsets.only(top: 12, bottom: 6),
      decoration: BoxDecoration(
        color: context.secondary.withValues(alpha: .08),
        borderRadius: BorderRadius.circular(13),
      ),
      child: Column(
        children: [
          line(
            context.english ? 'Unit' : '币种',
            context.uiLabel('支出'),
            context.uiLabel('收入'),
            header: true,
          ),
          for (final row in totals.entries)
            line(
              row.key,
              row.value.paid == 0
                  ? '—'
                  : rawUnits(
                      row.value.paid,
                      places(row.key),
                      group: true,
                      compact: false,
                    ),
              row.value.earned == 0
                  ? '—'
                  : rawUnits(
                      row.value.earned,
                      places(row.key),
                      group: true,
                      compact: false,
                    ),
            ),
        ],
      ),
    );
  }
}

extension _Archive on _OverviewState {
  void checkClock() {
    _midnight?.cancel();
    final lib = widget.library;
    if (!mounted || lib == null || (book.demo && !lib.followsSampleClock)) {
      return;
    }
    final n = DateTime.now();
    if (dayOffset(n) != 0) {
      // Store civil dates against the old epoch before switching to today.
      if (ModalRoute.of(context)?.isCurrent == false) {
        _midnight = Timer(const Duration(seconds: 30), checkClock);
        return;
      }
      unawaited(() async {
        final ok = await lib.advanceDay(
          now: n,
          canApply: () => mounted && ModalRoute.of(context)?.isCurrent != false,
        );
        if (!mounted) return;
        if (ok) {
          widget.restart();
        } else {
          if (lib.failed) change(() => diskIssue = true);
          _midnight?.cancel();
          _midnight = Timer(const Duration(seconds: 30), checkClock);
        }
      }());
      return;
    }
    if (!book.demo && book.options['postDue'] == true) {
      final start = parseDate(book.options['autoFrom'] ?? '') ?? 0;
      if (prefs['ratesAuto'] == true && book.needsBillRate(start, n)) {
        unawaited(refreshQuotes(Online.fiat, manual: false, forBill: true));
      }
      final posted = _postRecurring(start: start, clock: n);
      if (posted > 0) {
        unawaited(persist());
        if (mounted) change(() {});
      }
    }
    _midnight = Timer(Duration(seconds: 61 - n.second), checkClock);
  }

  void notice(String value, {VoidCallback? undo}) {
    if (!mounted) return;
    // A quick disk error can beat the closing route's Future. Never put a
    // success message over its retry action. The change is still undoable.
    if (diskIssue &&
        (widget.library?.failedStage ?? WriteStage.book) == WriteStage.book &&
        (value.startsWith('已') || value.contains('成功'))) {
      if (undo == null) return;
      value = '本次更改';
    }
    if (classic) {
      tell(value, action: undo);
      return;
    }
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(
            value,
            style: type(14, weight: semibold, color: context.surface),
          ),
          backgroundColor: context.text,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(17),
          ),
          duration: Duration(seconds: undo == null ? 2 : 4),
          behavior: SnackBarBehavior.floating,
          margin: const EdgeInsets.fromLTRB(18, 0, 18, 100),
          action: undo == null
              ? null
              : SnackBarAction(
                  label: '撤销',
                  textColor: context.surface,
                  onPressed: undo,
                ),
        ),
      );
  }

  Future<bool> archiveConfirm(
    String title,
    String note,
    String action, {
    bool caution = false,
    String? dismiss,
    ImportPreview? migration,
    Widget? summary,
  }) async {
    if (!mounted) return false;
    final cancel = dismiss ?? (context.english ? 'Cancel' : '取消');
    final approved = await showGeneralDialog<bool>(
      context: context,
      barrierDismissible: true,
      barrierLabel: cancel,
      barrierColor: Colors.black.withValues(alpha: .55),
      transitionDuration: Duration(milliseconds: reduce ? 0 : 230),
      transitionBuilder: (ctx, motion, _, child) {
        final t = Curves.easeOutCubic.transform(motion.value);
        return Opacity(
          opacity: t,
          child: Transform.scale(scale: .945 + .055 * t, child: child),
        );
      },
      pageBuilder: (ctx, _, _) => SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 16),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 355),
              child: Material(
                color: ctx.dark ? const Color(0xff25252b) : ctx.surface,
                borderRadius: BorderRadius.circular(25),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(23, 22, 23, 15),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        style: type(19, weight: strong, color: ctx.text),
                      ),
                      const SizedBox(height: 15),
                      if (migration != null) _MigrationReceipt(migration),
                      ?summary,
                      Text(
                        note,
                        style: type(
                          migration == null ? 15 : 13.8,
                          height: 1.5,
                          color: ctx.secondary,
                        ),
                      ),
                      const SizedBox(height: 16),
                      OverflowBar(
                        alignment: MainAxisAlignment.end,
                        overflowAlignment: OverflowBarAlignment.end,
                        spacing: 10,
                        children: [
                          TextButton(
                            onPressed: () => Navigator.pop(ctx, false),
                            child: Text(
                              cancel,
                              style: type(
                                15,
                                weight: semibold,
                                color: ctx.secondary,
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: () => Navigator.pop(ctx, true),
                            child: Text(
                              action,
                              textAlign: TextAlign.end,
                              style: type(
                                15,
                                weight: strong,
                                color: caution ? ctx.accent : ctx.positive,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return approved == true && mounted;
  }

  Future<void> switchBook({
    Future<void> Function(_OverviewState)? afterSwitch,
  }) async {
    final demo = book.demo, lib = widget.library;
    final en = context.english;
    final ok = await archiveConfirm(
      demo
          ? (en ? 'Switch to your ledger?' : '切换到个人账本？')
          : (en ? 'Switch to the sample ledger?' : '切换到示例账本？'),
      en
          ? 'Your entries stay separate. You can switch back anytime.'
          : '两本账分开保存，随时可切回。',
      en ? 'Switch' : '切换',
    );
    if (!ok || !mounted) return;
    if (lib == null) {
      Navigator.of(context).popUntil((r) => r.isFirst);
      change(() {
        book = demo ? LedgerBook.blank() : LedgerBook.showcase(extended: true);
        account = null;
      });
      return;
    }
    final switched = await lib.changeBook(!demo);
    if (!mounted) return;
    if (!switched) {
      final target = lib.brokenTarget;
      if (target != null &&
          await archiveConfirm('账本无法打开', '当前账本已保存。要检查另一份账本的恢复点吗？', '检查')) {
        runApp(_RecoveryApp(target: target));
      } else {
        notice('未切换，原账本仍保留');
      }
      return;
    }
    final app = context.findAncestorStateOfType<_LedgerState>();
    Navigator.of(context).popUntil((r) => r.isFirst);
    widget.restart();
    // Resume a specific task (e.g. payment setup) ahead of general onboarding.
    if (app != null && (afterSwitch != null || demo)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final next = app.home.currentState;
        if (app.mounted &&
            next != null &&
            next.mounted &&
            identical(next.book, lib.book) &&
            ModalRoute.isCurrentOf(next.context) == true) {
          unawaited(
            afterSwitch != null ? afterSwitch(next) : next._invitePreferences(),
          );
        }
      });
    }
  }

  Future<void> _invitePreferences() async {
    const seen = 'setup.preferences.invited';
    if (!mounted || book.demo || prefs[seen] == true || _pauseLabel != null) {
      return;
    }
    final personal = book;
    final en = context.english;
    setPreference(seen, true);
    final open = await archiveConfirm(
      en ? 'Before your first entry' : '开始记账前',
      en
          ? 'Explore Settings and choose how you want to record, budget and get reminders.'
          : '按你的习惯，调整记账方式、预算和提醒。',
      en ? 'Open settings' : '看看设置',
      dismiss: en ? 'Later' : '稍后',
    );
    if (open &&
        mounted &&
        identical(personal, book) &&
        ModalRoute.isCurrentOf(context) == true) {
      await settings();
    }
  }

  Future<void> reviewReplace(
    LedgerBook next,
    String action, {
    String? file,
    ImportPreview? migration,
  }) async {
    final lib = widget.library;
    if (!mounted || lib == null) return;
    var target = book.demo;
    if (next.demo != book.demo) {
      final selected = await panel<bool>(
        '选择要替换的账本',
        (ctx) => _Section([
          _Option(
            next.demo ? '进入示例账本再导入' : '进入个人账本再导入',
            () => Navigator.pop(ctx, next.demo),
            icon: Icons.swap_horiz_rounded,
          ),
          if (next.demo)
            _Option(
              '仍导入个人账本',
              () => Navigator.pop(ctx, false),
              danger: true,
              icon: Icons.warning_amber_rounded,
            ),
        ], note: next.demo ? '这是示例备份，建议导入示例账本。' : '个人流水只会导入个人账本。'),
      );
      if (selected == null || !mounted) return;
      target = selected;
    }
    final label = target ? '示例账本' : '个人账本';
    final old = await lib.sizeOf(target);
    if (!mounted) return;
    final cross = next.demo && !target;
    final switching = target != book.demo;
    final current = book;
    final revision = book.revision;
    final note = migration == null
        ? '${cross ? "示例数据将替换个人账本。\n" : ""}'
              '将替换流水、账户、计划、预算、分类和模板。联网设置和密钥保留，可从「本机备份」撤回。'
        : '${cross ? "示例数据将覆盖个人账本。\n" : ""}'
              '将替换原有 ${old.records} 笔流水、账户、计划、预算、分类和模板。可从「本机备份」撤回。';
    if (!await archiveConfirm(
          '$action到$label？',
          note,
          action == '恢复' ? context.uiLabel('替换账本') : action,
          caution: true,
          migration: migration,
          summary: migration == null
              ? _BackupTotals(old, BookInventory(next))
              : null,
        ) ||
        !mounted) {
      return;
    }
    if (!identical(book, current) || book.revision != revision) {
      notice('账本刚刚更新，请重新预览');
      return;
    }
    if (switching) {
      if (file == null || !await lib.changeBook(target)) {
        notice('未能切换，原账本仍保留');
        return;
      }
    }
    var done = false;
    try {
      // Decode again after a successful switch to use the new civil epoch.
      if (switching) {
        next = (await Library.importPreview(
          file!,
          decodePicture: decodeImportedPicture,
        )).book;
      }
      done = await lib.replace(next, allowSampleImport: cross);
      if (done && !lib.book.demo) await _forgetBillNotices();
      if (paymentCaptureEnabled &&
          done &&
          !target &&
          !lib.book.options.containsKey('payment.scope')) {
        // Replacement is already durable. Never report an import failure
        // if only disconnection of the old device receiver fails.
        try {
          await device.invokeMethod<void>('paymentDetach');
        } on Exception {
          lib.problem = '账本已替换，请在系统设置核对支付识别权限';
        }
      }
    } on FormatException {
      done = false;
    } finally {
      if (switching && !done) await lib.changeBook(!target);
    }
    if (!mounted) return;
    if (!done) {
      notice('未能写入，原账本已保留');
    } else {
      notice(lib.problem ?? '已$action ${next.records.length} 笔流水');
    }
    if (done || switching) {
      Navigator.of(context).popUntil((r) => r.isFirst);
      widget.restart();
    }
  }

  Future<void> restoreBook({String? name}) async {
    try {
      if (name != null) {
        await reviewReplace(await widget.library!.restorePreview(name), '恢复');
      } else {
        final text = await device.invokeMethod<String>('pickBackup');
        if (text == null) return;
        final incoming = await Library.importPreview(
          text,
          decodePicture: decodeImportedPicture,
        );
        await reviewReplace(
          incoming.book,
          incoming.migrated ? '迁移' : '恢复',
          file: text,
          migration: incoming.migrated ? incoming : null,
        );
      }
    } on MigrationError catch (e) {
      if (mounted) await archiveConfirm('未更改当前账本', e.message, '知道了');
    } catch (_) {
      if (mounted) {
        await archiveConfirm('未更改当前账本', '请选择完整的 Ledger 或存根 v4 明文导出文件。', '知道了');
      }
    }
  }

  String _frequencyName(BuildContext ctx, BackupFrequency value) =>
      switch (value) {
        BackupFrequency.off => ctx.uiLabel('关闭'),
        BackupFrequency.daily => ctx.english ? 'Daily' : '每天',
        BackupFrequency.weekly => ctx.uiLabel('每周'),
        BackupFrequency.monthly => ctx.uiLabel('每月'),
      };

  String _frequencyNote(BuildContext ctx, BackupFrequency value) =>
      switch (value) {
        BackupFrequency.off => ctx.english ? 'Keep existing backups' : '保留已有备份',
        BackupFrequency.daily =>
          ctx.english ? 'Update today’s backup on save' : '保存变更时更新当天备份',
        BackupFrequency.weekly =>
          ctx.english
              ? 'Once per week when changed, starting Monday'
              : '周一开始，有变更时备份一次',
        BackupFrequency.monthly =>
          ctx.english
              ? 'Once per calendar month when changed'
              : '每月初起，有变更时备份一次',
      };

  Future<void> localBackups() async {
    final lib = widget.library;
    final canWrite = lib?.vault != null;
    var points = <BackupPoint>[];
    bool busy = true;
    String? issue;
    Future<void> read() async {
      try {
        await lib?.flush();
        points = await lib?.points() ?? [];
        if (lib?.failedStage == WriteStage.backup) {
          issue = '账本已保存，自动备份失败。请稍后重试。';
        }
      } catch (_) {
        issue = '无法读取本机备份。';
      }
      busy = false;
    }

    await read();
    if (!mounted) return;
    final en = context.english;
    await preferenceScreen(
      '本机备份',
      (ctx, refresh) {
        Future<void> update(
          Future<bool> Function() operation, {
          String? success,
        }) async {
          if (busy) return;
          busy = true;
          issue = null;
          refresh();
          final done = await operation();
          if (!done) {
            issue = '未能完成操作，请检查存储空间。';
          }
          if (mounted && done && success != null) {
            notice(success);
          }
          await read();
          refresh();
        }

        final frequency = BackupFrequency.read(prefs);
        Future<void> chooseFrequency() async {
          if (book.demo) {
            await switchBook(afterSwitch: (next) => next.localBackups());
            return;
          }
          final current = book;
          final selected = await serviceSheet<BackupFrequency>(
            (sheet) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                serviceTitle(sheet.uiLabel('自动备份')),
                for (final option in BackupFrequency.values)
                  _ChoiceItem(
                    _frequencyName(sheet, option),
                    _frequencyNote(sheet, option),
                    option == frequency,
                    () => Navigator.pop(sheet, option),
                    key: Key('backup-cycle-${option.name}'),
                  ),
              ],
            ),
          );
          if (selected == null ||
              selected == frequency ||
              !mounted ||
              !ctx.mounted ||
              !identical(current, book)) {
            return;
          }
          await update(() async {
            final previous = {
              for (final key in ['backup', 'backup.cycle'])
                if (prefs.containsKey(key)) key: prefs[key],
            };
            selected.store(prefs);
            final saved = await persist(
              settingsOnly: selected == BackupFrequency.off,
            );
            // A backup failure comes after both book and settings were committed.
            if (!saved && lib?.failedStage != WriteStage.backup) {
              prefs
                ..remove('backup')
                ..remove('backup.cycle')
                ..addAll(previous);
            }
            return saved;
          });
        }

        Future<void> remove(BackupPoint point) async {
          if (lib == null || busy) return;
          if (!await archiveConfirm(
            '删除这份备份？',
            '当前账本和其他备份不会改变。此操作无法撤销。',
            '删除',
            caution: true,
          )) {
            return;
          }
          await update(() => lib.deletePoint(point.name));
        }

        Widget group(String title, List<BackupPoint> list) => _Section([
          for (final point in list)
            _BackupRow(point, () {
              if (!busy) restoreBook(name: point.name);
            }, onLongPress: () => remove(point)),
        ], title: '$title  ·  ${list.length}${ctx.english ? '' : ' 份'}');
        final snapshots = points.where((p) => p.automatic).toList();
        final manual = points.where((p) => p.manual).toList();
        final before = points.where((p) => !p.automatic && !p.manual).toList();
        final protection = !canWrite
            ? (ctx.english ? 'Encryption unavailable.' : '本机备份加密不可用。')
            : points.any((p) => !p.encrypted)
            ? (ctx.english
                  ? 'Some older backups are unencrypted.'
                  : '部分旧备份尚未加密。')
            : (ctx.english ? 'Encrypted on this device' : '使用设备密钥加密');
        return [
          Padding(
            padding: const EdgeInsets.fromLTRB(7, 4, 6, 13),
            child: Row(
              children: [
                Icon(
                  !canWrite || points.any((p) => !p.encrypted)
                      ? Icons.warning_amber_rounded
                      : LucideIcons.lock_keyhole,
                  size: 16,
                  color: ctx.secondary,
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    protection,
                    style: type(14, height: 1.4, color: ctx.secondary),
                  ),
                ),
              ],
            ),
          ),
          _Section.preferences(
            [
              _ServiceRow(
                '自动备份',
                busy || !canWrite ? null : chooseFrequency,
                key: const Key('backup-cycle'),
                value: book.demo
                    ? (ctx.english ? 'Personal ledger only' : '切换后可用')
                    : _frequencyName(ctx, frequency),
                icon: Icons.event_repeat_rounded,
              ),
              _ServiceRow(
                '立即备份',
                lib == null || busy || !canWrite
                    ? null
                    : () => update(lib.createPoint, success: '已保存本机备份'),
                key: const Key('backup-now'),
                icon: Icons.backup_outlined,
                chevron: false,
              ),
            ],
            note: book.demo || !canWrite || frequency == BackupFrequency.off
                ? null
                : _frequencyNote(ctx, frequency),
          ),
          if (issue != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 13),
              child: Text(issue!, style: type(14, color: ctx.accent)),
            ),
          if (snapshots.isNotEmpty)
            group(ctx.english ? 'Automatic' : '自动保存', snapshots),
          if (before.isNotEmpty)
            group(
              ctx.english ? 'Before import or restore' : '导入、恢复前留存',
              before,
            ),
          if (manual.isNotEmpty) group(ctx.english ? 'Manual' : '手动保存', manual),
        ];
      },
      help: [
        (
          en ? 'Switching devices or uninstalling' : '换机与卸载',
          en
              ? 'Uninstalling or clearing app data deletes local backups and their key. Export plain-text JSON first and keep it safe.'
              : '卸载或清除应用数据会丢失备份和密钥。换机或卸载前，请先导出明文 JSON 并妥善保管。',
        ),
        (
          '自动备份',
          en
              ? 'For your personal ledger only. Daily backups update on save. Weekly and monthly backups check for changes on open or save. No wake-ups or uploads.'
              : '仅个人账本支持。每天模式随保存更新。每周、每月在打开或保存时检查，有变化才备份一次。不会唤醒应用或上传账本。',
        ),
      ],
    );
  }

  String matchLine(Entry e) {
    final account = e.account.isEmpty ? '' : '\n${book.nameOf(e.account)}';
    return '${e.title}${e.isRefund ? " · 退款" : ""}  ·  ${visibleCash(e.raw.abs(), e.unit)}\n${e.dated(stamp(dateAt(e.day)))}$account';
  }

  Future<bool?> reviewMatch(Entry row, ReceiptMatch match) =>
      serviceSheet<bool>(
        (ctx) => watchPrivacy(
          (ctx) => Padding(
            padding: const EdgeInsets.fromLTRB(10, 4, 10, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  ctx.english ? 'Already recorded?' : '这笔记过吗？',
                  style: type(21, weight: strong),
                ),
                for (final pair in [
                  (ctx.uiLabel('已有'), match.entry),
                  (ctx.english ? 'This payment' : '这次', row),
                ]) ...[
                  const SizedBox(height: 16),
                  Text(pair.$1, style: type(15, color: ctx.secondary)),
                  Text(matchLine(pair.$2), style: type(16, height: 1.55)),
                ],
                const SizedBox(height: 18),
                Row(
                  children: [
                    Expanded(
                      child: _Button(
                        '同一笔',
                        () => Navigator.pop(ctx, false),
                        fill: true,
                        primary: true,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _Button(
                        '两笔都留',
                        () => Navigator.pop(ctx, true),
                        fill: true,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );

  Future<bool> reviewImports(StatementPreview batch) async {
    final list = batch.conflicts;
    if (list.isEmpty) return true;
    final ok = await receiptPanel<bool>(
      (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const _ReceiptGrip(dismissible: true),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 22),
              child: Text(
                ctx.english
                    ? (list.length == 1
                          ? 'Review 1 possible match'
                          : 'Review ${list.length} possible matches')
                    : '核对 ${list.length} 笔相似流水',
                style: type(19, weight: strong),
                textAlign: TextAlign.center,
              ),
            ),
            const SizedBox(height: 8),
            Flexible(
              child: ListView.separated(
                primary: false,
                shrinkWrap: true,
                itemCount: list.length,
                padding: const EdgeInsets.symmetric(horizontal: 22),
                separatorBuilder: (ctx, _) => _rule(ctx),
                itemBuilder: (ctx, i) {
                  final row = list[i];
                  final reason = row.match.reason;
                  final englishKey = reason.startsWith('同商家') ? '同商家' : reason;
                  return StatefulBuilder(
                    builder: (ctx, refresh) => watchPrivacy(
                      (ctx) => Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              ctx.english
                                  ? 'Row ${row.number} · ${ctx.uiLabel(englishKey)}'
                                  : '第 ${row.number} 笔 · $reason',
                              style: type(13, color: ctx.secondary),
                            ),
                            for (final pair in [
                              (ctx.uiLabel('已有'), row.match.entry),
                              (ctx.uiLabel('导入'), row.incoming),
                            ]) ...[
                              const SizedBox(height: 8),
                              Text(
                                pair.$1,
                                style: type(
                                  12.5,
                                  weight: semibold,
                                  color: ctx.secondary,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                matchLine(pair.$2),
                                style: type(15, height: 1.45),
                              ),
                            ],
                            const SizedBox(height: 12),
                            _Segments(
                              const ['同一笔', '两笔都留'],
                              row.keep ? 1 : 0,
                              (next) {
                                final keep = next == 1;
                                if (row.keep == keep) return;
                                tick();
                                refresh(() => row.keep = keep);
                              },
                              key: Key('import-conflict-$i'),
                              reduce: reduce,
                              touchHeight: 48,
                              itemKey: (choice) => Key(
                                'import-conflict-$i-${choice == 1 ? 'keep' : 'match'}',
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 8, 22, 12),
              child: Row(
                children: [
                  Expanded(
                    child: _Button(
                      '取消',
                      () => Navigator.pop(ctx, false),
                      key: const Key('import-review-cancel'),
                      fill: true,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _Button(
                      '继续预览',
                      () => Navigator.pop(ctx, true),
                      key: const Key('import-review-continue'),
                      primary: true,
                      fill: true,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return false;
    batch.resolve();
    return true;
  }

  String _skipDetails(StatementPreview batch, bool en) => batch.skipped.entries
      .map((item) => '${en ? item.key.en : item.key.zh} ${item.value}')
      .join(' · ');

  Future<_StatementInput?> _chooseStatement(
    _StatementIssue? issue,
    String skipped,
  ) => serviceSheet<_StatementInput>((ctx) {
    final title = switch (issue) {
      null => '导入数据',
      _StatementIssue.backup => '这是完整账本备份',
      _StatementIssue.unreadable => '无法读取文件',
      _StatementIssue.encoding => ctx.english ? 'Unknown encoding' : '无法识别编码',
      _StatementIssue.format => ctx.english ? 'Unsupported file' : '暂不支持此文件',
      _StatementIssue.size => ctx.english ? 'Check file size' : '请检查文件大小',
      _StatementIssue.invalid => '文件格式不匹配',
      _StatementIssue.empty => '没有可导入的流水',
    };
    final summary = switch (issue) {
      null =>
        ctx.english
            ? 'Keeps existing entries. Preview duplicates first.'
            : '保留已有流水，先预览查重。',
      _StatementIssue.backup =>
        ctx.english
            ? 'No changes made. Go back to Restore from backup to replace.'
            : '未更改账本。如需替换，请返回选择「从备份恢复」。',
      _StatementIssue.unreadable => '未更改账本。请确认文件可读且不超过 8 MB。',
      _StatementIssue.encoding =>
        ctx.english ? 'Save a copy as UTF-8 and try again.' : '请另存为 UTF-8 后重试。',
      _StatementIssue.format =>
        ctx.english
            ? 'Extract archives first. Save spreadsheets as CSV.'
            : '压缩包请先解压，Excel 请另存为 CSV。',
      _StatementIssue.size =>
        ctx.english ? 'Select a nonempty file up to 8 MB.' : '文件不能为空或超过 8 MB。',
      _StatementIssue.invalid => '未更改账本。请选择兼容的流水文件，每次最多 10000 笔。',
      _StatementIssue.empty =>
        ctx.english
            ? 'No changes made. ${skipped.isEmpty ? "Check dates, names, direction and amounts." : skipped}'
            : '未更改账本。${skipped.isEmpty ? "请核对日期、名称、方向和金额。" : skipped}',
    };
    void select(_StatementInput input) {
      if (ModalRoute.isCurrentOf(ctx) == true) Navigator.pop(ctx, input);
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        serviceTitle(ctx.uiLabel(title)),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          child: Text(
            ctx.uiLabel(summary),
            textAlign: TextAlign.center,
            style: type(14, height: 1.4, color: ctx.secondary),
          ),
        ),
        _ServiceRow(
          '选择流水文件',
          () => select(_StatementInput.file),
          key: const Key('import-file'),
          icon: LucideIcons.file_input,
          detail: ctx.english
              ? 'CSV, JSON or plain Cungen v4'
              : 'CSV、JSON 或存根 v4 明文备份',
        ),
        if (issue != _StatementIssue.backup)
          _ServiceRow(
            '复制整理提示词',
            () => select(_StatementInput.prompt),
            key: const Key('backup-prompt'),
            icon: LucideIcons.clipboard_list,
            detail: ctx.uiLabel('其他格式可用自己的 Agent 转为 JSON'),
          ),
      ],
    );
  });

  Future<void> importStatement() async {
    final source = book;
    _StatementIssue? issue;
    var skipped = '';
    while (mounted && identical(source, book)) {
      final input = await _chooseStatement(issue, skipped);
      if (!mounted || !identical(source, book) || input == null) return;
      if (input == _StatementInput.prompt) {
        await _copyGuide();
        issue = null;
        continue;
      }
      final lib = widget.library;
      if (lib == null) return;
      final String? text;
      try {
        text = await device.invokeMethod<String>('pickStatement');
      } on PlatformException catch (error) {
        issue = switch (error.code) {
          'encoding' => _StatementIssue.encoding,
          'format' => _StatementIssue.format,
          'size' => _StatementIssue.size,
          _ => _StatementIssue.unreadable,
        };
        continue;
      } on MissingPluginException {
        issue = _StatementIssue.unreadable;
        continue;
      }
      if (!mounted || !identical(source, book) || text == null) return;
      final revision = source.revision;
      final StatementPreview batch;
      try {
        batch = await previewStatement(source, text);
      } on StatementBackup {
        issue = _StatementIssue.backup;
        continue;
      } on FormatException {
        issue = _StatementIssue.invalid;
        continue;
      } catch (_) {
        issue = _StatementIssue.unreadable;
        continue;
      }
      if (!mounted || !identical(source, book)) return;
      if (revision != source.revision) {
        notice(context.uiLabel('账本已更新，请重新预览'));
        return;
      }
      if (batch.entries.isEmpty &&
          batch.duplicates == 0 &&
          batch.conflicts.isEmpty) {
        issue = _StatementIssue.empty;
        skipped = _skipDetails(batch, context.english);
        continue;
      }
      await _confirmStatement(lib, source, revision, batch);
      return;
    }
  }

  Future<void> _confirmStatement(
    Library lib,
    LedgerBook source,
    int revision,
    StatementPreview batch,
  ) async {
    try {
      final reviewed = batch.conflicts.isNotEmpty;
      if (reviewed && !await reviewImports(batch)) return;
      if (!mounted || !identical(source, book)) return;
      if (source.revision != revision) {
        notice(context.uiLabel('账本已更新，请重新预览'));
        return;
      }
      final en = context.english;
      final n = batch.entries.length;
      final reasons = _skipDetails(batch, en);
      if (n == 0 && !reviewed) {
        notice(
          en
              ? 'No new entries · ${batch.duplicates} duplicates${reasons.isEmpty ? "" : " · $reasons"}'
              : '没有新流水 · 重复 ${batch.duplicates}${reasons.isEmpty ? "" : " · $reasons"}',
        );
        return;
      }
      final target = en
          ? (book.demo ? 'sample ledger' : 'personal ledger')
          : (book.demo ? '示例账本' : '个人账本');
      final cross = batch.fromSample == true && !book.demo;
      final totals = <String, ({int paid, int earned})>{};
      for (final e in batch.entries) {
        final prior = totals[e.unit] ?? (paid: 0, earned: 0);
        totals[e.unit] = (
          paid: prior.paid + (e.income ? 0 : e.raw),
          earned: prior.earned + (e.income ? e.raw : 0),
        );
      }
      final tally = [
        if (n > 0) en ? '$n new' : '新增 $n 笔',
        if (batch.duplicates > 0)
          en ? '${batch.duplicates} duplicates' : '重复 ${batch.duplicates} 笔',
        if (batch.rejected > 0)
          en ? '${batch.rejected} skipped' : '跳过 ${batch.rejected} 笔',
      ].join(' · ');
      final details = [
        if (n == 0)
          en
              ? 'No entries added. Skip these matches next time.'
              : '未新增流水。再次导入时跳过已核对的记录。',
        if (reasons.isNotEmpty) reasons,
        if (batch.fromSample != null)
          en
              ? 'To keep linked transactions, restore the full backup instead.'
              : '要保留关联流水和计划，请从备份恢复。',
        if (n > batch.unbound && !cross)
          en
              ? '${n - batch.unbound} entries affect matching account balances.'
              : '${n - batch.unbound} 笔会更新同名同币种账户余额。',
        if (batch.unbound > 0 && !cross)
          en
              ? '${batch.unbound} entries have no account.'
              : '${batch.unbound} 笔未绑定账户。',
        if (batch.unpriced > 0)
          en
              ? '${batch.unpriced} without rates retain their original currency.'
              : '${batch.unpriced} 笔缺少报价，仅保留原币金额。',
      ].join('\n');
      final ok = await archiveConfirm(
        n == 0
            ? (en ? 'Remember this review?' : '记住本次核对？')
            : (en ? 'Import into the $target?' : '导入到$target？'),
        details,
        n == 0 ? (en ? 'Save' : '保存') : (en ? 'Import' : '导入'),
        caution: cross,
        summary: n == 0
            ? null
            : watchPrivacy(
                (ctx) => Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tally,
                      key: const Key('statement-tally'),
                      style: type(14, weight: semibold),
                    ),
                    if (cross)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          en
                              ? 'Sample data will be added without linking your accounts.'
                              : '这是示例数据，导入后不关联个人账户。',
                          style: type(14, color: ctx.accent, weight: semibold),
                        ),
                      ),
                    if (!hidden) _StatementTotals(totals),
                    const SizedBox(height: 6),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 216),
                      child: ListView.builder(
                        primary: false,
                        shrinkWrap: true,
                        itemCount: n,
                        itemBuilder: (ctx, i) {
                          final e = batch.entries[i];
                          return Container(
                            constraints: const BoxConstraints(minHeight: 54),
                            padding: const EdgeInsets.symmetric(vertical: 7),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  [
                                    e.dated(
                                      stamp(dateAt(e.day)),
                                      separator: '  ',
                                    ),
                                    if (e.account.isNotEmpty)
                                      batch.book.nameOf(e.account),
                                  ].join(' · '),
                                  style: type(12, color: ctx.secondary),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        e.title,
                                        style: type(14),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: fitText(
                                        hidden
                                            ? '***'
                                            : '${e.income ? '+' : '−'}${cash(e.raw, e.unit)}',
                                        type(14, weight: strong),
                                        alignment: Alignment.centerRight,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
                ),
              ),
      );
      if (!mounted || !ok) return;
      if (source != book || revision != book.revision) {
        notice(context.uiLabel('账本已更新，请重新预览'));
        return;
      }
      final done = await lib.replace(batch.book);
      if (!mounted) return;
      if (!done) {
        notice(context.uiLabel('未能写入，原账本已保留'));
        return;
      }
      notice(
        n == 0
            ? (en ? 'Review saved' : '已保存核对结果')
            : (en ? 'Imported $n' : '已导入 $n 笔'),
      );
      Navigator.of(context).popUntil((r) => r.isFirst);
      widget.restart();
    } catch (_) {
      if (mounted) {
        notice(context.uiLabel('未能确认导入结果，请先核对流水'));
      }
    }
  }

  Future<void> _copyGuide() async {
    bool copied;
    try {
      await Clipboard.setData(const ClipboardData(text: statementPrompt));
      copied = true;
    } on PlatformException {
      copied = false;
    } on MissingPluginException {
      copied = false;
    }
    if (!mounted) return;
    await serviceSheet<void>(
      (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          serviceTitle(ctx.uiLabel(copied ? '整理提示词已复制' : '长按复制提示词')),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
            child: Text(
              ctx.uiLabel('Ledger 只提供提示词，不会上传账单。'),
              style: type(14, color: ctx.secondary, height: 1.4),
            ),
          ),
          if (!copied)
            Padding(
              padding: const EdgeInsets.all(12),
              child: SelectableText(statementPrompt, style: type(14)),
            ),
          for (final row in const [
            (LucideIcons.file_output, '导出原账单，删去敏感信息'),
            (LucideIcons.messages_square, '自行将提示词和账单交给可信的 Agent'),
            (LucideIcons.file_down, '保存返回的 JSON，点「选择流水文件」'),
            (LucideIcons.list_checks, '核对收支和重复项后再导入'),
          ])
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 10, 12, 10),
              child: Row(
                children: [
                  Icon(row.$1, color: ctx.link, size: 20),
                  const SizedBox(width: 14),
                  Expanded(child: Text(ctx.uiLabel(row.$2), style: type(15))),
                ],
              ),
            ),
          const SizedBox(height: 16),
          _ReceiptAction(
            ctx.uiLabel('知道了'),
            () => Navigator.pop(ctx),
            key: const Key('guide-done'),
          ),
        ],
      ),
    );
  }

  Future<void> _resetSample(BuildContext ctx) async {
    final source = book, revision = source.revision, epoch = today;
    if (!source.demo || widget.library == null) return;
    final next = await Library.newSample(epoch);
    if (mounted &&
        ctx.mounted &&
        ModalRoute.of(ctx)?.isCurrent == true &&
        identical(source, book) &&
        revision == source.revision &&
        epoch == today) {
      await reviewReplace(next, '重置');
    }
  }

  Future<void> _fillSampleHistory(BuildContext ctx) async {
    final lib = widget.library, source = book;
    final english = ctx.english;
    if (lib == null || !source.canFillSampleHistory) return;
    final revision = source.revision;
    if (!await archiveConfirm(
          english ? 'Add earlier sample entries?' : '补全往年示例？',
          english
              ? 'Only empty months from Jan 2024 to Jun 2026. Existing entries and balances stay unchanged.'
              : '只补充 2024 年 1 月至 2026 年 6 月的空白月份。已有流水和余额不变。',
          english ? 'Add' : '补全',
        ) ||
        !mounted ||
        !ctx.mounted) {
      return;
    }
    if (!identical(lib.book, source) || source.revision != revision) {
      notice('账本已更新，请重新预览');
      return;
    }
    final done = await lib.fillSampleHistory();
    if (!mounted) return;
    if (!done) {
      notice('未能写入，原账本已保留');
      return;
    }
    Navigator.of(context).popUntil((r) => r.isFirst);
    widget.restart();
  }

  Future<void> sampleSettings() async {
    if (!book.demo) {
      await switchBook();
      return;
    }
    await preferenceScreen(
      SettingPage.sample.title,
      (ctx, _) => [
        _Section.preferences([
          _ServiceRow(
            '使用个人账本',
            switchBook,
            key: const Key('switch-to-personal'),
            icon: LucideIcons.arrow_left_right,
          ),
        ]),
        _Section.preferences([
          if (widget.library != null && book.canFillSampleHistory)
            _ServiceRow(
              ctx.english ? 'Add earlier samples' : '补全往年示例',
              () => _fillSampleHistory(ctx),
              icon: LucideIcons.calendar_days,
              key: const Key('add-sample-history'),
            ),
          _ServiceRow(
            '重置示例账本',
            () => _resetSample(ctx),
            icon: Icons.restart_alt_rounded,
            key: const Key('reset-sample'),
          ),
        ]),
      ],
    );
  }

  Future<void> backupPage() => preferenceScreen(
    '数据与备份',
    (ctx, refresh) => [
      _Section.preferences([
        _ServiceRow(
          '导入数据',
          importStatement,
          key: const Key('backup-append'),
          icon: LucideIcons.list_plus,
          value: 'CSV · JSON',
        ),
        _ServiceRow(
          '导出数据',
          exportBook,
          key: const Key('backup-export'),
          icon: LucideIcons.file_output,
          value: 'Excel · CSV · JSON',
        ),
      ], title: '导入与导出'),
      _Section.preferences([
        _ServiceRow(
          '本机备份',
          () async {
            await localBackups();
            refresh();
          },
          key: const Key('backup-local'),
          icon: LucideIcons.archive,
          value: book.demo || BackupFrequency.read(prefs) == BackupFrequency.off
              ? ''
              : _frequencyName(ctx, BackupFrequency.read(prefs)),
        ),
        _ServiceRow(
          '从备份恢复',
          () => restoreBook(),
          key: const Key('backup-restore'),
          icon: LucideIcons.file_input,
          value: '替换账本',
        ),
      ], title: '备份与恢复'),
    ],
    help: const [
      ('导入数据', '保留原有流水。选择 CSV 或 JSON 预览查重。其他格式可复制整理提示词。'),
      ('导出数据', '换机选 JSON。电脑核对已入账流水选 Excel 或 CSV。文件均未加密。'),
      ('本机备份', '用于撤回近期更改。换机或卸载前，请另行导出。'),
      ('从备份恢复', '从完整备份恢复，确认后会替换当前账本。'),
    ],
  );
}

class _BackupTotals extends StatelessWidget {
  const _BackupTotals(this.current, this.incoming);
  final BookInventory current, incoming;

  @override
  Widget build(BuildContext context) {
    final changed = context.dark
        ? const Color(0xff71abff)
        : const Color(0xff0061dc);
    Widget cell(
      String text, {
      bool heading = false,
      bool left = false,
      bool newer = false,
    }) => Expanded(
      child: fitText(
        text,
        type(
          heading ? 13 : 15,
          color: heading
              ? context.secondary
              : newer
              ? changed
              : context.text,
          weight: newer ? strong : semibold,
        ),
        alignment: left ? Alignment.centerLeft : Alignment.centerRight,
      ),
    );
    Widget counts(String label, int now, int next) => Padding(
      padding: const EdgeInsets.only(top: 7),
      child: Row(
        children: [
          cell(label, left: true),
          cell('$now'),
          cell('$next', newer: now != next),
        ],
      ),
    );
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      margin: const EdgeInsets.only(bottom: 14),
      decoration: BoxDecoration(
        color: context.text.withValues(alpha: .045),
        borderRadius: BorderRadius.circular(17),
      ),
      child: Column(
        children: [
          Row(
            children: [
              cell('项目', heading: true, left: true),
              cell('现有', heading: true),
              cell('备份', heading: true),
            ],
          ),
          counts('流水', current.records, incoming.records),
          counts('账户', current.accounts, incoming.accounts),
          if (current.relations + incoming.relations > 0)
            counts('往来', current.relations, incoming.relations),
          if (current.archived + incoming.archived > 0)
            counts('已归档', current.archived, incoming.archived),
          counts('计划', current.plans, incoming.plans),
        ],
      ),
    );
  }
}

class _MigrationReceipt extends StatelessWidget {
  const _MigrationReceipt(this.preview);
  final ImportPreview preview;

  @override
  Widget build(BuildContext context) {
    final data = preview.counts!;
    final b = preview.book;
    Widget caption(String value) =>
        fitText(value, type(13.5, color: context.secondary));
    Widget stat(String label, int amount) => Expanded(
      child: Column(
        children: [
          fitText('$amount', type(20, weight: strong, color: context.text)),
          const SizedBox(height: 3),
          caption(label),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(13, 12, 13, 11),
          decoration: BoxDecoration(
            color: mix(
              context.surface,
              context.text,
              context.dark ? .09 : .044,
            ),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            children: [
              Row(
                children: [
                  Flexible(
                    child: fitText(
                      '存根 v4',
                      type(14, weight: strong, color: context.text),
                    ),
                  ),
                  const Spacer(),
                  Flexible(
                    flex: 2,
                    child: fitText(
                      '${b.records.length} 笔流水',
                      type(14, weight: strong, color: context.link),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  stat('支出', data.expense),
                  stat('收入', data.income),
                  stat('转账', data.transfers),
                ],
              ),
              const SizedBox(height: 10),
              Divider(height: 1, color: context.text.withValues(alpha: .10)),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(child: caption('账户  ${data.methods}')),
                  Expanded(child: caption('往来  ${data.debts}')),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(child: caption('账单  ${b.plans.length}')),
                  Expanded(child: caption('模板  ${b.templates.length}')),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        for (final text in preview.notices)
          Padding(
            padding: const EdgeInsets.only(bottom: 5),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 7, right: 8),
                  child: Icon(
                    Icons.circle_rounded,
                    size: 4,
                    color: context.secondary,
                  ),
                ),
                Expanded(
                  child: Text(
                    text,
                    style: type(13.4, height: 1.4, color: context.secondary),
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: 10),
      ],
    );
  }
}
