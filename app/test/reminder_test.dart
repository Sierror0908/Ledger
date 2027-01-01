import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/main.dart' show BillReminderDates, Ledger, device;
import 'package:ledger/period.dart';
import 'package:ledger/storage.dart';
import 'package:material_ui/material_ui.dart' hide Flow;

import 'book_test.dart' show basic;
import 'overview_test.dart' show boot;
import 'posting_test.dart' show tap;

Entry bill(
  int day, {
  int lead = 0,
  Repeat cycle = Repeat.once,
  int limit = 0,
  bool remind = true,
  bool paused = false,
}) => Entry(
  day,
  '12:35',
  '测试账单',
  799,
  Kind.cloud,
  account: 'a',
  flow: Flow.planned,
  repeat: cycle,
  remind: remind,
  paused: paused,
  limit: limit,
  reminderLead: lead,
  note: '不会写入提醒元数据',
);

Set<int> days(LedgerBook book, {int from = 0}) {
  final result = BillReminderDates.collect(book, now: dateAt(from));
  final bytes = base64Decode(result.encoded);
  return {
    for (int i = 0; i < bytes.length * 8; i++)
      if ((bytes[i >> 3] & (1 << (i & 7))) != 0)
        dayOffset(BillReminderDates.civil(result.anchor + i)),
  };
}

class _ReminderLibrary extends Library {
  _ReminderLibrary() : super(Directory('.')) {
    sample = basic()..demo = true;
    personal = basic();
    demo = false;
  }
  bool saveOk = true;
  @override
  Future<bool> save({bool prefsOnly = false}) async => saveOk;
}

void main() {
  setUp(() => setBookDay(sampleDay));
  tearDown(() => setBookDay(sampleDay));
  test(
    'notifications never alter a ledger; demo and muted plans stay quiet',
    () {
      final b = basic();
      b.add(bill(3, lead: 3));
      b.add(bill(4, lead: 3, paused: true));
      b.add(bill(5, lead: 3, remind: false));
      b.add(bill(-2));
      b.add(bill(2, lead: 3));
      final saved = Library.export(b), rev = b.revision;
      expect(days(b), {0});
      expect(Library.export(b), saved);
      expect(b.revision, rev);
      expect(b.records, isEmpty);
      b.demo = true;
      expect(days(b), isEmpty);
    },
  );

  test('aggregation retains other pending bills after confirmation, pause and skip', () {
    final b = basic();
    final a = b.add(bill(2, lead: 1));
    final c = b.add(bill(4, lead: 3, cycle: Repeat.weekly, limit: 3));
    expect(days(b), {1, 8, 15});
    final posted = b.confirm(c)!;
    expect(days(b), {1, 8, 15});
    final paused = b.replace(a, a.copy(paused: true));
    expect(days(b), {8, 15});
    b.pausedAuto.add(c.copy(day: 11).occurrenceKey);
    expect(days(b), {15});
    b.withdraw(posted);
    expect(days(b), {1, 15});
    b.replace(paused, a);
    final reopened = Library.preview(Library.export(b));
    expect(days(reopened), {1, 15});
    expect(days(reopened, from: 2), {15});
  });

  test('calendar-day leads handle February, leap years and a 31st anchor', () {
    setBookDay(DateTime(2028, 1, 25));
    final b = basic();
    b.add(bill(6, lead: 3, cycle: Repeat.monthly, limit: 4));
    expect(days(b).map((d) => stamp(dateAt(d))), [
      '2028-01-28',
      '2028-02-26',
      '2028-03-28',
      '2028-04-27',
    ]);
    expect(days(b, from: 35).map((d) => stamp(dateAt(d))), [
      '2028-03-28',
      '2028-04-27',
    ]);
  });

  test(
    'civil date encoding matches the posting engine across all repeat types',
    () {
      for (final start in [
        DateTime(1900, 1, 31),
        DateTime(1999, 11, 30),
        DateTime(2099, 12, 31),
        DateTime(2198, 12, 31),
      ]) {
        setBookDay(start);
        for (final freq in Repeat.values) {
          final b = basic();
          final plan = b.add(bill(0, cycle: freq, lead: 7, limit: 54));
          final skipped = freq.occurrence(0, 4);
          if (skipped <= lastDay) {
            b.pausedAuto.add(plan.copy(day: skipped).occurrenceKey);
          }
          final expected = b
              .occurrences(plan, 7, lastDay)
              .map((e) => e.day - 7)
              .toSet();
          expect(days(b), expected, reason: '$start $freq');
        }
      }
    },
  );

  test(
    'every N days observes leads, posting exceptions and the final occurrence',
    () {
      for (final n in [1, 2, 9, 30, 57, 365, 9999]) {
        final b = basic();
        final p = b.add(
          bill(1, cycle: Repeat.daily, lead: 3, limit: 9).copy(everyDays: n),
        );
        b.pausedAuto.add(p.copy(day: p.occurrenceDay(3)).occurrenceKey);
        final candidate = p.occurrenceDay(4);
        if (candidate <= lastDay) {
          final due = b.occurrences(p, candidate, candidate).single;
          expect(b.confirm(due), isNotNull);
        }
        final expected = b
            .occurrences(p, 3, lastDay)
            .map((e) => e.day - 3)
            .toSet();
        expect(days(b), expected, reason: 'every $n days');
        expect(days(b, from: 9), expected.where((day) => day >= 9).toSet());
      }
    },
  );

  test('a settled instalment ends its projected reminder tail', () {
    final b = basic(100000);
    final cash = b.card('a')!;
    final account = b.openObligation(
      name: '合约',
      type: AccountType.installment,
      raw: 15000,
      unit: 'CNY',
    );
    final p = b.arrange(account, cash, start: 10, periods: 5, remind: true);
    expect(days(b).length, 5);
    b.settle(account, cash, 15000, due: b.nextDue(p)!);
    expect(days(b), isEmpty);
  });

  test(
    'long schedules fit within one compact payload, even across year 2100',
    () {
      setBookDay(DateTime(1900));
      final b = basic();
      b.add(bill(0, cycle: Repeat.daily));
      final projection = BillReminderDates.collect(b, now: today);
      expect(projection.encoded.length, lessThan(20000));
      expect(projection.anchor, -25567);
      final dates = days(b);
      expect(dates.length, lastDay + 1);
      expect(dates.last, lastDay);
      expect(projection.encoded, isNot(contains('测试账单')));
    },
  );

  testWidgets(
    'permission is requested deliberately, test alone never arms demo dates',
    (t) async {
      var granted = false;
      final operations = <String>[];
      final configurations = <Map<dynamic, dynamic>>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(device, (call) async {
        if (call.method != 'reminders') return null;
        final args = call.arguments as Map<dynamic, dynamic>;
        final op = args['operation'] as String;
        operations.add(op);
        if (op == 'sync') configurations.add(args);
        if (op == 'request') granted = true;
        return {
          'granted': granted,
          'requestable': !granted,
          'sent': op == 'test' && granted,
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(device, null));
      await boot(t, size: const Size(360, 740));
      await tap(t, Icons.tune_rounded);
      await tap(t, '账单提醒');
      expect(operations, isNot(contains('request')));
      expect(find.text('09:00'), findsOneWidget);
      expect(find.text('提前 1 天'), findsOneWidget);
      await tap(t, const Key('reminder-default'));
      await tap(t, '提前 3 天');
      expect(find.text('提前 3 天'), findsOneWidget);
      await tap(t, const Key('reminder-time'));
      await t.drag(
        find.byType(ListWheelScrollView).first,
        const Offset(0, -49),
      );
      await t.pumpAndSettle();
      await tap(t, const Key('reminder-time-save'));
      expect(configurations.last['minute'], isNot(540));
      expect(operations, isNot(contains('request')));
      final button = find.byKey(const Key('reminder-test'));
      await t.ensureVisible(button);
      await t.pumpAndSettle();
      await tap(t, const Key('reminder-test'));
      expect(operations.where((e) => e == 'request' || e == 'test'), [
        'request',
        'test',
      ]);
      expect(find.text('测试通知已发出'), findsOneWidget);
      expect(
        configurations.every((v) => v['enabled'] == false && v['days'] == ''),
        isTrue,
      );
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'a denied test never posts or requests again without explicit action',
    (t) async {
      final operations = <String>[];
      var asked = false;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(device, (call) async {
        if (call.method != 'reminders') return null;
        final args = call.arguments as Map<dynamic, dynamic>;
        final op = args['operation'] as String;
        operations.add(op);
        if (op == 'request') asked = true;
        if (op == 'sync') {
          expect(args['enabled'], isFalse);
          expect(args['days'], isEmpty);
        }
        return {
          'granted': false,
          'requestable': !asked,
          'opened': op == 'permissions',
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(device, null));
      await boot(t, size: const Size(320, 674), night: true, scale: 1.42);
      await tap(t, Icons.tune_rounded);
      await tap(t, '账单提醒');
      Future<void> act(String id) async {
        final target = Key('reminder-$id');
        await t.ensureVisible(find.byKey(target));
        await t.pumpAndSettle();
        await tap(t, target);
      }

      await act('test');
      expect(find.text('通知未开启，可在系统设置中允许'), findsOneWidget);
      await act('refresh');
      await act('test');
      await act('access');
      expect(operations.where((e) => e != 'sync'), ['request', 'permissions']);
      expect(t.takeException(), isNull);
    },
  );

  test(
    'individual targets share the aggregate dates and expose no bill data',
    () {
      final b = basic();
      final first = b.add(bill(1, lead: 1, cycle: Repeat.daily));
      final second = b.add(bill(7, lead: 7, cycle: Repeat.monthly, limit: 8));
      final grouped = BillReminderDates.collect(b, now: today);
      final split = BillReminderDates.collect(b, now: today, individual: true);
      expect(grouped.targets, isEmpty);
      expect(split.encoded, grouped.encoded);
      expect(split.targets, hasLength(2));
      final decoded = <int, List<int>>{};
      for (final target in split.targets) {
        final parts = target.split('|');
        expect(parts, hasLength(3));
        expect(parts.first, matches(RegExp(r'^[a-f0-9]{32}$')));
        decoded[int.parse(parts[1])] = zlib.decode(base64Decode(parts.last));
      }
      for (final p in [first, second]) {
        final bytes = decoded[p.reminderLead]!;
        expect([
          for (var i = 0; i < bytes.length * 8; i++)
            if (bytes[i >> 3] & (1 << (i & 7)) != 0) i + p.reminderLead,
        ], b.occurrences(p, 0, lastDay).map((e) => e.day).toList());
        expect(bytes.first & 1, 1);
      }
      b.confirm(second);
      final refreshed = BillReminderDates.collect(
        b,
        now: today,
        individual: true,
      );
      final changed = refreshed.targets.singleWhere(
        (s) => s.split('|')[1] == '7',
      );
      expect(zlib.decode(base64Decode(changed.split('|').last)).first & 1, 0);
      expect(refreshed.encoded, grouped.encoded);
      b.demo = true;
      expect(
        BillReminderDates.collect(b, now: today, individual: true).targets,
        isEmpty,
      );
    },
  );

  test(
    'an automatic backup fault does not repost after a real disk restart',
    () async {
      final folder = await Directory.systemTemp.createTemp(
        'ledger-bill-reminder-',
      );
      addTearDown(() => folder.delete(recursive: true));
      final lib = Library(folder, clock: () => sampleDay);
      await lib.open(now: sampleDay, target: false);
      lib.preferences.addAll({
        'backup': true,
        'bill.enabled': true,
        'bill.posted': true,
      });
      final b = lib.book..accounts.add(Account('a', 'A', 20000));
      b.options['postDue'] = true;
      final plan = b.add(bill(-1).copy(auto: true));
      final blocked = await Directory(
        '${folder.path}/auto-${stamp(sampleDay)}.next.json',
      ).create();
      final batch = <Entry>[];
      expect(b.postDue(start: -1, clock: sampleDay, onPost: batch.add), 1);
      expect(await lib.save(), isFalse);
      expect(lib.failedStage, WriteStage.backup);
      expect(batch.single.occurrence, plan.occurrenceKey);
      await blocked.delete();
      final cold = Library(folder, clock: () => sampleDay);
      await cold.open(now: sampleDay);
      expect(cold.preferences['bill.posted'], isTrue);
      expect(
        cold.book.postDue(start: -1, clock: sampleDay, onPost: batch.add),
        0,
      );
      expect(cold.book.records.values.single.id, batch.single.id);
      expect(cold.book.balance('a'), 19201);
      expect(await cold.save(), isTrue);
    },
  );

  test('travel projection covers westbound date changes and leap cutoffs', () {
    final date = DateTime(2028, 3, 1);
    setBookDay(date);
    final b = basic();
    b.add(bill(-1));
    b.add(bill(7, lead: 7));
    final projection = BillReminderDates.collect(
      b,
      now: BillReminderDates.projectionStart(date),
    );
    expect(stamp(BillReminderDates.civil(projection.anchor)), '2028-02-28');
    expect(base64Decode(projection.encoded), [6]);
    expect(
      stamp(BillReminderDates.projectionStart(DateTime(1900))),
      '1900-01-01',
    );
    expect(
      stamp(BillReminderDates.projectionStart(DateTime(2300))),
      '2199-12-31',
    );
  });

  Future<void> openReminders(WidgetTester t) async {
    await tap(t, const Key('dock-search'));
    await t.enterText(find.byKey(const Key('global-query')), '账单提醒');
    await t.pumpAndSettle();
    await tap(t, const Key('action-账单提醒'));
  }

  Future<void> hit(WidgetTester t, String id) async {
    final finder = find.byKey(Key(id));
    if (finder.hitTestable().evaluate().isEmpty) {
      await t.ensureVisible(finder);
      await t.pumpAndSettle();
    }
    await tap(t, Key(id));
  }

  Future<void> mount(WidgetTester t, _ReminderLibrary lib) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(360, 740);
    await t.pumpWidget(Ledger(library: lib, key: UniqueKey()));
    await t.pumpAndSettle();
  }

  testWidgets(
    'quiet hours and grouping are opt-in, refresh reads without rescheduling',
    (t) async {
      setBookDay(DateTime.now());
      final lib = _ReminderLibrary();
      lib.preferences.addAll({'bill.enabled': true, 'bill.minute': 1320});
      lib.personal.add(bill(1));
      lib.personal.add(bill(2, lead: 1));
      final calls = <Map<dynamic, dynamic>>[];
      final messenger = t.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(device, (call) async {
        if (call.method != 'reminders') return null;
        calls.add(call.arguments as Map<dynamic, dynamic>);
        return {
          'granted': true,
          'sent': true,
          'next': BillReminderDates.ordinal(dateAt(1)),
        };
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(device, null);
        t.view.reset();
      });
      await mount(t, lib);
      final synced = calls.where((c) => c['operation'] == 'sync');
      expect(
        synced.last.keys,
        unorderedEquals(['operation', 'enabled', 'minute', 'anchor', 'days']),
      );
      await openReminders(t);
      expect(calls.last['operation'], 'status');
      expect(find.text('同日合并'), findsOneWidget);
      await hit(t, 'reminder-group');
      await hit(t, 'reminder-group-true');
      expect(synced.last['targets'], hasLength(2));
      expect(find.text('逐笔提醒'), findsOneWidget);
      await hit(t, 'reminder-quiet');
      expect(synced.last['start'], 1320);
      expect(synced.last['end'], 420);
      expect(find.text('免打扰期间跳过'), findsOneWidget);
      await hit(t, 'reminder-start');
      expect(find.text('免打扰开始'), findsOneWidget);
      await hit(t, 'date-shortcut-0');
      await hit(t, 'date-confirm');
      await hit(t, 'reminder-end');
      expect(find.text('免打扰结束'), findsOneWidget);
      await hit(t, 'date-shortcut-0');
      await hit(t, 'date-confirm');
      expect(find.text('全天免打扰'), findsOneWidget);
      expect(find.text('已暂停'), findsOneWidget);
      expect(synced.last['start'], 0);
      expect(synced.last['end'], 0);
      await hit(t, 'reminder-test');
      expect(calls.where((c) => c['operation'] == 'test'), hasLength(1));
      await hit(t, 'reminder-master');
      expect(synced.last['enabled'], isFalse);
      expect(synced.last.containsKey('targets'), isFalse);
      expect(find.byKey(const Key('reminder-group')), findsNothing);
      expect(find.byKey(const Key('reminder-quiet')), findsNothing);
      expect(find.byKey(const Key('reminder-posted')), findsNothing);
      expect(lib.personal.records, isEmpty);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'an individual notification revalidates its plan and falls back after deletion',
    (t) async {
      setBookDay(DateTime.now());
      final lib = _ReminderLibrary();
      lib.preferences.addAll({'bill.enabled': true, 'bill.individual': true});
      final plan = lib.personal.add(bill(3, lead: 1));
      final projection = BillReminderDates.collect(
        lib.personal,
        now: today,
        individual: true,
      );
      final route =
          'notice:bill:${BillReminderDates.ordinal(dateAt(3))}:${projection.targets.single.split('|').first}';
      final messenger = t.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        device,
        (call) async => call.method == 'consumeRoute' ? route : null,
      );
      addTearDown(() {
        messenger.setMockMethodCallHandler(device, null);
        t.view.reset();
      });
      await mount(t, lib);
      expect(find.byKey(const Key('bill-edit')), findsOneWidget);
      expect(lib.personal.records, isEmpty);
      lib.personal.remove(plan);
      await mount(t, lib);
      expect(find.byKey(const Key('bill-edit')), findsNothing);
      expect(find.byKey(const Key('bill-reminders')), findsOneWidget);
      expect(lib.personal.records, isEmpty);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'a stale grouped result cannot open the replacement ledger journal',
    (t) async {
      setBookDay(DateTime.now());
      final lib = _ReminderLibrary();
      lib.preferences.addAll({'bill.enabled': true, 'bill.posted': true});
      lib.personal.options.addAll({
        'postDue': true,
        'autoFrom': stamp(dateAt(-1)),
      });
      lib.personal.add(bill(-1).copy(auto: true));
      lib.personal.add(bill(-1).copy(auto: true));
      final messenger = t.binding.defaultBinaryMessenger;
      String? result, route;
      messenger.setMockMethodCallHandler(device, (call) async {
        if (call.method == 'consumeRoute') return route;
        if (call.method != 'reminders') return null;
        if (call.arguments['operation'] == 'posted') {
          expect(result, isNull);
          result = call.arguments['route'] as String;
        }
        return {'granted': true};
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(device, null);
        t.view.reset();
      });
      await mount(t, lib);
      expect(result, startsWith('entries:'));
      expect(lib.personal.records, hasLength(2));
      route = 'notice:$result';
      await mount(t, lib);
      expect(find.text('全部流水'), findsWidgets);
      lib.personal = basic();
      await mount(t, lib);
      expect(find.byKey(const Key('bill-reminders')), findsOneWidget);
      expect(lib.personal.records, isEmpty);
      await t.pumpWidget(const SizedBox());
    },
  );

  for (final failure in <WriteStage?>[null, ...WriteStage.values]) {
    testWidgets(
      'automatic posting reports only its save stage and never retries ($failure)',
      (t) async {
        setBookDay(DateTime.now());
        final lib = _ReminderLibrary()
          ..failedStage = failure
          ..saveOk = failure == null;
        lib.preferences.addAll({
          'bill.enabled': true,
          'bill.posted': true,
          'hidden': true,
        });
        lib.personal.options.addAll({
          'postDue': true,
          'autoFrom': stamp(dateAt(-1)),
        });
        lib.personal.add(bill(-1).copy(auto: true));
        final results = <Map<dynamic, dynamic>>[];
        final messenger = t.binding.defaultBinaryMessenger;
        String? route;
        messenger.setMockMethodCallHandler(device, (call) async {
          if (call.method == 'consumeRoute') return route;
          if (call.method != 'reminders') return null;
          final args = call.arguments as Map<dynamic, dynamic>;
          if (args['operation'] == 'posted') results.add(args);
          return {'granted': true, 'sent': false};
        });
        addTearDown(() {
          messenger.setMockMethodCallHandler(device, null);
          t.view.reset();
        });
        await mount(t, lib);
        expect(
          results.single.keys,
          unorderedEquals(['operation', 'stage', 'route']),
        );
        expect(results.single['stage'], failure?.name ?? 'success');
        final target = results.single['route'] as String;
        switch (failure) {
          case WriteStage.book:
            expect(target, 'plans');
          case WriteStage.backup:
            expect(target, 'backup');
          default:
            expect(target, matches(RegExp(r'^posted:-?\d+:[a-f0-9]{32}$')));
        }
        route = 'notice:$target';
        await mount(t, lib);
        if (failure == WriteStage.backup) {
          expect(find.byKey(const Key('backup-local')), findsOneWidget);
        } else if (failure == null || failure == WriteStage.settings) {
          expect(find.text('撤销本期'), findsWidgets);
        }
        expect(results, hasLength(1));
        expect(lib.personal.records, hasLength(1));
        expect(lib.personal.balance('a'), 19201);
        await t.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets(
    'classic reminder time supports the keypad, wheel, shortcuts and cancel',
    (t) async {
      final configs = <Map<dynamic, dynamic>>[];
      final events = <String>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(device, (call) async {
        if (call.method != 'reminders') return null;
        final args = call.arguments as Map<dynamic, dynamic>;
        final op = args['operation'] as String;
        if (op == 'sync') {
          configs.add(args);
        } else {
          events.add(op);
        }
        return {'granted': true, 'sent': op == 'test'};
      });
      addTearDown(() => messenger.setMockMethodCallHandler(device, null));
      await boot(
        t,
        classic: true,
        size: const Size(320, 674),
        night: true,
        scale: 1.42,
      );
      await openReminders(t);
      expect(configs.last['minute'], 540);
      await hit(t, 'reminder-time');
      expect(find.byType(ListWheelScrollView), findsNWidgets(2));
      await hit(t, 'date-shortcut-2');
      await hit(t, 'date-confirm');
      expect(configs.last['minute'], 720);
      await hit(t, 'reminder-time');
      await hit(t, 'date-keypad');
      for (final digit in '2460'.split('')) {
        await hit(t, 'date-key-$digit');
      }
      await hit(t, 'date-confirm');
      expect(find.text('请检查时间'), findsOneWidget);
      expect(configs.last['minute'], 720);
      for (final digit in '2359'.split('')) {
        await hit(t, 'date-key-$digit');
      }
      await hit(t, 'date-confirm');
      expect(configs.last['minute'], 1439);
      await hit(t, 'reminder-time');
      await hit(t, 'date-shortcut-0');
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(configs.last['minute'], 1439);
      await hit(t, 'reminder-default');
      await hit(t, 'reminder-lead--1');
      expect(find.text('不提醒'), findsOneWidget);
      await hit(t, 'reminder-test');
      expect(events, ['test']);
      expect(
        configs.every((c) => c['days'] == '' && c['enabled'] == false),
        isTrue,
      );
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'permission dismissal, permanent denial and settings return remain opt-in',
    (t) async {
      var granted = false, attempts = 0;
      final events = <String>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(device, (call) async {
        if (call.method != 'reminders') return null;
        final op = call.arguments['operation'] as String;
        if (op == 'request') attempts++;
        if (op != 'sync') events.add(op);
        return {
          'granted': granted,
          'requestable': !granted && attempts < 2,
          'sent': op == 'test' && granted,
          'opened': op == 'permissions',
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(device, null));
      await boot(t, classic: true);
      await openReminders(t);
      expect(events, isEmpty);
      await hit(t, 'reminder-test');
      expect(events, ['request']);
      await hit(t, 'reminder-test');
      await hit(t, 'reminder-test');
      expect(events, ['request', 'request']);
      await hit(t, 'reminder-access');
      expect(events.last, 'permissions');
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      granted = true;
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpAndSettle();
      expect(find.byKey(const Key('reminder-access')), findsNothing);
      await hit(t, 'reminder-test');
      expect(events, ['request', 'request', 'permissions', 'test']);
    },
  );

  testWidgets(
    'offline reminder summaries reflect permission and schedule changes on resume',
    (t) async {
      setBookDay(DateTime.now());
      final library = _ReminderLibrary();
      library.personal.add(bill(1));
      library.preferences['bill.minute'] = 432;
      final next = BillReminderDates.ordinal(dateAt(1));
      Map<String, dynamic>? state = {'granted': false, 'requestable': true};
      final actions = <String>[];
      final messenger = t.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(device, (call) async {
        if (call.method != 'reminders') return null;
        final op = call.arguments['operation'] as String;
        if (op != 'sync' && op != 'status') actions.add(op);
        return state;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(device, null));
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(360, 740);
      addTearDown(t.view.reset);
      await t.pumpWidget(Ledger(library: library));
      await t.pumpAndSettle();
      void summary(String id, String label) {
        expect(
          find.descendant(of: find.byKey(Key(id)), matching: find.text(label)),
          findsOneWidget,
          reason: '$id should show $label',
        );
      }

      Future<void> resume(Map<String, dynamic>? response) async {
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        state = response;
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await t.pumpAndSettle();
      }

      Future<void> back() async {
        await t.binding.handlePopRoute();
        await t.pumpAndSettle();
      }

      const root = 'reminder-settings';
      const bills = 'bill-reminders';
      await hit(t, 'dock-search');
      await hit(t, 'action-周期账单');
      await hit(t, bills);
      expect(library.preferences['setup.skip.reminders'], isNull);
      await back();
      expect(library.preferences['setup.skip.reminders'], isTrue);
      expect(library.preferences['bill.enabled'], isNull);
      expect(actions, isEmpty);
      await back();
      await hit(t, 'dock-search');
      await hit(t, 'action-全部设置');
      summary(root, '关闭');
      expect(find.byKey(const Key('recurring-settings')), findsNothing);
      await hit(t, root);
      expect(find.text('账单提醒'), findsOneWidget);
      expect(find.byKey(const Key('reminder-pending')), findsNothing);
      expect(find.byKey(const Key('reminder-next')), findsNothing);
      await hit(t, 'reminder-master');
      expect(find.text('等待通知权限'), findsOneWidget);
      await hit(t, 'reminder-refresh');
      expect(find.text('已按最新账单刷新'), findsNothing);
      await back();
      summary(root, '待授权');
      await hit(t, 'settings-find');
      final filter = find.byKey(const Key('settings-filter'));
      await t.enterText(filter, '周期账单');
      await t.pumpAndSettle();
      await hit(t, 'recurring-settings');
      summary(bills, '待授权');
      final originalBills = t.element(find.byKey(const Key(bills)));
      await resume(null);
      summary(bills, '状态未知');
      await hit(t, bills);
      summary('reminder-access', '状态未知');
      expect(find.text('未开启'), findsNothing);
      await hit(t, 'reminder-test');
      expect(find.text('暂时无法读取系统设置'), findsOneWidget);
      await hit(t, 'reminder-pending');
      expect(t.element(find.byKey(const Key(bills))), same(originalBills));
      await resume({'granted': true, 'error': true});
      summary(bills, '排程失败');
      await hit(t, bills);
      expect(find.text('排程失败，请重试'), findsOneWidget);
      expect(find.text('未能登记提醒，请刷新后再试。'), findsNothing);
      await back();
      await resume({'granted': true, 'restricted': true, 'next': next});
      summary(bills, '后台受限');
      await hit(t, bills);
      expect(
        find.textContaining('${shortDate(dateAt(1))}  07:12'),
        findsOneWidget,
      );
      await back();
      await resume({'granted': true, 'next': null});
      summary(bills, '暂无提醒');
      await resume({'granted': true, 'next': next});
      summary(bills, '07:12');
      await back();
      expect(filter, findsOneWidget);
      expect(find.byKey(const Key('recurring-settings')), findsOneWidget);
      await back();
      expect(filter, findsNothing);
      summary(root, '07:12');
      await resume({'granted': false});
      summary(root, '待授权');
      expect(actions, ['request']);
      expect(library.preferences['bill.enabled'], isTrue);
      expect(library.preferences['bill.minute'], 432);
      expect(library.personal.records, isEmpty);
      expect(library.personal.plans, hasLength(1));
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpAndSettle();
    },
  );

  testWidgets(
    'personal schedules, demo switch, cold notification route and rollback stay isolated',
    (t) async {
      setBookDay(DateTime.now());
      final library = _ReminderLibrary();
      library.personal.add(bill(4, lead: 3));
      library.sample.add(bill(2));
      library.preferences.addAll({'bill.enabled': true, 'bill.minute': 432});
      final configs = <Map<dynamic, dynamic>>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var open = true;
      messenger.setMockMethodCallHandler(device, (call) async {
        if (call.method == 'consumeRoute' && open) {
          open = false;
          return 'plans';
        }
        if (call.method != 'reminders') return null;
        final args = call.arguments as Map<dynamic, dynamic>;
        if (args['operation'] == 'sync') configs.add(args);
        return {
          'granted': true,
          'next': BillReminderDates.ordinal(dateAt(1)),
          'missed': true,
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(device, null));
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(360, 740);
      addTearDown(t.view.reset);
      Future<void> mount() async {
        await t.pumpWidget(Ledger(library: library, key: UniqueKey()));
        await t.pumpAndSettle();
      }

      await mount();
      expect(find.text('周期账单'), findsWidgets);
      expect(
        configs.last.keys,
        unorderedEquals(['operation', 'enabled', 'minute', 'anchor', 'days']),
      );
      expect(configs.last['enabled'], isTrue);
      expect(configs.last['minute'], 432);
      expect(base64Decode(configs.last['days']), [8]);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      await openReminders(t);
      expect(find.text('有未送达的提醒'), findsOneWidget);
      final master = find.byKey(const Key('reminder-master'));
      final originalReminders = t.element(master);
      await hit(t, 'reminder-pending');
      await hit(t, 'bill-reminders');
      expect(t.element(master), same(originalReminders));
      expect(find.text('账单提醒'), findsOneWidget);
      await hit(t, 'reminder-refresh');
      expect(find.text('已按最新账单刷新'), findsOneWidget);
      library.saveOk = false;
      await hit(t, 'reminder-master');
      expect(library.preferences['bill.enabled'], isTrue);
      expect(configs.last['enabled'], isTrue);
      expect(find.text('保存失败，请重试'), findsOneWidget);
      library.saveOk = true;
      await hit(t, 'reminder-master');
      expect(configs.last['enabled'], isFalse);
      expect(configs.last['days'], '');
      await hit(t, 'reminder-master');
      expect(configs.last['enabled'], isTrue);
      library.demo = true;
      await mount();
      expect(configs.last['enabled'], isFalse);
      expect(configs.last['days'], '');
      await hit(t, 'dock-search');
      await hit(t, 'action-周期账单');
      expect(find.text('仅测试'), findsOneWidget);
      expect(find.text('07:12'), findsNothing);
      await hit(t, 'bill-reminders');
      expect(find.text('账单提醒'), findsOneWidget);
      expect(find.text('示例账本仅支持测试通知'), findsOneWidget);
      expect(find.byKey(const Key('reminder-next')), findsNothing);
      expect(find.byKey(const Key('reminder-pending')), findsNothing);
      expect(find.byKey(const Key('reminder-test')), findsOneWidget);
      expect(configs.last['enabled'], isFalse);
      expect(configs.last['days'], '');
      library.demo = false;
      await mount();
      expect(base64Decode(configs.last['days']), [8]);
      expect(library.personal.records, isEmpty);
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpAndSettle();
    },
  );
}
