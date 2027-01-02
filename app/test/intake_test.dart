import 'package:ledger/main.dart' show Ledger, Overview, device;
import 'package:material_ui/material_ui.dart' hide Flow;
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';

Future<void> hitKey(WidgetTester t, String key) async {
  await t.tap(find.byKey(Key(key)));
  await t.pumpAndSettle();
}

void main() {
  final b = LedgerBook.blank()
    ..accounts.addAll([
      Account('wx', '微信钱包', 30000),
      Account('bank', '招商银行', 30000),
    ]);
  IntakeDraft parse(String text) => IntakeDraft.parse(b, text);
  test('spoken yuan, jiao and fen form one price in any shopping order', () {
    for (final line in [
      '京东177块6毛3买了巧克力',
      '京东一百七十七块六毛三买了巧克力',
      '昨天在京东花了177块六毛3分买了两盒巧克力',
      '京东买了巧克力，177元6角3分',
      '京东 177 块钱 6 毛 3 分钱，买了巧克力',
      '京东买了巧克力，实付一百七十七点六三元',
      '京东177.63元买了巧克力',
      '昨天京东买了一盒巧克力，原价200元，实付177块6毛3',
      '京东177块6毛3买了巧克力，用微信支付',
    ]) {
      final draft = IntakeDraft.parse(b, line, review: true);
      expect(draft.amount, 17763, reason: line);
      expect(draft.candidates, isEmpty, reason: line);
      expect(draft.title, '京东', reason: line);
      expect(draft.note, '巧克力', reason: line);
      expect(draft.category?.id, 'market', reason: line);
      expect(draft.income, isFalse);
    }
    final custom = LedgerBook.blank()..setMerchantRule('淘宝', 'daily');
    final item = IntakeDraft.parse(custom, '在淘宝买了元宵，二十块五毛三');
    expect(
      (item.title, item.category?.id, item.note, item.amount),
      ('淘宝', 'daily', '元宵', 2053),
    );
    expect(parse('昨天京东177块6毛3').note, isEmpty);
    expect(parse('骑车五分钟，花了六毛三').amount, 63);
  });

  test('minor units keep their place value, including a missing jiao', () {
    for (final (line, fen) in [
      ('地铁六毛三', 63),
      ('地铁六角三分', 63),
      ('地铁三分钱', 3),
      ('咖啡八元三分', 803),
      ('咖啡八块零三分', 803),
      ('咖啡八块三毛', 830),
      ('咖啡八块三', 830),
      ('咖啡八块三毛五', 835),
      ('咖啡八块三五', 835),
      ('原价十九元，优惠三元，实付十六块五毛九', 1659),
    ]) {
      expect(parse(line).amount, fen, reason: line);
    }
    expect(IntakeDraft.parse(b, '原价九十九实付八十元', review: true).amount, 8000);
  });

  test(
    'one utterance cannot combine purchases or reuse an income direction',
    () {
      for (final words in [
        '早餐8块5毛3，地铁6元2角5分',
        '昨晚地铁六元晚饭四十块',
        '昨天午饭三十八块地铁六元',
        '早餐8元，地铁8元',
        '早餐8元地铁3元，一共11元',
        '兼职收入300元，晚上打车20元',
        '地铁三元，工资到账五千元',
        '买了十块面包，又花了八元买牛奶',
        '两笔一共花了50元',
        '昨天地铁三元，今天咖啡十元',
        '八点早餐八元，九点地铁三元',
      ]) {
        expect(
          () => IntakeDraft.parse(b, words, review: true),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'prompt',
              '多笔账单请分开说',
            ),
          ),
          reason: words,
        );
        expect(SpeechStructured.canAttempt(words), isFalse, reason: words);
      }
      expect(b.records, isEmpty);
    },
  );

  test('spoken amounts, dates and payer are a draft only', () {
    final coffee = parse('昨天瑞幸九块九，用招行卡');
    expect(coffee.amount, 990);
    expect(coffee.day, -1);
    expect(coffee.account, 'bank');
    expect(coffee.title, contains('瑞幸'));
    expect(parse('昨天打车 36 块，用微信').account, 'wx');
    expect(parse('午饭十六块五').amount, 1650);
    expect(parse('咖啡二十三点零五').amount, 2305);
    expect(parse('工资到账五千六百元').income, true);
    expect(parse('原价三十，优惠五块，实付二十五').amount, 2500);
    expect(b.records, isEmpty);
  });
  test('spoken clock, quantity and price are separate fields', () {
    final d = parse('我昨天晚上呢十一点多买了个肯德基的外卖花了五十二块九吧');
    expect(
      (d.day, d.clock, d.approximate, d.title, d.category?.id, d.amount),
      (-1, '23:00', true, '肯德基', 'food', 5290),
    );
    expect(parse('昨晚十一点半买了两杯奶茶一共三十六元').clock, '23:30');
    expect(parse('今天中午十二点十五分地铁六块').clock, '12:15');
    expect(parse('昨晚23:10肯德基52.9').clock, '23:10');
    expect(parse('上午八点买了两杯瑞幸花了十九块八').amount, 1980);
    expect(parse('咖啡十二点五元').amount, 1250);
    expect(parse('前天公交两块').day, -2);
    expect(parse('昨晚肯德鸡九块九').title, '肯德基');
    expect(parse('买东西原价四十优惠八元实际花了三十二元').amount, 3200);
    expect(IntakeDraft.parse(b, '修手机一百二', review: true).incomplete, true);
    for (final text in ['八点早餐', '咖啡二三十块', '晚饭四十多块', '早餐两份']) {
      final part = IntakeDraft.parse(b, text, review: true);
      expect(part.incomplete, true, reason: text);
      expect(part.candidates, isEmpty, reason: text);
    }
  });

  test('never accept an invented title', () {
    final d = IntakeDraft.parse(b, '昨天在小区附近给猫买了点口粮一百二十块', review: true);
    expect(d.suggestedTitle(b, '瑞幸咖啡'), isNull);
    expect(d.suggestedTitle(b, '89'), isNull);
    expect(d.suggestedTitle(b, '口粮')?.amount, 12000);
    expect(d.suggestedTitle(b, '口粮')?.day, -1);
  });
  test('do not infer unrelated amounts or money directions', () {
    for (final s in [
      '退款二十',
      '还信用卡300',
      '转账五十',
      '买菜20打车36',
      '昨天前天10元',
      '明天20',
      '一个月30美元',
      '咖啡',
    ]) {
      expect(() => parse(s), throwsFormatException, reason: s);
    }
  });

  testWidgets('dictation fills but never commits until Done', (t) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      device,
      (call) async => call.method == 'dictate' ? '昨天打车三十六块，用微信' : null,
    );
    addTearDown(() => messenger.setMockMethodCallHandler(device, null));
    setBookDay(sampleDay);
    await t.pumpWidget(const Ledger());
    await t.pumpAndSettle();
    final dynamic state = t.state(find.byType(Overview));
    final original = state.book as LedgerBook;
    final count = original.records.length;
    await t.tap(find.byKey(const Key('tab-2')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('entry-voice')));
    await t.pumpAndSettle();
    expect(original.records.length, count);
    await t.tap(find.byKey(const Key('key-完成')));
    await t.pumpAndSettle();
    expect(original.records.length, count + 1);
    final entry = original.records.values.last;
    expect(entry.day, -1);
    expect(entry.raw, 3600);
    expect(entry.title, '打车');
    expect(entry.income, false);
    expect(t.takeException(), isNull);
  });

  test(
    'Chinese mixed with English, amounts, fillers and immutable payment fields',
    () {
      for (final (line, amount) in <(String, int)>[
        ('今天早餐八块五', 850),
        ('昨天打车三十六块用微信', 3600),
        ('买菜二十五块钱', 2500),
        ('咖啡九块九', 990),
        ('本月工资到账五千六百元', 560000),
        ('支付宝买电影票四十二块', 4200),
        ('地铁三元', 300),
        ('瑞幸咖啡十五块九', 1590),
        ('在肯德基吃午餐三十八元', 3800),
        ('去超市买东西九十九块九', 9990),
        ('帮我记一下今天午饭花了二十三块五', 2350),
        ('话费充值一百元', 10000),
        ('APPLE 会员十五元', 1500),
        ('NETFLIX 订阅六十八元', 6800),
        ('GITHUB 订阅三十元', 3000),
        ('买了杯 STARBUCKS 三十二块', 3200),
        ('GOOGLE 会员二十元', 2000),
        ('ICLOUD 六块钱', 600),
      ]) {
        expect(parse(line).amount, amount, reason: line);
      }
      final d = parse('嗯然后帮我记一下昨天那个咖啡花了九块九用微信');
      expect(d.amount, 990);
      expect(d.refined(b, '昨天咖啡九块九微信').title, '咖啡');
      for (final line in ['昨天咖啡九块钱微信', '昨天咖啡九块九招行', '昨天收到九块九微信', '今天咖啡九块九微信']) {
        expect(d.refined(b, line), same(d), reason: line);
      }
    },
  );

  Future<LedgerBook> startVoice(WidgetTester t, List<String?> responses) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      device,
      (call) async => call.method == 'dictate' ? responses.removeAt(0) : null,
    );
    addTearDown(() => messenger.setMockMethodCallHandler(device, null));
    setBookDay(sampleDay);
    await t.pumpWidget(const Ledger());
    await t.pumpAndSettle();
    final dynamic owner = t.state(find.byType(Overview));
    await hitKey(t, 'tab-2');
    await hitKey(t, 'entry-voice');
    return owner.book as LedgerBook;
  }

  testWidgets('multiple entries show only an acknowledgement and return home', (
    t,
  ) async {
    final b = await startVoice(t, ['昨天午饭三十八块地铁六元']);
    final n = b.records.length;
    expect(find.text('多笔账单请分开说'), findsOneWidget);
    expect(find.text('重说'), findsNothing);
    expect(find.text('改文字'), findsNothing);
    expect(find.byKey(const Key('intake-suggest')), findsNothing);
    expect(find.byKey(const Key('intake-price-600')), findsNothing);
    await t.tap(find.text('知道了'));
    await t.pumpAndSettle();
    expect(b.records, hasLength(n));
    expect(find.byKey(const Key('key-完成')), findsNothing);
    expect(find.byKey(const Key('tab-2')).hitTestable(), findsOneWidget);
  });

  testWidgets(
    'multi-entry acknowledgement from calendar preserves manual input',
    (t) async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        device,
        (call) async => call.method == 'dictate' ? '地铁3元，早餐8元' : null,
      );
      addTearDown(() => messenger.setMockMethodCallHandler(device, null));
      setBookDay(sampleDay);
      await t.pumpWidget(const Ledger());
      await t.pumpAndSettle();
      final dynamic owner = t.state(find.byType(Overview));
      final book = owner.book as LedgerBook;
      final n = book.records.length;
      await hitKey(t, 'tab-1');
      expect(owner.tab, 1);
      await hitKey(t, 'tab-2');
      // The microphone is available before typing an amount.
      await t.enterText(find.byKey(const Key('entry-note')), '午休出门');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      await hitKey(t, 'entry-voice');
      expect(find.text('多笔账单请分开说'), findsOneWidget);
      await t.tap(find.text('知道了'));
      await t.pumpAndSettle();
      expect(owner.tab, 0);
      expect(find.byKey(const Key('key-完成')), findsNothing);
      expect(book.records, hasLength(n));
      expect(book.draft?['note'], '午休出门');
    },
  );

  testWidgets('voice shopping keeps an edited note when repeating the price', (
    t,
  ) async {
    final b = await startVoice(t, ['京东177块6毛3买了巧克力', '京东178块5毛2买了饼干']);
    final count = b.records.length;
    final note = find.byKey(const Key('entry-note'));
    expect(find.text('巧克力'), findsOneWidget);
    await t.enterText(note, '送朋友的');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    await hitKey(t, 'entry-voice');
    expect(b.records, hasLength(count));
    await hitKey(t, 'key-完成');
    expect(b.records, hasLength(count + 1));
    final saved = b.records.values.last;
    expect(saved.title, '京东');
    expect(saved.raw, 17852);
    expect(saved.note, '送朋友的');
  });

  testWidgets('clearing a suggested note is a manual edit, even on a retry', (
    t,
  ) async {
    final b = await startVoice(t, ['京东买了巧克力十二块', '京东买了牛奶十八块']);
    await t.enterText(find.byKey(const Key('entry-note')), '');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    await hitKey(t, 'entry-voice');
    await hitKey(t, 'key-完成');
    expect((b.records.values.last.raw, b.records.values.last.note), (1800, ''));
  });

  testWidgets('an uncertain retry leaves the existing draft untouched', (
    t,
  ) async {
    final b = await startVoice(t, ['京东买了巧克力十二块', '早餐十块地铁六块']);
    final count = b.records.length;
    await hitKey(t, 'entry-voice');
    expect(find.text('多笔账单请分开说'), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(b.records, hasLength(count));
    await hitKey(t, 'key-完成');
    final saved = b.records.values.last;
    expect((saved.title, saved.note, saved.raw), ('京东', '巧克力', 1200));
  });

  testWidgets('mixed income and expenses offer neither a price nor a batch', (
    t,
  ) async {
    final b = await startVoice(t, ['兼职收入300元，晚上打车20元']);
    final count = b.records.length;
    expect(find.text('多笔账单请分开说'), findsOneWidget);
    expect(find.byKey(const Key('intake-price-2000')), findsNothing);
    expect(find.byKey(const Key('receipt-select-ready')), findsNothing);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(b.records, hasLength(count));
  });

  testWidgets(
    'retry replaces draft, keypad corrects it, double Done posts once',
    (t) async {
      final b = await startVoice(t, ['昨天咖啡九十九元', '今天地铁六块']);
      final count = b.records.length;
      await hitKey(t, 'entry-voice');
      expect(b.records, hasLength(count));
      // The sample day already has a 5 yuan metro ride at 08:21. Avoid
      // opening duplicate review when this test runs around that time.
      await hitKey(t, 'key-7');
      final done = find.byKey(const Key('key-完成'));
      await t.tap(done);
      await t.tap(done, warnIfMissed: false);
      await t.pumpAndSettle();
      expect(b.records, hasLength(count + 1));
      final saved = b.records.values.last;
      expect(saved.raw, 700);
      expect(saved.day, 0);
      expect(saved.title, '地铁');
    },
  );

  testWidgets('other speech warnings still allow correcting the text', (
    t,
  ) async {
    final b = await startVoice(t, ['早餐八块未支付']);
    expect(find.text('重说'), findsOneWidget);
    final count = b.records.length;
    await t.tap(find.text('改文字'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(EditableText).last, '昨天早餐八块五');
    await t.tap(find.text('填入草稿'));
    await t.pumpAndSettle();
    expect(b.records, hasLength(count));
    await hitKey(t, 'key-完成');
    expect(b.records, hasLength(count + 1));
    expect(b.records.values.last.raw, 850);
    expect(b.records.values.last.day, -1);
  });

  testWidgets('empty transcription and dismissed editor leave no posting', (
    t,
  ) async {
    final b = await startVoice(t, [null]);
    final n = b.records.length;
    expect(find.text('重试'), findsOneWidget);
    await t.tap(find.byTooltip('取消').last);
    await t.pumpAndSettle();
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(b.records, hasLength(n));
  });

  test('payment OCR ignores order id and prioritizes actual charge', () {
    setBookDay(sampleDay);
    final d = IntakeDraft.paymentImage(
      b,
      '支付成功\n订单金额 ¥30.00\n优惠 ¥5.00\n实付\n￥ 25.00\n商家：瑞幸咖啡\n交易时间 2026年12月28日 17:58:03\n订单号 99978908',
    );
    expect(d.day, -1);
    expect(d.clock, '17:58');
    expect(d.title, '瑞幸咖啡');
    expect(d.amount, 2500);
    expect(b.records, isEmpty);
    expect(IntakeDraft.paymentImage(b, '支付成功\n-36.00').amount, 3600);
    for (final s in [
      '支付失败 ¥20.00',
      '支付成功 ¥20.00 ¥60.00',
      '退款 ¥60.00',
      '待付款 实付20元',
      '¥30.00',
      '支付成功 USD 30.00',
    ]) {
      expect(
        () => IntakeDraft.paymentImage(b, s),
        throwsFormatException,
        reason: s,
      );
    }
  });
}
