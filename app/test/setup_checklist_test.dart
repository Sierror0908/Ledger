import 'dart:io';

import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/main.dart'
    show BrandCache, Overview, ledgerLocales, device;
import 'package:ledger/services.dart';
import 'package:ledger/storage.dart';
import 'package:material_ui/material_ui.dart' hide Flow;

import 'bills_test.dart' show by, hit, pop;

Future<void> mount(
  WidgetTester t,
  LedgerBook book,
  Json prefs, {
  bool narrow = false,
  bool? dark,
  bool english = false,
  Library? library,
}) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = narrow ? const Size(320, 650) : const Size(380, 810);
  t.platformDispatcher.textScaleFactorTestValue = narrow ? 1.5 : 1;
  final cache = BrandCache(prefs, () async => null, () async => false);
  addTearDown(() {
    cache.dispose();
    t.view.reset();
    t.platformDispatcher.clearAllTestValues();
  });
  await t.pumpWidget(
    MaterialApp(
      locale: english ? const Locale('en') : ledgerLocales.first,
      supportedLocales: ledgerLocales,
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      key: UniqueKey(),
      theme: (dark ?? narrow) ? ThemeData.dark() : ThemeData.light(),
      home: Overview(
        library: library,
        memoryBook: book,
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

Future<void> openHiddenChecklist(WidgetTester t) async {
  expect(by('setup-settings'), findsNothing);
  expect(by('setup-count'), findsNothing);
  await pop(t);
  await t.enterText(by('global-query'), '待设置项');
  await t.pumpAndSettle();
  await hit(t, by('action-待设置项'));
}

Future<void> _openSettings(WidgetTester t) async {
  await hit(t, by('dock-search'));
  // The last grid of shortcuts may not be built yet on a narrow screen.
  await t.enterText(by('global-query'), '全部设置');
  await t.pumpAndSettle();
  await hit(t, by('action-全部设置'));
}

const groups = {
  'ledger': ['budget', 'accounts'],
  'period': ['week', 'month'],
  'capture': [if (paymentCaptureEnabled) 'payments', 'voice', 'receipt'],
  'services': ['api', 'reminders', 'network'],
};
Json onlyPending(Set<String> tasks) => {
  'summaryFirst': true,
  for (final id in groups.values.expand((g) => g))
    if (!tasks.contains(id)) 'setup.skip.$id': true,
};

Future<void> reveal(WidgetTester t, String group) async {
  if (by('setup-group-$group').evaluate().isNotEmpty &&
      !groups[group]!.any((id) => by('setup-$id').evaluate().isNotEmpty)) {
    await hit(t, by('setup-group-$group'));
  }
}

Future<void> restoreTask(WidgetTester t, String task) async {
  final row = by('setup-restore-$task');
  if (row.evaluate().isEmpty) await hit(t, by('setup-group-dismissed'));
  await hit(t, row);
  expect(row, findsNothing);
}

void checked(String id) {
  final row = by('setup-$id');
  expect(row, findsOneWidget, reason: id);
  final mark = find.descendant(of: row, matching: by('setup-checked-$id'));
  expect(mark, findsOneWidget, reason: id);
  expect(
    find.descendant(of: mark, matching: find.byIcon(Icons.check_rounded)),
    findsOneWidget,
    reason: id,
  );
  expect(by('setup-skip-$id'), findsNothing, reason: id);
}

void remaining(String group, int count) {
  final pending = groups[group]!.where(
    (id) =>
        by('setup-$id').evaluate().isNotEmpty &&
        by('setup-checked-$id').evaluate().isEmpty,
  );
  expect(pending, hasLength(count), reason: group);
  expect(by('setup-ignore-$group'), findsOneWidget);
  final badge = by('setup-remaining-$group');
  expect(badge, findsOneWidget);
  expect(
    find.descendant(of: badge, matching: find.text('$count'), matchRoot: true),
    findsOneWidget,
    reason: group,
  );
  expect(by('setup-done-$group'), findsNothing);
}

void _completedGroup(String group) {
  expect(by('setup-group-$group'), findsOneWidget);
  expect(by('setup-remaining-$group'), findsNothing);
  expect(by('setup-ignore-$group'), findsNothing);
  expect(by('setup-done-$group'), findsOneWidget);
}

void main() {
  setUp(() {
    setBookDay(sampleDay);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(device, (call) async {
      if (call.method == 'serviceToken' || call.method == 'semanticReady') {
        return false;
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(device, null));
  });

  testWidgets('root settings link to both layouts, cleanup and auto entry', (
    t,
  ) async {
    final book = LedgerBook.showcase();
    final count = book.records.length;
    final prefs = <String, dynamic>{};
    await mount(t, book, prefs);
    await _openSettings(t);
    expect(by('setup-settings'), findsNothing);
    expect(
      by('payment-notices'),
      paymentCaptureEnabled ? findsOneWidget : findsNothing,
    );
    expect(find.text('月预算'), findsNothing);
    await hit(t, by('book-settings'));
    expect(by('add-category'), findsOneWidget);
    expect(by('payment-notices'), findsNothing);
    await pop(t);
    await hit(t, by('manage-quick-templates'));
    expect(by('quick-add'), findsOneWidget);
    await pop(t);
    expect(by('speech-settings').hitTestable(), findsOneWidget);
    if (paymentCaptureEnabled) {
      expect(by('payment-notices').hitTestable(), findsOneWidget);
      await hit(t, by('payment-notices'));
      expect(by('payment-personal'), findsOneWidget);
      await pop(t);
    }
    await hit(t, by('speech-settings'));
    expect(by('speech-pack'), findsNothing);
    expect(by('receipt-basic'), findsNothing);
    await hit(t, by('cleanup-voice'));
    expect(by('speech-pack'), findsOneWidget);
    await hit(t, by('receipt-settings'));
    expect(by('receipt-basic'), findsOneWidget);
    await pop(t);
    await hit(t, by('layout'));
    for (final page in ['overview', 'report']) {
      await hit(t, by('layout-$page'));
      expect(by('layout-done'), findsOneWidget);
      await pop(t);
      expect(by('layout-$page').hitTestable(), findsOneWidget);
    }
    expect(prefs.containsKey('layout.home'), isFalse);
    expect(prefs.containsKey('layout.report'), isFalse);
    expect(book.records, hasLength(count));
    expect(t.takeException(), isNull);
  });

  testWidgets('retired names still resolve to the canonical settings page', (
    t,
  ) async {
    await mount(t, LedgerBook.showcase(), {}, narrow: true);
    for (final (term, page, key) in [
      ('界面布置', '页面布局', 'layout-overview'),
      ('概览布局', '页面布局', 'layout-report'),
      if (paymentCaptureEnabled) ...[
        ('支付通知记账', '自动记账', 'payment-personal'),
        ('支付成功页', '自动记账', 'payment-personal'),
        ('支付通知', '自动记账', 'payment-personal'),
        ('待确认支付', '自动记账', 'payment-personal'),
        ('Payment alerts', '自动记账', 'payment-personal'),
      ],
    ]) {
      await hit(t, by('dock-search'));
      await t.enterText(by('global-query'), term);
      await t.pumpAndSettle();
      expect(by('action-$page'), findsOneWidget);
      expect(by('action-$term'), findsNothing);
      await t.testTextInput.receiveAction(TextInputAction.search);
      await t.pumpAndSettle();
      expect(by(key), findsOneWidget);
      await pop(t);
    }
  });

  testWidgets('reviewing the essential choices does not enable services', (
    t,
  ) async {
    final prefs = <String, dynamic>{};
    await mount(t, LedgerBook.blank(), prefs);
    await _openSettings(t);
    await hit(t, by('setup-settings'));
    for (final group in groups.entries) {
      await reveal(t, group.key);
      for (final id in group.value) {
        await hit(t, by('setup-$id'));
        expect(
          by('setup-group-${group.key}').hitTestable(),
          findsNothing,
          reason: id,
        );
        await pop(t);
        checked(id);
        expect(t.takeException(), isNull, reason: id);
      }
      if (by('setup-group-${group.key}').evaluate().isNotEmpty) {
        await hit(t, by('setup-group-${group.key}'));
      }
    }
    expect(Online.values.any((s) => prefs[s.key] == true), isFalse);
    expect(prefs['speechCleanup'], isNull);
    expect(prefs['bill.enabled'], isNull);
    expect(prefs['respondOnline'], isNot(true));
  });

  testWidgets(
    'direct settings, old search terms and checklist share a destination without granting access',
    (t) async {
      final book = LedgerBook.blank();
      final prefs = onlyPending({
        'voice',
        'receipt',
        if (paymentCaptureEnabled) 'payments',
        'api',
        'reminders',
      });
      await mount(t, book, prefs);
      await hit(t, by('setup-list'));
      await hit(t, by('setup-receipt'));
      expect(by('receipt-basic').hitTestable(), findsOneWidget);
      expect(by('speech-pack'), findsNothing);
      await hit(t, by('cleanup-voice'));
      expect(by('speech-basic').hitTestable(), findsOneWidget);
      await pop(t);
      checked('voice');
      checked('receipt');
      if (paymentCaptureEnabled) {
        remaining('capture', 1);
      } else {
        _completedGroup('capture');
      }
      await pop(t);
      await _openSettings(t);
      if (paymentCaptureEnabled) {
        await hit(t, by('payment-notices'));
        expect(by('payment-personal'), findsOneWidget);
        await pop(t);
      }
      await hit(t, by('setup-settings'));
      expect(by('setup-group-capture'), findsNothing);
      remaining('services', 2);
      await pop(t);
      await pop(t);
      await t.enterText(by('global-query'), '电脑助手');
      await t.pumpAndSettle();
      await hit(t, by('action-连接电脑'));
      expect(find.text('连接电脑'), findsOneWidget);
      await pop(t);
      expect(prefs['speechCleanup'], isNull);
      expect(prefs['receiptCleanup'], isNull);
      expect(Online.values.any((s) => prefs[s.key] == true), isFalse);
      expect(book.records, isEmpty);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('review keeps the row, counts it once and clears it on reentry', (
    t,
  ) async {
    final prefs = onlyPending({'budget', 'accounts'});
    final book = LedgerBook.blank();
    await mount(t, book, prefs);
    await _openSettings(t);
    final badge = by('setup-count');
    expect(
      find.descendant(of: badge, matching: find.text('2')),
      findsOneWidget,
    );
    await hit(t, by('setup-settings'));
    expect(by('setup-group-period'), findsNothing);
    final ignore = by('setup-ignore-ledger');
    expect(find.text('忽略'), findsOneWidget);
    expect(by('setup-skip-budget'), findsNothing);
    expect(by('setup-skip-accounts'), findsNothing);
    remaining('ledger', 2);
    expect(
      find.descendant(of: ignore, matching: find.text('忽略')),
      findsOneWidget,
    );
    expect(
      t.getTopLeft(ignore).dx,
      greaterThan(t.getTopRight(find.text('记账')).dx),
    );
    expect(t.getCenter(ignore).dy, closeTo(t.getCenter(find.text('记账')).dy, 2));
    final before = t.getCenter(by('setup-budget')).dy;
    await hit(t, by('setup-budget'));
    await pop(t);
    checked('budget');
    remaining('ledger', 1);
    expect(t.getCenter(by('setup-budget')).dy, closeTo(before, 1));
    expect(by('setup-accounts'), findsOneWidget);
    expect(by('setup-checked-accounts'), findsNothing);
    await hit(t, by('setup-budget'));
    await pop(t);
    checked('budget');
    remaining('ledger', 1);
    expect(book.budget, 0);
    expect(book.accounts, isEmpty);
    await pop(t);
    expect(
      find.descendant(of: badge, matching: find.text('1')),
      findsOneWidget,
    );
    await hit(t, by('setup-settings'));
    expect(by('setup-budget'), findsNothing);
    remaining('ledger', 1);
    await hit(t, by('setup-accounts'));
    await pop(t);
    checked('accounts');
    _completedGroup('ledger');
    expect(find.text('暂无待设置项'), findsOneWidget);
    await pop(t);
    expect(by('setup-settings'), findsNothing);
    await pop(t);
    expect(by('setup-list'), findsNothing);
    expect(book.accounts, isEmpty);
    await mount(t, book, Map<String, dynamic>.of(prefs));
    expect(by('setup-list'), findsNothing);
    await _openSettings(t);
    await openHiddenChecklist(t);
    await restoreTask(t, 'budget');
    expect(by('setup-budget'), findsOneWidget);
    expect(by('setup-accounts'), findsNothing);
    await pop(t);
    expect(by('setup-list'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('new entry tools honor previous confirmations and group ignore', (
    t,
  ) async {
    final prefs = <String, dynamic>{
      'summaryFirst': true,
      'setup.network.seen': true,
      'setup.skip.theme': true,
      'setup.confirmed.api': true,
      'setup.skip.week': true,
      'setup.confirmed.month': true,
      'setup.confirmed.budget': true,
    };
    final book = LedgerBook.blank();
    await mount(t, book, prefs);
    await hit(t, by('setup-list'));
    final top = t.getTopLeft(by('setup-group-ledger')).dy;
    for (final id in ['snooze', 'dismiss']) {
      final button = by('setup-$id');
      expect(button.hitTestable(), findsOneWidget);
      expect(t.getSize(button).height, greaterThanOrEqualTo(48));
      expect(t.getBottomLeft(button).dy, lessThan(top));
    }
    remaining('ledger', 1);
    expect(by('setup-accounts'), findsOneWidget);
    expect(by('setup-group-period'), findsNothing);
    remaining('services', 1);
    for (final group in [
      'feedback',
      'display',
      'assistant',
      'shortcuts',
      'privacy',
      'bills',
    ]) {
      expect(by('setup-group-$group'), findsNothing);
    }
    remaining('capture', paymentCaptureEnabled ? 3 : 2);
    await hit(t, by('setup-ignore-services'));
    expect(by('setup-api'), findsNothing);
    await hit(t, by('setup-ignore-capture'));
    await hit(t, by('setup-ignore-ledger'));
    expect(find.text('暂无待设置项'), findsOneWidget);
    await hit(t, by('setup-group-dismissed'));
    for (final id in [
      'week',
      'accounts',
      'voice',
      'receipt',
      if (paymentCaptureEnabled) 'payments',
      'reminders',
    ]) {
      expect(by('setup-restore-$id'), findsOneWidget);
    }
    if (!paymentCaptureEnabled) {
      expect(by('setup-restore-payments'), findsNothing);
      expect(prefs.containsKey('setup.skip.payments'), isFalse);
    }
    for (final id in ['theme', 'api', 'haptics', 'backup']) {
      expect(by('setup-restore-$id'), findsNothing);
    }
    await mount(t, book, prefs);
    expect(by('setup-list'), findsNothing);
    expect(prefs['setup.skip.theme'], isTrue);
    expect(prefs['setup.confirmed.api'], isTrue);
    expect(prefs['setup.skip.accounts'], isTrue);
    expect(book.accounts, isEmpty);
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'group ignore only dismisses unseen items and never starts permissions',
    (t) async {
      final calls = <String>[];
      final messenger = t.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(device, (call) async {
        if (const {
              'microphoneAccess',
              'speechInstall',
              'semanticInstall',
              'configureLock',
              'paymentSettings',
              'serviceToken',
              'pinWidget',
            }.contains(call.method) ||
            call.method == 'reminders' &&
                call.arguments['operation'] == 'request') {
          calls.add(call.method);
        }
        return null;
      });
      final prefs = <String, dynamic>{'summaryFirst': true};
      final book = LedgerBook.blank();
      await mount(t, book, prefs, narrow: true);
      await hit(t, by('setup-list'));
      await hit(t, by('setup-budget'));
      await pop(t);
      checked('budget');
      remaining('ledger', 1);
      await hit(t, by('setup-ignore-ledger'));
      checked('budget');
      expect(by('setup-accounts'), findsNothing);
      _completedGroup('ledger');
      expect(prefs['setup.skip.week'], isNot(true));
      await hit(t, by('setup-ignore-period'));
      expect(by('setup-group-period'), findsNothing);
      expect(by('setup-remaining-period'), findsNothing);
      expect(by('setup-done-period'), findsNothing);
      expect(by('setup-group-services'), findsOneWidget);
      await hit(t, by('setup-group-dismissed'));
      expect(by('setup-restore-budget'), findsNothing);
      for (final id in ['accounts', 'week', 'month']) {
        expect(by('setup-restore-$id'), findsOneWidget);
        expect(prefs['setup.skip.$id'], isTrue);
      }
      expect(calls, isEmpty);
      for (final key in [
        'autoBrand',
        'film',
        'hidden',
        'haptics',
        'reduced',
        'backup',
      ]) {
        expect(prefs.containsKey(key), isFalse, reason: key);
      }
      expect(Online.values.any((s) => prefs.containsKey(s.key)), isFalse);
      await mount(t, book, Map<String, dynamic>.of(prefs));
      await hit(t, by('setup-list'));
      expect(by('setup-group-ledger'), findsNothing);
      expect(by('setup-group-period'), findsNothing);
      remaining('services', 3);
      await restoreTask(t, 'week');
      await reveal(t, 'period');
      remaining('period', 1);
      expect(by('setup-week'), findsOneWidget);
      expect(by('setup-checked-week'), findsNothing);
      expect(by('setup-month'), findsNothing);
      expect(calls, isEmpty);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'existing customizations count and a saved local API choice stays offline',
    (t) async {
      final messenger = t.binding.defaultBinaryMessenger;
      final calls = <String>[];
      messenger.setMockMethodCallHandler(device, (call) async {
        if (call.method == 'serviceToken') {
          calls.add(call.arguments['operation']);
          return true;
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(device, null));
      final book = LedgerBook.blank();
      book.categories.first.name = '自选';
      book.shops.set('food', []);
      final prefs = <String, dynamic>{
        'provider': 'deepseek',
        'respondOnline': false,
        'summaryFirst': true,
        'dock': 0,
        'speechCleanup': '',
        'film': false,
        'reduced': false,
        'haptics': true,
        'pool': false,
        'backup': false,
        'bill.enabled': false,
      };
      await mount(t, book, prefs, narrow: true, english: true);
      await hit(t, by('setup-list'));
      for (final group in groups.keys) {
        await reveal(t, group);
      }
      for (final id in [
        'categories',
        'merchants',
        'api',
        'voice',
        'style',
        'film',
        'reduced',
        'haptics',
        'pool',
        'backup',
        'reminders',
      ]) {
        expect(by('setup-$id'), findsNothing, reason: id);
        expect(by('setup-skip-$id'), findsNothing, reason: id);
      }
      expect(calls, isEmpty);
      expect(prefs['respondOnline'], false);
      expect(Online.values.any((s) => prefs[s.key] == true), false);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'pending items sit above the first section and disappear after the last skip',
    (t) async {
      final prefs = <String, dynamic>{'summaryFirst': true};
      await mount(t, LedgerBook.blank(), prefs, narrow: true);
      await _openSettings(t);
      final setup = by('setup-settings');
      expect(
        t.getBottomLeft(setup).dy,
        lessThan(t.getTopLeft(find.text('记账')).dy),
      );
      expect(t.getTopLeft(setup).dx, t.getTopLeft(by('book-settings')).dx);
      expect(
        find.descendant(of: setup, matching: by('setup-count')),
        findsOneWidget,
      );
      expect(by('replay-tour'), findsOneWidget);
      await hit(t, setup);
      final ledgerCount = groups['ledger']!.length;
      for (final group in groups.keys.where((g) => g != 'ledger')) {
        await hit(t, by('setup-ignore-$group'));
        expect(by('setup-group-$group'), findsNothing);
        expect(by('setup-remaining-$group'), findsNothing);
        expect(by('setup-done-$group'), findsNothing);
      }
      await pop(t);
      expect(
        find.descendant(of: setup, matching: find.text('$ledgerCount')),
        findsOneWidget,
      );
      await hit(t, setup);
      await hit(t, by('setup-ignore-ledger'));
      expect(by('setup-group-ledger'), findsNothing);
      expect(by('setup-remaining-ledger'), findsNothing);
      await pop(t);
      await openHiddenChecklist(t);
      expect(find.text('暂无待设置项'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'English setup keeps dates and status readable at large text scale',
    (t) async {
      await mount(
        t,
        LedgerBook.blank(),
        {'summaryFirst': true},
        english: true,
        narrow: true,
      );
      await hit(t, by('dock-search'));
      await hit(t, by('action-全部设置'));
      expect(find.text('Take a tour'), findsOneWidget);
      expect(find.text('CNY'), findsOneWidget);
      await hit(t, by('setup-settings'));
      expect(find.text('Mon'), findsOneWidget);
      expect(find.text('Day 1'), findsOneWidget);
      await hit(t, by('setup-budget'));
      expect(find.text('Weekly'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'first install asks only by tap, respects offline and does not prompt twice',
    (t) async {
      final messenger = t.binding.defaultBinaryMessenger;
      final requests = <String>[];
      messenger.setMockMethodCallHandler(device, (call) async {
        if (call.method == 'microphoneAccess') {
          requests.add(call.method);
          if (requests.length == 1) {
            throw PlatformException(code: 'speechMissing');
          }
          return requests.length > 2;
        }
        if (call.method == 'speechReady') return false;
        if (call.method == 'speechInstall') requests.add(call.method);
        if (call.method == 'reminders' &&
            call.arguments['operation'] == 'request') {
          requests.add(call.method);
          return {'granted': true};
        }
        if (call.method == 'holdDictation' || call.method == 'dictate') {
          requests.add(call.method);
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(device, null));
      final root = (await t.runAsync(
        () => Directory.systemTemp.createTemp('network-setup-'),
      ))!;
      addTearDown(() => root.delete(recursive: true));
      final lib = Library(root, clock: () => sampleDay);
      await t.runAsync(() => lib.open());
      await mount(t, lib.book, lib.preferences, narrow: true, library: lib);
      expect(by('welcome-next'), findsOneWidget);
      expect(by('net-recommend'), findsNothing);
      expect(requests, isEmpty);
      await hit(t, by('allow-mic'));
      expect(by('speech-pack-download'), findsOneWidget);
      expect(by('speech-pack-import'), findsOneWidget);
      await hit(t, by('speech-pack-later'));
      expect(requests, ['microphoneAccess']);
      expect(find.text('重试'), findsNothing);
      await hit(t, by('allow-mic'));
      expect(find.text('重试'), findsOneWidget);
      await hit(t, by('allow-mic'));
      expect(find.text('重试'), findsNothing);
      await hit(t, by('allow-notifications'));
      expect(lib.preferences['bill.enabled'], true);
      expect(requests, [
        'microphoneAccess',
        'microphoneAccess',
        'microphoneAccess',
        'reminders',
      ]);
      await hit(t, by('welcome-next'));
      expect(find.text('联网选项'), findsOneWidget);
      expect(by('net-recommend'), findsOneWidget);
      expect(
        t.getTopLeft(by('net-offline')).dy -
            t.getBottomLeft(by('net-recommend')).dy,
        greaterThanOrEqualTo(8),
      );
      expect(by('net-speech-pack'), findsNothing);
      await hit(t, by('net-brands'));
      await hit(t, by('net-updates'));
      expect(lib.preferences['autoBrand'], isNull);
      expect(lib.preferences[Online.updates.key], isNull);
      await hit(t, by('net-offline'));
      expect(by('try-ticket'), findsOneWidget);
      expect(by('deck'), findsOneWidget);
      await hit(t, by('guide-close'));
      expect(by('try-ticket'), findsNothing);
      await t.pumpWidget(const SizedBox());
      var flushed = false;
      lib.flush().then((_) => flushed = true);
      for (int i = 0; i < 100 && !flushed; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 15)),
        );
        await t.pump(const Duration(milliseconds: 24));
      }
      expect(flushed, isTrue);
      final next = Library(root, clock: () => sampleDay);
      await t.runAsync(() => next.open());
      expect(next.preferences['setup.network.seen'], true);
      expect(next.preferences['autoBrand'], isNull);
      expect(Online.values.any((s) => next.preferences[s.key] == true), false);
      await mount(t, next.book, next.preferences, library: next);
      expect(by('welcome-next'), findsNothing);
      expect(by('try-ticket'), findsNothing);
      expect(by('net-save'), findsNothing);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'network, search and settings share the optional speech pack manager',
    (t) async {
      var installed = false;
      final changes = <String>[];
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(device, (
        call,
      ) async {
        switch (call.method) {
          case 'speechReady':
            return installed;
          case 'speechInstall':
            changes.add(call.arguments as String);
            return installed = true;
          case 'microphoneAccess':
          case 'speechRemove':
          case 'semanticInstall':
          case 'pickSemantic':
            changes.add(call.method);
            return false;
          case 'semanticReady':
          case 'serviceToken':
            return false;
          default:
            return null;
        }
      });
      final prefs = onlyPending({});
      await mount(t, LedgerBook.blank(), prefs, narrow: true);
      await hit(t, by('dock-search'));
      await t.enterText(by('global-query'), '语音包');
      await t.pumpAndSettle();
      await hit(t, by('action-语音识别包'));
      expect(by('speech-pack-import'), findsOneWidget);
      await hit(t, by('speech-pack-later'));
      expect(by('setup-list'), findsNothing);
      await _openSettings(t);
      await hit(t, by('speech-settings'));
      await hit(t, by('cleanup-voice'));
      await hit(t, by('speech-pack'));
      expect(by('speech-pack-download'), findsOneWidget);
      await hit(t, by('speech-pack-later'));
      await pop(t);
      await pop(t);
      await t.enterText(by('global-query'), '联网');
      await t.pumpAndSettle();
      await hit(t, by('action-联网'));
      Finder value(String text) =>
          find.descendant(of: by('net-speech-pack'), matching: find.text(text));
      expect(value('下载或导入'), findsOneWidget);
      await hit(t, by('net-speech-pack'));
      expect(changes, isEmpty);
      await hit(t, by('speech-pack-import'));
      expect(value('已安装'), findsOneWidget);
      await hit(t, by('net-speech-pack'));
      expect(by('speech-pack-remove'), findsOneWidget);
      expect(changes, ['import']);
      expect(prefs['speechCleanup'], isNull);
      expect(Online.values.any((s) => prefs[s.key] == true), isFalse);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'review preserves earlier manual checks, Wi-Fi settings and repository choice',
    (t) async {
      final prefs = <String, dynamic>{
        'summaryFirst': true,
        'autoBrand': true,
        'brandWifi': false,
        Online.updates.key: true,
        'updatesAuto': false,
        'releaseRepo': 'example/alternate',
        Online.coins.key: true,
        'ratesAuto': true,
      };
      await mount(t, LedgerBook.showcase(), prefs);
      expect(by('net-save'), findsNothing);
      await _openSettings(t);
      expect(by('setup-settings'), findsNothing);
      await pop(t);
      await t.enterText(by('global-query'), '联网');
      await t.pumpAndSettle();
      await hit(t, by('action-联网'));
      await hit(t, by('net-icons'));
      await hit(t, by('net-icons'));
      expect(prefs[Online.updates.key], true);
      expect(prefs['updatesAuto'], false);
      expect(prefs['releaseRepo'], 'example/alternate');
      expect(prefs['autoBrand'], true);
      expect(prefs['brandWifi'], false);
      expect(prefs['ratesAuto'], true);
      expect(prefs[Online.coins.key], true);
      expect(prefs[Online.chat.key], isNot(true));
    },
  );

  testWidgets(
    'one checklist sheet saves Wi-Fi, updates and quotes independently from AI and search',
    (t) async {
      final prefs = onlyPending({'network', 'budget'});
      await mount(t, LedgerBook.blank(), prefs, narrow: true);
      await hit(t, by('setup-list'));
      await reveal(t, 'services');
      await hit(t, by('setup-network'));
      await hit(t, by('net-brands'));
      await hit(t, by('net-wifi'));
      await hit(t, by('net-updates'));
      await pop(t);
      expect(prefs['brandWifi'], isNull);
      expect(prefs['updatesAuto'], isNull);
      checked('network');
      _completedGroup('services');
      await hit(t, by('setup-network'));
      for (final key in ['brands', 'updates', 'fiat']) {
        await hit(t, by('net-$key'));
      }
      expect(prefs.containsKey('autoBrand'), false);
      expect(prefs.containsKey(Online.fiat.key), false);
      await hit(t, by('net-save'));
      expect(prefs['autoBrand'], true);
      expect(prefs['brandWifi'], true);
      expect(prefs['updatesAuto'], true);
      expect(prefs[Online.updates.key], true);
      expect(prefs['ratesAuto'], true);
      expect(prefs[Online.fiat.key], true);
      for (final s in [Online.chat, Online.icons, Online.coins]) {
        expect(prefs[s.key], isNot(true));
      }
      checked('network');
      _completedGroup('services');
      await pop(t);
      await hit(t, by('setup-list'));
      expect(by('setup-group-services'), findsNothing);
      expect(prefs['brandWifi'], true);
      expect(prefs['updatesAuto'], true);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'recommended network choices are explicit, optional access stays off',
    (t) async {
      final prefs = <String, dynamic>{'summaryFirst': true};
      await mount(t, LedgerBook.blank(), prefs, narrow: true);
      await hit(t, by('setup-list'));
      await reveal(t, 'services');
      await hit(t, by('setup-network'));
      Semantics state(String name) => t.widget<Semantics>(
        find
            .descendant(of: by('net-$name'), matching: find.byType(Semantics))
            .first,
      );
      expect(state('wifi').properties.enabled, false);
      expect(state('refresh').properties.enabled, false);
      await hit(t, by('net-brands'));
      expect(state('wifi').properties.enabled, true);
      expect(state('wifi').properties.toggled, true);
      await hit(t, by('net-fiat'));
      expect(state('refresh').properties.toggled, true);
      await hit(t, by('net-refresh'));
      await hit(t, by('net-fiat'));
      await hit(t, by('net-fiat'));
      expect(state('refresh').properties.toggled, false);
      expect(prefs['ratesAuto'], isNull);
      await hit(t, by('net-recommend'));
      expect(by('net-save'), findsNothing);
      for (final k in [
        'autoBrand',
        'brandWifi',
        'updatesAuto',
        'ratesAuto',
        Online.fiat.key,
        Online.updates.key,
        Online.icons.key,
      ]) {
        expect(prefs[k], true, reason: k);
      }
      expect(prefs[Online.coins.key], isNot(true));
      expect(prefs[Online.chat.key], isNot(true));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'budget and period only commit together, default days count as confirmed',
    (t) async {
      final book = LedgerBook.blank();
      final prefs = <String, dynamic>{'summaryFirst': true};
      await mount(t, book, prefs);
      expect(find.text('待设置项'), findsOneWidget);
      expect(by('setup-dot'), findsOneWidget);
      expect(by('setup-next'), findsNothing);
      expect(by('setup-more'), findsNothing);
      expect(find.text('预算与周期'), findsNothing);
      expect(by('setup-count'), findsNothing);
      await hit(t, by('setup-list'));
      await hit(t, by('setup-budget'));
      await hit(
        t,
        find.descendant(of: by('amount-mode'), matching: find.text('每周预算')),
      );
      await pop(t);
      expect(prefs['budget.focus'], isNull);
      checked('budget');
      expect(book.weekBudget, 0);
      await hit(t, by('setup-budget'));
      await hit(
        t,
        find.descendant(of: by('amount-mode'), matching: find.text('每周预算')),
      );
      await hit(t, by('amount-8'));
      await hit(t, by('amount-0'));
      await hit(t, find.text('完成'));
      expect(prefs['budget.focus'], 'week');
      expect((book.weekBudget, book.budget), (8000, 0));
      await reveal(t, 'period');
      await hit(t, by('setup-week'));
      await hit(t, by('week-origin-1'));
      await hit(t, by('setup-month'));
      await hit(t, by('month-origin-1'));
      expect((book.weekStart, book.statementDay), (1, 1));
      expect(book.records, isEmpty);
      expect(book.plans, isEmpty);
      await mount(t, book, prefs);
      await hit(t, by('setup-list'));
      for (final id in ['budget', 'week', 'month']) {
        expect(by('setup-$id'), findsNothing);
        expect(by('setup-skip-$id'), findsNothing);
      }
    },
  );

  testWidgets(
    'existing decisions, skip, restore and global controls stay offline on narrow screens',
    (t) async {
      final book = LedgerBook.blank()
        ..budget = 150000
        ..weekStart = 7
        ..statementDay = 23;
      final prefs = onlyPending({'budget', 'week', 'month', 'network'});
      await mount(t, book, prefs, narrow: true);
      await hit(t, by('setup-list'));
      await reveal(t, 'ledger');
      await reveal(t, 'services');
      expect(by('setup-brands'), findsNothing);
      expect(by('setup-group-ledger'), findsNothing);
      await hit(t, by('setup-ignore-services'));
      expect(by('setup-group-services'), findsNothing);
      expect(find.text('暂无待设置项'), findsOneWidget);
      await restoreTask(t, 'network');
      await hit(t, find.text('不再提醒'));
      await pop(t);
      expect(by('setup-list'), findsNothing);
      await mount(t, book, prefs, narrow: true);
      expect(by('setup-list'), findsNothing);
      await _openSettings(t);
      await openHiddenChecklist(t);
      await hit(t, find.text('恢复提醒'));
      expect(prefs['setup.resume'], 0);
      await pop(t);
      expect(by('setup-list'), findsOneWidget);
      expect(Online.values.any((s) => prefs.containsKey(s.key)), isFalse);
      expect(prefs.containsKey('autoBrand'), isFalse);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'dismissal survives a preferences save and restart, expiration restores only pending tasks',
    (t) async {
      final book = LedgerBook.blank();
      final prefs = <String, dynamic>{'summaryFirst': true};
      await mount(t, book, prefs);
      await hit(t, by('setup-list'));
      await hit(t, by('setup-ignore-ledger'));
      expect(prefs['setup.skip.budget'], isTrue);
      await hit(t, find.text('7 天后提醒'));
      expect(by('setup-resume'), findsOneWidget);
      await pop(t);
      expect(by('setup-list'), findsNothing);
      final loaded = await t.runAsync(() async {
        final dir = await Directory.systemTemp.createTemp('setup_test');
        try {
          final lib = Library(dir, clock: () => sampleDay);
          await lib.open(target: false);
          lib.preferences.addAll(prefs);
          expect(await lib.save(), isTrue);
          final again = Library(dir, clock: () => sampleDay);
          await again.open();
          return again;
        } finally {
          await dir.delete(recursive: true);
        }
      });
      expect(loaded!.book.demo, isFalse);
      final data = loaded.preferences;
      expect(
        DateTime.fromMillisecondsSinceEpoch(data['setup.resume'])
            .difference(DateTime.now())
            .inHours,
        inInclusiveRange(167, 168),
      );
      await mount(t, loaded.book, data);
      expect(by('setup-list'), findsNothing);
      data['setup.resume'] = DateTime.now().millisecondsSinceEpoch - 100;
      await mount(t, loaded.book, data);
      expect(by('setup-list'), findsOneWidget);
      await hit(t, by('setup-list'));
      expect(by('setup-budget'), findsNothing);
      await hit(t, by('setup-group-dismissed'));
      expect(
        find.descendant(
          of: by('setup-restore-budget'),
          matching: find.text('恢复'),
        ),
        findsOneWidget,
      );
      await mount(t, LedgerBook.showcase(), data);
      expect(by('setup-list'), findsNothing);
      expect(find.text('品牌图标未下载'), findsOneWidget);
    },
  );

  testWidgets(
    'offline and prior network decisions never generate setup reminders',
    (t) async {
      final b = LedgerBook.blank();
      for (final key in [
        'setup.network.seen',
        'brandAsked',
        'setup.confirmed.network',
        Online.fiat.key,
        'autoBrand',
      ]) {
        final prefs = onlyPending({'network'})
          ..[key] = key.startsWith('setup.') || key == 'brandAsked';
        await mount(t, b, prefs);
        expect(by('setup-list'), findsNothing, reason: key);
        expect(Online.values.any((s) => prefs[s.key] == true), isFalse);
      }
      expect(b.plans, isEmpty);
    },
  );

  testWidgets(
    'group ignore button hits on padded edges without collapsing and header taps collapse without ignoring',
    (t) async {
      final prefs = onlyPending({'budget', 'accounts', 'week', 'month'});
      final book = LedgerBook.blank();
      await mount(t, book, prefs);
      await hit(t, by('setup-list'));

      await hit(t, by('setup-budget'));
      await pop(t);
      checked('budget');
      remaining('ledger', 1);
      remaining('period', 2);

      // Tapping the header title collapses the group without skipping pending items.
      final ledgerHeader = by('setup-group-ledger');
      final ledgerIgnore = by('setup-ignore-ledger');
      final ledgerTitle = find.descendant(
        of: ledgerHeader,
        matching: find.text('记账'),
      );
      expect(ledgerTitle, findsOneWidget);
      await t.tap(ledgerTitle);
      await t.pumpAndSettle();
      expect(by('setup-budget'), findsNothing);
      expect(by('setup-accounts'), findsNothing);
      expect(prefs['setup.skip.accounts'], isNot(true));

      // Tapping the disclosure chevron re-expands without skipping pending items.
      final chevron = find.descendant(
        of: ledgerHeader,
        matching: find.byIcon(Icons.chevron_right_rounded),
      );
      expect(chevron, findsOneWidget);
      await t.tap(chevron);
      await t.pumpAndSettle();
      checked('budget');
      expect(by('setup-accounts'), findsOneWidget);
      expect(prefs['setup.skip.accounts'], isNot(true));

      // Effective hit target is >= 48x48 while keeping the compact visual pill.
      final ignoreRect = t.getRect(ledgerIgnore);
      expect(ignoreRect.width, greaterThanOrEqualTo(48));
      expect(ignoreRect.height, greaterThanOrEqualTo(48));
      final pill = find.descendant(
        of: ledgerIgnore,
        matching: find.byType(Material),
      );
      expect(pill, findsOneWidget);
      final pillRect = t.getRect(pill);
      expect(pillRect.height, lessThan(ignoreRect.height));
      expect(pillRect.top - ignoreRect.top, greaterThanOrEqualTo(4));

      // Tap inside the top padded margin: fires ignore without collapsing the group.
      await t.tapAt(Offset(ignoreRect.center.dx, ignoreRect.top + 2));
      await t.pumpAndSettle();
      expect(prefs['setup.skip.accounts'], isTrue);
      expect(by('setup-accounts'), findsNothing);
      checked('budget');
      _completedGroup('ledger');
      remaining('period', 2);
      expect(prefs['setup.skip.week'], isNot(true));
      expect(prefs['setup.skip.month'], isNot(true));

      // Tap inside the bottom padded margin on the next group.
      final periodIgnore = by('setup-ignore-period');
      await Scrollable.ensureVisible(t.element(periodIgnore), alignment: .5);
      await t.pumpAndSettle();
      final periodRect = t.getRect(periodIgnore);
      expect(periodRect.width, greaterThanOrEqualTo(48));
      expect(periodRect.height, greaterThanOrEqualTo(48));
      await t.tapAt(Offset(periodRect.center.dx, periodRect.bottom - 2));
      await t.pumpAndSettle();
      expect(prefs['setup.skip.week'], isTrue);
      expect(prefs['setup.skip.month'], isTrue);
      expect(by('setup-group-period'), findsNothing);
      checked('budget');
      expect(find.text('暂无待设置项'), findsOneWidget);
      await pop(t);
      expect(by('setup-list'), findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'narrow English checklist keeps ignore edges reachable and isolated from group collapse',
    (t) async {
      final prefs = onlyPending({'budget', 'accounts', 'week', 'month'});
      final book = LedgerBook.blank();
      await mount(t, book, prefs, narrow: true, english: true);
      await hit(t, by('setup-list'));

      await hit(t, by('setup-budget'));
      await pop(t);
      checked('budget');
      remaining('ledger', 1);
      remaining('period', 2);

      final ledgerIgnore = by('setup-ignore-ledger');
      await Scrollable.ensureVisible(t.element(ledgerIgnore), alignment: .5);
      await t.pumpAndSettle();
      final ledgerRect = t.getRect(ledgerIgnore);
      expect(ledgerRect.width, greaterThanOrEqualTo(48));
      expect(ledgerRect.height, greaterThanOrEqualTo(48));

      // Left edge tap (closest to group title) ignores without collapsing ledger.
      await t.tapAt(Offset(ledgerRect.left + 2, ledgerRect.center.dy));
      await t.pumpAndSettle();
      expect(prefs['setup.skip.accounts'], isTrue);
      expect(by('setup-accounts'), findsNothing);
      checked('budget');
      _completedGroup('ledger');
      remaining('period', 2);

      // Right edge tap (closest to count & chevron) ignores period without affecting ledger.
      final periodIgnore = by('setup-ignore-period');
      await Scrollable.ensureVisible(t.element(periodIgnore), alignment: .5);
      await t.pumpAndSettle();
      final periodRect = t.getRect(periodIgnore);
      expect(periodRect.width, greaterThanOrEqualTo(48));
      expect(periodRect.height, greaterThanOrEqualTo(48));
      await t.tapAt(Offset(periodRect.right - 2, periodRect.center.dy));
      await t.pumpAndSettle();
      expect(prefs['setup.skip.week'], isTrue);
      expect(prefs['setup.skip.month'], isTrue);
      expect(by('setup-group-period'), findsNothing);
      checked('budget');
      expect(find.text('Nothing pending'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
}
