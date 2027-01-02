import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/main.dart' show device;
import 'package:material_ui/material_ui.dart' hide Flow;

import 'bills_test.dart' show by, hit, pop;
import 'setup_checklist_test.dart' show mount, onlyPending;

Future<void> _openSettings(WidgetTester t) async {
  await hit(t, by('dock-search'));
  await t.enterText(by('global-query'), '全部设置');
  await t.pumpAndSettle();
  await hit(t, by('action-全部设置'));
}

Finder _chevronIn(String key) =>
    find.descendant(of: by(key), matching: find.byType(AnimatedRotation));

Finder _foldOf(String headerKey) => find.descendant(
  of: find.ancestor(of: by(headerKey), matching: find.byType(Column)).first,
  matching: find.byType(TweenAnimationBuilder<double>),
);

Finder _styleFrame(String label) => find.descendant(
  of: find
      .ancestor(of: find.text(label).last, matching: find.byType(Column))
      .first,
  matching: find.byType(AnimatedContainer),
);

double _segmentOffset(WidgetTester t, String key) => t
    .widget<Transform>(
      find.descendant(of: by(key), matching: find.byType(Transform)),
    )
    .transform
    .getTranslation()
    .x;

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

  testWidgets(
    'system reduced motion snaps disclosure, segments and style choices',
    (t) async {
      t.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      final prefs = onlyPending({'budget', 'accounts'});
      await mount(t, LedgerBook.blank(), prefs);

      await hit(t, by('setup-list'));
      final ledgerChevron = _chevronIn('setup-group-ledger');
      final ledgerFold = _foldOf('setup-group-ledger');
      expect(t.widget<AnimatedRotation>(ledgerChevron).duration, Duration.zero);
      expect(t.widget<AnimatedRotation>(ledgerChevron).curve, Curves.easeInOut);
      expect(
        t.widget<TweenAnimationBuilder<double>>(ledgerFold).duration,
        Duration.zero,
      );
      expect(
        t.widget<TweenAnimationBuilder<double>>(ledgerFold).curve,
        Curves.easeInOut,
      );

      await t.tap(by('setup-group-ledger'));
      await t.pump();
      expect(by('setup-budget'), findsNothing);
      expect(t.widget<AnimatedRotation>(ledgerChevron).turns, 0);

      await t.tap(by('setup-group-ledger'));
      await t.pump();
      expect(by('setup-budget').hitTestable(), findsOneWidget);
      expect(t.widget<AnimatedRotation>(ledgerChevron).turns, .25);
      await pop(t);

      await _openSettings(t);
      await hit(t, by('speech-settings'));
      final voiceChevron = _chevronIn('cleanup-voice');
      final receiptChevron = _chevronIn('receipt-settings');
      expect(t.widget<AnimatedRotation>(voiceChevron).duration, Duration.zero);
      expect(t.widget<AnimatedRotation>(voiceChevron).curve, Curves.easeInOut);
      expect(
        t.widget<AnimatedRotation>(receiptChevron).duration,
        Duration.zero,
      );
      expect(
        t
            .widget<TweenAnimationBuilder<double>>(_foldOf('cleanup-voice'))
            .duration,
        Duration.zero,
      );

      await t.tap(by('cleanup-voice'));
      await t.pump();
      expect(by('speech-basic').hitTestable(), findsOneWidget);
      expect(by('speech-online'), findsOneWidget);
      expect(by('speech-local'), findsNothing);
      expect(by('receipt-basic'), findsNothing);
      expect(t.widget<AnimatedRotation>(voiceChevron).turns, .5);
      final choiceSwitcher = find.descendant(
        of: by('speech-basic'),
        matching: find.byType(AnimatedSwitcher),
      );
      expect(
        t.widget<AnimatedSwitcher>(choiceSwitcher).duration,
        Duration.zero,
      );

      await t.tap(by('receipt-settings'));
      await t.pump();
      expect(by('speech-basic'), findsNothing);
      expect(by('receipt-basic').hitTestable(), findsOneWidget);
      expect(by('receipt-online'), findsOneWidget);
      expect(by('receipt-local'), findsNothing);
      expect(t.widget<AnimatedRotation>(voiceChevron).turns, 0);
      expect(t.widget<AnimatedRotation>(receiptChevron).turns, .5);
      await pop(t);

      await hit(t, by('budget-settings'));
      final segments = find.descendant(
        of: by('settings-budget-focus'),
        matching: find.byType(TweenAnimationBuilder<double>),
      );
      expect(
        t.widget<TweenAnimationBuilder<double>>(segments).duration,
        Duration.zero,
      );
      expect(
        t.widget<TweenAnimationBuilder<double>>(segments).curve,
        Curves.easeOutCubic,
      );
      final monthX = _segmentOffset(t, 'settings-budget-focus');
      expect(monthX, greaterThan(0));
      await t.tap(find.text('周预算'));
      await t.pump();
      expect(_segmentOffset(t, 'settings-budget-focus'), 0);
      await t.tap(find.text('月预算'));
      await t.pump();
      expect(_segmentOffset(t, 'settings-budget-focus'), closeTo(monthX, .01));
      await pop(t);

      await hit(t, by('appearance'));
      final darkChoice = t.widget<AnimatedContainer>(_styleFrame('深色'));
      expect(darkChoice.duration, Duration.zero);
      expect(darkChoice.curve, Curves.easeOutCubic);
      await t.tap(find.text('深色'));
      await t.pump();
      expect(prefs['theme'], 'dark');
      await pop(t);

      await hit(t, by('gesture-settings'));
      final toggles = find.byType(AnimatedAlign);
      expect(toggles, findsNWidgets(2));
      for (final toggle in t.widgetList<AnimatedAlign>(toggles)) {
        expect(toggle.duration, Duration.zero);
        expect(toggle.curve, Curves.easeOutCubic);
      }
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'app reduced motion disables control animations in preference screens',
    (t) async {
      final prefs = {
        ...onlyPending({'budget', 'accounts'}),
        'reduced': true,
      };
      await mount(t, LedgerBook.blank(), prefs);
      await _openSettings(t);

      final dateToggle = find.descendant(
        of: by('date-only-entries'),
        matching: find.byType(AnimatedAlign),
      );
      expect(t.widget<AnimatedAlign>(dateToggle).duration, Duration.zero);

      await hit(t, by('appearance'));
      expect(
        t.widget<AnimatedContainer>(_styleFrame('浅色')).duration,
        Duration.zero,
      );
      await hit(t, by('control-style'));
      expect(
        t.widget<AnimatedContainer>(_styleFrame('液态玻璃')).duration,
        Duration.zero,
      );
      await pop(t);
      await pop(t);

      await hit(t, by('setup-settings'));
      final snoozeScale = find.descendant(
        of: by('setup-snooze'),
        matching: find.byType(AnimatedScale),
      );
      expect(t.widget<AnimatedScale>(snoozeScale).duration, Duration.zero);
      final press = await t.startGesture(t.getCenter(by('setup-snooze')));
      await t.pump();
      expect(t.widget<AnimatedScale>(snoozeScale).scale, 1.0);
      await press.cancel();
      await t.pump();
      expect(
        t.widget<AnimatedRotation>(_chevronIn('setup-group-ledger')).duration,
        Duration.zero,
      );
      await pop(t);

      await hit(t, by('speech-settings'));
      await t.tap(by('cleanup-voice'));
      await t.pump();
      expect(by('speech-basic').hitTestable(), findsOneWidget);
      expect(
        t
            .widget<AnimatedSwitcher>(
              find.descendant(
                of: by('speech-basic'),
                matching: find.byType(AnimatedSwitcher),
              ),
            )
            .duration,
        Duration.zero,
      );
      await pop(t);

      await hit(t, by('gesture-settings'));
      for (final toggle in t.widgetList<AnimatedAlign>(
        find.byType(AnimatedAlign),
      )) {
        expect(toggle.duration, Duration.zero);
      }
      await hit(t, find.text('减弱动效'));
      expect(prefs['reduced'], isFalse);
      for (final toggle in t.widgetList<AnimatedAlign>(
        find.byType(AnimatedAlign),
      )) {
        expect(toggle.duration, const Duration(milliseconds: 195));
      }
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'normal control motion shares timing and rapid taps leave no residue',
    (t) async {
      final prefs = onlyPending({'budget', 'accounts'});
      await mount(t, LedgerBook.blank(), prefs);
      await _openSettings(t);

      final dateToggle = find.descendant(
        of: by('date-only-entries'),
        matching: find.byType(AnimatedAlign),
      );
      expect(
        t.widget<AnimatedAlign>(dateToggle).duration,
        const Duration(milliseconds: 195),
      );
      expect(t.widget<AnimatedAlign>(dateToggle).curve, Curves.easeOutCubic);

      await hit(t, by('appearance'));
      final themeFrame = t.widget<AnimatedContainer>(_styleFrame('深色'));
      expect(themeFrame.duration, const Duration(milliseconds: 150));
      expect(themeFrame.curve, Curves.easeOutCubic);
      await pop(t);

      await hit(t, by('budget-settings'));
      final segmentTween = t.widget<TweenAnimationBuilder<double>>(
        find.descendant(
          of: by('settings-budget-focus'),
          matching: find.byType(TweenAnimationBuilder<double>),
        ),
      );
      expect(segmentTween.duration, const Duration(milliseconds: 235));
      expect(segmentTween.curve, Curves.easeOutCubic);
      final monthX = _segmentOffset(t, 'settings-budget-focus');
      await t.tap(find.text('周预算'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 60));
      final midX = _segmentOffset(t, 'settings-budget-focus');
      expect(midX, greaterThan(0));
      expect(midX, lessThan(monthX));
      await t.tap(find.text('月预算'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 60));
      await t.tap(find.text('周预算'));
      await t.pumpAndSettle();
      expect(_segmentOffset(t, 'settings-budget-focus'), 0);
      await pop(t);

      await hit(t, by('setup-settings'));
      final ledgerChevron = _chevronIn('setup-group-ledger');
      final ledgerFold = _foldOf('setup-group-ledger');
      expect(
        t.widget<AnimatedRotation>(ledgerChevron).duration,
        const Duration(milliseconds: 205),
      );
      expect(t.widget<AnimatedRotation>(ledgerChevron).curve, Curves.easeInOut);
      expect(
        t.widget<TweenAnimationBuilder<double>>(ledgerFold).duration,
        const Duration(milliseconds: 205),
      );
      expect(
        t.widget<TweenAnimationBuilder<double>>(ledgerFold).curve,
        Curves.easeInOut,
      );

      await t.tap(by('setup-group-ledger'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      expect(by('setup-budget').hitTestable(), findsNothing);
      await t.tap(by('setup-group-ledger'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      await t.tap(by('setup-group-ledger'));
      await t.pumpAndSettle();
      expect(by('setup-budget'), findsNothing);
      expect(t.widget<AnimatedRotation>(ledgerChevron).turns, 0);

      await t.tap(by('setup-group-ledger'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      await t.tap(by('setup-group-ledger'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      await t.tap(by('setup-group-ledger'));
      await t.pumpAndSettle();
      expect(by('setup-budget').hitTestable(), findsOneWidget);
      expect(t.widget<AnimatedRotation>(ledgerChevron).turns, .25);
      await pop(t);

      await hit(t, by('speech-settings'));
      final voiceChevron = _chevronIn('cleanup-voice');
      final receiptChevron = _chevronIn('receipt-settings');
      expect(
        t.widget<AnimatedRotation>(voiceChevron).duration,
        const Duration(milliseconds: 205),
      );
      expect(t.widget<AnimatedRotation>(voiceChevron).curve, Curves.easeInOut);
      expect(
        t.widget<AnimatedRotation>(receiptChevron).duration,
        const Duration(milliseconds: 205),
      );
      expect(
        t.widget<AnimatedRotation>(receiptChevron).curve,
        Curves.easeInOut,
      );

      await t.tap(by('cleanup-voice'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 40));
      await t.tap(by('receipt-settings'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 40));
      await t.tap(by('cleanup-voice'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 40));
      await t.tap(by('receipt-settings'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 40));
      await t.tap(by('receipt-settings'));
      await t.pumpAndSettle();
      expect(by('speech-basic'), findsNothing);
      expect(by('receipt-basic'), findsNothing);
      expect(t.widget<AnimatedRotation>(voiceChevron).turns, 0);
      expect(t.widget<AnimatedRotation>(receiptChevron).turns, 0);

      await t.tap(by('cleanup-voice'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 40));
      await t.tap(by('receipt-settings'));
      await t.pumpAndSettle();
      expect(by('speech-basic'), findsNothing);
      expect(by('receipt-basic').hitTestable(), findsOneWidget);
      expect(t.widget<AnimatedRotation>(voiceChevron).turns, 0);
      expect(t.widget<AnimatedRotation>(receiptChevron).turns, .5);
      final receiptChoice = t.widget<AnimatedSwitcher>(
        find.descendant(
          of: by('receipt-basic'),
          matching: find.byType(AnimatedSwitcher),
        ),
      );
      expect(receiptChoice.duration, const Duration(milliseconds: 150));
      expect(receiptChoice.switchInCurve, Curves.easeOutCubic);
      expect(t.takeException(), isNull);
    },
  );
}
