import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/main.dart' show device;
import 'package:ledger/services.dart';
import 'package:ledger/storage.dart';
import 'package:material_ui/material_ui.dart' hide Flow;

import 'bills_test.dart' show by, hit, pop;
import 'setup_checklist_test.dart' show mount;

const _retiredEnglish = <String, String>{
  '记账设置': 'Entry settings',
  '预算与账期': 'Budget & periods',
  '币种与汇率': 'Currency & rates',
  '分类与模板': 'Categories & templates',
  '支付自动记账': 'Payment capture',
  '通知与提醒': 'Notifications',
  '隐私与安全': 'Privacy & security',
};

String _english(String key) => _retiredEnglish[key] ?? key;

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

  test(
    'settings catalog, retired names and local manual match experiment state',
    () {
      expect(SettingPage.payments.enabled, paymentCaptureEnabled);
      expect(
        SettingPage.available.contains(SettingPage.payments),
        paymentCaptureEnabled,
      );
      expect(
        settingSections.expand((s) => s.$2).contains(SettingPage.payments),
        paymentCaptureEnabled,
      );
      expect(SettingPage.available.contains(SettingPage.recurring), isTrue);
      expect(SettingPage.available.contains(SettingPage.reminders), isTrue);

      final commands = <String>{};
      for (final page in SettingPage.available) {
        expect(page.title, isNotEmpty, reason: page.name);
        expect(page.command, isNotEmpty, reason: page.name);
        expect(page.path, isNotEmpty, reason: page.name);
        expect(commands.add(page.command), isTrue, reason: page.command);
        final hits = filteredSettings(
          page.title,
          showSetup: false,
          allowSetup: true,
          translate: (s) => s,
        ).expand((s) => s.$2).toList();
        expect(hits, [page], reason: page.name);
      }

      // Demo book never lists setup checklist in empty or filtered settings.
      for (final query in const ['', '待设置项', 'Setup']) {
        final hits = filteredSettings(
          query,
          showSetup: true,
          allowSetup: false,
          translate: (s) => s,
        ).expand((s) => s.$2);
        expect(hits, isNot(contains(SettingPage.setup)), reason: query);
      }

      // Retired names resolve cleanly in Chinese and English when enabled.
      for (final entry in previousSettingNames.entries) {
        final zh = filteredSettings(
          entry.key,
          showSetup: false,
          translate: (s) => s,
        ).expand((s) => s.$2).toList();
        final en = filteredSettings(
          _english(entry.key),
          showSetup: false,
          translate: _english,
        ).expand((s) => s.$2).toList();
        if (entry.value.enabled) {
          expect(zh, [entry.value], reason: entry.key);
          expect(en, [entry.value], reason: _english(entry.key));
        } else {
          expect(zh, isEmpty, reason: entry.key);
          expect(en, isEmpty, reason: _english(entry.key));
        }
      }

      // Substring "模板" stays targeted to templates rather than the former parent screen.
      expect(
        filteredSettings(
          '模板',
          showSetup: false,
          translate: (s) => s,
        ).expand((s) => s.$2).toList(),
        [SettingPage.templates],
      );

      // Cleanup lists once at root and targets voice or receipt specifically when searched.
      final rootPages = filteredSettings(
        '',
        showSetup: false,
        translate: (s) => s,
      ).expand((s) => s.$2).toList();
      expect(rootPages.where((p) => p == SettingPage.cleanup), hasLength(1));
      expect(rootPages, isNot(contains(SettingPage.speech)));
      expect(rootPages, isNot(contains(SettingPage.receipt)));
      expect(
        filteredSettings(
          '语音',
          showSetup: false,
          translate: (s) => s,
        ).expand((s) => s.$2).toList(),
        [SettingPage.speech],
      );
      expect(
        filteredSettings(
          'OCR',
          showSetup: false,
          translate: (s) => s,
        ).expand((s) => s.$2).toList(),
        [SettingPage.receipt],
      );
      expect(
        filteredSettings(
          'Qwen3',
          showSetup: false,
          translate: (s) => s,
        ).expand((s) => s.$2).toList(),
        [SettingPage.cleanup],
      );

      if (!paymentCaptureEnabled) {
        for (final term in const [
          '支付自动记账',
          '支付通知',
          '支付通知记账',
          '支付成功页',
          '无障碍',
          '微信支付',
          '支付宝',
          '云闪付',
          '待确认',
          'Payment capture',
          'Payment alerts',
        ]) {
          final hits = filteredSettings(
            term,
            showSetup: true,
            translate: _english,
          ).expand((s) => s.$2);
          expect(hits, isEmpty, reason: term);
        }
        for (final topic in const [
          'automatic',
          'paymentMissed',
          'paymentSupplement',
          'paymentConnection',
          'paymentPictures',
          'paymentReview',
        ]) {
          expect(ledgerHelp.containsKey(topic), isFalse, reason: topic);
        }
        for (final prompt in const ['支付自动记账怎么开', '支付通知记账怎么设置', '无障碍自动记账在哪']) {
          expect(localGuide(prompt), isNull, reason: prompt);
        }
        expect(searchLedgerHelp('支付自动记账'), isNull);
      }

      // Recurring bills and bill reminders remain discoverable in search and manual.
      for (final term in const [
        '周期账单',
        '订阅',
        '代扣',
        '到期自动记一笔',
        'Recurring bills',
      ]) {
        expect(
          filteredSettings(
            term,
            showSetup: false,
            translate: (s) => s,
          ).expand((s) => s.$2),
          contains(SettingPage.recurring),
          reason: term,
        );
      }
      expect(localGuide('怎么暂停周期账单'), 'stopBilling');
      expect(localGuide('到期自动记一笔怎么开'), 'billing');
      expect(localGuide('提醒时间怎么改'), 'reminder');

      // Every local manual link to a SettingPage command must target an enabled page.
      final byCommand = {
        for (final page in SettingPage.values) page.command: page,
      };
      for (final entry in ledgerHelp.entries) {
        final page = byCommand[entry.value.$1];
        if (page != null) {
          expect(page.enabled, isTrue, reason: '${entry.key} -> ${page.name}');
        }
      }
    },
  );

  test('manual priority routes retired budget name to budgetCycle and start day terms to monthStart', () {
    expect(localGuide('预算与账期怎么改'), 'budgetCycle');
    expect(searchLedgerHelp('预算与账期'), 'budgetCycle');
    expect(localGuide('账期怎么改'), 'monthStart');
    expect(searchLedgerHelp('账期'), 'monthStart');
    expect(localGuide('月报起始日怎么改'), 'monthStart');
    expect(localGuide('发薪日怎么设置'), 'monthStart');
    expect(localGuide('预算与账期里的发薪日怎么改'), 'monthStart');
    expect(localGuide('怎么暂停周期账单'), 'stopBilling');
  });

  testWidgets(
    'settings search, global search and assistant share destinations without implicit key reads',
    (t) async {
      var keyReads = 0;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(device, (call) async {
        if (call.method == 'serviceToken') {
          keyReads++;
          return false;
        }
        if (call.method == 'semanticReady') return false;
        return null;
      });
      final book = LedgerBook.showcase()..demo = false;
      final prefs = <String, dynamic>{'summaryFirst': true};
      await mount(t, book, prefs);

      // Open Settings via global search and verify no implicit API key reads.
      await hit(t, by('dock-search'));
      await t.enterText(by('global-query'), '全部设置');
      await t.pumpAndSettle();
      await hit(t, by('action-全部设置'));
      expect(keyReads, 0);
      expect(
        by('payment-notices'),
        paymentCaptureEnabled ? findsOneWidget : findsNothing,
      );

      // Settings inline search resolves retired names, recurring bills, and hides disabled payments.
      await hit(t, by('settings-find'));
      await t.enterText(by('settings-filter'), '预算与账期');
      await t.pumpAndSettle();
      expect(by('budget-settings'), findsOneWidget);
      await hit(t, by('budget-settings'));
      expect(by('monthly-budget'), findsOneWidget);
      await pop(t);

      await t.enterText(by('settings-filter'), '周期账单');
      await t.pumpAndSettle();
      expect(by('recurring-settings'), findsOneWidget);
      await hit(t, by('recurring-settings'));
      expect(by('bill-auto'), findsOneWidget);
      expect(by('bill-reminders'), findsOneWidget);
      await pop(t);

      if (!paymentCaptureEnabled) {
        for (final term in const ['支付自动记账', '支付通知', '无障碍']) {
          await t.enterText(by('settings-filter'), term);
          await t.pumpAndSettle();
          expect(by('payment-notices'), findsNothing, reason: term);
          expect(find.text('没有找到相关设置'), findsOneWidget, reason: term);
        }
      }

      // Date-only row shows inline switch + independent help without flipping on search.
      await t.enterText(by('settings-filter'), '只记日期');
      await t.pumpAndSettle();
      expect(by('date-only-entries'), findsOneWidget);
      expect(prefs['dateOnlyEntries'], isNot(true));
      await hit(t, by('date-only-help'));
      expect(prefs['dateOnlyEntries'], isNot(true));
      await pop(t);
      final dateOnlyRect = t.getRect(by('date-only-entries'));
      await t.tapAt(Offset(dateOnlyRect.right - 24, dateOnlyRect.center.dy));
      await t.pumpAndSettle();
      expect(prefs['dateOnlyEntries'], isTrue);

      // Close filter, then pop Settings back to Global Search.
      await pop(t);
      await pop(t);

      // Global search shares destinations and opens choice (never flips switch) for dateOnly.
      await t.enterText(by('global-query'), '预算与账期');
      await t.pumpAndSettle();
      expect(by('action-预算'), findsOneWidget);
      await hit(t, by('action-预算'));
      expect(by('monthly-budget'), findsOneWidget);
      await pop(t);

      await hit(t, by('dock-search'));
      await t.enterText(by('global-query'), '只记日期');
      await t.pumpAndSettle();
      expect(by('action-只记日期'), findsOneWidget);
      await hit(t, by('action-只记日期'));
      expect(find.text('日期与时间'), findsOneWidget);
      expect(find.text('只记日期'), findsWidgets);
      await pop(t);
      expect(prefs['dateOnlyEntries'], isTrue);

      await hit(t, by('dock-search'));
      if (!paymentCaptureEnabled) {
        await t.enterText(by('global-query'), '支付自动记账');
        await t.pumpAndSettle();
        expect(by('action-自动记账'), findsNothing);
        await t.enterText(by('global-query'), '支付通知');
        await t.pumpAndSettle();
        expect(by('action-自动记账'), findsNothing);
      }
      await t.enterText(by('global-query'), '周期账单');
      await t.pumpAndSettle();
      expect(by('action-周期账单'), findsOneWidget);
      await hit(t, by('action-周期账单'));
      expect(by('bill-auto'), findsOneWidget);
      expect(by('bill-reminders'), findsOneWidget);
      await pop(t);

      // Local assistant guide links open the same destinations.
      await hit(t, by('dock-search'));
      await hit(t, by('action-问助手'));
      await t.enterText(by('assistant-query'), '预算与账期怎么改');
      await hit(t, by('chat-send'));
      final budgetGuide = find.text(ledgerHelp['budgetCycle']!.$2);
      expect(budgetGuide, findsOneWidget);
      await hit(t, budgetGuide);
      expect(by('monthly-budget'), findsOneWidget);
      await pop(t);

      await hit(t, by('dock-search'));
      await hit(t, by('action-问助手'));
      await t.enterText(by('assistant-query'), '怎么暂停周期账单');
      await hit(t, by('chat-send'));
      final recurringGuide = find.text(ledgerHelp['stopBilling']!.$2);
      expect(recurringGuide, findsOneWidget);
      await hit(t, recurringGuide);
      expect(by('bill-auto'), findsOneWidget);
      expect(by('bill-reminders'), findsOneWidget);
      await pop(t);

      expect(keyReads, 0);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'English settings filter resolves retired English names and hides disabled payments',
    (t) async {
      await mount(t, LedgerBook.blank(), {'summaryFirst': true}, english: true);
      await hit(t, by('dock-search'));
      await hit(t, by('action-全部设置'));
      await hit(t, by('settings-find'));

      for (final (term, key) in const [
        ('Budget & periods', 'budget-settings'),
        ('Entry settings', 'book-settings'),
        ('Currency & rates', 'rates-settings'),
        ('Categories & templates', 'book-settings'),
      ]) {
        await t.enterText(by('settings-filter'), term);
        await t.pumpAndSettle();
        expect(by(key), findsOneWidget, reason: term);
      }

      if (!paymentCaptureEnabled) {
        await t.enterText(by('settings-filter'), 'Payment capture');
        await t.pumpAndSettle();
        expect(by('payment-notices'), findsNothing);
        expect(find.text('No settings found'), findsOneWidget);
      }
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'deep link opens recurring bills and ignores disabled payment route',
    (t) async {
      final root = (await t.runAsync(
        () => Directory.systemTemp.createTemp('settings-routes-'),
      ))!;
      addTearDown(() => root.delete(recursive: true));
      final lib = Library(root, clock: () => sampleDay);
      await t.runAsync(() => lib.open(target: false));
      lib.preferences['setup.network.seen'] = true;
      lib.book.plans.addAll(LedgerBook.showcase().plans);

      String? pendingRoute = 'plans';
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(device, (call) async {
        if (call.method == 'consumeRoute') {
          final next = pendingRoute;
          pendingRoute = null;
          return next;
        }
        if (call.method == 'serviceToken' || call.method == 'semanticReady') {
          return false;
        }
        return null;
      });

      await mount(t, lib.book, lib.preferences, library: lib);
      expect(by('bill-auto'), findsOneWidget);
      expect(by('bill-reminders'), findsOneWidget);
      await pop(t);
      await t.pumpWidget(const SizedBox());

      pendingRoute = 'payments';
      await mount(t, lib.book, lib.preferences, library: lib);
      expect(by('payment-notices'), findsNothing);
      expect(by('payment-personal'), findsNothing);
      expect(by('dock-search'), findsOneWidget);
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
      expect(t.takeException(), isNull);
    },
  );
}
