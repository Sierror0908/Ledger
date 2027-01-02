import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/main.dart' show Overview, device;
import 'package:ledger/storage.dart';
import 'package:material_ui/material_ui.dart' hide Flow;

import 'bills_test.dart' show hit, by, pop;
import 'classic_ui_test.dart' show openAction;
import 'overview_test.dart' show boot;
import 'statement_export_test.dart' show unzip;

void main() {
  testWidgets('empty book can still make a backup, not an empty statement', (
    t,
  ) async {
    await boot(
      t,
      classic: true,
      night: true,
      size: const Size(320, 650),
      scale: 1.6,
    );
    final dynamic owner = t.state(find.byType(Overview));
    owner.change(() => owner.book = LedgerBook.blank());
    await t.pumpAndSettle();
    await openAction(t, '全部设置');
    await hit(t, find.text('数据与备份'));
    await hit(t, find.text('导出数据'));
    await hit(t, by('export-xlsx'));
    expect(find.text('暂无已入账流水'), findsOneWidget);
    expect(by('group-month'), findsNothing);
    await hit(t, by('export-json'));
    expect(find.textContaining('未加密'), findsOneWidget);
    await pop(t);
    expect(by('export-save'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'export sheet preserves choices on cancellation or failure and writes the chosen bytes',
    (t) async {
      final messenger = t.binding.defaultBinaryMessenger;
      final files = <Map>[];
      messenger.setMockMethodCallHandler(device, (call) async {
        if (call.method != 'saveBackup') return null;
        files.add(call.arguments as Map);
        if (files.length == 1) return null;
        if (files.length == 2) throw PlatformException(code: 'file');
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(device, null));
      await boot(t, classic: true, size: const Size(340, 690), scale: 1.3);
      await openAction(t, '全部设置');
      await hit(t, find.text('数据与备份'));
      Future<void> save(String ext) async {
        final n = files.length;
        final button = by('export-save');
        await Scrollable.ensureVisible(t.element(button));
        await t.pumpAndSettle();
        await t.tap(button);
        for (int tries = 0; tries < 300 && files.length == n; tries++) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await t.pump(const Duration(milliseconds: 15));
        }
        expect(files, hasLength(n + 1));
        expect(files.last['name'], endsWith('.$ext'));
        expect(files.last['data'], isA<Uint8List>());
        await t.pumpAndSettle();
      }

      await hit(t, find.text('导出数据'));
      await hit(t, by('export-xlsx'));
      await hit(t, by('group-all'));
      await save('xlsx');
      expect(unzip(files.last['data'])['xl/workbook.xml'], contains('全部流水'));
      expect(by('export-save'), findsOneWidget);
      await save('xlsx');
      expect(find.textContaining('未能导出'), findsOneWidget);
      await hit(t, by('export-csv'));
      expect(by('group-all'), findsNothing);
      await save('csv');
      expect(utf8.decode(files.last['data']), startsWith('"日期"'));
      expect(by('export-save'), findsNothing);
      await hit(t, find.text('导出数据'));
      await save('json');
      expect(
        Library.preview(utf8.decode(files.last['data'])).records,
        isNotEmpty,
      );
      expect(t.takeException(), isNull);
    },
  );
}
