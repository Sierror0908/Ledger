import 'dart:convert';
import 'dart:io';

import 'package:ledger/storage.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide Flow;
import 'package:ledger/computer_settings.dart';
import 'package:ledger/book.dart';
import 'package:ledger/main.dart' show Overview, Ledger, device;

import 'overview_test.dart' show boot;

void main() {
  setUp(() => setBookDay(sampleDay));
  Finder key(String id) => find.byKey(Key(id));
  Future<void> tap(WidgetTester t, String id) async {
    await t.ensureVisible(key(id));
    await t.pumpAndSettle();
    await t.tap(key(id));
    await t.pumpAndSettle();
  }

  Future<void> back(WidgetTester t) async {
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
  }

  test('per-category edits persist, including empty rails, without altering history', () {
    final b = LedgerBook.showcase();
    final n = b.records.length;
    final before = b.shops.resolve(b);
    expect(before['food']!.first, '塔斯汀');
    b.shops.set('food', ['麦当劳', '食堂']);
    b.shops.set('train', []);
    b.merchants['停车场'] = 'train';
    final saved = encodeBook(b);
    final copy = decodeBook(jsonDecode(jsonEncode(saved)));
    final result = copy.shops.resolve(copy);
    expect(result['food'], ['麦当劳', '食堂']);
    expect(result['train'], isNull);
    expect(result['coffee'], before['coffee']);
    expect(copy.records.length, n);
    expect(copy.merchants['停车场'], 'train');
    copy.shops.reset('food');
    expect(copy.shops.resolve(copy)['food']!.first, '塔斯汀');
    expect(
      () => decodeBook({
        ...saved,
        'merchantShortcuts': {
          'food': [null],
        },
      }),
      throwsFormatException,
    );
  });
  test('device labels never grant access and remain local to one book', () {
    final b = LedgerBook.showcase(), hash = 'a' * 64;
    final a = ComputerSettings(b.options);
    expect(a.minutes, 15);
    a.minutes = 30;
    a.setDevice('192.168.1.2', 'wrong');
    expect(a.devices, isEmpty);
    a.setDevice(hash, '客厅电脑');
    final restored = ComputerSettings(jsonDecode(jsonEncode(b.options)));
    expect(restored.minutes, 30);
    expect(restored.devices[hash], '客厅电脑');
    expect(jsonEncode(encodeBook(b)), isNot(contains(hash)));
    restored.setDevice(hash, null);
    expect(restored.devices, isEmpty);
    expect(() => a.minutes = 999, throwsArgumentError);
  });
  testWidgets(
    'one deck gesture stops at one receipt even over calendar gaps, ruler remains fast',
    (t) async {
      await boot(t, classic: true);
      final dynamic host = t.state(find.byType(Overview));
      final next = host.roll.step(0, 1);
      expect(next, greaterThan(1));
      await t.fling(key('deck'), const Offset(-310, 0), 3500);
      await t.pumpAndSettle();
      expect(host.day, next);
      await t.fling(key('ruler'), const Offset(250, 0), 3100);
      await t.pumpAndSettle();
      expect(host.day, lessThan(0));
    },
  );
  testWidgets(
    'category rail opens the correct editable list and saves drag order',
    (t) async {
      await boot(t, classic: true);
      final dynamic host = t.state(find.byType(Overview));
      final b = host.book as LedgerBook;
      final count = b.records.length;
      await tap(t, 'tab-2');
      await tap(t, 'cat-food');
      await tap(t, 'customize-shops');
      final a = t.getCenter(key('merchant-item-塔斯汀'));
      final z = t.getCenter(key('merchant-item-麦当劳'));
      final gesture = await t.startGesture(a);
      await t.pump(const Duration(milliseconds: 650));
      await gesture.moveTo(z);
      await t.pump();
      await gesture.up();
      await t.pumpAndSettle();
      expect(b.shops.resolve(b)['food']!.first, '麦当劳');
      await tap(t, 'merchant-item-塔斯汀');
      await t.tap(find.text('移出常用'));
      await t.pumpAndSettle();
      await tap(t, 'merchant-add');
      await t.enterText(find.byType(EditableText).last, '紫荆食堂');
      await t.tap(find.text('保存').last);
      await t.pumpAndSettle();
      await back(t);
      expect(key('shortcut-塔斯汀'), findsNothing);
      expect(key('shortcut-紫荆食堂'), findsOneWidget);
      expect(b.records.length, count);
    },
  );
  testWidgets('merchant matrix stays four across and opens a real edit form', (
    t,
  ) async {
    await boot(t, classic: true, size: const Size(320, 690));
    await tap(t, 'tab-2');
    await tap(t, 'cat-food');
    await tap(t, 'customize-shops');
    final top = t.getCenter(key('merchant-category-food')).dy;
    expect(t.getCenter(key('merchant-category-market')).dy, top);
    expect(t.getCenter(key('merchant-category-daily')).dy, greaterThan(top));
    await tap(t, 'merchant-category-train');
    await tap(t, 'merchant-item-加油站');
    expect(key('merchant-name'), findsOneWidget);
    expect(find.byIcon(Icons.circle_outlined), findsNothing);
    await tap(t, 'merchant-art');
    expect(t.widget<TextField>(key('mark-query')).controller!.text, '加油站');
    await back(t);
    await t.enterText(key('merchant-name'), '瑞幸（示例店）');
    await t.tap(find.text('保存').last);
    await t.pumpAndSettle();
    expect(key('merchant-item-瑞幸（示例店）'), findsOneWidget);
    expect(key('merchant-item-加油站'), findsNothing);
    await back(t);
    await back(t);
  });

  testWidgets(
    'all week origins are available and the value survives closing settings',
    (t) async {
      await boot(t, classic: true);
      final dynamic host = t.state(find.byType(Overview));
      await tap(t, 'tab-4');
      await t.tap(find.byIcon(Icons.settings_outlined));
      await t.pumpAndSettle();
      await tap(t, 'budget-settings');
      await t.ensureVisible(find.text('每周起始日'));
      await t.pumpAndSettle();
      await t.tap(find.text('每周起始日'));
      await t.pumpAndSettle();
      for (int i = 1; i <= 7; i++) {
        expect(key('week-origin-$i'), findsOneWidget);
      }
      await tap(t, 'week-origin-3');
      await back(t);
      expect(host.book.weekStart, 3);
    },
  );

  testWidgets(
    'first launch opens sample data directly and does not create a personal entry',
    (t) async {
      final dir = await t.runAsync(
        () => Directory.systemTemp.createTemp('ledger-initial-setup-'),
      );
      addTearDown(() => dir!.delete(recursive: true));
      // File IO uses real time, while the library's queue lives in test time.
      Future<void> closeBook(Library library) async {
        await t.pumpWidget(const SizedBox());
        var flushed = false;
        library.flush().then((_) => flushed = true);
        for (int i = 0; i < 100 && !flushed; i++) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 15)),
          );
          await t.pump(const Duration(milliseconds: 24));
        }
        expect(flushed, isTrue);
      }

      final lib = Library(dir!, clock: () => sampleDay);
      await t.runAsync(() => lib.open());
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        device,
        (call) async => null,
      );
      await t.pumpWidget(Ledger(library: lib));
      await t.pumpAndSettle();
      final sampleCount = lib.book.records.length;
      expect(sampleCount, greaterThan(0));
      expect(lib.demo, isTrue);
      expect(key('guide-0'), findsNothing);
      expect(key('guide-personal'), findsNothing);
      expect(key('deck'), findsOneWidget);
      expect(lib.book, same(lib.sample));
      await closeBook(lib);
      final cold = Library(dir, clock: () => sampleDay);
      await t.runAsync(() => cold.open());
      await t.pumpWidget(Ledger(library: cold));
      await t.pumpAndSettle();
      expect(key('guide-0'), findsNothing);
      expect(cold.demo, isTrue);
      expect(cold.book.records, hasLength(sampleCount));
      await closeBook(cold);
    },
  );
}
