import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/main.dart';
import 'package:ledger/services.dart' show paymentCaptureEnabled;
import 'package:ledger/storage.dart';
import 'package:material_ui/material_ui.dart' hide Flow;

import 'overview_test.dart' show boot;
import 'studio_harness.dart' show id, ownerOf, hit, back, go;

class _LayoutStore extends Library {
  _LayoutStore(Json prefs) : super(Directory('.')) {
    sample = LedgerBook.showcase();
    preferences = prefs;
  }
  String? saved;
  bool? settingsOnly;

  @override
  Future<bool> save({bool prefsOnly = false}) async {
    saved = jsonEncode(preferences);
    settingsOnly = prefsOnly;
    return true;
  }
}

Future<void> tap(WidgetTester t, String key) async {
  final item = id(key);
  if (item.evaluate().isEmpty) {
    await t.scrollUntilVisible(
      item,
      260,
      scrollable: find.byType(Scrollable).last,
    );
    await t.pumpAndSettle();
  }
  if (item.hitTestable().evaluate().isEmpty) {
    await Scrollable.ensureVisible(t.element(item), alignment: .45);
    await t.pumpAndSettle();
  }
  await hit(t, key);
}

Future<void> moveBefore(WidgetTester t, String block, String target) async {
  final start = id('layout-drag-$block');
  final destination = id('layout-drag-$target');
  final delta = t.getCenter(destination) - t.getCenter(start);
  await t.timedDrag(start, delta, const Duration(milliseconds: 380));
  await t.pumpAndSettle();
  expect(t.getCenter(start).dy, lessThan(t.getCenter(destination).dy));
}

void main() {
  setUp(() => setBookDay(sampleDay));
  tearDown(() => setBookDay(sampleDay));

  testWidgets('large text keeps month slots and report actions separate', (
    t,
  ) async {
    await boot(t, classic: true, size: const Size(320, 680), scale: 1.6);
    expect(
      t.getBottomLeft(id('home-total')).dy,
      lessThan(t.getTopLeft(id('dock')).dy),
    );
    await go(t, 3);
    await tap(t, 'classic-period');
    final last = id('classic-slot-${dayOffset(DateTime(today.year, 12))}');
    expect(last.hitTestable(), findsOneWidget);
    expect(
      t.getBottomLeft(last).dy,
      lessThan(t.getTopLeft(id('classic-statement-start')).dy),
    );
    await t.tap(last);
    await t.pumpAndSettle();
    await Scrollable.ensureVisible(
      t.element(id('classic-budget')),
      alignment: .35,
    );
    await t.pumpAndSettle();
    final left = t.getRect(id('classic-cap-list'));
    final right = t.getRect(id('report-crossing-date'));
    expect(right.left - left.right, greaterThanOrEqualTo(8));
    for (final box in [left, right]) {
      expect(box.shortestSide, greaterThanOrEqualTo(48));
    }
    await hit(t, 'classic-cap-list');
    expect(t.getSize(id('classic-cap-total')).height, greaterThanOrEqualTo(48));
    await back(t);
    await Scrollable.ensureVisible(
      t.element(id('classic-donut')),
      alignment: .4,
    );
    await t.pumpAndSettle();
    final donut = t.getRect(id('classic-donut'));
    final label = t.getRect(id('report-donut-label'));
    expect((label.center - donut.center).distance, lessThan(.1));
    expect(
      (label.bottomRight - label.topLeft).distance,
      lessThan(donut.width - 63),
    );
    ownerOf(t).pages[3].jumpTo(0.0);
    await t.pumpAndSettle();
    await tap(t, 'classic-custom');
    expect(t.getSize(id('g-period-open')).height, greaterThanOrEqualTo(48));
    expect(t.takeException(), isNull);
  });

  testWidgets('selecting a card on a short screen reveals the whole action row', (
    t,
  ) async {
    await boot(t, classic: true, size: const Size(320, 660), scale: 1.6);
    await go(t, 4);
    final owner = ownerOf(t);
    final before = Library.export(owner.book);
    final dock = t.getTopLeft(id('dock')).dy;
    for (final credit in [false, true]) {
      final pass = id(credit ? 'bank-1' : 'bank-2');
      await t.tapAt(t.getTopLeft(pass) + const Offset(45, 20));
      await t.pumpAndSettle();
      final actions = ['add', credit ? 'repay' : 'transfer', 'adjust', 'edit'];
      Rect? previous;
      for (final name in actions) {
        final button = id('wallet-action-$name');
        expect(
          button.hitTestable(),
          findsOneWidget,
          reason:
              '${owner.account} $name, dock at $dock, scroll at ${owner.pages[4].offset}',
        );
        final box = t.getRect(button);
        expect(box.bottom, lessThan(dock));
        if (previous != null) {
          expect(box.left - previous.right, greaterThanOrEqualTo(6));
        }
        previous = box;
        await t.tap(button);
        await t.pumpAndSettle();
        expect(button.hitTestable(), findsNothing, reason: name);
        await back(t);
      }
      await t.tapAt(t.getTopLeft(pass) + const Offset(45, 20));
      await t.pumpAndSettle();
      expect(id('wallet-action-add'), findsNothing);
      owner.change(() => owner.reduced = true);
      await t.pumpAndSettle();
    }
    expect(Library.export(owner.book), before);
    expect(t.takeException(), isNull);
  });

  testWidgets('Done during the drop animation saves the new slot once', (
    t,
  ) async {
    await boot(t, classic: true);
    await tap(t, 'layout-edit-home');
    final from = id('layout-drag-budget');
    final delta = t.getCenter(id('layout-drag-quick')) - t.getCenter(from);
    await t.timedDragFrom(
      t.getCenter(from) + const Offset(18, 0),
      delta,
      const Duration(milliseconds: 420),
    );
    await t.pump(const Duration(milliseconds: 50));
    await hit(t, 'layout-done');
    expect(
      t.getTopLeft(id('layout-home-quick')).dy,
      lessThan(t.getTopLeft(id('summary-budget')).dy),
    );
    expect(ownerOf(t).prefs['layout.home']['order'].first, 'quick');
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'home hides quick entry as one block, keeps the book and restores layout on restart',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(390, 844);
      addTearDown(t.view.reset);
      final channel =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      channel.setMockMethodCallHandler(device, (call) async => null);
      addTearDown(() => channel.setMockMethodCallHandler(device, null));
      final store = _LayoutStore({
        'summaryFirst': true,
        'tag': false,
        'indicator.0': 'balance',
      });
      await t.pumpWidget(Ledger(library: store));
      await t.pumpAndSettle();
      final original = Library.export(store.book);
      final rail = find.byKey(const PageStorageKey('quick-templates-rail'));
      expect(rail, findsOneWidget);
      await t.longPress(id('summary-budget'));
      await t.pumpAndSettle();
      final done = t.getCenter(id('layout-done'));
      expect(find.text('隐藏后保留模板'), findsNothing);
      await hit(t, 'layout-hide-quick');
      expect(t.getCenter(id('layout-done')), done);
      expect(find.text('隐藏后保留模板'), findsOneWidget);
      await moveBefore(t, 'recent', 'budget');
      await hit(t, 'layout-done');
      expect(rail, findsNothing);
      expect(id('layout-home-quick'), findsNothing);
      expect(store.settingsOnly, isTrue);
      expect(Library.export(store.book), original);
      expect(
        t.getTopLeft(id('layout-home-recent')).dy,
        lessThan(t.getTopLeft(id('summary-budget')).dy),
      );
      final saved = jsonDecode(store.saved!) as Json;
      expect(saved['indicator.0'], 'balance');
      expect(saved['tag'], isFalse);
      expect(saved['summaryFirst'], isTrue);
      await t.pumpWidget(const SizedBox.shrink());
      final reopened = _LayoutStore(saved);
      await t.pumpWidget(Ledger(library: reopened));
      await t.pumpAndSettle();
      expect(rail, findsNothing);
      expect(
        t.getTopLeft(id('layout-home-recent')).dy,
        lessThan(t.getTopLeft(id('summary-budget')).dy),
      );
      await tap(t, 'layout-edit-home');
      await tap(t, 'layout-add-quick');
      await hit(t, 'layout-done');
      expect(rail, findsOneWidget);
      await tap(t, 'layout-edit-home');
      await tap(t, 'layout-reset');
      await hit(t, 'layout-done');
      expect(reopened.preferences.containsKey('layout.home'), isFalse);
      expect(reopened.preferences['indicator.0'], 'balance');
      expect(
        t.getTopLeft(id('summary-budget')).dy,
        lessThan(t.getTopLeft(id('layout-home-recent')).dy),
      );
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'report sections move independently and a hidden suggestion opens only on request',
    (t) async {
      await boot(t, classic: true);
      await go(t, 3);
      await tap(t, 'layout-edit-report');
      await moveBefore(t, 'trend', 'highlights');
      await tap(t, 'layout-hide-ideas');
      await tap(t, 'layout-hide-breakdown');
      await hit(t, 'layout-done');
      final owner = ownerOf(t);
      owner.pages[3].jumpTo(0.0);
      await t.pumpAndSettle();
      expect(id('report-trace'), findsOneWidget);
      expect(
        t.getTopLeft(id('classic-trend')).dy,
        lessThan(t.getTopLeft(id('classic-budget')).dy),
      );
      expect(id('classic-breakdown'), findsNothing);
      await t.tapAt(
        t.getRect(id('report-trace')).centerLeft + const Offset(23, 0),
      );
      await t.pumpAndSettle();
      expect(id('report-trace-end'), findsOneWidget);
      await tap(t, 'report-trace-end');
      await tap(t, 'classic-report-2');
      await go(t, 0);
      expect(id('layout-home-quick'), findsOneWidget);
      await tap(t, 'home-insights');
      expect(id('layout-advice-sheet'), findsOneWidget);
      await tap(t, 'classic-over');
      expect(find.text('12月 · 全部分类'), findsOneWidget);
      await back(t);
      await back(t);
      expect(id('classic-insights'), findsNothing);
      expect(find.text('2026年支出'), findsOneWidget);
      expect(owner.prefs['layout.report']['hidden'], contains('ideas'));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'reduced motion, large type, cancel and all-hidden state retain the main actions',
    (t) async {
      await boot(
        t,
        classic: true,
        size: const Size(320, 680),
        night: true,
        scale: 2,
      );
      final owner = ownerOf(t);
      owner.change(() {
        owner.reduced = true;
        owner.prefs['layout.home'] = {
          'order': ['bogus', 'budget', 'budget', 99, null],
          'hidden': 'wrong type',
        };
      });
      await t.pumpAndSettle();
      expect(id('summary-budget'), findsOneWidget);
      await tap(t, 'layout-edit-home');
      await hit(t, 'layout-hide-budget');
      await back(t);
      expect(id('summary-budget'), findsOneWidget);
      await tap(t, 'layout-edit-home');
      for (final name in [
        'budget',
        'quick',
        'metrics',
        'bills',
        'recent',
        'ideas',
      ]) {
        await tap(t, 'layout-hide-$name');
      }
      await hit(t, 'layout-done');
      expect(id('summary-budget'), findsNothing);
      expect(id('home-insights'), findsNothing);
      expect(id('deck'), findsOneWidget);
      expect(id('ruler'), findsOneWidget);
      expect(id('toggle-amounts'), findsOneWidget);
      expect(id('drawer-grip').hitTestable(), findsOneWidget);
      expect(id('use-personal').hitTestable(), findsOneWidget);
      await tap(t, 'layout-edit-home');
      await tap(t, 'layout-reset');
      await hit(t, 'layout-done');
      expect(id('summary-budget'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'settings immediately refresh the active overview and cached report',
    (t) async {
      await boot(t, classic: true);
      await go(t, 3);
      expect(id('classic-budget'), findsOneWidget);
      await go(t, 0);
      await tap(t, 'dock-search');
      await t.enterText(id('global-query'), '页面布局');
      await t.pumpAndSettle();
      await tap(t, 'action-页面布局');
      await tap(t, 'layout-report');
      await tap(t, 'layout-hide-highlights');
      await hit(t, 'layout-done');
      await tap(t, 'layout-overview');
      await tap(t, 'layout-hide-budget');
      await hit(t, 'layout-done');
      await back(t);
      expect(id('summary-budget'), findsNothing);
      expect(id('layout-home-quick'), findsOneWidget);
      await go(t, 3);
      expect(id('classic-budget'), findsNothing);
      expect(id('classic-summary'), findsOneWidget);
      expect(id('classic-trend'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'layout long presses defer to the metric picker and retain pending payments',
    (t) async {
      await boot(t, classic: true);
      final owner = ownerOf(t);
      await hit(t, 'drawer-grip');
      await Scrollable.ensureVisible(
        t.element(id('indicator-0')),
        alignment: .4,
      );
      await t.pumpAndSettle();
      await t.longPress(id('indicator-0'));
      await t.pumpAndSettle();
      expect(id('metric-balance'), findsOneWidget);
      expect(id('layout-done'), findsNothing);
      await tap(t, 'metric-balance');
      expect(owner.prefs['indicator.0'], 'balance');
      owner.change(() {
        owner.book = LedgerBook.blank();
        owner.payments.rows = <PaymentReceipt>[
          PaymentReceipt('test', 'wx', today, '午餐', 1630, false, ''),
        ];
        owner.prefs['layout.home'] = {
          'hidden': ['budget', 'quick', 'metrics', 'bills', 'recent', 'ideas'],
        };
      });
      await t.pumpAndSettle();
      expect(id('layout-edit-home'), findsOneWidget);
      if (!paymentCaptureEnabled) {
        expect(id('home-payments'), findsNothing);
        expect(find.text('待确认支付'), findsNothing);
        expect(owner.payments.rows, hasLength(1));
        expect(owner.book.records, isEmpty);
        return;
      }
      expect(find.text('待确认支付'), findsOneWidget);
      await tap(t, 'home-payments');
      expect(id('review-test'), findsOneWidget);
      expect(owner.book.records, isEmpty);
      await back(t);
      expect(id('home-payments'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
}
