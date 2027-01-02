// flutter test --no-pub --dart-define=LEDGER_REVIEW_REDMI=true
//   --dart-define=LEDGER_REVIEW_FONT=<local font> tool/notice_review.dart
// Add --dart-define=LEDGER_REVIEW_ENGLISH=true for English.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart' show LedgerBook, setBookDay;
import 'package:ledger/main.dart' show BillReminderDates, Ledger, device;
import 'package:ledger/storage.dart' show Library;
import 'package:material_ui/material_ui.dart';

import 'layout_review.dart' show inspectReview, loadReviewFonts, profiles;

class _NoticeLedger extends Library {
  _NoticeLedger() : super(Directory('.')) {
    demo = false;
    personal = LedgerBook.blank();
    preferences = {
      'bill.enabled': true,
      'setup.network.seen': true,
      if (const bool.fromEnvironment('LEDGER_REVIEW_ENGLISH')) 'language': 'en',
    };
  }

  @override
  Future<bool> save({bool prefsOnly = false}) async => true;
}

void main() {
  for (final (i, profile) in profiles.indexed) {
    if (i >= 2 && !const bool.fromEnvironment('LEDGER_REVIEW_ALL')) break;
    final (width, height, scale, dark) = profile;
    testWidgets('$i · bill reminders', (tester) async {
      final now = DateTime.now();
      setBookDay(now);
      final channels = tester.binding.defaultBinaryMessenger;
      var granted = true;
      channels.setMockMethodCallHandler(device, (call) async {
        if (call.method != 'reminders') return null;
        return {
          'granted': granted,
          'requestable': false,
          'restricted': !granted,
          if (granted) 'next': BillReminderDates.ordinal(now) + 1,
        };
      });
      final shadows = debugDisableShadows;
      debugDisableShadows = false;
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, height);
      tester.view.padding = const FakeViewPadding(top: 32, bottom: 18);
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      tester.platformDispatcher.platformBrightnessTestValue = dark
          ? Brightness.dark
          : Brightness.light;
      addTearDown(() {
        channels.setMockMethodCallHandler(device, null);
        debugDisableShadows = shadows;
        tester.view.reset();
        tester.platformDispatcher.clearAllTestValues();
      });
      await loadReviewFonts(tester);
      final lib = _NoticeLedger();
      await tester.pumpWidget(Ledger(library: lib));
      await tester.pumpAndSettle();

      Future<void> reveal(String name) async {
        final row = find.byKey(Key(name));
        if (row.hitTestable().evaluate().isEmpty) {
          await Scrollable.ensureVisible(tester.element(row), alignment: .5);
          await tester.pumpAndSettle();
        }
        expect(row.hitTestable(), findsOneWidget);
      }

      Future<void> tap(String name) async {
        await reveal(name);
        await tester.tap(find.byKey(Key(name)));
        await tester.pumpAndSettle();
      }

      Future<void> shot(String name) => inspectReview(tester, '$i/$name');
      await tap('dock-search');
      await tap('action-全部设置');
      await tap('reminder-settings');
      await shot('01-grouped');
      await tap('reminder-group');
      await shot('02-choice');
      await tap('reminder-group-true');
      await tap('reminder-posted');
      await tap('reminder-quiet');
      expect(lib.preferences['bill.individual'], isTrue);
      expect(lib.preferences['bill.posted'], isTrue);
      await shot('03-quiet');
      await tap('reminder-start');
      await shot('04-time');
      await tester
          .state<NavigatorState>(find.byType(Navigator).last)
          .maybePop();
      await tester.pumpAndSettle();
      await tap('reminder-end');
      await shot('04b-until');
      await tap('date-shortcut-0');
      await tap('date-confirm');
      await tap('reminder-start');
      await tap('date-shortcut-0');
      await tap('date-confirm');
      await shot('04c-all-day');
      granted = false;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      await reveal('reminder-master');
      await shot('05-restricted');
      await tap('reminder-master');
      expect(find.byKey(const Key('reminder-group')), findsNothing);
      await shot('06-disabled');
      await tester.pumpWidget(const SizedBox());
    });
  }
}
