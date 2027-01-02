import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';

void main() {
  final book = LedgerBook.blank()
    ..accounts.addAll([
      Account('wx', '微信钱包', 50000),
      Account('salary', '工资卡', 80000),
    ]);
  IntakeDraft review(String words) =>
      IntakeDraft.parse(book, words, review: true);

  test('exact prices survive mixed scripts, pauses and reordered fields', () {
    const digits = '零一二三四五六七八九';
    for (var cents = 0; cents < 100; cents++) {
      final j = cents ~/ 10, f = cents % 10;
      for (final price in [
        '177块$j毛$f',
        '177元$j角$f分',
        '一百七十七块${digits[j]}毛${digits[f]}',
        '177.$j$f元',
        if (j == 0) '177块$f分',
        if (f == 0) '177块$j',
      ]) {
        final d = review('京东$price买了巧克力');
        expect(
          (d.amount, d.income, d.title, d.category?.id, d.note),
          (17700 + cents, false, '京东', 'market', '巧克力'),
          reason: price,
        );
        expect(d.candidates, isEmpty);
      }
    }
  });

  // Separate prices from time, dimensions, model numbers and reference prices.
  test('settled expense in short everyday utterances', () {
    for (final (words, fen) in [
      ('昨儿早上七点一刻，豆浆三块半', 350),
      ('公交两块钱七毛钱六分', 276),
      ('杂货一百零八元，零七分', 10807),
      ('修车花了1百2十3元4角5分', 12345),
      ('花了二百3十块钱买菜', 23000),
      ('刚刚在超市买了三斤半梨，合计十三块五', 1350),
      ('喝了一罐330毫升可乐，花了三元八角', 380),
      ('坐公交四站，付了两块钱', 200),
      ('两箱牛奶花了八十九元九角九分', 8999),
      ('买了四块肥皂花了十三块五', 1350),
      ('买了辆小米SU7车模，一共89块', 8900),
      ('淘宝买了iPhone 15 Pro的壳，实付27元', 2700),
      ('尾号9527的卡扣了26.80元', 2680),
      ('在超市花了39块，不对，应该是四十九块八', 4980),
      ('打车不是二十一，是二十七块六毛', 2760),
      ('饭钱一百八十，优惠了十块，最后付了一百七十', 17000),
      ('原价99打八折，实付79元2角', 7920),
      ('买鞋实付七十七元六角，省了二十二元四角', 7760),
      ('收到了包裹，另付邮费十五元', 1500),
      ('工资卡扣了二百元电费', 20000),
      ('昨天收到快递，运费12元', 1200),
      ('我给同事发了个红包28块8', 2880),
      ('Paid 17.50 yuan for coffee yesterday', 1750),
      ('买三斤苹果每斤六块，一共花了十八元', 1800),
      ('早餐和午餐各十元，合计20元', 2000),
      ('奶茶第二杯半价，实付十八元', 1800),
      ('一张抵扣券，最后付了九块六', 960),
      ('两杯咖啡，单价15，合计支付30元', 3000),
    ]) {
      final d = review(words);
      expect((d.amount, d.income), (fen, false), reason: words);
      expect(d.candidates, isEmpty, reason: words);
      expect(d.transcript, words);
    }
    expect(review('昨儿早上七点一刻，豆浆三块半').day, -1);
    expect(review('Paid 17.50 yuan for coffee yesterday').day, -1);
    expect(review('工资卡扣了二百元电费').account, 'salary');
    final phone = review('从工资卡扣了39块话费');
    expect((phone.category?.id, phone.income), ('phone', false));
    final noCards = LedgerBook.blank();
    expect(IntakeDraft.parse(noCards, '工资卡扣了58块话费').account, '');
  });

  test('a merchant is not a product and an empty item has no note', () {
    expect(review('今早八点买了两杯瑞幸花了十九块八').note, isEmpty);
    expect(review('买了杯Starbucks拿铁三十二块五').note, '拿铁');
    expect(review('淘宝买了个iPhone 16手机壳，29块9').note, '手机壳');
    expect(review('在京东买了三块巧克力，花了177块6毛3').note, '巧克力');
    expect(review('买了个肯德基的外卖花了52元').note, '外卖');
  });

  test('remembered names keep their custom category and direction', () {
    final custom = LedgerBook.blank()
      ..setMerchantRule('Fruit Shop', 'daily')
      ..rememberMerchant('本月工资', book.category('pay')!);
    final shop = IntakeDraft.parse(custom, '在Fruit Shop买了梨，十四块');
    expect(
      (shop.title, shop.category?.id, shop.note),
      ('Fruit Shop', 'daily', '梨'),
    );
    final income = IntakeDraft.parse(custom, '本月工资3600元');
    expect(income.income, isTrue);
    expect(income.amount, 360000);
  });

  test('incoming money is different from receiving an object', () {
    for (final (words, fen) in [
      ('稿费进账一百六十八元', 16800),
      ('今天收到朋友的红包六十六块六', 6660),
      ('工资到账一万零三百元', 1030000),
      ('兼职挣了三百元', 30000),
      ('工资卡到账一千元', 100000),
      ('Received salary 3500 yuan', 350000),
    ]) {
      final d = review(words);
      expect((d.amount, d.income), (fen, true), reason: words);
    }
  });

  test('never choose an unpaid, uncertain, foreign or competing price', () {
    for (final words in [
      '买了三块巧克力',
      '牛奶两箱',
      '奶茶12 19',
      '安卓手机壳，适配小米14',
      '订单编号443399',
      '银行卡尾号8899',
      '今天快递单号7890123',
      '支付32元失败',
      '支付二十五块没有成功',
      '扣款四十块没能成功',
      '刷卡32元没有扣成功',
      '咖啡十二块，没付成',
      '饭钱66元还没给',
      '信用卡付88元，交易被拒绝',
      '订阅会员45元支付未完成',
      '同事已经把五十的饭钱退给我了',
      '老板把午饭二十元退还了',
      '饭钱三十块已经给我退了',
      '这单退钱给我一百块',
      '昨天六十块已经原路返还',
      '地铁八块打车二十七一共花了三十五',
      '地铁八块打车二十七合计三十五',
      '我交了水费50块又收到了快递运费12块',
      '晚饭分两笔一共八十元',
      '我要买的耳机一百五十块',
      '昨天收入和支出一共60元',
      '两块多钱',
      '外卖二十块左右',
      '打车十五六块钱',
      '交通费30到40元',
      '地铁不到5元',
      '餐费为负三十元',
      '晚餐-23元',
      '这单还没有付款，89元',
      '原价35，没花钱',
      '买东西实付0元，减免了58元',
      '准备花500元买个耳机',
      '那个我没买，价格38块',
      '餐券优惠八元',
      '早餐十几块',
      '打车大概33块',
      '十点半打车',
      '咖啡6.995元',
      '午餐实付35元，地铁4块',
      '咖啡十五，午饭实付三十',
      '早饭10块午餐10块',
      '外卖实付32元，打车实付16元',
      '地铁六块，午饭十元，不对，是二十元',
      '发工资3000元，买书花了55元',
      '充值失败99元，余额20元',
      '退回18元',
      '信用卡还了两千',
      '昨天还给朋友二百块钱',
      '从招商银行转到微信200块',
      '从支付宝提现了五十',
      '同事借给我三百块钱',
      '朋友还我两百元',
      '银行卡还剩1000元',
      '余额还有八十二块五毛',
      '还差两百块才能买',
      '抢到了五十块满减券',
      '领到五元抵扣券',
      '买三斤苹果每斤六块',
      '昨天早饭和午饭各十元',
      '第二杯半价，单价十五元',
      '咖啡十八块第二杯半价',
      '转给同事300元',
      'Coffee 7 dollars',
      'USD 12.50 for lunch',
      'Payment failed 88 yuan',
    ]) {
      expect(
        () => IntakeDraft.parse(book, words),
        throwsFormatException,
        reason: words,
      );
      try {
        final d = review(words);
        expect(d.incomplete, isTrue, reason: words);
        expect(d.transcript, words);
      } on FormatException {
        // Unsupported actions open the existing retry / edit dialog.
      }
    }
    expect(book.records, isEmpty);
  });
}
