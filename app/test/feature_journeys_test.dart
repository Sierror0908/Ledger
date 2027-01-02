import 'hold_harness.dart';

import 'dart:convert';
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/main.dart' show Ledger, Overview, device;
import 'package:ledger/services.dart' show Online, OnlineServices;
import 'package:material_ui/material_ui.dart' hide Flow;

import 'overview_test.dart' show boot;
import 'classic_ui_test.dart' show openAction;
import 'posting_test.dart' show tap;
import 'studio_harness.dart' show back;

void main() {
  setUp(() => setBookDay(sampleDay));
  LedgerBook book(WidgetTester t) =>
      (t.state(find.byType(Overview)) as dynamic).book;
  void deviceMock(Future<dynamic> Function(dynamic) handler) {
    final binder =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    binder.setMockMethodCallHandler(device, handler);
    addTearDown(() => binder.setMockMethodCallHandler(device, null));
  }

  Future<void> press(WidgetTester t, Finder finder) async {
    await t.ensureVisible(finder.last);
    await t.pumpAndSettle();
    await t.tap(finder.last);
    await t.pumpAndSettle();
  }

  Future<List<Json>> speechSession(
    WidgetTester t,
    String transcript,
    FutureOr<String> reply, {
    bool grantSpeech = true,
  }) async {
    final sent = <Json>[];
    deviceMock(
      (call) async => switch (call.method) {
        'dictate' => transcript,
        'serviceToken' =>
          call.arguments['operation'] == 'exists' ? true : 'mock-credential',
        _ => null,
      },
    );
    await boot(
      t,
      classic: true,
      size: const Size(360, 735),
      transport: (_, _, body) async {
        sent.add(jsonDecode(body!['messages'].last['content']) as Json);
        return {
          'choices': [
            {
              'message': {'content': await reply},
            },
          ],
        };
      },
    );
    final dynamic host = t.state(find.byType(Overview));
    final online = host.online as OnlineServices;
    online.prefs['model.deepseek'] = 'deepseek-v4-flash';
    online.setAllowed(Online.chat, true);
    online.selectVoice(null);
    if (grantSpeech) online.prefs['speechCleanup'] = online.speechScope;
    expect(online.canCleanSpeech, grantSpeech);
    return sent;
  }

  testWidgets('quick dictation and the entry mic share an editable draft', (
    t,
  ) async {
    final replies = ['昨天早餐八块五', '昨天早餐九块九'];
    deviceMock(
      (call) async => call.method == 'dictate' ? replies.removeAt(0) : null,
    );
    await boot(t, classic: true, size: const Size(360, 740));
    final b = book(t);
    final count = b.records.length;
    await selectQuickHold(t);
    await t.longPress(find.byKey(const Key('tab-2')));
    await t.pumpAndSettle();
    await press(t, find.byKey(const Key('quick-voice')));
    expect(b.records, hasLength(count));
    await press(t, find.byKey(const Key('entry-voice')));
    expect(b.records, hasLength(count));
    await press(t, find.byKey(const Key('key-完成')));
    expect(b.records, hasLength(count + 1));
    expect(b.records.values.last.raw, 990);
    expect(b.records.values.last.day, -1);
  });

  testWidgets(
    'image selection previews a local draft without posting on cancel',
    (t) async {
      deviceMock(
        (call) async => call.method == 'pickReceipts'
            ? ['支付成功\n实付 15.90\n商家：瑞幸咖啡\n交易时间 2026-12-28 12:01:33']
            : null,
      );
      await boot(t, classic: true, size: const Size(360, 740));
      final b = book(t);
      final count = b.records.length;
      await selectQuickHold(t);
      await t.longPress(find.byKey(const Key('tab-2')));
      await t.pumpAndSettle();
      await press(t, find.byKey(const Key('scan-receipt')));
      await press(t, find.byKey(const Key('receipt-pick')));
      await press(t, find.byKey(const Key('receipt-edit-0')));
      expect(find.byKey(const Key('key-完成')), findsOneWidget);
      expect(b.records.length, count);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(b.records.length, count);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'KFC utterance fills the original editor and posts once with its clock',
    (t) async {
      deviceMock(
        (call) async =>
            call.method == 'dictate' ? '我昨天晚上呢十一点多买了个肯德基的外卖花了五十二块九吧' : null,
      );
      await boot(t, classic: true, size: const Size(360, 735));
      final b = book(t), n = b.records.length;
      for (final k in ['tab-2', 'entry-voice']) {
        await press(t, find.byKey(Key(k)));
      }
      expect(find.text('改文字'), findsOneWidget);
      expect(b.records, hasLength(n));
      await press(t, find.byKey(const Key('key-完成')));
      final e = b.records.values.last;
      expect(
        (e.title, e.day, e.time, e.raw, e.categoryId),
        ('肯德基', -1, '23:00', 5290, 'food'),
      );
      expect(b.records, hasLength(n + 1));
    },
  );
  for (final photo in [false, true]) {
    testWidgets(
      'uncertain ${photo ? "screenshot" : "voice"} retains a blank, correctable amount',
      (t) async {
        deviceMock(
          (call) async => switch (call.method) {
            'dictate' => '昨天午饭三十八块地铁六元',
            'pickReceipts' => ['支付成功\n商家：西门餐厅\n¥38.00\n¥6.00'],
            _ => null,
          },
        );
        await boot(t, classic: true, size: const Size(360, 680));
        final b = book(t), n = b.records.length;
        for (final k in ['tab-2', photo ? 'entry-screenshot' : 'entry-voice']) {
          await press(t, find.byKey(Key(k)));
        }
        if (photo) {
          await press(t, find.byKey(const Key('receipt-pick')));
          await press(t, find.byKey(const Key('receipt-edit-0')));
        }
        expect(find.byKey(const Key('intake-price-3800')), findsOneWidget);
        await press(t, find.byKey(const Key('key-完成')));
        expect(b.records, hasLength(n));
        await press(t, find.byKey(const Key('intake-price-600')));
        await press(t, find.byKey(const Key('key-完成')));
        if (photo) {
          expect(b.records, hasLength(n));
          await press(t, find.byKey(const Key('receipt-save')));
        }
        expect(b.records, hasLength(n + 1));
        expect(b.records.values.last.raw, 600);
        expect(b.records.values.last.day, photo ? 0 : -1);
        expect(b.records.values.last.title, photo ? '西门餐厅' : '地铁');
        if (!photo) expect(b.records.values.last.categoryId, 'train');
        expect(t.takeException(), isNull);
      },
    );
  }
  testWidgets(
    'online speech with different dates opens one review and posts only on confirmation',
    (t) async {
      const transcript = '昨天早餐八块，今天地铁三块';
      final sent = await speechSession(
        t,
        transcript,
        '[{"title":"早餐","amount":"八块","date":"昨天","account":"","category":"餐饮","flow":"支出"},'
        '{"title":"地铁","amount":"三块","date":"今天","account":"","category":"交通","flow":"支出"}]',
      );
      final b = book(t), n = b.records.length;
      for (final k in ['tab-2', 'entry-voice']) {
        await press(t, find.byKey(Key(k)));
      }
      expect(sent.single, {'转写': transcript});
      expect(find.textContaining('核对语音账单'), findsOneWidget);
      expect(find.byKey(const Key('receipt-more')), findsNothing);
      expect(b.records, hasLength(n));
      await press(t, find.byKey(const Key('receipt-select-ready')));
      expect(b.records, hasLength(n));
      await press(t, find.byKey(const Key('receipt-save')));
      expect(b.records, hasLength(n + 2));
      expect(b.records.values.skip(n).map((e) => (e.title, e.raw, e.day)), [
        ('早餐', 800, -1),
        ('地铁', 300, 0),
      ]);
      expect(find.byKey(const Key('key-完成')), findsNothing);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'an online speech suggestion is optional and preserves money and date',
    (t) async {
      const transcript = '前天在学校门口那家吃了碗荞麦凉面十八块五';
      final sent = await speechSession(
        t,
        transcript,
        '[{"title":"荞麦凉面","amount":"十八块五","date":"前天","account":"","category":"餐饮","flow":"支出"}]',
      );
      final b = book(t), n = b.records.length;
      for (final k in ['tab-2', 'entry-voice', 'intake-suggest']) {
        await press(t, find.byKey(Key(k)));
      }
      expect(sent.single, {'转写': transcript});
      expect(b.records, hasLength(n));
      await press(t, find.byKey(const Key('key-完成')));
      final e = b.records.values.last;
      expect((e.title, e.day, e.raw), ('荞麦凉面', -2, 1850));
    },
  );

  testWidgets('delayed text suggestion cannot replace a manual correction', (
    t,
  ) async {
    final later = Completer<String>();
    const transcript = '学校附近那家荞麦凉面十八块';
    final sent = await speechSession(t, transcript, later.future);
    for (final k in ['tab-2', 'entry-voice']) {
      await t.tap(find.byKey(Key(k)));
      await t.pump();
      await t.pump(const Duration(milliseconds: 550));
    }
    await t.pump(const Duration(milliseconds: 550));
    expect(sent.single, {'转写': transcript});
    await t.tap(find.byKey(const Key('key-7')));
    later.complete(
      '[{"title":"荞麦凉面","amount":"十八块","date":"","account":"","category":"餐饮","flow":"支出"}]',
    );
    await t.pumpAndSettle();
    expect(find.byKey(const Key('intake-suggest')), findsNothing);
    await press(t, find.byKey(const Key('key-完成')));
    expect(book(t).records.values.last.raw, 700);
  });

  testWidgets(
    'a missing amount stays editable and sending requires a separate speech grant',
    (t) async {
      const transcript = '昨天想记一下荞麦凉面';
      final sent = await speechSession(
        t,
        transcript,
        '[{"title":"荞麦凉面","amount":"十八块","date":"昨天","account":"","category":"餐饮","flow":"支出"}]',
        grantSpeech: false,
      );
      final dynamic host = t.state(find.byType(Overview));
      final online = host.online as OnlineServices;
      online.prefs['receiptCleanup'] = online.receiptScope;
      final b = book(t), count = b.records.length;
      for (final key in ['tab-2', 'entry-voice', 'entry-cleanup']) {
        await press(t, find.byKey(Key(key)));
      }
      expect(sent, isEmpty);
      expect(online.canCleanSpeech, isFalse);
      await press(t, find.byKey(const Key('speech-online')));
      expect(online.canCleanSpeech, isTrue);
      expect(sent.single, {'转写': transcript});
      expect(find.byKey(const Key('intake-suggest')), findsNothing);
      await press(t, find.byKey(const Key('key-完成')));
      expect(b.records, hasLength(count));
      await press(t, find.byKey(const Key('key-7')));
      await press(t, find.byKey(const Key('key-完成')));
      expect(b.records, hasLength(count + 1));
      expect(b.records.values.last.raw, 700);
    },
  );
  testWidgets('purchase details record, open and reverse a refund', (t) async {
    await boot(t, classic: true, size: const Size(360, 735));
    final b = book(t);
    final row = b.postEntry(
      const Entry(
        0,
        '09:03',
        '示例退货商品',
        2600,
        Kind.market,
        account: '',
        categoryId: 'market',
      ),
    );
    await tap(t, const Key('dock-search'));
    await t.enterText(find.byKey(const Key('global-query')), '示例退货商品');
    await t.pumpAndSettle();
    await press(t, find.byKey(Key('hit-${row.id}')));
    await press(t, find.text('登记退款'));
    for (final text in ['退款金额', '退到哪里', '退款时间', '确认退款']) {
      expect(find.text(text), findsOneWidget);
    }
    expect(find.textContaining('到账'), findsNothing);
    await press(t, find.text('确认退款'));
    expect(b.refunded(row.id), 2600);
    expect(find.text('实付'), findsOneWidget);
    await press(t, find.textContaining(' · 退款'));
    await press(t, find.text('撤销退款'));
    await press(t, find.byKey(const Key('confirm-remove-entry')));
    expect(b.refunded(row.id), 0);
    expect(b.records[row.id], row);
    expect(t.takeException(), isNull);
  });

  testWidgets('refund labels and limits follow the app language', (t) async {
    await boot(t, classic: true, size: const Size(360, 735), night: true);
    final dynamic app = t.state(find.byType(Ledger));
    app.chooseLocale('en');
    await t.pumpAndSettle();
    final b = book(t);
    final row = b.postEntry(
      const Entry(
        0,
        '09:03',
        'Returnable item',
        2600,
        Kind.market,
        account: '',
        categoryId: 'market',
      ),
    );
    await tap(t, const Key('dock-search'));
    await t.enterText(find.byKey(const Key('global-query')), row.title);
    await t.pumpAndSettle();
    await press(t, find.byKey(Key('hit-${row.id}')));
    await press(t, find.text('Record refund'));
    for (final text in [
      'Refund amount',
      'Refund to',
      'Refund date & time',
      'Confirm refund',
    ]) {
      expect(find.text(text), findsOneWidget);
    }
    await press(t, find.text('Refund amount'));
    for (final key in ['2', '7', '保存']) {
      await press(t, find.byKey(Key('key-$key')));
    }
    await press(t, find.text('Confirm refund'));
    expect(find.text('Exceeds refundable amount'), findsOneWidget);
    expect(b.refunded(row.id), 0);
    await press(t, find.text('Refund amount'));
    for (final key in ['4', '保存']) {
      await press(t, find.byKey(Key('key-$key')));
    }
    await press(t, find.text('Confirm refund'));
    expect(find.text('Refund recorded'), findsOneWidget);
    expect(b.refunded(row.id), 400);
    expect(t.takeException(), isNull);
  });

  testWidgets('link an old credit from the purchase and restore it in place', (
    t,
  ) async {
    await boot(t, classic: true, size: const Size(360, 735));
    final b = book(t);
    final p = b.postEntry(
      const Entry(
        0,
        '09:01',
        '示例旧商品',
        2600,
        Kind.market,
        account: '',
        categoryId: 'market',
      ),
    );
    final credit = b.postEntry(
      const Entry(
        0,
        '10:36',
        '示例旧收入',
        600,
        Kind.market,
        account: '',
        flow: Flow.income,
      ),
    );
    final count = b.records.length;
    await tap(t, const Key('dock-search'));
    await t.enterText(find.byKey(const Key('global-query')), '示例旧商品');
    await t.pumpAndSettle();
    await press(t, find.byKey(Key('hit-${p.id}')));
    await press(t, find.text('登记退款'));
    await press(t, find.text('关联已有收入'));
    expect(find.text('选择收入'), findsOneWidget);
    expect(find.textContaining('到账'), findsNothing);
    await press(t, find.text('示例旧收入'));
    expect(b.records[credit.id], credit);
    expect(find.text('收支各减'), findsOneWidget);
    await press(t, find.text('确认关联'));
    expect(b.refunded(p.id), 600);
    expect(b.records.length, count);
    await press(t, find.textContaining(' · 退款'));
    await press(t, find.text('解除关联'));
    await press(t, find.byKey(const Key('confirm-remove-entry')));
    expect(b.refunded(p.id), 0);
    expect(b.records[credit.id]!.income, true);
    expect(b.records[credit.id]!.title, credit.title);
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'large settings keep the budget selector and upcoming bills label readable',
    (t) async {
      await boot(
        t,
        classic: true,
        night: true,
        size: const Size(320, 650),
        scale: 1.8,
      );
      await openAction(t, '全部设置');
      await press(t, find.byKey(const Key('budget-settings')));
      final selector = find.byKey(const Key('settings-budget-focus'));
      expect(
        t.getTopLeft(selector).dy,
        greaterThan(t.getBottomLeft(find.text('概览显示')).dy),
      );
      final month = find.byKey(const Key('monthly-budget'));
      await press(t, month);
      final amount = t.getRect(find.byKey(const Key('amount-selection')));
      final firstKey = t.getRect(find.byKey(const Key('amount-1')));
      final disable = t.getRect(find.byKey(const Key('amount-disable')));
      expect(firstKey.top - amount.bottom, greaterThanOrEqualTo(8));
      expect(amount.top - disable.bottom, greaterThanOrEqualTo(8));
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(month.hitTestable(), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      await press(t, find.byKey(const Key('appearance')));
      expect(t.getSize(find.text('跟随系统')).height, greaterThan(18));
      await back(t);
      await press(t, find.byKey(const Key('layout')));
      await press(t, find.text('左边小卡'));
      await press(t, find.byKey(const Key('metric-due')));
      expect(find.text('近期账单'), findsOneWidget);
      expect(find.text('七天待付'), findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'lock mode follows confirmation, and hides broadcasts even in a visible book',
    (t) async {
      var setting = -1;
      bool allow = false;
      String? digest;
      deviceMock((call) async {
        switch (call.method) {
          case 'lockDelay':
            return setting;
          case 'configureLock':
            if (!allow) return null;
            return setting = call.arguments as int;
          case 'syncWidgets':
            digest = call.arguments as String;
            return null;
          default:
            return null;
        }
      });
      await boot(t, classic: true);
      await openAction(t, '全部设置');
      final row = find.byKey(const Key('app-lock'));
      Finder state(String value) =>
          find.descendant(of: row, matching: find.text(value));
      expect(state('应用锁已关'), findsOneWidget);
      for (final ok in [false, true]) {
        allow = ok;
        await press(t, row);
        await press(t, find.text('离开即锁'));
        expect(setting, ok ? 0 : -1);
        expect(find.byKey(const Key('lock-delay-0')), findsOneWidget);
        await back(t);
        expect(state(ok ? '离开即锁' : '应用锁已关'), findsOneWidget);
      }
      final value = jsonDecode(digest!) as Map;
      expect(value['masked'], true);
      expect(value.containsKey('months'), false);
      allow = false;
      await press(t, row);
      await press(t, find.text('关闭应用锁'));
      expect(setting, 0);
      await back(t);
      expect(state('离开即锁'), findsOneWidget);
      allow = true;
      await press(t, row);
      await press(t, find.byKey(const Key('lock-delay--1')));
      expect(setting, -1);
      await back(t);
      expect(state('应用锁已关'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
}
