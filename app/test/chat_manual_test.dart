import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/main.dart' show ActionIcon, Overview, device;
import 'package:ledger/services.dart'
    show
        SettingPage,
        ledgerHelp,
        localGuide,
        paymentCaptureEnabled,
        searchLedgerHelp;
import 'package:material_ui/material_ui.dart';

import 'overview_test.dart' show boot;

void main() {
  test(
    'bill alerts route to reminder settings independently of payment access',
    () {
      for (final label in ['免打扰', '同日合并', '逐笔提醒', '自动入账通知']) {
        expect(searchLedgerHelp(label), 'reminder');
        expect(localGuide('怎么开启$label？'), 'reminder');
      }
    },
  );

  test('every search command is documented, with navigation only', () {
    // Commands are declared by a private UI extension. Catch renamed targets
    // and new commands without publishing that extension or opening each one.
    final lookup = File('lib/lookup.dart').readAsStringSync();
    final commands =
        RegExp(r"\bitem\(\s*'([^']+)'")
            .allMatches(lookup)
            .map((m) => m[1]!)
            .toSet()
          ..addAll(SettingPage.available.map((page) => page.command));
    expect(commands, containsAll(['问助手', '金额隐私', '桌面组件', '全部设置']));
    for (final title in commands) {
      expect(ledgerHelp[searchLedgerHelp(title)], isNotNull, reason: title);
    }
    for (final page in SettingPage.available) {
      for (final name in [page.title, page.command]) {
        expect(
          ledgerHelp[searchLedgerHelp(name)]?.$1,
          page.command,
          reason: name,
        );
      }
    }
    final screens = commands.difference({'金额隐私'});
    for (final (action, instructions) in ledgerHelp.values) {
      if (action.isNotEmpty) expect(screens, contains(action));
      expect(instructions.trim(), isNotEmpty);
    }
    expect(ledgerHelp[searchLedgerHelp('金额隐私')]?.$1, '应用锁');
    expect(ledgerHelp[localGuide('怎么让钱包不撕膜也能看余额')]?.$1, '应用锁');
    expect(ledgerHelp[localGuide('怎么关闭卡膜')]?.$2, contains('卡片保护膜'));
    expect(ledgerHelp[localGuide('如何用语音记账')]?.$2, contains('上滑取消'));
    for (final q in [
      '语音包在哪里下载？',
      '如何从魔搭下载？',
      '如何使用 X-ASR？',
      '怎么导入语音识别包？',
      '离线语音怎么用？',
      'Where is the speech pack?',
    ]) {
      final help = ledgerHelp[localGuide(q)]!;
      expect(help.$1, '语音识别包', reason: q);
      expect(help.$2, contains('导入 ZIP'));
      expect(help.$2, contains('魔搭'));
      expect(help.$2, contains('GitHub'));
      expect(help.$2, contains('按住底部加号'));
    }
    expect(localGuide('如何使用语音快速整理'), 'speech');
    expect(localGuide('怎么设置语音整理'), 'speech');
  });

  test(
    'bare guide lookups and conversational questions resolve to specific tasks',
    () {
      const terms = {
        'ticket': '翻小票',
        'ruler': '小票下方的日期尺',
        'entry': '记一笔',
        'income': '记录收入',
        'transfer': '转账',
        'transferFee': '跨币种转账手续费',
        'note': '填写备注',
        'date': '补记昨天',
        'dateOnly': '只记日期',
        'draft': '找回草稿',
        'edit': '编辑流水',
        'delete': '删除一笔记录',
        'repeat': '再记一笔',
        'refund': '支出退款',
        'undoRefund': '撤销退款',
        'quick': '快捷记账',
        'quickAccount': '随手记每次选账户',
        'hold': '修改长按加号的操作',
        'voice': '长按说话',
        'correction': '语音草稿改错字',
        'speechPack': '下载语音识别包',
        'capture': '语音与图片',
        'speech': '语音整理怎么开',
        'speechOnline': '语音整理用独立的 API',
        'receiptCleanup': '图片识别怎么改成在线整理',
        'screenshot': '导入支付截图',
        if (paymentCaptureEnabled) 'automatic': '微信支付通知记账',
        if (paymentCaptureEnabled) 'paymentMissed': '京东微信支付没触发',
        if (paymentCaptureEnabled) 'paymentSupplement': '截图补记',
        if (paymentCaptureEnabled) 'paymentConnection': '支付通知一直等待连接',
        'stopBilling': '关闭自动续费',
        if (paymentCaptureEnabled) 'paymentPictures': '图片补识别',
        if (paymentCaptureEnabled) 'paymentReview': '核对待确认',
        'game': '游戏充值',
        'search': '搜索',
        'shortcut': '长按搜索直达',
        'entries': '全部流水',
        'budget': '每月预算',
        'weekly': '每周预算',
        'budgetCycle': '概览切换周预算',
        'categoryBudget': '分类预算',
        'exclude': '不计入预算',
        'weekStart': '每周起始日',
        'monthStart': '月报起始日',
        'category': '二级分类',
        'merchants': '常用商家排序',
        'calendar': '日历缩放',
        'calendarMarks': '日历空圈',
        'range': '日历选区',
        'report': '报告',
        'window': '报告自选日期',
        'distribution': '支出去向',
        'suggestions': '洞察与建议',
        'wallet': '账户管理',
        'addAccount': '添加银行卡',
        'card': '信用卡卡组织',
        'cardFace': '相册卡面',
        'stack': '卡片排序',
        'balance': '调整账户余额',
        'assets': '净资产',
        'projection': '余额推演',
        'archive': '归档账户',
        'debt': '欠款',
        'newDebt': '欠款借出',
        'receivable': '垫付收回',
        'credit': '信用卡还款',
        'bills': '代扣账单',
        'newBill': '添加订阅',
        'interval': '周期账单每隔几天扣一次',
        'paid': '撤销已扣',
        'pause': '跳过本期',
        'billing': '周期账单到期自动记账',
        'foreignBill': '日元订阅用人民币账户扣款',
        'billIcon': '订阅图标',
        'reminder': '账单提醒',
        'missingReminder': '收不到提醒',
        'film': '卡片保护膜开关',
        'hide': '隐藏金额',
        'gestures': '手势与反馈',
        'motion': '减弱动效',
        'haptics': '震动反馈',
        'theme': '深色模式',
        'dock': '液态玻璃底栏',
        'pool': '日历水池',
        'layout': '先看小票',
        'tiles': '预算吊牌',
        'widgets': '桌面组件',
        'widgetMoney': '桌面组件显示金额',
        'lock': '应用锁',
        'language': '换 English',
        'setup': '待设置项',
        'guide': '重播新手引导',
        'appearance': '外观',
        'bookSettings': '记账设置',
        'settings': '全部设置',
        'books': '切换示例账本',
        'sample': '重置示例账本',
        'backup': '本机备份',
        'export': '导出备份',
        'restore': '恢复备份',
        'import': '导入 CSV',
        'convert': '复制整理提示词',
        'network': '联网推荐设置',
        'brands': '品牌图标仅用 Wi-Fi 下载',
        'icon': '在线搜图',
        'cache': '图标缓存',
        'rates': '法币汇率',
        'base': '本位币',
        'coins': '数字资产报价',
        'quotes': '手动报价',
        'assistant': '本机助手',
        'model': '切换助手模型',
        'effort': '思考强度',
        'history': '保留对话',
        'privacy': '助手账本权限',
        'read': '始终允许读取',
        'proposal': '助手改账权限',
        'computer': '连接电脑 Agent',
        'computerAccess': '记住信任的电脑',
        'updates': '自动检查更新',
        'source': '开源许可',
      };
      expect(terms.keys.toSet(), ledgerHelp.keys.toSet());
      final misses = <String>[];
      for (final MapEntry(key: key, value: term) in terms.entries) {
        for (final query in [term, '请问，$term 在哪里？']) {
          final result = query == term
              ? searchLedgerHelp(query)
              : localGuide(query);
          if (result != key) misses.add('$query → $result, expected $key');
        }
      }
      expect(misses, isEmpty);
      expect(localGuide('预算怎么设置'), 'budget');
      for (final request in ['关闭卡的保护膜', '不想撕膜了', '卡片上那个膜能不能去掉']) {
        expect(localGuide(request), 'film', reason: request);
      }
    },
  );

  test('current and former names lead to the same visible settings', () {
    for (final (query, page, term) in [
      ('长按搜索', SettingPage.gestures, '长按搜索'),
      ('长按加号', SettingPage.gestures, '长按加号'),
      ('操作反馈', SettingPage.gestures, '震动反馈'),
      ('快捷操作', SettingPage.gestures, '长按加号'),
      ('触感', SettingPage.gestures, '震动反馈'),
      ('减弱动效', SettingPage.gestures, '减弱动效'),
      ('分类与模板', SettingPage.book, '常用商家'),
      ('记账设置', SettingPage.book, '设置 → 随手记'),
      ('随手记', SettingPage.templates, '在概览显示'),
      ('常用商家', SettingPage.merchants, '先选分类'),
      ('到期自动记账', SettingPage.recurring, '到期自动记一笔'),
      ('起始日期', SettingPage.recurring, '到期自动记一笔'),
      ('开始记账', SettingPage.recurring, '起始日期'),
      ('通知与提醒', SettingPage.reminders, '账单提醒'),
      ('隐私与安全', SettingPage.lock, '应用锁'),
      ('导入数据', SettingPage.data, '选择流水文件'),
      ('追加账单', SettingPage.data, '导入数据'),
      ('导入完整备份', SettingPage.data, '替换账本'),
      ('导入微信账单', SettingPage.data, '选择流水文件'),
      ('导入支付宝账单', SettingPage.data, '选择流水文件'),
      ('复制整理提示词', SettingPage.data, 'Ledger 不上传账单'),
      ('如何用 Agent 整理账单', SettingPage.data, '导入数据 → 复制整理提示词'),
      ('从备份恢复', SettingPage.data, '替换账本'),
      ('替换账本', SettingPage.data, '完整 JSON'),
      ('语音与图片', SettingPage.cleanup, '语音整理'),
      if (paymentCaptureEnabled) ('支付自动记账', SettingPage.payments, '人民币消费'),
      if (paymentCaptureEnabled) ('云闪付自动记账', SettingPage.payments, '逐笔核对'),
      if (paymentCaptureEnabled) ('云闪付为什么逐笔核对', SettingPage.payments, '实际扣款卡'),
      if (paymentCaptureEnabled) ('购物应用怎么识别', SettingPage.payments, '选择应用'),
      if (paymentCaptureEnabled) ('美团外卖付款重复', SettingPage.payments, '已记过'),
      if (paymentCaptureEnabled) ('微信转账没反应', SettingPage.payments, '待对方收款不入账'),
      ('周期账单没有自动扣', SettingPage.recurring, '不会发起扣款'),
    ]) {
      final chapter = ledgerHelp[localGuide('$query 在哪里？')]!;
      expect(chapter.$1, page.command, reason: query);
      expect(chapter.$2, contains(page.path), reason: query);
      expect(chapter.$2, contains(term), reason: query);
    }
  });

  test(
    'payment instructions match the build without hiding scheduled bills',
    () {
      for (final (term, topic) in [
        ('自动记账', 'automatic'),
        ('支付自动记账', 'automatic'),
        ('支付成功页', 'automatic'),
        ('支付通知等待连接', 'paymentConnection'),
        ('图片补识别', 'paymentPictures'),
        ('待确认支付', 'paymentReview'),
      ]) {
        expect(ledgerHelp.containsKey(topic), paymentCaptureEnabled);
        final expected = paymentCaptureEnabled ? topic : null;
        expect(searchLedgerHelp(term), expected, reason: term);
        expect(localGuide('$term在哪里？'), expected, reason: term);
      }
      expect(searchLedgerHelp('到期自动记账'), 'billing');
      expect(localGuide('到期自动记账怎么处理？'), 'billing');
      expect(searchLedgerHelp('支付通知截图'), 'screenshot');
      expect(searchLedgerHelp('账户转账'), 'transfer');
    },
  );

  test(
    'payment problems and missing receipts lead to available entry points',
    () {
      for (final (term, topic) in [
        ('京东微信支付没触发', 'paymentMissed'),
        ('转账怎么没识别', 'paymentMissed'),
        ('微信转账没反应', 'paymentMissed'),
        ('截图补记', 'paymentSupplement'),
        ('账单补记', 'paymentSupplement'),
        ('支付成功页截图补记在哪里', 'paymentSupplement'),
      ]) {
        final expected = paymentCaptureEnabled ? topic : 'screenshot';
        expect(searchLedgerHelp(term), expected, reason: term);
        expect(localGuide(term), expected, reason: term);
        final reply = ledgerHelp[expected]!;
        if (paymentCaptureEnabled) {
          expect(reply.$1, SettingPage.payments.command);
          expect(reply.$2, contains('截图补记'));
          expect(reply.$2, contains('个人账本'));
          expect(reply.$2, contains('最近流水'));
        } else {
          expect(reply.$1, '图片识别');
          expect(reply.$2, isNot(contains('自动记账')));
        }
      }
      for (final term in ['怎么用截图记账', '支付通知截图在哪里导入', '支付成功页截图怎么记账']) {
        expect(localGuide(term), 'screenshot', reason: term);
      }
      expect(localGuide('周期账单到期自动记账没触发'), 'billing');
      expect(localGuide('怎么打开账单提醒'), 'reminder');
      expect(localGuide('怎么转账'), 'transfer');
      expect(localGuide('京东微信支付没触发，帮我记 40 元'), isNull);
    },
  );

  test('permission and transfer guidance spells out the limits', () {
    for (final (query, expected) in [
      ('语音会上传什么？', ['转写全文', '金额', '不发送录音或账本']),
      (
        '图片在线整理会发送什么？',
        ['本机识别', '筛选后的账单文字', '金额、日期、消费对象、付款方式和个人信息', '不上传原图和账本'],
      ),
      ('语音和图片会上传什么？', ['转写全文', '含金额', '筛选后的账单文字', '不发送原图、录音或账本']),
      ('语音怎么一次记多笔？', ['本机规则', '在线整理', '一次记一笔', '多笔请分开说']),
      ('语音在线整理可以一次记多笔吗？', ['一次记一笔', '多笔请分开说', '确认后才入账']),
      ('如何用语音记账', ['一次说一笔', '多笔请分开说', '上滑取消']),
      ('截图怎么拆分多笔？', ['一笔或多笔草稿', '核对后再入账']),
      ('其他应用分享的图片会上传吗？', ['核对页点「在线整理」才会发送文字', '快速整理']),
      if (paymentCaptureEnabled)
        ('微信转账没反应', ['设置 → 自动记账', '跳回商家', '聊天里', '待对方收款不入账', '核对']),
      if (paymentCaptureEnabled)
        ('截图补记', ['设置 → 自动记账 → 截图补记', '本机识别', '无需开启自动识别']),
      if (paymentCaptureEnabled) ('支付通知显示等待连接是什么意思？', ['已授权', '通知使用权', '避免重复']),
      ('怎么关闭订阅自动扣款？', ['支付渠道', '无法代办', '暂停']),
      ('周期账单没有自动扣', ['周期账单', '起始日期', '更多设置', '到期自动记一笔', '不会发起扣款']),
      if (paymentCaptureEnabled)
        ('如何开启图片补识别？', ['支付成功页', '缺少可读金额', '不保存原图', '核对']),
      ('如何追加账单？', ['CSV', 'JSON', '10000', 'Excel']),
      ('如何导出数据？', ['Excel', 'CSV', 'JSON', '未加密']),
      if (paymentCaptureEnabled) ('怎么处理待确认支付？', ['忽略', '确认记入', '记为支出']),
      ('当前范围怎么用？', ['仅这次', '整月', '明细或备注', '本次对话', '始终允许读取']),
      ('每次改账都要确认吗？', ['盾牌', '修改需批准', '逐笔', '每次']),
    ]) {
      final reply = ledgerHelp[localGuide(query)]!.$2;
      for (final fragment in expected) {
        expect(reply, contains(fragment), reason: query);
      }
    }
  });

  test('actual ledger queries, mutation requests and unknown commands are not help', () {
    for (final text in [
      '今天收入多少？',
      '预算还剩多少',
      '预算如何',
      '预算怎么样',
      '本月预算使用情况',
      '本周收支如何',
      '最近钱花在哪里了？',
      '昨天我在哪里消费？',
      '哪里消费最高',
      '本月怎么花了这么多钱',
      '给我一些节省预算的建议',
      '还有哪些代扣账单？',
      '我的订阅什么时候扣款',
      '帮我把今天的支出改成 16 元',
      '请删除这笔退款',
      '给我记一笔收入 30',
      '帮我关闭卡片保护膜',
      '设置月预算为 5000',
      '把本月支出画成饼图',
      '转账 150',
      'hello world',
      '',
    ]) {
      expect(localGuide(text), isNull, reason: text);
      expect(searchLedgerHelp(text), isNull, reason: text);
    }
    expect(localGuide('月预算'), isNull);
    expect(searchLedgerHelp('月预算'), 'budget');
  });

  for (final (question, target) in [
    ('页面布局在哪里？', 'layout-overview'),
    ('怎么调整报告布局？', 'layout-report'),
    if (paymentCaptureEnabled) ('如何开启支付成功页？', 'payment-personal'),
    if (paymentCaptureEnabled) ('微信转账没反应', 'payment-personal'),
    if (paymentCaptureEnabled) ('京东微信支付没触发', 'payment-personal'),
    if (paymentCaptureEnabled) ('截图补记', 'payment-personal'),
    ('如何编辑随手记？', 'quick-add'),
    ('分类在哪里？', 'add-category'),
    ('周期账单没有自动扣', 'bill-auto'),
    ('卡片保护膜在哪里关闭？', 'film-toggle'),
    ('怎么开启长按说话？', 'search-hold-action'),
    ('长按搜索在哪里？', 'plus-hold-action'),
    ('到期自动记一笔在哪里？', 'bill-auto'),
    ('从备份恢复在哪里？', 'backup-restore'),
    ('助手账本权限在哪里？', 'assistant-permission'),
    ('语音识别包在哪里？', 'speech-pack-download'),
    ('语音整理在哪里？', 'speech-basic'),
    ('图片整理在哪里？', 'receipt-basic'),
    ('怎么隐藏金额？', 'film-toggle'),
  ]) {
    testWidgets(
      'local guide opens settings without changing them · $question',
      (t) async {
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        final operations = <String>[];
        messenger.setMockMethodCallHandler(device, (call) async {
          if (call.method == 'serviceToken') {
            operations.add(call.arguments['operation'] as String);
            return false;
          }
          if (call.method == 'semanticReady' || call.method == 'speechReady') {
            return false;
          }
          if (call.method == 'speechInstall') operations.add(call.method);
          return null;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(device, null));
        await boot(t, classic: true, night: true, size: const Size(340, 720));
        final dynamic host = t.state(find.byType(Overview));
        final before = [
          host.hidden,
          host.prefs['film'],
          host.book.records.length,
        ];
        await t.tap(
          find.byWidgetPredicate((w) => w is ActionIcon && w.label == '问助手'),
        );
        await t.pumpAndSettle();
        await t.enterText(find.byKey(const Key('assistant-query')), question);
        await t.tap(find.byKey(const Key('chat-send')));
        await t.pumpAndSettle();
        final reply = find.text(ledgerHelp[localGuide(question)]!.$2);
        expect(reply, findsOneWidget);
        await t.tap(reply);
        await t.pumpAndSettle();
        expect(find.byKey(Key(target)), findsOneWidget);
        expect(operations, everyElement('exists'));
        expect([
          host.hidden,
          host.prefs['film'],
          host.book.records.length,
        ], before);
        expect(t.takeException(), isNull);
      },
    );
  }
}
