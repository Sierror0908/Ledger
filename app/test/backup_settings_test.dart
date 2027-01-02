import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/backup_vault.dart';
import 'package:ledger/book.dart';
import 'package:ledger/main.dart' show Ledger, device;
import 'package:ledger/storage.dart';
import 'package:material_ui/material_ui.dart' hide Flow;

import 'bills_test.dart' show by, hit, pop;

class _BackupLibrary extends Library {
  _BackupLibrary()
    : super(
        Directory('.'),
        vault: BackupVault((_, _, _) async => throw StateError('unused')),
      ) {
    personal = LedgerBook.blank();
    sample = LedgerBook.blank(demo: true);
    demo = false;
    preferences['backup'] = true;
  }

  WriteStage? failure;

  @override
  Future<bool> save({bool prefsOnly = false}) async {
    failedStage = failure;
    return failure == null;
  }

  @override
  Future<List<BackupPoint>> points() async => [];

  @override
  Future<bool> changeBook(bool target, {DateTime? clock}) async {
    demo = target;
    return true;
  }
}

Future<void> _openBackups(WidgetTester t, _BackupLibrary library) async {
  setBookDay(DateTime.now());
  addTearDown(() => setBookDay(sampleDay));
  final messenger = t.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(device, (call) async => null);
  addTearDown(() => messenger.setMockMethodCallHandler(device, null));
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(340, 700);
  addTearDown(t.view.reset);
  await t.pumpWidget(Ledger(library: library));
  await t.pumpAndSettle();
  await hit(t, by('dock-search'));
  await hit(t, by('action-全部设置'));
  await hit(t, by('backup-settings'));
  await hit(t, by('backup-local'));
}

void main() {
  testWidgets(
    'backup choices keep the old daily default and roll back failed settings',
    (t) async {
      final library = _BackupLibrary();
      await _openBackups(t, library);
      void current(String label) {
        expect(
          find.descendant(of: by('backup-cycle'), matching: find.text(label)),
          findsOneWidget,
        );
      }

      current('每天');
      expect(find.textContaining('设备密钥加密'), findsOneWidget);
      await hit(t, by('page-help'));
      expect(find.textContaining('会丢失备份和密钥'), findsOneWidget);
      expect(find.textContaining('明文 JSON'), findsOneWidget);
      await pop(t);
      expect(by('backup-now'), findsOneWidget);
      await hit(t, by('backup-cycle'));
      for (final frequency in BackupFrequency.values) {
        expect(by('backup-cycle-${frequency.name}'), findsOneWidget);
      }
      await pop(t);
      expect(library.preferences['backup.cycle'], isNull);
      await hit(t, by('backup-cycle'));
      await hit(t, by('backup-cycle-weekly'));
      current('每周');
      expect(find.textContaining('周一'), findsOneWidget);
      expect(library.preferences['backup'], isTrue);
      expect(library.preferences['backup.cycle'], 'weekly');
      await pop(t);
      expect(
        find.descendant(of: by('backup-local'), matching: find.text('每周')),
        findsOneWidget,
      );
      await hit(t, by('backup-local'));
      await hit(t, by('backup-cycle'));
      await hit(t, by('backup-cycle-off'));
      current('关闭');
      expect(library.preferences['backup'], isFalse);
      expect(library.preferences['backup.cycle'], isNull);
      expect(by('backup-now'), findsOneWidget);
      library.failure = WriteStage.settings;
      await hit(t, by('backup-cycle'));
      await hit(t, by('backup-cycle-monthly'));
      current('关闭');
      expect(library.preferences['backup'], isFalse);
      expect(library.preferences['backup.cycle'], isNull);
      expect(library.book.records, isEmpty);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpAndSettle();
    },
  );

  testWidgets(
    'sample shows the switch and resumes backups only on confirmation',
    (t) async {
      final library = _BackupLibrary()..demo = true;
      library.sample.add(
        const Entry(0, '09:00', '示例早餐', 390, Kind.food, account: ''),
      );
      BackupFrequency.weekly.store(library.preferences);
      await _openBackups(t, library);
      expect(find.text('切换后可用'), findsOneWidget);
      expect(find.text('每周'), findsNothing);
      await hit(t, by('backup-cycle'));
      expect(find.text('切换到个人账本？'), findsOneWidget);
      await hit(t, find.text('取消'));
      expect(library.demo, isTrue);
      expect(BackupFrequency.read(library.preferences), BackupFrequency.weekly);
      await hit(t, by('backup-cycle'));
      await hit(t, find.text('切换'));
      expect(library.demo, isFalse);
      expect(find.text('切换后可用'), findsNothing);
      expect(
        find.descendant(of: by('backup-cycle'), matching: find.text('每周')),
        findsOneWidget,
      );
      expect(library.personal.records, isEmpty);
      expect(library.sample.records.values.single.raw, 390);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpAndSettle();
    },
  );
}
