import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/main.dart' show Overview, device;
import 'package:ledger/storage.dart';
import 'package:material_ui/material_ui.dart' hide Flow;

import 'bills_test.dart' show by, hit, pop;
import 'setup_checklist_test.dart' show mount, onlyPending;

const _confirmed = 'setup.confirmed.widgets';

class _MemoryLibrary extends Library {
  _MemoryLibrary() : super(Directory('.')) {
    demo = false;
    personal = LedgerBook.blank();
    preferences = onlyPending({});
  }

  int confirmations = 0;

  @override
  Future<bool> save({bool prefsOnly = false}) async {
    if (prefsOnly && preferences[_confirmed] == true) confirmations++;
    return true;
  }
}

Future<void> _gallery(WidgetTester t) async {
  await hit(t, by('dock-search'));
  await t.enterText(by('global-query'), '桌面组件');
  await t.pumpAndSettle();
  await hit(t, by('action-桌面组件'));
}

void main() {
  late Json host;
  late int reads;
  late bool accepted;

  setUp(() {
    setBookDay(DateTime.now());
    reads = 0;
    accepted = true;
    host = {'supported': true};
    final channel =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    channel.setMockMethodCallHandler(device, (call) async {
      if (call.method == 'widgetState') {
        reads++;
        return host;
      }
      if (call.method == 'pinWidget') return accepted;
      return null;
    });
    addTearDown(() {
      channel.setMockMethodCallHandler(device, null);
      setBookDay(sampleDay);
    });
  });

  testWidgets(
    'widget sync no longer polls the launcher or mutates setup on startup',
    (t) async {
      host = {'supported': false, 'quick': 1};
      final lib = _MemoryLibrary();
      await mount(t, lib.book, lib.preferences, library: lib);
      expect(lib.preferences[_confirmed], isNull);
      expect(lib.preferences.containsKey('widget.show.personal'), isFalse);
      expect(by('setup-list'), findsNothing);
      final dynamic owner = t.state(find.byType(Overview));
      owner.syncPlatform();
      owner.syncPlatform(afterSave: true);
      await t.pumpAndSettle();
      expect(reads, 0);
      expect(lib.confirmations, 0);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'unsupported counts and rejected or unconfirmed requests stay pending',
    (t) async {
      host.addAll({
        'today': 0,
        'month': -1,
        'budget': true,
        'quick': '1',
        'other': 5,
      });
      final lib = _MemoryLibrary();
      await mount(t, lib.book, lib.preferences, library: lib);
      final dynamic owner = t.state(find.byType(Overview));
      owner.syncPlatform();
      await t.pumpAndSettle();
      expect(reads, 0);
      expect(by('setup-list'), findsNothing);
      await _gallery(t);
      expect(reads, 1);
      expect(find.textContaining('已添加'), findsNothing);
      accepted = false;
      await hit(t, by('pin-today'));
      expect(lib.preferences[_confirmed], isNull);
      accepted = true;
      await hit(t, by('pin-today'));
      expect(lib.preferences[_confirmed], isNull);
      await t.pump(const Duration(milliseconds: 2100));
      await t.pumpAndSettle();
      expect(lib.preferences[_confirmed], isNull);
      await hit(t, by('pin-today'));
      host['today'] = 1;
      await t.pump(const Duration(milliseconds: 2100));
      await t.pumpAndSettle();
      expect(lib.preferences[_confirmed], isNull);
      expect(lib.preferences.containsKey('widget.show.personal'), isFalse);
      expect(lib.confirmations, 0);
      expect(find.text('已添加 1'), findsOneWidget);
      await pop(t);
      expect(by('setup-list'), findsNothing);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('a manual addition while away is detected on gallery resume', (
    t,
  ) async {
    final prefs = onlyPending({});
    host = {'supported': false};
    await mount(t, LedgerBook.blank(), prefs);
    await _gallery(t);
    expect(prefs[_confirmed], isNull);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    host['budget'] = 1;
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pumpAndSettle();
    expect(prefs[_confirmed], isNull);
    expect(reads, 2);
    expect(find.text('已添加 1'), findsOneWidget);
  });

  testWidgets('the sample gallery never completes personal setup', (t) async {
    final prefs = onlyPending({});
    host['month'] = 1;
    await mount(t, LedgerBook.showcase(), prefs);
    await _gallery(t);
    expect(find.text('已添加 1'), findsOneWidget);
    expect(reads, 1);
    expect(prefs[_confirmed], isNull);
    expect(prefs.containsKey('widget.show.personal'), isFalse);
  });
}
