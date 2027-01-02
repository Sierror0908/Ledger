import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/main.dart' show Overview, device;
import 'package:ledger/services.dart' show Online;
import 'package:material_ui/material_ui.dart' hide Flow;

import 'bills_test.dart' show by, hit, pop;
import 'overview_test.dart' show boot;
import 'setup_checklist_test.dart' show mount;

Future<void> _open(WidgetTester t, String command) async {
  await hit(t, by('dock-search'));
  await t.enterText(by('global-query'), command);
  await t.pumpAndSettle();
  await hit(t, by('action-$command'));
}

Semantics _switch(WidgetTester t, String key) => t.widget<Semantics>(
  find.descendant(of: by(key), matching: find.byType(Semantics)).first,
);

void main() {
  setUp(() => setBookDay(sampleDay));

  testWidgets('currency and coin feeds share one independent refresh switch', (
    t,
  ) async {
    final prefs = <String, dynamic>{'summaryFirst': true};
    await mount(t, LedgerBook.blank(), prefs, narrow: true);
    await _open(t, '联网');
    expect(find.text('图标与更新'), findsOneWidget);
    expect(find.text('本机资源'), findsOneWidget);
    expect(by('net-speech-pack'), findsOneWidget);
    expect(find.text('图标缓存'), findsOneWidget);
    expect(by('net-recommend').hitTestable(), findsOneWidget);
    expect(_switch(t, 'net-refresh').properties.enabled, isFalse);
    final fiat = t.getTopLeft(by('net-fiat'));
    final coins = t.getTopLeft(by('net-coins'));
    final refresh = t.getTopLeft(by('net-refresh'));
    expect({fiat.dx, coins.dx, refresh.dx}, hasLength(1));
    expect(coins.dy, greaterThan(fiat.dy));
    expect(refresh.dy, greaterThan(coins.dy));
    await hit(t, by('net-coins'));
    expect(_switch(t, 'net-fiat').properties.toggled, isFalse);
    expect(_switch(t, 'net-refresh').properties.enabled, isTrue);
    expect(prefs['ratesAuto'], true);
    await hit(t, by('net-refresh'));
    await hit(t, by('net-coins'));
    expect(_switch(t, 'net-refresh').properties.enabled, isFalse);
    await hit(t, by('net-fiat'));
    expect(_switch(t, 'net-refresh').properties.toggled, isFalse);
    expect(prefs['ratesAuto'], isFalse);
    expect(prefs[Online.chat.key], isNot(true));
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'the network settings shortcut applies only recommended features',
    (t) async {
      final prefs = <String, dynamic>{'summaryFirst': true};
      await mount(t, LedgerBook.blank(), prefs);
      await _open(t, '联网');
      await hit(t, by('net-recommend'));
      for (final key in [
        'autoBrand',
        'brandWifi',
        'updatesAuto',
        'ratesAuto',
        Online.icons.key,
        Online.fiat.key,
        Online.updates.key,
      ]) {
        expect(prefs[key], isTrue, reason: key);
      }
      for (final service in [Online.coins, Online.chat]) {
        expect(prefs[service.key], isNot(true));
      }
      expect(find.text('已应用推荐设置'), findsOneWidget);
      await hit(t, by('net-coins'));
      await hit(t, by('net-icons'));
      expect(find.text('使用推荐设置'), findsOneWidget);
      expect(by('net-recommend').hitTestable(), findsOneWidget);
      await hit(t, by('net-recommend'));
      expect(prefs[Online.icons.key], isTrue);
      expect(prefs[Online.coins.key], isTrue);
      expect(prefs[Online.chat.key], isNot(true));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'source consent, refresh and attribution stay separate from posted amounts',
    (t) async {
      final links = <String>[];
      final calls = <String>[];
      final messenger = t.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(device, (call) async {
        if (call.method == 'source') {
          links.add(call.arguments as String);
          return true;
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(device, null));
      await boot(
        t,
        classic: true,
        night: true,
        size: const Size(320, 656),
        scale: 1.4,
        transport: (uri, headers, body) async {
          calls.add(uri.host);
          return {
            'result': 'success',
            'base_code': 'CNY',
            'rates': {'CNY': 1, 'USD': 0.125, 'EUR': 0.1},
          };
        },
      );
      final dynamic host = t.state(find.byType(Overview));
      final book = host.book as LedgerBook;
      book.rates['EUR'] = const Quote(
        7300000,
        '2026-12-28',
        '手动',
        manual: true,
      );
      final entries = {for (final e in book.records.values) e.id: e.fen};
      await _open(t, '汇率与币价');
      expect(by('price-sources').hitTestable(), findsOneWidget);
      expect(by('price-refresh'), findsNothing);
      await hit(t, by('price-sources'));
      expect(by('quote-source-key'), findsOneWidget);
      expect(by('quote-refresh-fiat'), findsNothing);
      await hit(t, find.textContaining('Rates By Exchange Rate API'));
      await hit(t, find.textContaining('Data provided by CoinGecko'));
      expect(links, [
        'https://www.exchangerate-api.com/',
        'https://www.coingecko.com/en/api',
      ]);
      expect(calls, isEmpty);
      await hit(t, by('quote-source-fiat'));
      expect(find.textContaining('ExchangeRate-API'), findsOneWidget);
      await hit(t, find.text('取消'));
      expect(_switch(t, 'quote-source-fiat').properties.toggled, isFalse);
      await hit(t, by('quote-source-fiat'));
      await hit(t, find.text('允许'));
      expect(_switch(t, 'quote-source-fiat').properties.toggled, isTrue);
      expect(_switch(t, 'quote-source-coins').properties.toggled, isFalse);
      expect(by('quote-refresh-fiat'), findsOneWidget);
      expect(by('quote-refresh-coins'), findsNothing);
      expect(calls, isEmpty);
      await pop(t);
      await hit(t, by('price-refresh'));
      expect(calls, ['open.er-api.com']);
      expect(book.rate('USD'), 8000000);
      expect(book.rate('EUR'), 7300000);
      expect({for (final e in book.records.values) e.id: e.fen}, entries);
      await hit(t, by('price-sources'));
      await hit(t, by('quote-source-fiat'));
      await pop(t);
      expect(by('price-refresh'), findsNothing);
      expect(find.textContaining('Rates By Exchange Rate API'), findsOneWidget);
      expect(book.rate('USD'), 8000000);
      expect(calls, hasLength(1));
      expect(t.takeException(), isNull);
    },
  );
}
