part of 'main.dart';

enum _FileChoice { json, xlsx, csv }

extension _ExportSheet on _OverviewState {
  Future<void> exportBook() async {
    final source = book;
    final en = context.english;
    var choice = _FileChoice.json;
    var grouping = SheetGrouping.month;
    var busy = false;
    String? error;
    final saved = await panel<int>(
      context.uiLabel('导出数据'),
      (ctx) => StatefulBuilder(
        builder: (ctx, refresh) {
          bool current() =>
              mounted &&
              ctx.mounted &&
              ModalRoute.of(ctx)?.isCurrent == true &&
              identical(source, book);

          Future<void> save() async {
            if (busy || !current()) return;
            refresh(() {
              busy = true;
              error = null;
            });
            final count = source.records.length;
            final now = DateTime.now();
            final name =
                'Ledger-${source.demo ? "Sample" : "Book"}-${stamp(now)}-${two(now.hour)}${two(now.minute)}.${choice.name}';
            try {
              final data = choice == _FileChoice.json
                  ? await Library.portableBytes(source)
                  : await StatementExport(source, english: en).encode(
                      choice == _FileChoice.xlsx
                          ? StatementFormat.excel
                          : StatementFormat.csv,
                      grouping: grouping,
                    );
              if (!current()) return;
              final done = await device.invokeMethod<bool>('saveBackup', {
                'name': name,
                'data': data,
              });
              if (done == true && ctx.mounted && current()) {
                Navigator.pop(ctx, count);
              }
            } catch (e) {
              error = e is PlatformException && e.code == 'size'
                  ? (en ? 'File exceeds 64 MB.' : '文件超过 64 MB')
                  : (en
                        ? 'Export failed. Check the location and free space.'
                        : '未能导出，请检查文件位置与空间');
            } finally {
              if (ctx.mounted) refresh(() => busy = false);
            }
          }

          Widget option(
            _FileChoice format,
            String label,
            String detail,
            IconData icon,
          ) => _PreferenceChoice(
            label,
            () => refresh(() {
              choice = format;
              error = null;
            }),
            choice == format,
            key: Key('export-${format.name}'),
            icon: icon,
            detail: detail,
          );

          final empty = choice != _FileChoice.json && source.records.isEmpty;
          final large = MediaQuery.textScalerOf(ctx).scale(14) > 19;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              IgnorePointer(
                ignoring: busy,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _Section.preferences([
                      option(
                        _FileChoice.json,
                        'JSON',
                        en ? 'Full backup' : '换机与恢复',
                        LucideIcons.database,
                      ),
                      option(
                        _FileChoice.xlsx,
                        'Excel',
                        en ? 'Summary and entries' : '汇总与明细',
                        LucideIcons.file_spreadsheet,
                      ),
                      option(
                        _FileChoice.csv,
                        'CSV',
                        en ? 'One table of entries' : '单张流水表',
                        LucideIcons.file_text,
                      ),
                    ]),
                    if (choice == _FileChoice.xlsx && !empty) ...[
                      _Segments(
                        en
                            ? const ['Month', 'Year', 'All']
                            : large
                            ? const ['按月', '按年', '合并']
                            : const ['按月分表', '按年分表', '不分表'],
                        grouping.index,
                        (i) =>
                            refresh(() => grouping = SheetGrouping.values[i]),
                        itemKey: (i) =>
                            Key('group-${SheetGrouping.values[i].name}'),
                        touchHeight: 48,
                        reduce: reduce,
                      ),
                      if (source.records.length > StatementExport.sheetLimit)
                        Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: Text(
                            en
                                ? 'Sheets continue after 20,000 entries.'
                                : '单表超过 2 万笔时自动续表',
                            style: type(13.5, color: ctx.secondary),
                          ),
                        ),
                      const SizedBox(height: 14),
                    ],
                  ],
                ),
              ),
              Text(
                empty
                    ? (en ? 'No posted entries yet.' : '暂无已入账流水')
                    : (en
                          ? 'Unencrypted. Includes amounts and notes.'
                          : '文件未加密，含实际金额和备注。'),
                style: type(13.5, color: ctx.secondary),
              ),
              if (error != null) ...[
                const SizedBox(height: 8),
                Text(error!, style: type(14, color: ctx.accent)),
              ],
              const SizedBox(height: 15),
              if (busy)
                const SizedBox(
                  height: 48,
                  child: Center(child: CircularProgressIndicator.adaptive()),
                )
              else
                _Button(
                  en ? 'Choose location' : '选择位置',
                  empty ? null : save,
                  fill: true,
                  primary: true,
                  key: const Key('export-save'),
                ),
            ],
          );
        },
      ),
    );
    if (saved != null && mounted) {
      notice(en ? 'Exported $saved entries' : '已导出 $saved 笔流水');
    }
  }
}
