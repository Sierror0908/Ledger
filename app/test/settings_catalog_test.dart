import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/main.dart' show device;
import 'package:ledger/services.dart';

import 'bills_test.dart' show by, hit, pop;
import 'setup_checklist_test.dart' show mount;

void main() {
  test('every visible preference has one home; search restores hidden destinations', () {
    final pages = settingSections.expand((s) => s.$2).toList();
    expect(pages.toSet(), hasLength(pages.length));
    expect(
      pages.toSet(),
      SettingPage.available.toSet()
        ..remove(SettingPage.setup)
        ..remove(SettingPage.recurring)
        ..remove(SettingPage.merchants)
        ..remove(SettingPage.speech)
        ..remove(SettingPage.receipt),
    );
    List<SettingPage> results(String q) => filteredSettings(
      q,
      showSetup: false,
      translate: (s) => s,
    ).expand((s) => s.$2).toList();
    expect(results(''), pages);
    expect(
      pages.take(paymentCaptureEnabled ? 4 : 3).map((page) => page.title),
      ['分类', if (paymentCaptureEnabled) '自动记账', '语音与图片', '随手记'],
    );
    expect(results('自动记账'), [
      paymentCaptureEnabled ? SettingPage.payments : SettingPage.recurring,
    ]);
    expect(results('模板'), [SettingPage.templates]);
    expect(results('分类'), [SettingPage.book]);
    expect(results('隐私'), [SettingPage.lock]);
    expect(
      filteredSettings(
        '待设置项',
        showSetup: false,
        allowSetup: false,
        translate: (s) => s,
      ),
      isEmpty,
    );
    expect(SettingPage.recurring.path, '搜索 → 周期账单');
    expect(results('恢复提醒'), [SettingPage.setup]);
    expect(
      filteredSettings(
        'App lock',
        showSetup: false,
        translate: (term) => term == '应用锁' ? 'App lock' : term,
      ).expand((s) => s.$2),
      [SettingPage.lock],
    );
    for (final (query, target) in [
      ('分类与模板', SettingPage.book),
      ('记账设置', SettingPage.book),
      ('常用商家', SettingPage.merchants),
      ('随手记', SettingPage.templates),
      ('支付自动记账', SettingPage.payments),
      ('通知与提醒', SettingPage.reminders),
      ('隐私与安全', SettingPage.lock),
      ('页面布局', SettingPage.layout),
      ('二级分类', SettingPage.book),
      ('长按加号', SettingPage.gestures),
      ('震动', SettingPage.gestures),
      ('订阅', SettingPage.recurring),
      ('到期自动记账', SettingPage.recurring),
      ('微信支付', SettingPage.payments),
      ('支付成功页', SettingPage.payments),
      ('每周起始日', SettingPage.budget),
      ('卡片保护膜', SettingPage.lock),
      ('外观', SettingPage.appearance),
      ('今日价签', SettingPage.layout),
      ('语音包', SettingPage.speech),
      ('语音与图片', SettingPage.cleanup),
      ('快速整理', SettingPage.cleanup),
      ('在线整理', SettingPage.cleanup),
      ('图片', SettingPage.receipt),
      ('ocr', SettingPage.receipt),
      ('导入数据', SettingPage.data),
      ('追加账单', SettingPage.data),
      ('选择流水文件', SettingPage.data),
      ('Import entries', SettingPage.data),
      ('本机备份', SettingPage.data),
      ('复制整理提示词', SettingPage.data),
      ('从备份恢复', SettingPage.data),
      ('允许AI联网', SettingPage.network),
      ('WiFi', SettingPage.network),
      ('报价来源', SettingPage.rates),
      ('图标缓存', SettingPage.network),
      ('立即更新报价', SettingPage.rates),
      ('手动更新', SettingPage.rates),
      ('CoinGecko 密钥', SettingPage.rates),
      ('默认在线回答', SettingPage.assistant),
      ('测试通知', SettingPage.reminders),
      ('连接电脑', SettingPage.computer),
    ]) {
      expect(results(query), [if (target.enabled) target], reason: query);
    }
    expect(results('端侧模型'), isEmpty);
  });

  setUp(() {
    setBookDay(sampleDay);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      device,
      (call) async => switch (call.method) {
        'serviceToken' || 'semanticReady' => false,
        'lockDelay' => -1,
        _ => null,
      },
    );
    addTearDown(() => messenger.setMockMethodCallHandler(device, null));
  });

  testWidgets('root rows open a distinct page and return to the same list', (
    t,
  ) async {
    final book = LedgerBook.blank();
    final prefs = <String, dynamic>{
      Online.updates.key: true,
      'updatesAuto': false,
    };
    await mount(t, book, prefs);
    await hit(t, by('dock-search'));
    await t.enterText(by('global-query'), '全部设置');
    await t.pumpAndSettle();
    await hit(t, by('action-全部设置'));
    expect(
      find.descendant(of: by('network-settings'), matching: find.text('关闭')),
      findsOneWidget,
    );
    for (final row in [
      'setup-settings',
      'book-settings',
      if (paymentCaptureEnabled) 'payment-notices',
      'speech-settings',
      'manage-quick-templates',
      'reminder-settings',
      'budget-settings',
      'rates-settings',
      'layout',
      'appearance',
      'gesture-settings',
      'language',
      'backup-settings',
      'app-lock',
      'network-settings',
      'settings-chat',
      'phone-agent',
      'sample-settings',
      'about-settings',
    ]) {
      await hit(t, by(row));
      if (row == 'speech-settings') {
        expect(by('cleanup-voice').hitTestable(), findsOneWidget);
        expect(by('receipt-settings').hitTestable(), findsOneWidget);
        expect(by('speech-basic'), findsNothing);
        expect(by('receipt-basic'), findsNothing);
      }
      expect(by('settings-find').hitTestable(), findsNothing, reason: row);
      await pop(t);
      expect(by('settings-find').hitTestable(), findsOneWidget, reason: row);
      expect(t.takeException(), isNull, reason: row);
    }
    expect(book.records, isEmpty);
    expect(prefs[Online.updates.key], isTrue);
    expect(prefs['updatesAuto'], isFalse);
    expect(prefs['setup.skip.voice'], isNot(true));
    expect(prefs['setup.skip.receipt'], isNot(true));
    expect(prefs['respondOnline'], isNot(true));
  });

  testWidgets(
    'global search opens the same chooser as Settings; prior names retain their targets',
    (t) async {
      final prefs = <String, dynamic>{};
      await mount(t, LedgerBook.blank(), prefs);
      for (final (query, id, label, target) in [
        ('语音与图片', '语音与图片', '语音与图片', 'cleanup-voice'),
        ('分类', '分类', '分类', 'add-category'),
        ('记账设置', '分类', '分类', 'add-category'),
        ('分类与模板', '分类', '分类', 'add-category'),
        ('管理随手记', '管理随手记', '管理随手记', 'quick-add'),
        if (paymentCaptureEnabled)
          ('支付自动记账', '自动记账', '自动记账', 'payment-personal'),
        ('语音整理', '语音整理', '语音整理', 'speech-basic'),
        ('图片整理', '图片整理', '图片整理', 'receipt-basic'),
      ]) {
        await hit(t, by('dock-search'));
        await t.enterText(by('global-query'), query);
        await t.pumpAndSettle();
        final result = by('action-$id');
        expect(
          find.descendant(of: result, matching: find.text(label)),
          findsOneWidget,
        );
        await hit(t, result);
        expect(by(target), findsOneWidget);
        if (query == '语音与图片') {
          expect(by('speech-basic'), findsNothing);
          expect(by('receipt-basic'), findsNothing);
        }
        await pop(t);
        if (query == '语音与图片') {
          expect(prefs['setup.skip.voice'], isNot(true));
          expect(prefs['setup.skip.receipt'], isNot(true));
        }
      }
    },
  );

  for (final narrow in [false, true]) {
    testWidgets(
      'filter, drill down and back without changing unrelated data · narrow=$narrow',
      (t) async {
        final book = LedgerBook.blank();
        final prefs = <String, dynamic>{'setup.resume': -1};
        await mount(t, book, prefs, narrow: narrow);
        await hit(t, by('dock-search'));
        await t.enterText(by('global-query'), '全部设置');
        await t.pumpAndSettle();
        await hit(t, by('action-全部设置'));
        expect(by('setup-settings'), findsNothing);
        await hit(t, by('settings-find'));
        for (final (q, key, target) in [
          ('图片', 'receipt-settings', 'receipt-basic'),
          ('长按加号', 'gesture-settings', 'plus-hold-action'),
          ('语音包', 'voice-settings', 'speech-pack'),
          ('商家', 'merchant-settings', 'merchant-category-food'),
          ('随手记', 'manage-quick-templates', 'quick-add'),
          ('订阅', 'recurring-settings', 'bill-auto'),
          ('追加账单', 'backup-settings', 'backup-append'),
          if (paymentCaptureEnabled)
            ('微信支付', 'payment-notices', 'payment-personal'),
          ('账期', 'budget-settings', 'weekly-budget'),
          ('恢复提醒', 'setup-settings', 'setup-resume'),
        ]) {
          await t.enterText(by('settings-filter'), q);
          await t.pumpAndSettle();
          expect(by(key), findsOneWidget, reason: q);
          await hit(t, by(key));
          expect(by(target), findsOneWidget, reason: q);
          await pop(t);
          expect(by('settings-filter'), findsOneWidget, reason: q);
          expect(by(key), findsOneWidget, reason: q);
        }
        await t.enterText(by('settings-filter'), 'zzzzzzzz');
        await t.pumpAndSettle();
        expect(by('book-settings'), findsNothing);
        await hit(t, by('settings-filter-clear'));
        expect(by('settings-filter'), findsOneWidget);
        expect(by('book-settings'), findsOneWidget);
        expect(by('settings-filter-clear'), findsNothing);
        await t.binding.handlePopRoute();
        await t.pumpAndSettle();
        expect(by('settings-filter'), findsNothing);
        expect(by('book-settings'), findsOneWidget);
        expect(prefs['setup.resume'], -1);
        expect(prefs['respondOnline'], isNot(true));
        expect(book.options['payment.auto'], isNot(true));
        expect(book.records, isEmpty);
        expect(t.takeException(), isNull);
      },
    );
  }
}
