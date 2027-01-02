import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/services.dart' show paymentCaptureEnabled;
import 'package:ledger/storage.dart';

import 'payment_harness.dart';
import 'studio_harness.dart' show id;

Future<void> _settings(WidgetTester t, String query) async {
  await tapPayment(t, id('dock-search'));
  await t.enterText(id('global-query'), query);
  await t.pumpAndSettle();
  await tapPayment(t, id('action-自动记账'));
}

void main() {
  setUp(() => setBookDay(sampleDay));
  test('new sources validate the shop and never trust a strict flag or a store account', () {
    final env = PaymentFixture();
    final b = env.ledger.book
      ..accounts.add(Account('a', '午餐卡', 3000))
      ..options.addAll({
        'payment.grant': '1' * 32,
        'payment.auto': true,
        'payment.notifications': true,
        'payment.union': true,
        'payment.union.account': 'a',
        'payment.shop': true,
        'payment.shop.account': 'a',
      });
    for (final source in ['union', 'shop']) {
      for (final app
          in source == 'union' ? [''] : PaymentReceipt.shoppingApps.keys) {
        final row = PaymentReceipt.read(
          env.row('a', source: source, app: app, page: false),
        )!;
        expect(row.strict, isFalse);
        expect(row.canPost(b), isFalse);
        expect(row.account(b), source == 'union' ? 'a' : '');
        final chosen = row.edited(name: '测试商家', fen: 2300).forAccount('a');
        expect(chosen.account(b), 'a');
        expect(chosen.platform, PaymentReceipt.shoppingApps[app] ?? '云闪付');
        expect(chosen.canPost(b), isFalse);
      }
    }
    for (final bad in [
      env.row('b', source: 'shop'),
      env.row('b', source: 'shop', app: 'unknown'),
      env.row('b', source: 'unknown'),
      env.row('b', source: 'wx', app: 'jd'),
      {...env.row('b', source: 'shop', app: 'jd'), 'outgoing': true},
    ]) {
      expect(PaymentReceipt.read(bad), isNull);
    }
    expect(b.balance('a'), 3000);
  });

  test('different wallets and stores may describe one payment with different names, accounts and orders', () {
    final env = PaymentFixture();
    for (final source in ['wx', 'ali', 'union']) {
      for (final shopFirst in [false, true]) {
        final b = LedgerBook.blank()
          ..accounts.addAll([
            Account('a', '饭卡', 3000),
            Account('b', '借记卡', 3000),
          ])
          ..options.addAll({'payment.$source.account': 'a'});
        final store = PaymentReceipt.read(
          env.row(
            'c',
            source: 'shop',
            app: 'waimai',
            name: '外卖商户',
            order: '3' * 32,
          ),
        )!.forAccount('b');
        final wallet = PaymentReceipt.read({
          ...env.row('f', source: source, order: '4' * 32),
          'time': store.time
              .add(const Duration(minutes: 8))
              .millisecondsSinceEpoch,
        })!;
        final (first, next) = shopFirst ? (store, wallet) : (wallet, store);
        expect(first.overlapsChannel(next), isTrue);
        final original = first.post(b);
        expect(next.match(b)?.entry, original);
        expect(next.processed(b), isFalse);
        expect(b.records, hasLength(1));
        expect(b.balance('a') + b.balance('b'), 4920);
      }
    }
  });

  test('correcting payment time, amount and account keeps both clocks after restart', () async {
    final dir = await Directory.systemTemp.createTemp('ledger-observed-');
    addTearDown(() => dir.delete(recursive: true));
    final first = Library(dir, clock: () => sampleDay);
    await first.open(target: false);
    final b = first.personal = LedgerBook.blank()
      ..accounts.addAll([Account('a', '零钱', 9000), Account('b', '银行卡', 9000)])
      ..options.addAll({
        'payment.grant': '1' * 32,
        'payment.ali': true,
        'payment.ali.account': 'a',
        'payment.notifications': true,
        'payment.auto': true,
      });
    final env = PaymentFixture();
    final at = sampleDay.add(const Duration(hours: 10));
    for (final (key, source, fen) in [
      ('a', 'shop', 1000),
      ('b', 'union', 2000),
      ('c', 'ali', 3000),
    ]) {
      final raw = PaymentReceipt.read({
        ...env.row(
          key,
          source: source,
          app: source == 'shop' ? 'jd' : '',
          fen: fen,
        ),
        'outgoing': source == 'ali',
      })!;
      final revised = raw
          .edited(name: raw.name, fen: fen, time: at)
          .edited(name: raw.name, fen: fen == 1000 ? fen : fen - 10)
          .forAccount('b');
      if (raw.outgoing) {
        revised.postTransfer(b, 'a', observedFen: raw.fen);
      } else {
        revised.post(b, observedFen: raw.fen);
      }
    }
    expect(b.records, hasLength(3));
    expect(b.records.values.every((e) => e.time == '10:00'), isTrue);
    expect(await first.save(), isTrue);
    final after = Library(dir, clock: () => sampleDay);
    await after.open(target: false);
    final saved = after.book;
    for (final fen in [1000, 2000, 3000]) {
      for (final hour in [10, 11, 12]) {
        final later = PaymentReceipt.read({
          ...env.row('e', source: 'ali', fen: fen, page: false),
          'time': sampleDay.add(Duration(hours: hour)).millisecondsSinceEpoch,
        })!;
        expect(later.processed(saved), isFalse);
        expect(later.canPost(saved), hour == 12, reason: '$fen at $hour');
        if (hour != 12) {
          expect(
            later.reviewReason(saved),
            contains(
              fen == 3000
                  ? '转出'
                  : fen == 1000 && hour == 10
                  ? '可能已记过'
                  : '同额付款',
            ),
          );
        }
      }
    }
    expect(saved.records, hasLength(3));
    expect(saved.balance('a'), 11990);
    expect(saved.balance('b'), 3020);
  });
  test(
    'local reopen preserves selections and late review without exporting them',
    () async {
      final dir = await Directory.systemTemp.createTemp('ledger-shop-review-');
      addTearDown(() => dir.delete(recursive: true));
      final first = Library(dir, clock: () => sampleDay);
      await first.open(target: false);
      final b = first.personal = LedgerBook.blank()
        ..accounts.add(Account('c', '午餐卡', 3000))
        ..options.addAll({
          'payment.grant': '1' * 32,
          'payment.shop': true,
          'payment.shopApps': ['jd', 'taobao'],
          'payment.union': true,
          'payment.union.account': 'c',
          'payment.wx': true,
          'payment.wx.account': 'c',
          'payment.notifications': true,
          'payment.auto': true,
        });
      final env = PaymentFixture();
      final shop = PaymentReceipt.read(
        env.row('d', source: 'shop', app: 'jd', order: '4' * 32),
      )!;
      final wx = PaymentReceipt.read(env.row('e', page: false))!;
      expect(wx.canPost(b), isTrue);
      shop.mark(b);
      expect(await first.save(), isTrue);
      final after = Library(dir, clock: () => sampleDay);
      await after.open(target: false);
      expect(after.book.options['payment.shopApps'], ['jd', 'taobao']);
      expect(after.book.options['payment.union.account'], 'c');
      expect(shop.processed(after.book), isTrue);
      expect(wx.processed(after.book), isFalse);
      expect(wx.canPost(after.book), isFalse);
      expect(
        PaymentReceipt.read(env.row('a', page: false, fen: 1081))!
            .canPost(after.book),
        isTrue,
      );
      expect(after.book.balance('c'), 3000);
      expect(jsonEncode(encodeBook(after.book)), isNot(contains('payment.')));
    },
  );

  if (!paymentCaptureEnabled) return;
  testWidgets(
    'a failed write cannot grant a new store and cannot prevent revocation',
    (t) async {
      final env = PaymentFixture();
      await env.start(t);
      await _settings(t, '京东');
      await tapPayment(t, id('payment-shops'));
      await tapPayment(t, id('notice-jd'));
      expect(env.settings['shopApps'], ['jd']);
      env.ledger.write = false;
      await tapPayment(t, id('notice-jd'));
      expect(env.settings['shopApps'], isEmpty);
      expect(env.settings['shop'], isFalse);
      await tapPayment(t, id('notice-taobao'));
      expect(env.settings['shopApps'], isEmpty);
      expect(env.settings['shop'], isFalse);
      expect(env.ledger.book.records, isEmpty);
    },
  );
  testWidgets(
    'only selected shops are granted, pause and resume do not widen scope',
    (t) async {
      final env = PaymentFixture();
      await env.start(t);
      await _settings(t, '淘宝闪购');
      expect(id('notice-jd'), findsNothing);
      await tapPayment(t, id('payment-shops'));
      expect(env.settings, isEmpty);
      for (final app in PaymentReceipt.shoppingApps.keys) {
        expect(id('notice-$app'), findsOneWidget);
      }
      await tapPayment(t, id('notice-jd'));
      expect(env.settings['shopApps'], ['jd']);
      expect(env.settings['shop'], isTrue);
      for (final key in [
        'union',
        'wx',
        'ali',
        'notifications',
        'screen',
        'pictures',
      ]) {
        expect(env.settings[key], isFalse);
      }
      final grant = env.settings['grant'];
      await tapPayment(t, id('notice-waimai'));
      expect(env.settings['grant'], isNot(grant));
      expect(env.settings['shopApps'], ['jd', 'waimai']);
      await tapPayment(t, id('notice-jd'));
      expect(env.settings['shopApps'], ['waimai']);
      await tapPayment(t, id('notice-shop'));
      expect(env.settings['shop'], isFalse);
      expect(env.settings['shopApps'], isEmpty);
      expect(env.ledger.book.options['payment.shopApps'], ['waimai']);
      await tapPayment(t, id('notice-shop'));
      expect(env.settings['shopApps'], ['waimai']);
      await tapPayment(t, id('notice-waimai'));
      expect(env.settings['shop'], isFalse);
      expect(env.settings['shopApps'], isEmpty);
      expect(env.ledger.book.records, isEmpty);
    },
  );
  testWidgets(
    'UnionPay uses the chosen account only after review, without enabling images or automatic posting',
    (t) async {
      final env = PaymentFixture()..screen = true;
      env.ledger.book.accounts.add(Account('c', '饭卡', 9000));
      await env.start(t);
      await _settings(t, '云闪付');
      await tapPayment(t, id('notice-union'));
      expect(env.settings['union'], isTrue);
      expect(env.settings['screen'], isFalse);
      await tapPayment(t, id('payment-account-union'));
      await tapPayment(t, find.text('饭卡').last);
      expect(env.ledger.book.options['payment.union.account'], 'c');
      await tapPayment(t, id('payment.screen'));
      await tapPayment(t, find.text('同意并开启'));
      expect(env.settings['screen'], isTrue);
      expect(id('payment-auto'), findsNothing);
      expect(id('payment-pictures'), findsNothing);
      env.queue.add({
        ...env.row('f', source: 'union'),
        'grant': env.settings['grant'],
      });
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      await _settings(t, '云闪付');
      expect(env.ledger.book.records, isEmpty);
      await tapPayment(t, id('payment-inbox'));
      await tapPayment(t, id('confirm-${'f' * 32}'));
      expect(env.ledger.book.records, hasLength(1));
      expect(env.ledger.book.balance('c'), 7920);
    },
  );
  testWidgets(
    'an enabled wallet and a store receipt stay pending until review, choosing same leaves one debit',
    (t) async {
      final env = PaymentFixture()..screen = true;
      env.ledger.book.options.addAll({
        'payment.shop': true,
        'payment.shopApps': ['jd'],
      });
      env.queue.addAll([
        env.row('a', order: '1' * 32),
        env.row('b', source: 'shop', app: 'jd', name: '商贸平台', order: '2' * 32),
      ]);
      await env.start(t, configured: true);
      expect(env.ledger.book.records, isEmpty);
      await tapPayment(t, id('home-payments'));
      expect(find.textContaining('其他来源也有同额付款'), findsWidgets);
      await tapPayment(t, id('confirm-${'a' * 32}'));
      expect(env.ledger.book.balance('c'), 7920);
      expect(find.textContaining('可能已记过'), findsOneWidget);
      await tapPayment(t, id('confirm-${'b' * 32}'));
      expect(find.text('这笔记过吗？'), findsOneWidget);
      await tapPayment(t, find.text('同一笔'));
      expect(env.queue, isEmpty);
      expect(env.ledger.book.records, hasLength(1));
      expect(env.ledger.book.balance('c'), 7920);
    },
  );
}
