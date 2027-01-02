import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/game_catalog.dart';
import 'package:ledger/main.dart'
    show BrandCache, BrandTile, Overview, ledgerLocales, resolvedMark;
import 'package:ledger/services.dart';
import 'package:material_ui/material_ui.dart' hide Flow;

import 'bills_test.dart' show by, hit, pop;
import 'pass_test.dart' show png;

class _PreviewBrandCache extends BrandCache {
  _PreviewBrandCache(super.prefs, super.location, super.wifi, {super.catalog});

  int listenerCount = 0;

  @override
  void addListener(VoidCallback listener) {
    listenerCount++;
    super.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    listenerCount--;
    super.removeListener(listener);
  }

  void deliver(Brand brand, Uint8List bytes) {
    slot(brand).value = bytes;
    notifyListeners();
  }

  @override
  Future<void> clear() async {
    setEnabled(false);
    clearing = true;
    notifyListeners();
    for (final b in catalog) {
      slots[b.id]?.value = null;
    }
    clearing = false;
    notifyListeners();
  }
}

Uint8List _freshPng() => Uint8List.fromList(base64Decode(png));

Uint8List _cachePng160(int tag) {
  final data = ByteData(120)
    ..setUint32(0, 0x89504e47)
    ..setUint32(16, 160)
    ..setUint32(20, 160)
    ..setUint32(40, tag);
  return data.buffer.asUint8List();
}

Future<void> _mountWithCache(
  WidgetTester t,
  _PreviewBrandCache cache,
  Json prefs,
) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(390, 844);
  addTearDown(() {
    cache.dispose();
    t.view.reset();
    t.platformDispatcher.clearAllTestValues();
  });
  await t.pumpWidget(
    MaterialApp(
      locale: ledgerLocales.first,
      supportedLocales: ledgerLocales,
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: Overview(
        memoryBook: LedgerBook.blank(),
        memoryPrefs: prefs,
        brands: cache,
        classic: true,
        restart: () {},
        mode: ThemeMode.system,
        changeMode: (_) {},
      ),
    ),
  );
  await t.pumpAndSettle();
}

Future<void> _openNetwork(WidgetTester t) async {
  await hit(t, by('dock-search'));
  await t.enterText(by('global-query'), '联网');
  await t.pumpAndSettle();
  await hit(t, by('action-联网'));
}

Future<void> _openCacheSheet(WidgetTester t) async {
  await _openNetwork(t);
  await hit(t, by('net-brand-cache'));
}

List<String> _previewOrder(WidgetTester t) {
  final preview = by('brand-preview');
  if (preview.evaluate().isEmpty) return const [];
  final wrap = t.widget<Wrap>(
    find.descendant(of: preview, matching: find.byType(Wrap)),
  );
  return [
    for (final child in wrap.children)
      (child.key! as ValueKey<String>).value.substring('brand-preview-'.length),
  ];
}

void main() {
  setUp(() => setBookDay(sampleDay));

  testWidgets(
    'cold start empty preview renders no blank block and never mutates slots in build',
    (t) async {
      final catalog = commonBrands.take(3).toList();
      final prefs = <String, dynamic>{'summaryFirst': true};
      final cache = _PreviewBrandCache(
        prefs,
        () async => null,
        () async => false,
        catalog: catalog,
      );
      await _mountWithCache(t, cache, prefs);
      await _openCacheSheet(t);

      expect(by('brand-preview'), findsNothing);
      expect(find.text('未开启 · 已缓存 0 个'), findsOneWidget);
      expect(
        find.descendant(
          of: by('brand-auto-toggle'),
          matching: find.text('关闭后仍可用已缓存图标'),
        ),
        findsOneWidget,
      );
      expect(cache.slots, isEmpty);

      await pop(t);
      await pop(t);
      expect(cache.listenerCount, 0);
    },
  );

  testWidgets(
    'out-of-order completion C, A, B appends at tail, retries in place, and keeps unrelated rows stable',
    (t) async {
      final a = commonBrands[0], b = commonBrands[1], c = commonBrands[2];
      final prefs = <String, dynamic>{'summaryFirst': true, 'autoBrand': true};
      final cache = _PreviewBrandCache(
        prefs,
        () async => null,
        () async => true,
        catalog: [a, b, c],
      );
      await _mountWithCache(t, cache, prefs);
      await _openCacheSheet(t);

      final titleBefore = t.widget(by('brand-sheet-title'));
      final browseBefore = t.widget(by('brand-browse'));
      final toggleBefore = t.widget(by('brand-auto-toggle'));
      final refreshBefore = t.widget(by('brand-refresh'));

      final bytesC = _freshPng();
      cache.deliver(c, bytesC);
      await t.pump();
      expect(_previewOrder(t), [c.id]);
      expect(find.text('已开启 · 已缓存 1 个'), findsOneWidget);
      expect(t.widget(by('brand-sheet-title')), same(titleBefore));
      expect(t.widget(by('brand-browse')), same(browseBefore));
      expect(t.widget(by('brand-auto-toggle')), same(toggleBefore));
      expect(t.widget(by('brand-refresh')), same(refreshBefore));

      final bytesA1 = _freshPng();
      cache.deliver(a, bytesA1);
      await t.pump();
      expect(_previewOrder(t), [c.id, a.id]);

      final bytesB = _freshPng();
      cache.deliver(b, bytesB);
      await t.pump();
      expect(_previewOrder(t), [c.id, a.id, b.id]);
      expect(find.text('已开启 · 已缓存 3 个'), findsOneWidget);
      expect(t.widget(by('brand-sheet-title')), same(titleBefore));
      expect(t.widget(by('brand-browse')), same(browseBefore));
      expect(t.widget(by('brand-auto-toggle')), same(toggleBefore));

      // Retrying/refreshing an existing brand updates only its own tile in place.
      final bytesA2 = _freshPng();
      cache.deliver(a, bytesA2);
      await t.pump();
      expect(_previewOrder(t), [c.id, a.id, b.id]);
      final tileA = t.widget<BrandTile>(
        find.descendant(
          of: by('brand-preview-${a.id}'),
          matching: find.byType(BrandTile),
        ),
      );
      expect((tileA.image as MemoryImage).bytes, same(bytesA2));
      final tileC = t.widget<BrandTile>(
        find.descendant(
          of: by('brand-preview-${c.id}'),
          matching: find.byType(BrandTile),
        ),
      );
      expect((tileC.image as MemoryImage).bytes, same(bytesC));
    },
  );

  testWidgets(
    'preview caps at 12 and new earlier-catalog downloads do not evict existing tiles',
    (t) async {
      final catalog = commonBrands.take(15).toList();
      final prefs = <String, dynamic>{'summaryFirst': true, 'autoBrand': true};
      final cache = _PreviewBrandCache(
        prefs,
        () async => null,
        () async => true,
        catalog: catalog,
      );
      // Pre-cache indices 3..12 (10 items) before opening.
      for (var i = 3; i < 13; i++) {
        cache.slot(catalog[i]).value = _freshPng();
      }
      await _mountWithCache(t, cache, prefs);
      await _openCacheSheet(t);

      final initial = [for (var i = 3; i < 13; i++) catalog[i].id];
      expect(_previewOrder(t), initial);

      // Fill slots 11 and 12 with indices 13 and 14.
      cache.deliver(catalog[14], _freshPng());
      await t.pump();
      cache.deliver(catalog[13], _freshPng());
      await t.pump();
      final full12 = [...initial, catalog[14].id, catalog[13].id];
      expect(_previewOrder(t), full12);
      expect(_previewOrder(t).length, 12);

      // Later completions of earlier catalog indices 0, 1, 2 must not shift or evict.
      for (var i = 0; i < 3; i++) {
        cache.deliver(catalog[i], _freshPng());
        await t.pump();
      }
      expect(_previewOrder(t), full12);
      expect(find.text('已开启 · 已缓存 15 个'), findsOneWidget);
    },
  );

  testWidgets(
    'disabling keeps cached tiles, clearing resets to zero, closing detaches listeners and reopen reinitializes',
    (t) async {
      final a = commonBrands[0],
          b = commonBrands[1],
          c = commonBrands[2],
          d = commonBrands[3];
      final prefs = <String, dynamic>{'summaryFirst': true, 'autoBrand': true};
      final cache = _PreviewBrandCache(
        prefs,
        () async => null,
        () async => true,
        catalog: [a, b, c, d],
      );
      cache.slot(d).value = _freshPng();
      cache.slot(b).value = _freshPng();

      await _mountWithCache(t, cache, prefs);
      expect(cache.listenerCount, 0);

      await _openNetwork(t);
      expect(cache.listenerCount, 1);

      await hit(t, by('net-brand-cache'));
      expect(cache.listenerCount, greaterThan(1));
      expect(_previewOrder(t), [b.id, d.id]);

      // Tail-append A while open.
      cache.deliver(a, _freshPng());
      await t.pump();
      expect(_previewOrder(t), [b.id, d.id, a.id]);

      // Turn off downloads: cached icons remain visible.
      await hit(t, by('brand-auto-toggle'));
      expect(cache.enabled, isFalse);
      expect(_previewOrder(t), [b.id, d.id, a.id]);

      // Leave sheet and verify listeners detached back to network row only.
      await pop(t);
      expect(cache.listenerCount, 1);

      // Reopen sheet: initializes from current cache in catalog order.
      await hit(t, by('net-brand-cache'));
      expect(_previewOrder(t), [a.id, b.id, d.id]);

      // Clear cache and confirm: preview resets to empty and count to 0.
      await hit(t, by('brand-clear'));
      await hit(t, find.text('清除'));
      expect(cache.count, 0);
      expect(by('brand-preview'), findsNothing);
      expect(find.text('未开启 · 已缓存 0 个'), findsOneWidget);

      // Leave and reopen after clear: stays empty.
      await pop(t);
      await hit(t, by('net-brand-cache'));
      expect(by('brand-preview'), findsNothing);

      // Leave both sheets: zero listeners left.
      await pop(t);
      await pop(t);
      expect(cache.listenerCount, 0);
    },
  );

  testWidgets(
    'network settings shows cached-icon copy and updates count row without rebuilding siblings',
    (t) async {
      final catalog = commonBrands.take(3).toList();
      final prefs = <String, dynamic>{'summaryFirst': true};
      final cache = _PreviewBrandCache(
        prefs,
        () async => null,
        () async => false,
        catalog: catalog,
      );
      await _mountWithCache(t, cache, prefs);
      await _openNetwork(t);

      expect(
        find.descendant(
          of: by('net-brands'),
          matching: find.text('关闭后仍可用已缓存图标'),
        ),
        findsOneWidget,
      );
      final fiatBefore = t.widget(by('net-fiat'));

      cache.deliver(catalog[0], _freshPng());
      cache.deliver(catalog[1], _freshPng());
      await t.pump();

      expect(
        find.descendant(of: by('net-brand-cache'), matching: find.text('2 个')),
        findsOneWidget,
      );
      expect(t.widget(by('net-fiat')), same(fiatBefore));

      await pop(t);
      expect(cache.listenerCount, 0);
    },
  );

  testWidgets(
    'BrandTile adapts monochrome brands to light and dark themes and custom marks take priority',
    (t) async {
      final mono = matchBrand('X')!;
      final color = matchBrand('支付宝')!;
      final bytes = _freshPng();

      for (final brightness in [Brightness.light, Brightness.dark]) {
        await t.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: brightness),
            home: Row(
              children: [
                BrandTile(bytes, 36, brand: mono, key: const Key('tile-mono')),
                BrandTile(
                  bytes,
                  36,
                  brand: color,
                  key: const Key('tile-color'),
                ),
              ],
            ),
          ),
        );
        // MaterialApp interpolates the previous theme on the first dark frame.
        await t.pumpAndSettle();
        final monoBox = t.widget<Container>(
          find.descendant(
            of: by('tile-mono'),
            matching: find.byType(Container),
          ),
        );
        final monoImage = t.widget<Image>(
          find.descendant(of: by('tile-mono'), matching: find.byType(Image)),
        );
        final monoDecoration = monoBox.decoration! as BoxDecoration;
        if (brightness == Brightness.light) {
          expect(monoDecoration.color, const Color(0xff121316));
          expect(monoImage.color, Colors.white);
        } else {
          expect(monoDecoration.color, Colors.white);
          expect(monoImage.color, const Color(0xff121316));
        }
        final colorImage = t.widget<Image>(
          find.descendant(of: by('tile-color'), matching: find.byType(Image)),
        );
        expect(colorImage.color, isNull);
      }

      final book = LedgerBook.blank();
      book.setTitleMark('原神', png);
      expect(resolvedMark(book, '原神'), png);
      expect(resolvedMark(book, '原神 · 充值'), png);
    },
  );

  test('BrandCache handles out-of-order disk downloads C, A, B, offline reload and clear', () async {
    final dir = await Directory.systemTemp.createTemp('brand-order-');
    addTearDown(() => dir.delete(recursive: true));
    final a = commonBrands[0], b = commonBrands[1], c = commonBrands[2];
    final gates = {
      a.id: Completer<Uint8List>(),
      b.id: Completer<Uint8List>(),
      c.id: Completer<Uint8List>(),
    };
    final started = {
      a.id: Completer<void>(),
      b.id: Completer<void>(),
      c.id: Completer<void>(),
    };
    final done = {
      a.id: Completer<void>(),
      b.id: Completer<void>(),
      c.id: Completer<void>(),
    };
    final completedOrder = <String>[];
    final prefs = <String, dynamic>{'autoBrand': true, 'brandAll': true};
    final cache = BrandCache(
      prefs,
      () async => dir,
      () async => true,
      catalog: [a, b, c],
      fetch: (brand) async {
        if (!started[brand.id]!.isCompleted) started[brand.id]!.complete();
        return gates[brand.id]!.future;
      },
    );
    addTearDown(cache.dispose);
    for (final brand in [a, b, c]) {
      cache.slot(brand).addListener(() {
        if (cache.slot(brand).value != null) {
          completedOrder.add(brand.id);
          if (!done[brand.id]!.isCompleted) done[brand.id]!.complete();
        }
      });
    }

    // Request C ahead of prefetch so workers start C and A first, then B.
    cache.request(c);
    final task = cache.start();
    await Future.wait([started[c.id]!.future, started[a.id]!.future]);
    gates[c.id]!.complete(_cachePng160(3));
    await Future.wait([done[c.id]!.future, started[b.id]!.future]);
    gates[a.id]!.complete(_cachePng160(1));
    await done[a.id]!.future;
    gates[b.id]!.complete(_cachePng160(2));
    await task;

    expect(completedOrder, [c.id, a.id, b.id]);
    expect(cache.count, 3);

    // Turning off downloads keeps cached images available in memory and disk.
    cache.setEnabled(false);
    expect(cache.count, 3);
    for (final brand in [a, b, c]) {
      expect(cache.slots[brand.id]?.value, isNotNull);
    }

    // Cold reopen offline loads all 3 cached icons without calling fetch.
    var offlineFetches = 0;
    final reopened = BrandCache(
      prefs,
      () async => dir,
      () async => false,
      catalog: [a, b, c],
      fetch: (_) async {
        offlineFetches++;
        return _cachePng160(99);
      },
    );
    addTearDown(reopened.dispose);
    await reopened.start();
    expect(offlineFetches, 0);
    expect(reopened.count, 3);

    await reopened.clear();
    expect(reopened.count, 0);
    expect(dir.listSync(), isEmpty);
  });

  test('shared game catalog preserves legacy regions, order, featured brands and canonical differences', () {
    expect(gamesByRegion.map((r) => r.$1).toList(), ['国服', '日服', '韩服', '国际服']);
    expect(
      gamesByRegion.map((r) => (r.$2.length, r.$3.length)).toList(),
      const [(61, 35), (15, 0), (3, 0), (5, 9)],
    );
    expect(allGames.length, 128);
    expect(allGames.toSet().length, 128);
    expect(featuredGameBrands.length, 128);
    expect(featuredGameBrands.toSet().length, 128);

    // Exact 3-item naming difference between recharge catalog and brand names.
    expect(gameBrandNames, const {
      'QQ飞车手游': 'QQ飞车',
      '欢乐斗地主': '腾讯欢乐斗地主',
      '永劫无间手游': '永劫无间',
    });
    final diffs = <String, String>{};
    for (var i = 0; i < allGames.length; i++) {
      if (allGames[i] != featuredGameBrands[i]) {
        diffs[allGames[i]] = featuredGameBrands[i];
      }
      final fromCatalog = matchBrand(allGames[i]);
      final fromFeatured = matchBrand(featuredGameBrands[i]);
      expect(fromCatalog, isNotNull, reason: allGames[i]);
      expect(fromFeatured, same(fromCatalog), reason: allGames[i]);
      expect(featuredBrands, contains(fromFeatured), reason: allGames[i]);
    }
    expect(diffs, gameBrandNames);

    // Same-name different-region entries keep distinct Brand IDs.
    for (final (cn, global) in const [
      ('蔚蓝档案', '蔚蓝档案（国际服）'),
      ('第七史诗', '第七史诗（国际服）'),
      ('我的世界', '我的世界（国际版）'),
      ('使命召唤手游', '使命召唤手游（国际服）'),
      ('荒野乱斗', '荒野乱斗（国际服）'),
      ('部落冲突', '部落冲突（国际服）'),
      ('皇室战争', '皇室战争（国际服）'),
    ]) {
      final a = matchBrand(cn);
      final b = matchBrand(global);
      expect(a, isNotNull, reason: cn);
      expect(b, isNotNull, reason: global);
      expect(a!.id, isNot(b!.id), reason: '$cn vs $global');
    }

    // Featured brands keep exact legacy total (197 non-game + 128 games = 325)
    // and exact regional priority order at the tail.
    final featuredList = featuredBrands.map((b) => b.name).toList();
    expect(featuredList.length, 325);
    expect(featuredList.first, '中国农业银行');
    expect(featuredList[196], '智谱清言');
    expect(featuredList.sublist(197), featuredGameBrands);
    expect(featuredList.last, '皇室战争（国际服）');

    // Aliases and legacy title lookups remain intact.
    expect(matchBrand('QQ飞车手游')!.name, 'QQ飞车');
    expect(matchBrand('欢乐斗地主')!.name, '腾讯欢乐斗地主');
    expect(matchBrand('永劫无间手游')!.name, '永劫无间');
    expect(matchBrand('原神空月祝福')!.name, '原神');
    expect(matchBrand('吃鸡')!.name, '和平精英');
  });
}
