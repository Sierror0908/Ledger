import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart' show MethodCall, PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/main.dart' show device, Ledger, Overview;
import 'package:ledger/storage.dart';
import 'package:material_ui/material_ui.dart' hide Flow;

import 'bills_test.dart' show by, hit, pop;
import 'hold_harness.dart' show selectQuickHold;
import 'overview_test.dart' show boot;

class _Local extends Library {
  _Local() : super(Directory('.')) {
    sample = LedgerBook.showcase();
    personal = LedgerBook.blank();
  }

  @override
  Future<bool> save({bool prefsOnly = false}) async => true;
}

void main() {
  late List<String> calls;
  late bool installed;
  late Future<bool> Function() install;
  late bool allowRemoval;
  Map<String, Object>? task;
  bool schedule = false;
  int reads = 0;
  Completer<void>? scheduled;
  String? cancelled;
  Map<String, Object> snapshot(
    String source,
    String phase,
    double progress, {
    String error = '',
  }) => {
    'source': source,
    'ticket': 'test-$source',
    'phase': phase,
    'progress': progress,
    'error': error,
  };

  setUp(() {
    setBookDay(sampleDay);
    calls = [];
    installed = false;
    task = null;
    cancelled = null;
    schedule = false;
    reads = 0;
    scheduled = null;
    allowRemoval = true;
    install = () async => true;
    final bus =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    bus.setMockMethodCallHandler(device, (c) async {
      switch (c.method) {
        case 'speechReady':
          return installed;
        case 'semanticReady':
        case 'serviceToken':
          return false;
        case 'speechDownloadStatus':
          reads++;
          return task;
        case 'speechInstall':
          calls.add('install ${c.arguments}');
          if (schedule && c.arguments != 'import') {
            await scheduled?.future;
            return task = snapshot(c.arguments as String, 'queued', 0);
          }
          return installed = await install();
        case 'speechRemove':
          calls.add(c.method);
          if (allowRemoval) installed = false;
          return allowRemoval;
        case 'dictate':
        case 'holdDictation':
          calls.add(c.method);
          if (!installed) throw PlatformException(code: 'speechMissing');
          return '早餐八块五';
        case 'speechCancelInstall':
          cancelled = c.arguments as String?;
          calls.add(c.method);
          if (cancelled != null && task?['ticket'] == cancelled) {
            task = null;
            return true;
          }
          return null;
        case 'microphoneAccess':
        case 'semanticRemove':
          calls.add(c.method);
      }
      return null;
    });
    addTearDown(() => bus.setMockMethodCallHandler(device, null));
  });

  for (final network in [false, true]) {
    testWidgets(
      '${network ? 'Network' : 'Speech'} settings watch the transfer only when visible',
      (t) async {
        await boot(
          t,
          classic: true,
          night: true,
          size: const Size(320, 660),
          scale: 1.45,
        );
        await hit(t, by('dock-search'));
        final query = network ? '联网' : '语音整理';
        await t.enterText(by('global-query'), query);
        await t.pumpAndSettle();
        await hit(t, by('action-$query'));
        final key = by(network ? 'net-speech-pack' : 'speech-pack');
        Finder label(String text) =>
            find.descendant(of: key, matching: find.text(text));
        expect(label(network ? '下载或导入' : '安装'), findsOneWidget);
        schedule = true;
        await hit(t, key);
        await hit(t, by('speech-pack-download'));
        task = snapshot('download', 'downloading', .42);
        await hit(t, by('speech-pack-background'));
        expect(label('正在下载 · 42%'), findsOneWidget);
        task = snapshot('download', 'verifying', .79);
        await t.pump(const Duration(seconds: 1));
        await t.pump();
        expect(label('正在校验 · 79%'), findsOneWidget);
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        var count = reads;
        await t.pump(const Duration(seconds: 10));
        expect(reads, count);
        task = snapshot('download', 'installing', .98);
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await t.pumpAndSettle();
        expect(label('正在安装 · 98%'), findsOneWidget);
        task = snapshot('download', 'done', 1.0);
        installed = true;
        await t.pump(const Duration(seconds: 1));
        await t.pump();
        expect(label('已安装'), findsOneWidget);
        count = reads;
        await t.pump(const Duration(seconds: 10));
        expect(reads, count);
        await hit(t, key);
        expect(by('speech-pack-remove'), findsOneWidget);
        expect(calls, ['install download']);
        expect(t.takeException(), isNull);
      },
    );
  }
  testWidgets(
    'an explicit early cancel still targets the eventual job ticket',
    (t) async {
      schedule = true;
      scheduled = Completer<void>();
      await boot(t, classic: true);
      await t.longPress(by('tab-2'));
      await t.pumpAndSettle();
      await hit(t, by('speech-pack-download'));
      await hit(t, by('speech-pack-cancel'));
      await pop(t);
      scheduled!.complete();
      await t.pumpAndSettle();
      expect(cancelled, 'test-download');
      expect(task, isNull);
    },
  );

  testWidgets(
    'closing the sheet or leaving the app keeps the selected public source and resumes progress',
    (t) async {
      schedule = true;
      await boot(t, classic: true);
      await t.longPress(by('tab-2'));
      await t.pumpAndSettle();
      expect(find.textContaining('推荐'), findsOneWidget);
      await hit(t, by('speech-pack-download'));
      expect(find.textContaining('等待下载'), findsOneWidget);
      await hit(t, by('speech-pack-background'));
      expect(by('speech-pack-progress'), findsNothing);
      task = snapshot('download', 'downloading', .33);
      await t.longPress(by('tab-2'));
      await t.pumpAndSettle();
      expect(find.text('魔搭 · 33%'), findsOneWidget);
      await pop(t);
      expect(calls, ['holdDictation', 'install download', 'holdDictation']);

      await t.pumpWidget(const SizedBox());
      task = snapshot('download', 'verifying', .85);
      await t.pumpWidget(const Ledger(planG: false));
      await t.pumpAndSettle();
      await t.longPress(by('tab-2'));
      await t.pumpAndSettle();
      expect(find.text('正在校验 · 85%'), findsOneWidget);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      task = snapshot('download', 'installing', .97);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpAndSettle();
      expect(find.text('正在安装 · 97%'), findsOneWidget);
      installed = true;
      task = snapshot('download', 'done', 1);
      await t.pump(const Duration(seconds: 1));
      await t.pumpAndSettle();
      expect(by('speech-pack-progress'), findsNothing);
      expect(calls.where((s) => s.startsWith('install ')), [
        'install download',
      ]);
      expect(calls, isNot(contains('speechCancelInstall')));
    },
  );

  testWidgets(
    'a user-stopped job needs a new gesture and cancels by id, including after a retry',
    (t) async {
      schedule = true;
      task = snapshot('github', 'paused', .44);
      await boot(
        t,
        classic: true,
        night: true,
        size: const Size(320, 660),
        scale: 1.5,
      );
      await t.longPress(by('tab-2'));
      await t.pumpAndSettle();
      await t.pump(const Duration(seconds: 12));
      expect(find.textContaining('中断'), findsOneWidget);
      expect(find.text('继续 GitHub 下载'), findsOneWidget);
      expect(calls, ['holdDictation']);
      await hit(t, by('speech-pack-github'));
      task = snapshot('github', 'retry', .44);
      await t.pump(const Duration(seconds: 1));
      expect(find.textContaining('等待重试'), findsOneWidget);
      await hit(t, by('speech-pack-cancel'));
      expect(cancelled, 'test-github');
      expect(by('speech-pack-progress'), findsNothing);
      expect(by('speech-pack-download'), findsOneWidget);
      await pop(t);
      expect(calls, ['holdDictation', 'install github', 'speechCancelInstall']);
    },
  );

  testWidgets(
    'notification cancellation and integrity errors update the open sheet without switching providers',
    (t) async {
      schedule = true;
      task = snapshot('download', 'downloading', .52);
      await boot(t, classic: true);
      await t.longPress(by('tab-2'));
      await t.pumpAndSettle();
      expect(find.text('魔搭 · 52%'), findsOneWidget);
      task = null;
      await t.pump(const Duration(seconds: 1));
      expect(by('speech-pack-download'), findsOneWidget);
      await hit(t, by('speech-pack-download'));
      task = snapshot('download', 'failed', .81, error: 'speechArchive');
      await t.pump(const Duration(seconds: 1));
      await t.pumpAndSettle();
      expect(find.textContaining('校验失败'), findsOneWidget);
      expect(by('speech-pack-github'), findsOneWidget);
      await pop(t);
      expect(calls, ['holdDictation', 'install download']);
    },
  );

  testWidgets('missing pack offers choices and leaves manual entry usable', (
    t,
  ) async {
    await boot(t, classic: true);
    final dynamic owner = t.state(find.byType(Overview));
    final book = owner.book as LedgerBook;
    final before = book.records.length;
    await t.longPress(by('tab-2'));
    await t.pumpAndSettle();
    expect(by('hold-voice'), findsNothing);
    expect(find.text('魔搭下载 · 推荐'), findsOneWidget);
    expect(find.text('约 128 MiB · 后台安装'), findsOneWidget);
    expect(find.text('GitHub 备用下载'), findsOneWidget);
    expect(find.text('124 MiB · 后台安装'), findsOneWidget);
    expect(by('speech-pack-import'), findsOneWidget);
    await hit(t, by('speech-pack-later'));
    expect(calls, ['holdDictation']);
    await hit(t, by('tab-2'));
    await hit(t, by('entry-voice'));
    await pop(t);
    expect(by('entry-voice'), findsOneWidget);
    expect(calls, ['holdDictation', 'dictate']);
    await hit(t, by('key-4'));
    await hit(t, by('key-完成'));
    expect(book.records.length, before + 1);
    expect(book.records.values.last.raw, 400);
  });

  testWidgets('ModelScope failure waits for a deliberate GitHub retry', (
    t,
  ) async {
    await boot(
      t,
      classic: true,
      size: const Size(320, 665),
      scale: 1.45,
      night: true,
    );
    await hit(t, by('dock-search'));
    await t.enterText(by('global-query'), '魔搭');
    await t.pumpAndSettle();
    await hit(t, by('action-语音识别包'));
    expect(calls, isEmpty);
    install = () async => throw PlatformException(code: 'speechDownload');
    await hit(t, by('speech-pack-download'));
    await t.pump(const Duration(seconds: 4));
    expect(find.textContaining('下载失败'), findsOneWidget);
    expect(calls, ['install download']);
    final pending = Completer<bool>();
    install = () => pending.future;
    await hit(t, by('speech-pack-github'));
    final dynamic owner = t.state(find.byType(Overview));
    owner.speechPackProgress.value = .25;
    await t.pumpAndSettle();
    expect(find.text('GitHub · 25%'), findsOneWidget);
    expect(by('speech-pack-download'), findsNothing);
    pending.complete(true);
    await t.pumpAndSettle();
    expect(calls, ['install download', 'install github']);
    expect(by('speech-pack-github'), findsNothing);
    expect(installed, isTrue);
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'GitHub cancellation and verification errors never change hosts',
    (t) async {
      await boot(t, classic: true);
      await t.longPress(by('tab-2'));
      await t.pumpAndSettle();
      install = () async => throw PlatformException(code: 'speechArchive');
      await hit(t, by('speech-pack-github'));
      expect(find.textContaining('校验失败'), findsOneWidget);
      expect(calls, ['holdDictation', 'install github']);
      final pending = Completer<bool>();
      install = () => pending.future;
      await hit(t, by('speech-pack-github'));
      await hit(t, by('speech-pack-cancel'));
      pending.complete(false);
      await t.pumpAndSettle();
      expect(calls, [
        'holdDictation',
        'install github',
        'install github',
        'speechCancelInstall',
      ]);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'quick voice file picker dismiss, wrong ZIP, retry without recording',
    (t) async {
      await boot(t, classic: true);
      await selectQuickHold(t);
      await t.longPress(by('tab-2'));
      await t.pumpAndSettle();
      await hit(t, by('quick-voice'));
      install = () async => false;
      await hit(t, by('speech-pack-import'));
      expect(find.textContaining('无效'), findsNothing);
      install = () async => throw PlatformException(code: 'speechArchive');
      await hit(t, by('speech-pack-import'));
      expect(find.textContaining('识别包无效'), findsOneWidget);
      install = () async => true;
      await hit(t, by('speech-pack-import'));
      expect(installed, isTrue);
      expect(calls, [
        'dictate',
        'install import',
        'install import',
        'install import',
      ]);
      expect(by('key-完成'), findsNothing);
      await hit(t, by('tab-2'));
      await hit(t, by('entry-voice'));
      expect(calls.last, 'dictate');
      expect(by('key-完成'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'download receives progress, cancels once and ignores a late callback',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(360, 740);
      addTearDown(t.view.reset);
      await t.pumpWidget(Ledger(library: _Local()));
      await t.pumpAndSettle();
      final pending = Completer<bool>();
      install = () => pending.future;
      await t.longPress(by('tab-2'));
      await t.pumpAndSettle();
      await hit(t, by('speech-pack-download'));
      Future<void> progress(double value) async {
        await t.binding.defaultBinaryMessenger.handlePlatformMessage(
          device.name,
          device.codec.encodeMethodCall(
            MethodCall('speechInstallProgress', value),
          ),
          null,
        );
        await t.pump();
      }

      await progress(.625);
      expect(
        t.widget<LinearProgressIndicator>(by('speech-pack-progress')).value,
        .625,
      );
      expect(find.text('魔搭 · 62%'), findsOneWidget);
      await hit(t, by('speech-pack-cancel'));
      await progress(1);
      pending.complete(false);
      await t.pumpAndSettle();
      expect(calls, [
        'holdDictation',
        'install download',
        'speechCancelInstall',
      ]);
      expect(by('speech-pack-progress'), findsNothing);
      expect(find.textContaining('已安装'), findsNothing);
      await t.pumpWidget(const SizedBox.shrink());
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'English large text handles storage errors and back cancels an import once',
    (t) async {
      await boot(
        t,
        classic: true,
        size: const Size(320, 650),
        scale: 1.5,
        night: true,
      );
      final dynamic app = t.state(find.byType(Ledger));
      app.chooseLocale('en');
      await t.pumpAndSettle();
      await hit(t, by('tab-2'));
      await hit(t, by('entry-voice'));
      expect(find.text('Speech pack'), findsOneWidget);
      install = () async => throw PlatformException(code: 'speechStorage');
      await hit(t, by('speech-pack-import'));
      expect(find.text('Not enough storage'), findsOneWidget);
      final pending = Completer<bool>();
      install = () => pending.future;
      await hit(t, by('speech-pack-import'));
      await pop(t);
      pending.complete(false);
      await t.pumpAndSettle();
      expect(calls, [
        'dictate',
        'install import',
        'install import',
        'speechCancelInstall',
      ]);
      expect(by('entry-voice'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'speech settings manage pack without changing cleanup or receipts',
    (t) async {
      await boot(
        t,
        classic: true,
        size: const Size(320, 665),
        scale: 1.45,
        night: true,
      );
      final dynamic owner = t.state(find.byType(Overview));
      owner.prefs['speechCleanup'] = '';
      owner.prefs['receiptCleanup'] = 'basic';
      await hit(t, by('dock-search'));
      await t.enterText(by('global-query'), '语音整理');
      await t.pumpAndSettle();
      await hit(t, by('action-语音整理'));
      expect(by('speech-local'), findsNothing);
      expect(by('legacy-model-remove'), findsNothing);
      await hit(t, by('speech-pack'));
      install = () async => throw PlatformException(code: 'speechDownload');
      await hit(t, by('speech-pack-download'));
      expect(find.textContaining('下载失败'), findsOneWidget);
      install = () async => true;
      await hit(t, by('speech-pack-download'));
      expect(installed, isTrue);
      await hit(t, by('speech-pack'));
      await hit(t, by('speech-pack-remove'));
      await pop(t);
      expect(installed, isTrue);
      allowRemoval = false;
      await hit(t, by('speech-pack-remove'));
      await hit(t, find.text('移除'));
      expect(find.textContaining('移除失败'), findsOneWidget);
      allowRemoval = true;
      await hit(t, by('speech-pack-remove'));
      await hit(t, find.text('移除'));
      expect(installed, isFalse);
      await hit(t, by('speech-pack-import'));
      expect(installed, isTrue);
      expect(calls, [
        'install download',
        'install download',
        'speechRemove',
        'speechRemove',
        'install import',
      ]);
      expect(owner.prefs['speechCleanup'], '');
      expect(owner.prefs['receiptCleanup'], 'basic');
      expect(t.takeException(), isNull);
    },
  );
}
