part of 'main.dart';

// A successful replacement can reuse every identifier from the old book.
// Invalidate its OS cards and pending destinations before showing the new one.
Future<void> _forgetBillNotices() async {
  try {
    await device.invokeMethod<void>('forgetBillNotices');
  } on PlatformException {
    // The book is already durable. Never ask the user to repeat the import.
  } on MissingPluginException {
    // There is no Android alarm service in desktop tests.
  }
}

/// A compact union of reminder days, with one bit per civil date. The Android
/// receiver never gets accounts, titles, amounts or raw identifiers. The
/// last supported civil date takes fewer than 14 KiB even at the 1900 boundary.
/// Indexing against UTC midnights here avoids losing a day at a DST change.
/// The receiver always schedules the selected time in the device's local zone.
class BillReminderDates {
  const BillReminderDates._(
    this.anchor,
    this.encoded, [
    this.targets = const [],
  ]);
  final int anchor;
  final String encoded;
  final List<String> targets;

  // A plan ID alone may be reused by a restored or imported book. Match the
  // original plan (or posted entry) again in Flutter before opening a detail.
  static String _token(Entry e) => sha256
      .convert(
        utf8.encode(
          jsonEncode([
            e.id,
            e.occurrenceKey,
            e.occurrence,
            e.title,
            e.account,
            e.to,
            e.time,
            e.intent.name,
            e.unit,
            if (e.transfer) e.targetUnit,
          ]),
        ),
      )
      .toString()
      .substring(0, 32);

  static int ordinal(DateTime date) =>
      DateTime.utc(date.year, date.month, date.day).millisecondsSinceEpoch ~/
      Duration.millisecondsPerDay;

  static DateTime civil(int day) => DateTime.fromMillisecondsSinceEpoch(
    day * Duration.millisecondsPerDay,
    isUtc: true,
  );

  // Leave enough civil dates to rebase a westbound trip without opening
  // the app. Android will only arm the local present or a future day.
  static DateTime projectionStart(DateTime now) {
    final first = ordinal(DateTime.utc(1900));
    final last = ordinal(DateTime.utc(2199, 12, 31));
    return civil((ordinal(now) - 2).clamp(first, last));
  }

  static BillReminderDates collect(
    LedgerBook book, {
    required DateTime now,
    bool individual = false,
  }) {
    final anchor = ordinal(now);
    final first = dayOffset(now), last = lastDay;
    final active = book.plans.values
        .where((p) => p.remind && !p.paused)
        .toList();
    if (book.demo || first > last || active.isEmpty) {
      return BillReminderDates._(anchor, '');
    }
    final bits = Uint8List(((last - first) >> 3) + 1);
    // Reuse this same pass for optional per-plan targets. Each compressed
    // bitmap covers the same horizon as the union, including irregular loans.
    final targets = <String>[];
    final single = individual ? Uint8List(bits.length) : null;
    var length = 0;
    void finish(Entry plan) {
      if (single == null || length == 0) return;
      final packed = base64Encode(
        zlib.encode(Uint8List.sublistView(single, 0, length)),
      );
      targets.add('${_token(plan)}|${plan.reminderLead}|$packed');
      single.fillRange(0, length, 0);
      length = 0;
    }

    int used = 0, count = 0;
    void mark(int day) {
      final index = day - first;
      if (index < 0 || day > last) return;
      final byte = index >> 3, mask = 1 << (index & 7);
      if (single != null) {
        single[byte] |= mask;
        if (byte >= length) length = byte + 1;
      }
      if (bits[byte] & mask != 0) return;
      bits[byte] |= mask;
      if (byte >= used) used = byte + 1;
      count++;
    }

    // Keep exceptions per source until after they are applied. Removing one
    // occurrence must not suppress another bill on the same notification day.
    final excluded = <String, Set<int>>{};
    void skip(String key) {
      final split = key.lastIndexOf('@');
      if (split < 1) return;
      final day = parseDate(key.substring(split + 1));
      if (day == null || day < first) return;
      (excluded[key.substring(0, split)] ??= <int>{}).add(day);
    }

    book.linked.keys.forEach(skip);
    book.pausedAuto.forEach(skip);

    for (final p in active) {
      if (!individual && count == last - first + 1) break;
      final lead = p.reminderLead, earliest = first + lead;
      if (earliest > last) continue;
      if (p.settlementId != null) {
        // The account model owns irregular final instalments and early payoff.
        for (final bill in book.occurrences(p, earliest, last)) {
          mark(bill.day - lead);
        }
        finish(p);
        continue;
      }
      final skipDays = excluded[p.id];
      final begin = p.occurrenceCount(earliest - 1);
      final possible = p.occurrenceCount(last);
      final end = p.limit > 0 ? math.min(possible, p.limit) : possible;
      if (begin >= end) continue;
      if (p.repeatInterval <= 0) {
        for (int n = begin; n < end; n++) {
          final due = p.occurrenceDay(n);
          if (skipDays == null || !skipDays.contains(due)) mark(due - lead);
        }
      } else {
        // Only integer arithmetic in the long monthly tail. Keeping the
        // original civil day restores the 31st after a short month.
        final start = dateAt(p.day);
        final epoch = ordinal(today);
        for (int n = begin; n < end; n++) {
          final month = start.month - 1 + n * p.repeatInterval;
          final y = start.year + month ~/ 12, m = month % 12;
          final due =
              _monthStart(y, m) +
              math.min<int>(
                start.day,
                _monthStart(y, m + 1) - _monthStart(y, m),
              ) -
              1 -
              epoch;
          if (skipDays == null || !skipDays.contains(due)) mark(due - lead);
        }
      }
      finish(p);
    }
    return BillReminderDates._(
      anchor,
      base64Encode(bits.sublist(0, used)),
      targets,
    );
  }

  static const _daysBefore = [
    0,
    31,
    59,
    90,
    120,
    151,
    181,
    212,
    243,
    273,
    304,
    334,
    365,
  ];
  static int _monthStart(int year, int zeroBasedMonth) {
    final y = year - 1;
    final leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0);
    return 365 * y +
        y ~/ 4 -
        y ~/ 100 +
        y ~/ 400 -
        719162 +
        _daysBefore[zeroBasedMonth] +
        (leap && zeroBasedMonth >= 2 ? 1 : 0);
  }
}

/// Retain only a projection of the latest book version. Foreground resumes,
/// permission changes, theme updates and draft edits reuse the same payload.
final _projectedDates =
    Expando<({int revision, bool individual, BillReminderDates dates})>();

String _reminderClock(int minute) => '${two(minute ~/ 60)}:${two(minute % 60)}';
String _leadName(int lead, {bool english = false}) => english
    ? switch (lead) {
        -1 => 'Off',
        0 => 'On due date',
        1 => '1 day before',
        _ => '$lead days before',
      }
    : switch (lead) {
        -1 => '不提醒',
        0 => '当天',
        _ => '提前 $lead 天',
      };

// Delivery is a device state, independent of the saved time or internet
// access. Share the last sync result across routes without polling Android.
enum _Delivery { unknown, denied, failed, restricted, idle, scheduled }

class _ReminderDelivery extends ValueNotifier<_Delivery> {
  _ReminderDelivery() : super(_Delivery.unknown);
  int revision = 0;
  final posted = <Entry>[];

  void update(Json? status) {
    value = switch (status) {
      {'granted': false} => _Delivery.denied,
      {'error': true} => _Delivery.failed,
      {'granted': true, 'restricted': true} => _Delivery.restricted,
      {'granted': true, 'next': int _} => _Delivery.scheduled,
      {'granted': true, 'next': null} => _Delivery.idle,
      _ => _Delivery.unknown,
    };
  }
}

final _reminderDelivery = Expando<_ReminderDelivery>();

extension _Reminders on _OverviewState {
  bool get remindersEnabled => prefs['bill.enabled'] == true;
  int _minute(String key, int fallback) {
    final n = prefs[key];
    return n is int && n >= 0 && n < 1440 ? n : fallback;
  }

  int get reminderMinute => _minute('bill.minute', 540);
  bool get _byBill => prefs['bill.individual'] == true;
  bool get _notifyPosted => prefs['bill.posted'] == true;
  bool get _quiet => prefs['bill.quiet'] == true;
  int get _start => _minute('bill.start', 22 * 60);
  int get _end => _minute('bill.end', 7 * 60);
  bool get _mutedTime =>
      _quiet &&
      (_start < _end
          ? reminderMinute >= _start && reminderMinute < _end
          : reminderMinute >= _start || reminderMinute < _end);

  _ReminderDelivery get _delivery =>
      _reminderDelivery[this] ??= _ReminderDelivery();

  String _reminderLabel(BuildContext ctx) {
    if (!remindersEnabled) return ctx.uiLabel('关闭');
    final en = ctx.english;
    if (book.demo) return en ? 'Test only' : '仅测试';
    return switch (_delivery.value) {
      _Delivery.unknown => en ? 'Unknown' : '状态未知',
      _Delivery.denied => en ? 'Needs access' : '待授权',
      _Delivery.failed => en ? 'Schedule failed' : '排程失败',
      _Delivery.restricted => en ? 'Restricted' : '后台受限',
      _Delivery.idle ||
      _Delivery.scheduled when _mutedTime => ctx.uiLabel('免打扰'),
      _Delivery.idle => en ? 'None scheduled' : '暂无提醒',
      _Delivery.scheduled => _reminderClock(reminderMinute),
    };
  }

  Widget reminderSummary(Widget Function(String) row) => ListenableBuilder(
    listenable: _delivery,
    builder: (ctx, _) => row(_reminderLabel(ctx)),
  );

  int get _leadPreference {
    final n = prefs['bill.lead'];
    return n is int && const [-1, 0, 1, 3, 7].contains(n) ? n : 1;
  }

  bool get defaultPlanReminder => _leadPreference >= 0;
  int get defaultLead => defaultPlanReminder ? _leadPreference : 1;

  Future<Json?> _reminderCall(String op, [Json? args]) async {
    try {
      return await device.invokeMapMethod<String, dynamic>('reminders', {
        'operation': op,
        ...?args,
      });
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  Future<Json?> _synchronizeBills({
    bool refresh = false,
    bool checkOnly = false,
  }) async {
    final clock = DateTime.now();
    final now = BillReminderDates.projectionStart(clock);
    final anchor = BillReminderDates.ordinal(now);
    final active =
        remindersEnabled &&
        !book.demo &&
        clock.year >= 1900 &&
        clock.year <= 2199;
    var dates = BillReminderDates._(anchor, '');
    if (active && !checkOnly) {
      final old = _projectedDates[book];
      if (old != null &&
          old.revision == book.revision &&
          old.individual == _byBill &&
          old.dates.anchor == anchor) {
        dates = old.dates;
      } else {
        dates = BillReminderDates.collect(book, now: now, individual: _byBill);
        _projectedDates[book] = (
          revision: book.revision,
          individual: _byBill,
          dates: dates,
        );
      }
    }
    if (!mounted) return null;
    final ledger = book;
    final delivery = _delivery;
    final request = ++delivery.revision;
    final result = checkOnly
        ? await _reminderCall('status')
        : await _reminderCall('sync', {
            'enabled': active,
            if (refresh) 'refresh': true,
            if (prefs['language'] == 'en') 'english': true,
            if (active && _notifyPosted) 'posted': true,
            if (active && _quiet) ...{'start': _start, 'end': _end},
            'minute': reminderMinute,
            'anchor': dates.anchor,
            'days': dates.encoded,
            if (dates.targets.isNotEmpty) 'targets': dates.targets,
          });
    if (mounted && identical(ledger, book) && request == delivery.revision) {
      delivery.update(active ? result : null);
    }
    return result;
  }

  // Collect only occurrences the ledger actually posted. Their existing
  // save owns the result; notification failures never enqueue another write.
  int _postRecurring({required int start, DateTime? clock}) {
    final lib = widget.library;
    if (lib != null && (lib.switching || !identical(lib.book, book))) return 0;
    return book.postDue(
      start: start,
      clock: clock,
      onPost: remindersEnabled && _notifyPosted && !book.demo
          ? _delivery.posted.add
          : null,
    );
  }

  Future<void> _notifyRecurring(Entries batch, WriteStage? failure) async {
    if (book.demo || !remindersEnabled || !_notifyPosted) return;
    final current = batch
        .where((e) => identical(book.records[e.id], e))
        .toList();
    if (current.isEmpty) return;
    final item = current.first;
    final receipt =
        '${BillReminderDates.ordinal(dateAt(item.day))}:${BillReminderDates._token(item)}';
    final target = switch (failure) {
      WriteStage.backup => 'backup',
      WriteStage.book => 'plans',
      _ when current.length > 1 => 'entries:$receipt',
      _ => 'posted:$receipt',
    };
    await _reminderCall('posted', {
      'stage': failure?.name ?? 'success',
      'route': target,
    });
  }

  // Taps only navigate. Never confirm, retry, edit or undo a financial
  // operation from intent extras. Re-read the active ledger after unlock.
  Future<void> _openBillNotice(String route) async {
    if (book.demo || !identical(widget.library?.book, book)) return;
    if (route == 'backup') return backupPage();
    final parts = route.split(':');
    if (parts.length != 3) return;
    final day = int.tryParse(parts[1]);
    if (day == null || day < -25567 || day > 84005) return;
    final due = dayOffset(BillReminderDates.civil(day));
    final token = parts[2];
    if (parts.first == 'bill') {
      for (final plan in book.plans.values) {
        if (!plan.remind ||
            plan.paused ||
            BillReminderDates._token(plan) != token) {
          continue;
        }
        final row = book.occurrences(plan, due, due).firstOrNull;
        if (row != null) return plannedDetail(row);
        break;
      }
    } else if (parts.first == 'posted' || parts.first == 'entries') {
      for (final e in book.postedOn(due)) {
        if (e.occurrence.isNotEmpty && BillReminderDates._token(e) == token) {
          if (parts.first == 'entries') return browse('全部流水', book.all.actual);
          return detail(e);
        }
      }
    }
    return plansPage();
  }

  Future<void> syncReminders() async {
    if (!mounted) return;
    await _synchronizeBills();
  }

  Future<void> reminderPage({bool fromPlans = false}) async {
    final before = book;
    await preferenceScreen(
      SettingPage.reminders.title,
      (ctx, refresh) => [_ReminderControls(this, fromPlans: fromPlans)],
      help: context.english
          ? const [
              (
                'Default notice',
                'This applies to new bills. Edit an existing bill to change its reminder.',
              ),
              (
                'Notifications',
                'Bills are grouped by day unless you choose one reminder per bill. Names and amounts stay hidden.',
              ),
              (
                'Automatic entries',
                'Get a notification when Ledger records recurring bills. This setting does not turn on automatic posting.',
              ),
              (
                'Quiet hours',
                'Reminders and entry notifications during quiet hours are skipped. Set the same start and end time to mute all day. Test notifications still work.',
              ),
              (
                'Missing notifications',
                'Send a test first. Check system notifications, background activity and battery restrictions.',
              ),
            ]
          : const [
              ('默认提前时间', '只用于新账单。已有账单可在编辑时单独调整。'),
              ('提醒方式', '同一天的账单默认合并，也可以逐笔提醒。通知始终隐藏账单名和金额。'),
              ('自动入账通知', '周期账单自动入账后通知你。是否自动入账仍在「周期账单」中设置。'),
              ('免打扰', '时段内跳过到期提醒和入账通知，结束后不补发。起止时间相同为全天。测试通知不受影响。'),
              ('收不到提醒', '先发一条测试通知。若未收到，请检查系统通知、后台运行和省电限制。'),
            ],
    );
    // Other settings entry points already mark this visit in visitSetting.
    if (fromPlans && mounted && identical(before, book)) {
      markSettingSeen(SettingPage.reminders);
    }
  }

  Future<int?> _chooseReminderTime(int initial, String title) async {
    if (classic) {
      final value = await classicTime(_reminderClock(initial), title: title);
      if (value == null ||
          !RegExp(r'^(?:[01]\d|2[0-3]):[0-5]\d$').hasMatch(value)) {
        return null;
      }
      return int.parse(value.substring(0, 2)) * 60 +
          int.parse(value.substring(3));
    }
    int hour = initial ~/ 60, minute = initial % 60;
    return panel<int>(
      title,
      (ctx) => Column(
        children: [
          SizedBox(
            height: 210,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Container(
                  height: 46,
                  decoration: BoxDecoration(
                    color: ctx.surface,
                    borderRadius: BorderRadius.circular(13),
                  ),
                ),
                Row(
                  children: [
                    Expanded(
                      child: Semantics(
                        label: '小时',
                        child: _Wheel(
                          max: 24,
                          initial: hour,
                          change: (i) {
                            if (hour != i) tick();
                            hour = i;
                          },
                        ),
                      ),
                    ),
                    Text(':', style: type(23, weight: strong)),
                    Expanded(
                      child: Semantics(
                        label: '分钟',
                        child: _Wheel(
                          max: 60,
                          initial: minute,
                          change: (i) {
                            if (minute != i) tick();
                            minute = i;
                          },
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          _Button(
            '完成',
            () => Navigator.pop(ctx, hour * 60 + minute),
            key: const Key('reminder-time-save'),
            fill: true,
            primary: true,
          ),
        ],
      ),
    );
  }
}

class _ReminderControls extends StatefulWidget {
  const _ReminderControls(this.owner, {required this.fromPlans});
  final _OverviewState owner;
  final bool fromPlans;
  @override
  State<_ReminderControls> createState() => _ReminderControlsState();
}

class _ReminderControlsState extends State<_ReminderControls>
    with WidgetsBindingObserver {
  _OverviewState get owner => widget.owner;
  Json? status;
  String? message;
  bool busy = false, resumePending = false, checked = false;
  int revision = 0;
  bool get granted => status?['granted'] == true;
  bool get canRequest => status?['requestable'] == true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(refresh());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    if (busy) {
      resumePending = true;
    } else {
      unawaited(refresh());
    }
  }

  Future<void> refresh({bool keepMessage = false, bool rebuild = false}) async {
    final token = ++revision;
    final data = await owner._synchronizeBills(
      checkOnly: owner.widget.library != null && !rebuild,
      refresh: rebuild,
    );
    if (!mounted || revision != token) return;
    setState(() {
      status = data;
      checked = true;
      if (!keepMessage) message = null;
      if (data == null && !owner.classic) message = '暂时无法读取系统设置';
    });
  }

  Future<void> operate(Future<void> Function() action) async {
    if (busy) return;
    revision++;
    setState(() {
      busy = true;
      message = null;
    });
    try {
      await action();
    } finally {
      if (mounted) {
        setState(() => busy = false);
        if (resumePending) {
          resumePending = false;
          await refresh(keepMessage: true);
        }
      }
    }
  }

  Future<void> save(String key, Object value) async {
    final old = owner.prefs[key];
    owner.change(() => owner.prefs[key] = value);
    final ok = await owner.persist(settingsOnly: true);
    if (!owner.mounted) return;
    if (!ok && owner.widget.library?.failedStage != WriteStage.backup) {
      owner.change(
        () => old == null ? owner.prefs.remove(key) : owner.prefs[key] = old,
      );
      message = '保存失败，请重试';
      return;
    }
    // A successful save already synchronises the device before returning.
    if (!ok) await owner.syncReminders();
    if (mounted) await refresh();
  }

  Future<void> openSystem(String action) async {
    final data = await owner._reminderCall(action);
    if (!mounted) return;
    if (data?['opened'] != true) message = '请从系统设置打开 Ledger 的应用信息';
  }

  Future<bool> request() async {
    if (granted) return true;
    if (status?['granted'] is! bool) {
      await refresh();
      if (!mounted) return false;
      if (status?['granted'] is! bool) {
        message = '暂时无法读取系统设置';
        return false;
      }
      if (granted) return true;
    }
    if (canRequest) {
      final data = await owner._reminderCall('request');
      if (!mounted) return false;
      status = data;
      await refresh();
    }
    if (mounted && !granted) {
      message = status?['granted'] == false ? '通知未开启，可在系统设置中允许' : '暂时无法读取系统设置';
    }
    return granted;
  }

  Future<void> sendTest() async {
    if (!await request() || !mounted) return;
    final result = await owner._reminderCall('test');
    if (!mounted) return;
    message = result?['sent'] == true ? '测试通知已发出' : '发送失败，请检查系统通知设置';
    await refresh(keepMessage: true);
  }

  Future<void> chooseDefault() async {
    const values = [-1, 0, 1, 3, 7];
    final lead = owner.classic
        ? await owner.serviceSheet<int>(
            (ctx) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                owner.serviceTitle(ctx.uiLabel('默认提前时间')),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Text(
                    ctx.english
                        ? 'Applies to new bills only.'
                        : '只影响新账单，可单独调整。',
                    style: type(13.5, color: ctx.secondary, height: 1.45),
                  ),
                ),
                for (final n in values)
                  Semantics(
                    button: true,
                    selected: n == owner._leadPreference,
                    child: GestureDetector(
                      key: Key('reminder-lead-$n'),
                      onTap: () => Navigator.pop(ctx, n),
                      behavior: HitTestBehavior.opaque,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 10,
                        ),
                        constraints: const BoxConstraints(minHeight: 56),
                        decoration: BoxDecoration(
                          color: n == owner._leadPreference
                              ? ctx.text.withValues(
                                  alpha: ctx.dark ? .09 : .065,
                                )
                              : null,
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                _leadName(n, english: ctx.english),
                                style: type(16.1, weight: strong),
                              ),
                            ),
                            if (n == owner._leadPreference) ...[
                              Icon(
                                Icons.check_rounded,
                                color: ctx.link,
                                size: 24,
                              ),
                              const SizedBox(width: 8),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          )
        : await owner.choice<int>('默认提前时间', [
            for (final n in values) (n, _leadName(n)),
          ], current: owner._leadPreference);
    if (lead != null && mounted) await save('bill.lead', lead);
  }

  Future<void> enableMaster() async {
    final enable = !owner.remindersEnabled;
    await save('bill.enabled', enable);
    if (mounted && enable && owner.remindersEnabled && canRequest && !granted) {
      await request();
    }
  }

  Future<void> chooseTime([String key = 'bill.minute']) async {
    final (value, label) = switch (key) {
      'bill.start' => (owner._start, '免打扰开始'),
      'bill.end' => (owner._end, '免打扰结束'),
      _ => (owner.reminderMinute, '几点提醒'),
    };
    final n = await owner._chooseReminderTime(value, context.uiLabel(label));
    if (n != null && mounted && n != value) await save(key, n);
  }

  Future<void> chooseGrouping() async {
    final selected = await owner.serviceSheet<bool>(
      (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          owner.serviceTitle(ctx.uiLabel('提醒方式')),
          for (final separate in [false, true])
            _PreferenceChoice(
              separate ? '逐笔提醒' : '同日合并',
              () => Navigator.pop(ctx, separate),
              owner._byBill == separate,
              key: Key('reminder-group-$separate'),
            ),
        ],
      ),
    );
    if (mounted && selected != null && selected != owner._byBill) {
      await save('bill.individual', selected);
    }
  }

  Future<void> access() async {
    if (!granted && canRequest) {
      await request();
    } else {
      await openSystem('permissions');
    }
  }

  Future<void> refreshSchedule() async {
    await refresh(rebuild: true);
    if (!mounted) return;
    if (status?['granted'] is! bool) {
      message = '暂时无法读取系统设置';
    } else if (granted && status?['error'] != true) {
      message = '已按最新账单刷新';
    }
  }

  Future<void> showPending() async {
    final source = ModalRoute.of(context);
    if (source == null || !source.isCurrent) return;
    if (widget.fromPlans) {
      Navigator.pop(context);
      return;
    }
    await owner.plansPage(fromReminders: true);
    if (mounted) await refresh();
  }

  String get upcoming {
    if (owner.book.demo) return '示例账本仅测试通知';
    if (!owner.remindersEnabled) return '定时提醒已关闭';
    if (status?['granted'] is! bool) return checked ? '暂时无法读取' : '正在检查';
    if (!granted) return '等待通知权限';
    if (status?['error'] == true) return '排程失败，请重试';
    if (owner._mutedTime) return owner._start == owner._end ? '已暂停' : '免打扰期间跳过';
    final n = status?['next'];
    if (n is! int) return '暂无待提醒的账单';
    final d = BillReminderDates.civil(n);
    if (context.english) {
      final date = MaterialLocalizations.of(context).formatShortDate(d);
      return '$date  ${_reminderClock(owner.reminderMinute)}';
    }
    final prefix = d.year == DateTime.now().year ? '' : '${d.year} 年 ';
    return '$prefix${shortDate(d)}  ${_reminderClock(owner.reminderMinute)}';
  }

  @override
  Widget build(BuildContext context) {
    final limited = status?['restricted'] == true;
    final enabled = owner.remindersEnabled;
    final personal = !owner.book.demo;
    final detail = personal && enabled;
    final known = status?['granted'] is bool;
    final note = message ?? (!personal ? '示例账本仅支持测试通知' : null);
    final canConfigure = enabled || !personal;
    final accessRow = _ServiceRow(
      '系统通知',
      () => operate(access),
      key: const Key('reminder-access'),
      icon: granted
          ? Icons.notifications_none_rounded
          : Icons.notifications_off_outlined,
      value: granted
          ? '已开启'
          : !checked
          ? '检查中'
          : !known
          ? '状态未知'
          : canRequest
          ? '允许通知'
          : '未开启',
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Section.preferences([
          _ServiceRow(
            '到期提醒',
            () => operate(enableMaster),
            key: const Key('reminder-master'),
            icon: LucideIcons.bell,
            on: enabled,
          ),
          if (detail && !granted) accessRow,
          if (detail && limited)
            _ServiceRow(
              '后台运行受限',
              () => operate(() => openSystem('background')),
              key: const Key('reminder-background'),
              icon: Icons.battery_alert_outlined,
              value: '去设置',
            ),
          if (canConfigure) ...[
            _ServiceRow(
              '提醒时间',
              () => operate(chooseTime),
              key: const Key('reminder-time'),
              icon: Icons.schedule_rounded,
              value: _reminderClock(owner.reminderMinute),
            ),
            _ServiceRow(
              '默认提前时间',
              () => operate(chooseDefault),
              key: const Key('reminder-default'),
              icon: Icons.today_outlined,
              value: _leadName(owner._leadPreference, english: context.english),
            ),
          ],
          if (detail) ...[
            _ServiceRow(
              '提醒方式',
              () => operate(chooseGrouping),
              key: const Key('reminder-group'),
              icon: Icons.layers_outlined,
              value: owner._byBill ? '逐笔提醒' : '同日合并',
            ),
            _ServiceRow(
              '自动入账通知',
              () => operate(() => save('bill.posted', !owner._notifyPosted)),
              key: const Key('reminder-posted'),
              icon: Icons.receipt_long_outlined,
              on: owner._notifyPosted,
            ),
          ],
        ], note: note == null ? null : context.uiLabel(note)),
        if (detail) ...[
          _Section.preferences([
            _ServiceRow(
              owner._quiet && owner._start == owner._end ? '全天免打扰' : '免打扰',
              () => operate(() => save('bill.quiet', !owner._quiet)),
              key: const Key('reminder-quiet'),
              icon: Icons.bedtime_outlined,
              on: owner._quiet,
            ),
            if (owner._quiet)
              for (final start in [true, false])
                _ServiceRow(
                  start ? '开始时间' : '结束时间',
                  () => operate(
                    () => chooseTime(start ? 'bill.start' : 'bill.end'),
                  ),
                  key: Key(start ? 'reminder-start' : 'reminder-end'),
                  icon: start
                      ? Icons.nights_stay_outlined
                      : Icons.wb_sunny_outlined,
                  value: _reminderClock(start ? owner._start : owner._end),
                ),
          ]),
          _Section.preferences([
            if (known)
              _ServiceRow(
                '下次提醒',
                null,
                key: const Key('reminder-next'),
                icon: Icons.alarm_outlined,
                value: upcoming,
              ),
            _ServiceRow(
              '查看待办',
              () => operate(showPending),
              key: const Key('reminder-pending'),
              icon: Icons.event_note_outlined,
              value: status?['missed'] == true ? '有未送达的提醒' : '',
            ),
            _ServiceRow(
              '刷新提醒',
              () => operate(refreshSchedule),
              key: const Key('reminder-refresh'),
              icon: Icons.refresh_rounded,
              chevron: false,
            ),
          ]),
        ],
        _Section.preferences([
          if (detail && granted || !detail && !granted) accessRow,
          if (!detail && !owner.classic)
            _ServiceRow(
              '刷新提醒',
              () => operate(refreshSchedule),
              key: const Key('reminder-refresh'),
              icon: Icons.refresh_rounded,
              chevron: false,
            ),
          _ServiceRow(
            '发送测试通知',
            () => operate(sendTest),
            key: const Key('reminder-test'),
            icon: Icons.send_outlined,
            chevron: false,
          ),
        ]),
      ],
    );
  }
}
