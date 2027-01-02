// flutter test --no-pub --dart-define=LEDGER_REVIEW_FONT=C:/Windows/Fonts/msyh.ttc tool/voice_review.dart
// Exercise the real hold/release path using only synthetic transcripts.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/main.dart' show Ledger, Overview, device;
import 'package:material_ui/material_ui.dart' hide Flow;

import '../test/overview_test.dart' show boot;
import 'layout_review.dart' show loadReviewFonts, inspectReview;

void main() {
  const english = bool.fromEnvironment('LEDGER_REVIEW_ENGLISH');
  const hidden = bool.fromEnvironment('LEDGER_REVIEW_HIDDEN');
  setUp(() => setBookDay(sampleDay));
  for (final (profile, size, scale, dark) in [
    ('light', const Size(1280 / 3.25, 2772 / 3.25), 1.0, false),
    ('dark', const Size(1280 / 3.25, 2772 / 3.25), 1.0, true),
    ('narrow', const Size(320, 660), 1.5, true),
  ]) {
    for (final (name, words) in [
      ('01-purchase', '京东177块6毛3买了巧克力'),
      ('02-correction', '昨儿午餐十八块，不对，是二十八块五'),
      ('03-separate', '早餐八块五，地铁六元'),
      ('04-unpaid', '订单尾号6688，79元还没付款'),
    ]) {
      testWidgets('voice $profile $name', (t) async {
        await loadReviewFonts(t);
        final shadows = debugDisableShadows;
        debugDisableShadows = false;
        final reply = Completer<String>();
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(
          device,
          (call) async => call.method == 'holdDictation' ? reply.future : null,
        );
        addTearDown(() {
          debugDisableShadows = shadows;
          messenger.setMockMethodCallHandler(device, null);
        });
        await boot(t, size: size, scale: scale, night: dark, classic: true);
        final dynamic owner = t.state(find.byType(Overview));
        if (english) {
          final dynamic app = t.state(find.byType(Ledger));
          app.chooseLocale('en');
        }
        if (hidden) owner.change(() => owner.hidden = true);
        await t.pumpAndSettle();
        final book = owner.book as LedgerBook;
        final before = book.records.length;
        final hold = await t.startGesture(
          t.getCenter(find.byKey(const Key('tab-2'))),
        );
        await t.pump(const Duration(milliseconds: 400));
        await t.pump();
        await hold.up();
        reply.complete(words);
        await t.pumpAndSettle();
        await inspectReview(t, 'voice/$profile/$name');
        expect(book.records, hasLength(before));
      });
    }
  }
}
