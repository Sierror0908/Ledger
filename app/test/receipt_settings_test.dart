import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/main.dart' show device;
import 'package:ledger/services.dart';
import 'package:ledger/storage.dart';
import 'package:material_ui/material_ui.dart' hide Flow;

import 'bills_test.dart' show by, hit, pop;
import 'setup_checklist_test.dart' show mount, onlyPending;

class _ControlledLibrary extends Library {
  _ControlledLibrary(LedgerBook personalBook, Json initialPrefs)
    : super(Directory('.')) {
    sample = LedgerBook.showcase();
    personal = personalBook;
    demo = false;
    preferences = initialPrefs;
  }

  Future<bool> Function({bool prefsOnly}) onSave = ({
    bool prefsOnly = false,
  }) async => true;

  @override
  Future<bool> save({bool prefsOnly = false}) => onSave(prefsOnly: prefsOnly);
}

Future<void> _open(WidgetTester t, String command) async {
  await hit(t, by('dock-search'));
  await t.enterText(by('global-query'), command);
  await t.pumpAndSettle();
  await hit(t, by('action-$command'));
}

void _active(String key) {
  expect(
    find.descendant(of: by(key), matching: find.byIcon(Icons.check_rounded)),
    findsOneWidget,
  );
}

// Rendered coordinates, not text lengths. These cover the checked option,
// a wrapped subtitle, and the current value beside a collapsed section.
List<Rect> _rowLayout(WidgetTester t, String id, {bool status = false}) {
  final finder = by(id);
  final row = t.getRect(finder);
  final texts = find.descendant(of: finder, matching: find.byType(Text));
  final icons = find.descendant(of: finder, matching: find.byType(Icon));
  final labels = [
    for (var i = 0; i < texts.evaluate().length; i++) t.getRect(texts.at(i)),
  ];
  void centered(double y) => expect(y, closeTo(row.center.dy, .01), reason: id);
  expect(row.height, greaterThanOrEqualTo(48), reason: id);
  expect(labels.first.left - row.left, closeTo(50, .01), reason: id);
  final caption = labels
      .take(status ? labels.length - 1 : labels.length)
      .toList();
  centered((caption.first.top + caption.last.bottom) / 2);
  for (final line in caption) {
    expect(line.left, closeTo(caption.first.left, .01), reason: id);
  }
  for (var i = 0; i < icons.evaluate().length; i++) {
    final icon = t.getRect(icons.at(i));
    centered(icon.center.dy);
    expect(
      i == 0 ? icon.center.dx - row.left : row.right - icon.center.dx,
      closeTo(28, .01),
      reason: id,
    );
  }
  if (status) {
    final value = labels.last;
    centered(value.center.dy);
    expect(
      value.left - caption.first.right,
      greaterThanOrEqualTo(7.99),
      reason: id,
    );
    expect(row.right - value.right, closeTo(44, .01), reason: id);
  }
  return [for (final label in labels) label.shift(-row.topLeft)];
}

void main() {
  late bool installed, stored, canRemove;
  late List<String> calls;
  late Json prefs;
  late LedgerBook book;

  setUp(() {
    setBookDay(sampleDay);
    book = LedgerBook.blank();
    prefs = onlyPending({});
    installed = stored = false;
    canRemove = true;
    calls = [];
    final platform =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    platform.setMockMethodCallHandler(device, (call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'serviceToken':
          if (call.arguments['operation'] == 'remove') {
            stored = false;
            return true;
          }
          expect(call.arguments['operation'], 'exists');
          return stored;
        case 'semanticReady':
          return installed;
        case 'semanticRemove':
          if (canRemove) installed = false;
          return canRemove;
        default:
          return null;
      }
    });
    addTearDown(() {
      platform.setMockMethodCallHandler(device, null);
      expect(calls, isNot(contains('pickReceipts')));
      expect(calls, isNot(contains('semanticExtract')));
      expect(calls, isNot(contains('pickSemantic')));
      expect(calls, isNot(contains('semanticInstall')));
      expect(book.records, isEmpty);
    });
  });

  testWidgets(
    'one pending expansion, no optimistic selection or extra key reads',
    (t) async {
      await mount(t, book, prefs);
      await _open(t, '语音与图片');
      final pending = <Completer<bool>>[];
      var reads = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(device, (call) async {
            if (call.method == 'semanticReady') return false;
            if (call.method != 'serviceToken') return null;
            reads++;
            final completer = Completer<bool>();
            pending.add(completer);
            return completer.future;
          });
      final voice = by('cleanup-voice');
      final receipt = by('receipt-settings');
      await t.tap(voice);
      await t.pump();
      await t.pump(const Duration(milliseconds: 220));
      expect(reads, 1);
      expect(by('speech-basic'), findsOneWidget);
      expect(by('receipt-basic'), findsNothing);
      expect(
        find.descendant(of: voice, matching: find.byIcon(LucideIcons.mic)),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: voice,
          matching: find.byIcon(Icons.expand_more_rounded),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: receipt, matching: find.byIcon(LucideIcons.image)),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: receipt,
          matching: find.byIcon(Icons.expand_more_rounded),
        ),
        findsOneWidget,
      );
      final voiceOnline = by('speech-online');
      expect(
        find.descendant(
          of: voiceOnline,
          matching: find.byType(CircularProgressIndicator),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: voiceOnline,
          matching: find.byIcon(LucideIcons.globe),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: voiceOnline,
          matching: find.byIcon(Icons.check_rounded),
        ),
        findsNothing,
      );

      // Switching to the other group collapses voice immediately and ignores
      // its late key result.
      await t.tap(receipt);
      await t.pump();
      await t.pump(const Duration(milliseconds: 220));
      expect(reads, 2);
      expect(by('speech-basic'), findsNothing);
      expect(by('receipt-basic'), findsOneWidget);
      final receiptOnline = by('receipt-online');
      expect(
        find.descendant(
          of: receiptOnline,
          matching: find.byType(CircularProgressIndicator),
        ),
        findsOneWidget,
      );
      pending.first.complete(true);
      await t.pump();
      expect(
        find.descendant(
          of: receiptOnline,
          matching: find.byType(CircularProgressIndicator),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: receiptOnline,
          matching: find.byIcon(Icons.check_rounded),
        ),
        findsNothing,
      );
      pending.last.complete(false);
      await t.pumpAndSettle();
      _active('receipt-basic');
      expect(by('speech-basic'), findsNothing);
      expect(by('receipt-local'), findsNothing);
      await hit(t, by('receipt-basic'));
      _active('receipt-basic');
      expect(reads, 2);
      expect(prefs['speechCleanup'], isNull);
      expect(prefs['receiptCleanup'], 'basic');
      await hit(t, receipt);
      expect(by('receipt-basic'), findsNothing);
      expect(reads, 2);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'slow key read handles rapid collapse, back exit, and read failure retry',
    (t) async {
      prefs['model.deepseek'] = 'deepseek-v4-flash';
      await mount(t, book, prefs);
      await _open(t, '语音与图片');
      final first = Completer<bool>();
      final second = Completer<bool>();
      var reads = 0;
      var failRead = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(device, (call) async {
            if (call.method == 'semanticReady') return false;
            if (call.method != 'serviceToken') return null;
            reads++;
            if (failRead) throw PlatformException(code: 'keystore');
            if (reads == 1) return first.future;
            if (reads == 2) return second.future;
            return true;
          });

      // Rapid expand then collapse invalidates the pending key read.
      final voice = by('cleanup-voice');
      await t.tap(voice);
      await t.pump();
      await t.tap(voice);
      await t.pump();
      await t.pump(const Duration(milliseconds: 220));
      expect(by('speech-basic'), findsNothing);
      first.complete(true);
      await t.pumpAndSettle();
      expect(by('speech-basic'), findsNothing);
      expect(reads, 1);

      // Popping the route while a key read is pending ignores the late result.
      await t.tap(voice);
      await t.pump();
      await t.binding.handlePopRoute();
      await t.pump();
      await t.pump(const Duration(milliseconds: 320));
      second.complete(true);
      await t.pumpAndSettle();
      expect(reads, 2);
      expect(prefs['speechCleanup'], isNull);

      // Key read failure shows retry state without marking online selected.
      failRead = true;
      await _open(t, '语音与图片');
      await hit(t, by('cleanup-voice'));
      expect(reads, 3);
      final onlineRow = by('speech-online');
      expect(
        find.descendant(
          of: onlineRow,
          matching: find.textContaining('暂时无法读取密钥'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: onlineRow,
          matching: find.byIcon(LucideIcons.globe),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: onlineRow,
          matching: find.byIcon(Icons.check_rounded),
        ),
        findsNothing,
      );
      failRead = false;
      await hit(t, onlineRow);
      expect(reads, 4);
      expect(
        find.descendant(
          of: onlineRow,
          matching: find.textContaining('deepseek-v4-flash'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: onlineRow,
          matching: find.byIcon(Icons.check_rounded),
        ),
        findsNothing,
      );
      expect(prefs[Online.chat.key], isNot(true));
      expect(prefs['speechCleanup'], isNull);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'cleanup choice save failure rolls back and keeps other rows in place',
    (t) async {
      prefs.addAll({
        Online.chat.key: true,
        'model.deepseek': 'deepseek-v4-flash',
        'speechProvider': '',
      });
      final original = prefs['speechCleanup'] = OnlineServices(prefs)
          .speechScope;
      final lib = _ControlledLibrary(book, prefs);
      var reads = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(device, (call) async {
            if (call.method == 'semanticReady') return installed;
            if (call.method == 'serviceToken') {
              reads++;
              return true;
            }
            return null;
          });
      await mount(t, lib.book, lib.preferences, library: lib);
      await _open(t, '语音与图片');
      await hit(t, by('cleanup-voice'));
      expect(reads, 1);
      final voiceRect = t.getRect(by('cleanup-voice'));
      final basicRect = t.getRect(by('speech-basic'));
      final onlineRect = t.getRect(by('speech-online'));
      final receiptRect = t.getRect(by('receipt-settings'));

      final pendingSave = Completer<bool>();
      lib.onSave = ({bool prefsOnly = false}) => pendingSave.future;
      await t.tap(by('speech-basic'));
      await t.pump();
      expect(
        find.descendant(
          of: by('speech-basic'),
          matching: find.byType(CircularProgressIndicator),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: by('speech-basic'),
          matching: find.byIcon(LucideIcons.zap),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: by('speech-online'),
          matching: find.byType(CircularProgressIndicator),
        ),
        findsNothing,
      );
      _active('speech-online');
      expect(t.getRect(by('cleanup-voice')), voiceRect);
      expect(t.getRect(by('speech-basic')), basicRect);
      expect(t.getRect(by('speech-online')), onlineRect);
      expect(t.getRect(by('receipt-settings')), receiptRect);
      expect(reads, 1);

      lib.failedStage = WriteStage.settings;
      pendingSave.complete(false);
      await t.pumpAndSettle();
      expect(prefs['speechCleanup'], original);
      _active('speech-online');
      expect(find.text('保存失败，请重试'), findsOneWidget);
      await hit(t, find.text('保存失败，请重试'));
      expect(reads, 1);

      lib.failedStage = null;
      lib.onSave = ({bool prefsOnly = false}) async => true;
      await hit(t, by('speech-basic'));
      expect(prefs['speechCleanup'], '');
      _active('speech-basic');
      expect(reads, 1);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'short screen reduced motion expands cleanup visibly without extra scroll',
    (t) async {
      prefs['reduced'] = true;
      await mount(t, book, prefs, dark: true);
      t.view.physicalSize = const Size(320, 520);
      await t.pumpAndSettle();
      await _open(t, '语音与图片');
      double scrollOffset() {
        final scrollable = find.byType(SingleChildScrollView).last;
        return t
            .state<ScrollableState>(
              find.descendant(
                of: scrollable,
                matching: find.byType(Scrollable),
              ),
            )
            .position
            .pixels;
      }

      expect(scrollOffset(), 0);
      await hit(t, by('cleanup-voice'));
      expect(by('speech-basic').hitTestable(), findsOneWidget);
      expect(scrollOffset(), 0);
      await hit(t, by('receipt-settings'));
      expect(by('speech-basic'), findsNothing);
      expect(by('receipt-basic').hitTestable(), findsOneWidget);
      expect(t.getRect(by('receipt-basic')).bottom, lessThanOrEqualTo(520));
      expect(scrollOffset(), 0);
      await hit(t, by('receipt-settings'));
      expect(by('receipt-basic'), findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  for (final dark in [false, true]) {
    testWidgets(
      'combined cleanup opens with two equal collapsed rows · dark=$dark',
      (t) async {
        prefs = onlyPending({'voice', 'receipt'});
        await mount(t, book, prefs, dark: dark);
        await _open(t, '全部设置');
        calls.clear();
        await hit(t, by('speech-settings'));

        void collapsed() {
          final voice = by('cleanup-voice'), receipt = by('receipt-settings');
          expect(voice.hitTestable(), findsOneWidget);
          expect(receipt.hitTestable(), findsOneWidget);
          expect(
            Theme.of(t.element(voice)).brightness,
            dark ? Brightness.dark : Brightness.light,
          );
          final a = t.getRect(voice), b = t.getRect(receipt);
          expect(a.size, b.size);
          expect(a.left, b.left);
          expect(b.top, greaterThan(a.bottom));
          expect(
            _rowLayout(t, 'cleanup-voice', status: true),
            _rowLayout(t, 'receipt-settings', status: true),
          );
          expect(find.byIcon(Icons.expand_more_rounded), findsNWidgets(2));
          expect(find.text('快速整理'), findsNWidgets(2));
          expect(by('speech-pack'), findsNothing);
          expect(by('speech-basic'), findsNothing);
          expect(by('receipt-basic'), findsNothing);
          expect(by('legacy-model-remove'), findsNothing);
        }

        collapsed();
        expect(calls, isNot(contains('serviceToken')));
        expect(calls, isNot(contains('semanticReady')));
        await pop(t);
        expect(prefs['setup.skip.voice'], isNull);
        expect(prefs['setup.skip.receipt'], isNull);
        await hit(t, by('speech-settings'));
        final first = dark ? 'cleanup-voice' : 'receipt-settings';
        final second = dark ? 'receipt-settings' : 'cleanup-voice';
        await hit(t, by(first));
        _active(dark ? 'speech-basic' : 'receipt-basic');
        expect(prefs['setup.skip.voice'], dark ? isTrue : isNull);
        expect(prefs['setup.skip.receipt'], dark ? isNull : isTrue);
        await hit(t, by(first));
        collapsed();
        await hit(t, by(second));
        _active(dark ? 'receipt-basic' : 'speech-basic');
        expect(prefs['setup.skip.voice'], isTrue);
        expect(prefs['setup.skip.receipt'], isTrue);
        await hit(t, by(first));
        _active(dark ? 'speech-basic' : 'receipt-basic');
        expect(by(dark ? 'receipt-basic' : 'speech-basic'), findsNothing);
        await hit(t, by(first));
        collapsed();
        expect(prefs['speechCleanup'], isNull);
        expect(prefs['receiptCleanup'], isNull);
        expect(prefs[Online.chat.key], isNot(true));
        expect(t.takeException(), isNull);
      },
    );
  }

  for (final (narrow, english) in [
    (false, false),
    (true, false),
    (true, true),
  ]) {
    testWidgets(
      'cleanup values and marks share the row centre · narrow=$narrow en=$english',
      (t) async {
        stored = true;
        prefs.addAll({
          Online.chat.key: true,
          'model.deepseek': 'deepseek-v4-flash',
          'speechProvider': '',
        });
        await mount(t, book, prefs, narrow: narrow, english: english);
        await _open(t, '语音整理');
        expect(
          find.textContaining(english ? 'one entry at a time' : '一次说一笔'),
          findsOneWidget,
        );
        _rowLayout(t, 'cleanup-voice');
        if (!narrow) _rowLayout(t, 'speech-pack', status: true);
        _rowLayout(t, 'receipt-settings', status: true);
        for (final item in ['speech', 'receipt']) {
          if (item == 'receipt') {
            await hit(t, by('receipt-settings'));
            _rowLayout(t, 'cleanup-voice', status: true);
            _rowLayout(t, 'receipt-settings');
          }
          final before = {
            for (final mode in ['basic', 'online'])
              mode: _rowLayout(t, '$item-$mode'),
          };
          for (final mode in ['online', 'basic']) {
            await hit(t, by('$item-$mode'));
            if (item == 'receipt' && mode == 'online') {
              await hit(t, find.text(english ? 'Allow' : '允许'));
            }
            _active('$item-$mode');
            for (final entry in before.entries) {
              expect(
                _rowLayout(t, '$item-${entry.key}'),
                // Subtracting the scroll origin can differ by a rounding bit.
                orderedEquals(entry.value.map(rectMoreOrLessEquals)),
                reason: '$item-${entry.key}',
              );
            }
          }
        }
        await hit(t, by('receipt-settings'));
        _rowLayout(t, 'cleanup-voice', status: true);
        _rowLayout(t, 'receipt-settings', status: true);
        expect(t.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'reviewing a method leaves the other reminder and all grants alone',
    (t) async {
      prefs = onlyPending({'voice', 'receipt'});
      await mount(t, book, prefs, narrow: true);
      await _open(t, '语音整理');
      _active('speech-basic');
      expect(find.textContaining('转写全文'), findsOneWidget);
      expect(find.textContaining('仅发送转写全文（含金额）'), findsOneWidget);
      expect(by('speech-local'), findsNothing);
      expect(by('speech-online'), findsOneWidget);
      expect(find.textContaining('按本机规则识别金额和收支'), findsOneWidget);
      expect(find.textContaining('一次说一笔'), findsOneWidget);
      expect(by('speech-pack'), findsOneWidget);
      expect(by('receipt-basic'), findsNothing);
      await pop(t);
      expect(prefs['setup.skip.voice'], true);
      expect(prefs['setup.skip.receipt'], isNull);
      await _open(t, '语音整理');
      await hit(t, by('receipt-settings'));
      _active('receipt-basic');
      expect(prefs['setup.skip.receipt'], true);
      expect(by('speech-pack'), findsNothing);
      expect(by('speech-follow'), findsNothing);
      expect(find.textContaining('本机提取文字'), findsOneWidget);
      expect(find.textContaining('筛选后的账单文字，可能含个人信息'), findsOneWidget);
      expect(find.textContaining('按本机规则匹配金额和商家'), findsOneWidget);
      expect(find.textContaining('草稿确认后才入账'), findsOneWidget);
      await hit(t, by('receipt-settings'));
      expect(by('receipt-basic'), findsNothing);
      expect(by('speech-basic'), findsNothing);
      expect(prefs['receiptCleanup'], isNull);
      expect(prefs['speechCleanup'], isNull);
      expect(prefs[Online.chat.key], isNot(true));
    },
  );

  testWidgets(
    'demo shows both transfer disclosures without recording setup visits',
    (t) async {
      prefs = onlyPending({'voice', 'receipt'});
      await mount(t, LedgerBook.showcase(), prefs, narrow: true, english: true);
      await _open(t, '图片整理');
      expect(find.textContaining('filtered receipt text'), findsOneWidget);
      expect(by('speech-pack'), findsNothing);
      await hit(t, by('cleanup-voice'));
      expect(find.textContaining('full transcript'), findsOneWidget);
      expect(by('receipt-basic'), findsNothing);
      expect(by('speech-pack'), findsOneWidget);
      await pop(t);
      expect(prefs['setup.skip.voice'], isNull);
      expect(prefs['setup.skip.receipt'], isNull);
      expect(prefs[Online.chat.key], isNot(true));
    },
  );

  testWidgets(
    'network access alone never enables transfer or supplies an API key',
    (t) async {
      prefs[Online.chat.key] = true;
      await mount(t, book, prefs);
      await _open(t, '图片整理');
      expect(find.textContaining('先配置助手 API'), findsOneWidget);
      await hit(t, by('receipt-online'));
      expect(by('assistant-key'), findsOneWidget);
      await pop(t);
      await hit(t, by('cleanup-voice'));
      await hit(t, by('speech-online'));
      expect(by('assistant-key'), findsOneWidget);
      await pop(t);
      expect(prefs['speechProvider'], anyOf(isNull, isEmpty));
      expect(prefs['speechCleanup'], isNull);
      expect(prefs['receiptCleanup'], isNull);
    },
  );

  testWidgets(
    'voice prompt names the destination and payload; cancelled and stale prompts grant nothing',
    (t) async {
      stored = true;
      prefs['model.deepseek'] = 'deepseek-v4-flash';
      await mount(t, book, prefs);
      await _open(t, '语音整理');
      await hit(t, by('speech-online'));
      expect(find.textContaining('转写全文'), findsWidgets);
      expect(find.textContaining('api.deepseek.com'), findsWidgets);
      expect(find.textContaining('一次记一笔，多笔请分开说'), findsOneWidget);
      expect(find.textContaining('一笔或多笔草稿'), findsNothing);
      await hit(t, find.text('取消'));
      expect(prefs[Online.chat.key], isNot(true));
      await hit(t, by('speech-online'));
      prefs['model.deepseek'] = 'deepseek-v4-pro';
      await hit(t, find.text('允许'));
      expect(prefs[Online.chat.key], isNot(true));
      expect(prefs['speechCleanup'], isNull);
      await hit(t, by('speech-online'));
      await hit(t, find.text('允许'));
      final online = OnlineServices(prefs);
      expect(online.canCleanSpeech, isTrue);
      expect(online.canCleanReceipt, isFalse);
      expect(prefs['respondOnline'], isNot(true));
      await hit(t, by('receipt-settings'));
      _active('receipt-basic');
      expect(find.textContaining('deepseek-v4-pro'), findsOneWidget);
    },
  );

  testWidgets('settings and search keep capture separate from cleanup', (
    t,
  ) async {
    await mount(t, book, prefs, narrow: true);
    await _open(t, '全部设置');
    await hit(t, by('speech-settings'));
    await hit(t, by('receipt-settings'));
    _active('receipt-basic');
    expect(prefs['receiptCleanup'], isNull);
    await hit(t, by('receipt-online'));
    expect(by('assistant-key'), findsOneWidget);
    expect(prefs['receiptCleanup'], isNull);
    expect(prefs[Online.chat.key], isNot(true));
    await pop(t);
    await pop(t);
    await pop(t);
    await pop(t);
    await _open(t, '图片识别');
    expect(by('receipt-pick'), findsOneWidget);
    await hit(t, by('receipt-mode'));
    _active('receipt-basic');
    await pop(t);
    expect(by('receipt-pick'), findsOneWidget);
    await pop(t);
    await _open(t, '图片整理');
    _active('receipt-basic');
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'receipt cleanup is optional and its offline default can be reopened',
    (t) async {
      await mount(t, book, prefs);
      expect(by('setup-list'), findsNothing);
      await _open(t, '全部设置');
      await hit(t, by('speech-settings'));
      await hit(t, by('receipt-settings'));
      await pop(t);
      expect(by('setup-settings'), findsNothing);
      expect(prefs['receiptCleanup'], isNull);
      await hit(t, by('speech-settings'));
      await hit(t, by('receipt-settings'));
      await hit(t, by('receipt-basic'));
      await pop(t);
      expect(prefs['receiptCleanup'], 'basic');
      expect(by('setup-settings'), findsNothing);
      expect(prefs['speechCleanup'], isNull);
      expect(Online.values.any((s) => prefs[s.key] == true), isFalse);
    },
  );

  testWidgets('only quick and online are offered without a legacy file', (
    t,
  ) async {
    await mount(t, book, prefs, narrow: true);
    await _open(t, '语音与图片');
    expect(calls, isNot(contains('semanticReady')));
    for (final item in ['speech', 'receipt']) {
      await hit(t, by(item == 'speech' ? 'cleanup-voice' : 'receipt-settings'));
      _active('$item-basic');
      expect(by('$item-online'), findsOneWidget);
      expect(by('$item-local'), findsNothing);
      expect(by('semantic-file'), findsNothing);
      expect(by('legacy-model-remove'), findsNothing);
      expect(
        by('speech-pack'),
        item == 'speech' ? findsOneWidget : findsNothing,
      );
    }
    expect(calls.where((m) => m == 'semanticReady'), hasLength(2));
    expect(calls, isNot(contains('semanticRemove')));
    expect(prefs['speechCleanup'], isNull);
    expect(prefs['receiptCleanup'], isNull);
    expect(prefs[Online.chat.key], isNot(true));
  });

  testWidgets(
    'old model cleanup can be cancelled or retried without changing either mode',
    (t) async {
      installed = stored = true;
      prefs.addAll({
        Online.chat.key: true,
        'model.deepseek': 'deepseek-v4-flash',
        'speechProvider': '',
      });
      final online = OnlineServices(prefs);
      prefs['speechCleanup'] = online.speechScope;
      await mount(t, book, prefs, narrow: true);
      await _open(t, '图片整理');
      _active('receipt-basic');
      final remove = by('legacy-model-remove');
      expect(find.text('清理旧版整理模型'), findsOneWidget);
      expect(by('receipt-local'), findsNothing);
      await hit(t, remove);
      expect(find.textContaining('保留原文件、语音识别包和账本'), findsOneWidget);
      await hit(t, find.text('取消'));
      expect(calls, isNot(contains('semanticRemove')));
      canRemove = false;
      await hit(t, remove);
      await hit(t, find.text('清理'));
      expect(installed, isTrue);
      expect(remove, findsOneWidget);
      await hit(t, find.text('清理失败，请重试'));
      canRemove = true;
      await hit(t, remove);
      await hit(t, find.text('清理'));
      expect(installed, isFalse);
      expect(remove, findsNothing);
      expect(calls.where((m) => m == 'semanticRemove'), hasLength(2));
      expect(calls, isNot(contains('speechRemove')));
      expect(online.canCleanSpeech, isTrue);
      expect(prefs['receiptCleanup'], isNull);
      _active('receipt-basic');
      await hit(t, by('cleanup-voice'));
      _active('speech-online');
      expect(remove, findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'removing a key revokes receipt consent and preserves quick voice',
    (t) async {
      stored = true;
      prefs.addAll({
        Online.chat.key: true,
        'model.deepseek': 'deepseek-v4-flash',
        'speechCleanup': '',
      });
      final online = OnlineServices(prefs);
      prefs['receiptCleanup'] = online.receiptScope;
      await mount(t, book, prefs);
      await _open(t, '助手设置');
      await hit(t, by('assistant-key'));
      await hit(t, find.text('移除密钥'));
      await hit(t, find.text('移除'));
      expect(stored, isFalse);
      expect(online.canCleanReceipt, isFalse);
      expect(prefs['receiptCleanup'], 'basic');
      expect(prefs['speechCleanup'], '');
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'online receipt cleanup requires its own consent, even with an active voice API',
    (t) async {
      stored = true;
      prefs.addAll({
        Online.chat.key: true,
        'model.deepseek': 'deepseek-v4-flash',
        'speechProvider': '',
      });
      final online = OnlineServices(prefs);
      final speech = prefs['speechCleanup'] = online.speechScope;
      await mount(t, book, prefs, narrow: true);
      await _open(t, '图片整理');
      _active('receipt-basic');
      await hit(t, by('receipt-online'));
      expect(find.textContaining('api.deepseek.com'), findsWidgets);
      expect(find.textContaining('金额、日期、消费对象、付款方式和个人信息'), findsOneWidget);
      expect(find.textContaining('原图和账本不上传'), findsOneWidget);
      expect(find.textContaining('在核对页点「在线整理」才会发送文字'), findsOneWidget);
      expect(find.textContaining('一笔或多笔草稿，确认后才入账'), findsOneWidget);
      await hit(t, find.text('取消'));
      expect(online.canCleanReceipt, isFalse);
      expect(online.canCleanSpeech, isTrue);
      await hit(t, by('receipt-online'));
      await hit(t, find.text('允许'));
      _active('receipt-online');
      expect(online.canCleanReceipt, isTrue);
      expect(prefs['receiptCleanup'], online.receiptScope);
      expect(prefs['respondOnline'], isNot(true));
      await hit(t, by('receipt-basic'));
      expect(online.canCleanReceipt, isFalse);
      expect(prefs['speechCleanup'], speech);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'a names-only grant does not authorize receipt text or change dictation',
    (t) async {
      stored = true;
      prefs.addAll({
        Online.chat.key: true,
        'model.deepseek': 'deepseek-v4-flash',
        'speechProvider': '',
      });
      final online = OnlineServices(prefs);
      final oldGrant = online.receiptDestination.consent;
      prefs['receiptCleanup'] = oldGrant;
      prefs['speechCleanup'] = online.speechScope;
      expect(online.receiptScope, isNot(oldGrant));
      expect(online.canCleanReceipt, isFalse);
      await mount(t, book, prefs, narrow: true, english: true);
      await _open(t, '图片整理');
      _active('receipt-basic');
      await hit(t, by('receipt-online'));
      expect(find.textContaining('now sends more than names'), findsOneWidget);
      expect(find.textContaining('amounts, dates, merchants'), findsOneWidget);
      expect(
        find.textContaining('payment methods and personal information'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Images and ledger stay on this device'),
        findsOneWidget,
      );
      expect(find.textContaining('shared from another app'), findsOneWidget);
      await hit(t, find.text('Cancel'));
      _active('receipt-basic');
      expect(online.canCleanReceipt, isFalse);
      expect(online.canCleanSpeech, isTrue);
      expect(prefs['receiptCleanup'], oldGrant);
      await hit(t, by('receipt-online'));
      await hit(t, find.text('Allow'));
      expect(online.canCleanReceipt, isTrue);
      expect(online.canCleanSpeech, isTrue);
      expect(prefs['receiptCleanup'], online.receiptScope);
      expect(prefs['speechCleanup'], oldGrant);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('a stale model prompt cannot turn on network access', (t) async {
    stored = true;
    prefs['model.deepseek'] = 'deepseek-v4-flash';
    await mount(t, book, prefs);
    await _open(t, '图片整理');
    await hit(t, by('receipt-online'));
    expect(find.textContaining('同时允许 AI 助手联网'), findsOneWidget);
    prefs['model.deepseek'] = 'deepseek-v4-pro';
    await hit(t, find.text('允许'));
    expect(prefs[Online.chat.key], isNot(true));
    expect(prefs['receiptCleanup'], isNull);
    await hit(t, by('receipt-online'));
    // The selector and confirmation must both disclose the new model.
    expect(find.textContaining('deepseek-v4-pro'), findsNWidgets(2));
    await hit(t, find.text('允许'));
    expect(OnlineServices(prefs).canCleanReceipt, isTrue);
    expect(prefs['speechCleanup'], isNull);
    expect(prefs['respondOnline'], isNot(true));
  });
}
