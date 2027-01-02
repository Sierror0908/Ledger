import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/backup_vault.dart';
import 'package:ledger/storage.dart';
import 'package:ledger/book.dart';

void main() {
  late Directory root;
  late BackupVault vault;
  late bool unavailable;
  setUp(() async {
    setBookDay(sampleDay);
    root = await Directory.systemTemp.createTemp('ledger-backup-');
    unavailable = false;
    // Test double for the platform channel. Android Keystore is exercised on device.
    final frames = <String, Uint8List>{};
    vault = BackupVault((write, scope, bytes) async {
      if (unavailable) throw StateError('offline');
      if (write) {
        frames[scope] = Uint8List.fromList(bytes);
        return Uint8List(bytes.length + 28);
      }
      if (bytes.any((b) => b != 0) || !frames.containsKey(scope)) {
        throw const FormatException('invalid');
      }
      return frames[scope]!;
    });
  });
  tearDown(() async {
    await root.delete(recursive: true);
    setBookDay(sampleDay);
  });
  test('first manual backup before any edit survives a cold restart', () async {
    final first = Library(root, vault: vault);
    await first.open();
    expect(await first.createPoint(), isTrue);
    final reopened = Library(root, vault: vault);
    await reopened.open();
    final point = (await reopened.points()).single;
    expect(point.encrypted, isTrue);
    expect(
      (await reopened.restorePreview(point.name)).records.length,
      first.book.records.length,
    );
    final file = File('${root.path}/${point.name}.json');
    final raw = await file.readAsBytes();
    expect(BackupVault.protected(raw), true);
    raw[raw.length - 1]++;
    await file.writeAsBytes(raw);
    await expectLater(
      reopened.restorePreview(point.name),
      throwsFormatException,
    );
    await reopened.open();
    expect(reopened.book.records.length, first.book.records.length);
  });
  test('old snapshots stay readable on migration failure; retry preserves date and contents', () async {
    final old = Library(root);
    await old.open();
    expect(await old.createPoint(), true);
    final point = (await old.points()).single;
    final file = File('${root.path}/${point.name}.json');
    final plain = await file.readAsString();
    final current = Library(root, vault: vault);
    await current.open();
    unavailable = true;
    expect(await current.protectBackups(), false);
    expect(await file.readAsString(), plain);
    expect(await current.createPoint(), false);
    expect(await current.restores(), [point.name]);
    unavailable = false;
    expect(await current.protectBackups(), true);
    expect(
      (await current.points()).single.savedAt
          .difference(point.savedAt)
          .inMilliseconds
          .abs(),
      lessThan(2),
    );
    expect((await current.restorePreview(point.name)).demo, true);
    expect(await current.protectBackups(), true);
  });
  test(
    'multi-frame backup rejects truncation and a different file scope',
    () async {
      final file = File('${root.path}/frames');
      final text = '记账' * 180000;
      await vault.write(file, 'a', text);
      expect(await vault.read(file, 'a'), text);
      await expectLater(vault.read(file, 'b'), throwsFormatException);
      final handle = await file.open(mode: FileMode.append);
      await handle.truncate(await file.length() - 1);
      await handle.close();
      await expectLater(vault.read(file, 'a'), throwsFormatException);
    },
  );
  test(
    'automatic and rotated prior books remain readable and separate',
    () async {
      final lib = Library(root, vault: vault);
      await lib.open();
      expect(await lib.changeBook(false), isTrue);
      lib.preferences['backup'] = true;
      lib.book.add(const Entry(0, '07:15', '早餐', 501, Kind.food, account: ''));
      expect(await lib.save(), true);
      final auto = (await lib.restores(automatic: true)).single;
      expect((await lib.restorePreview(auto)).records.length, 1);
      expect(await lib.replace(LedgerBook.blank()), true);
      lib.book.add(const Entry(0, '07:15', '早餐', 777, Kind.food, account: ''));
      expect(await lib.replace(LedgerBook.blank()), true);
      final backups = (await lib.restores()).where(
        (s) => s.startsWith('before-'),
      );
      expect(backups.length, 2);
      expect(
        {
          for (final key in backups)
            (await lib.restorePreview(key)).records.values.single.raw,
        },
        {501, 777},
      );
    },
  );

  Entry expense(int fen) =>
      Entry(0, '07:15', '早餐', fen, Kind.food, account: '');

  test(
    'old opt-in keeps rolling daily snapshots and off never opts in',
    () async {
      final now = DateTime(2028, 1, 2);
      final lib = Library(root, clock: () => now, vault: vault);
      await lib.open(target: false);
      expect(BackupFrequency.read(lib.preferences), BackupFrequency.off);
      lib.preferences['backup'] = true;
      lib.book.add(expense(500));
      expect(await lib.save(), isTrue);
      final cold = Library(root, clock: () => now, vault: vault);
      await cold.open();
      expect(BackupFrequency.read(cold.preferences), BackupFrequency.daily);
      cold.book.add(expense(700));
      expect(await cold.save(), isTrue);
      final point = (await cold.points()).single;
      expect(point.encrypted, isTrue);
      expect((await cold.restorePreview(point.name)).records, hasLength(2));
      expect(
        BackupFrequency.read({'backup': false, 'backup.cycle': 'weekly'}),
        BackupFrequency.off,
      );
      expect(
        BackupFrequency.read({'backup': true, 'backup.cycle': 17}),
        BackupFrequency.daily,
      );
    },
  );

  test(
    'Monday opens a new week, catching up only saved ledger changes',
    () async {
      var now = DateTime(2028, 1, 2, 23, 59); // Sunday
      Library fresh() => Library(root, clock: () => now, vault: vault);
      final lib = fresh();
      await lib.open(target: false);
      BackupFrequency.weekly.store(lib.preferences);
      expect(await lib.save(), isTrue);
      expect(await lib.points(), isEmpty);
      lib.book.add(expense(250));
      expect(await lib.save(), isTrue);
      now = DateTime(2028, 1, 3);
      final monday = fresh();
      await monday.open();
      await monday.flush();
      expect(BackupFrequency.read(monday.preferences), BackupFrequency.weekly);
      monday.book.draft = {'title': '仅草稿'};
      monday.book.options['questions'] = [
        {'reply': '仅本机'},
      ];
      monday.preferences['token'] = '本机密钥占位';
      monday.book.newId();
      expect(await monday.save(), isTrue);
      expect(await monday.restores(automatic: true), ['auto-2028-01-02']);
      monday.book.add(expense(350));
      final first = monday.save();
      monday.book.add(expense(450));
      final second = monday.save();
      expect(await first, isTrue);
      expect(await second, isTrue);
      final week = await monday.restorePreview('auto-2028-01-03');
      expect(week.records, hasLength(2));
      expect(week.draft, isNull);
      expect(week.options, isEmpty);
      now = DateTime(2028, 1, 9);
      final sunday = fresh();
      await sunday.open();
      await sunday.flush();
      expect(sunday.book.records, hasLength(3));
      expect(await sunday.restores(automatic: true), [
        'auto-2028-01-03',
        'auto-2028-01-02',
      ]);
      now = DateTime(2028, 1, 10);
      final next = fresh();
      await next.open();
      await next.flush();
      expect((await next.points()).every((p) => p.encrypted), isTrue);
      final latest = await next.restorePreview('auto-2028-01-10');
      expect(latest.records, hasLength(3));
      expect(latest.draft, isNull);
      expect(latest.options, isEmpty);
      final path = File('${root.path}/auto-2028-01-10.json');
      final snapshot = await vault.read(path, 'auto-2028-01-10');
      expect(snapshot, isNot(contains('仅草稿')));
      expect(snapshot, isNot(contains('仅本机')));
      expect(snapshot, isNot(contains('本机密钥占位')));
      expect(snapshot, Library.export(next.book));
    },
  );

  test(
    'monthly snapshots survive switching, disabling and re-enabling',
    () async {
      var now = DateTime(2028, 2, 1);
      final lib = Library(root, clock: () => now, vault: vault);
      await lib.open(target: false);
      BackupFrequency.monthly.store(lib.preferences);
      lib.book.add(expense(200));
      expect(await lib.save(), isTrue);
      now = DateTime(2028, 2, 29);
      lib.book.add(expense(300));
      expect(await lib.changeBook(true), isTrue);
      expect(await lib.restores(automatic: true), isEmpty);
      now = DateTime(2028, 3, 1);
      expect(await lib.changeBook(false), isTrue);
      await lib.flush();
      expect(await lib.restores(automatic: true), [
        'auto-2028-03-01',
        'auto-2028-02-01',
      ]);
      expect(
        (await lib.restorePreview('auto-2028-02-01')).records,
        hasLength(1),
      );
      expect(
        (await lib.restorePreview('auto-2028-03-01')).records,
        hasLength(2),
      );
      BackupFrequency.off.store(lib.preferences);
      expect(await lib.save(prefsOnly: true), isTrue);
      now = DateTime(2028, 4, 1);
      lib.book.add(expense(400));
      expect(await lib.save(), isTrue);
      expect(await lib.createPoint(), isTrue);
      final cold = Library(root, clock: () => now, vault: vault);
      await cold.open();
      await cold.flush();
      expect(BackupFrequency.read(cold.preferences), BackupFrequency.off);
      expect(await cold.restores(automatic: true), hasLength(2));
      final manual = (await cold.points()).singleWhere((p) => p.manual);
      expect(manual.encrypted, isTrue);
      BackupFrequency.monthly.store(cold.preferences);
      expect(await cold.save(), isTrue);
      expect(
        (await cold.restorePreview('auto-2028-04-01')).records,
        hasLength(3),
      );
      expect((await cold.restorePreview(manual.name)).records, hasLength(3));
    },
  );

  test(
    'failed catch-up never blocks opening or falls back to plaintext',
    () async {
      var now = DateTime(2027, 12, 1);
      final lib = Library(root, clock: () => now, vault: vault);
      await lib.open(target: false);
      BackupFrequency.monthly.store(lib.preferences);
      lib.book.add(expense(100));
      expect(await lib.save(), isTrue);
      lib.book.add(expense(200));
      expect(await lib.save(), isTrue);
      now = DateTime(2028, 1, 1);
      unavailable = true;
      final cold = Library(root, clock: () => now, vault: vault);
      await cold.open();
      await cold.flush();
      expect(cold.failedStage, WriteStage.backup);
      expect(cold.book.records, hasLength(2));
      expect(await cold.restores(automatic: true), ['auto-2027-12-01']);
      unavailable = false;
      expect(await cold.save(), isTrue);
      expect(
        (await cold.restorePreview('auto-2028-01-01')).records,
        hasLength(2),
      );
      expect(
        (await cold.restorePreview('auto-2027-12-01')).records,
        hasLength(1),
      );
      expect((await cold.points()).every((p) => p.encrypted), isTrue);
    },
  );
}
