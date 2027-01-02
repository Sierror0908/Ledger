import 'storage.dart' show WriteStage;

/// Describes a single started write tracked by [WriteCoordinator].
class WriteTicket {
  WriteTicket._({
    required this.request,
    required this.full,
    required this.sync,
    required this.claimPosted,
    required this.ledger,
  });

  final int request;
  final bool full;
  bool get prefsOnly => !full;
  final bool sync;
  final bool claimPosted;
  final Object? ledger;
  bool _finished = false;
}

/// Desired update to the page's disk-issue indicator and retry banner stage.
class DiskIssueUpdate {
  const DiskIssueUpdate.failed(WriteStage this.stage) : failed = true;
  const DiskIssueUpdate.cleared() : failed = false, stage = null;

  final bool failed;
  final WriteStage? stage;

  @override
  bool operator ==(Object other) =>
      other is DiskIssueUpdate &&
      other.failed == failed &&
      other.stage == stage;

  @override
  int get hashCode => Object.hash(failed, stage);

  @override
  String toString() =>
      failed ? 'DiskIssueUpdate.failed($stage)' : 'DiskIssueUpdate.cleared()';
}

/// Side effects to perform when a tracked write finishes.
class WriteOutcome {
  const WriteOutcome({
    this.diskIssue,
    this.syncPlatform = false,
    this.syncRemindersForPosted = false,
    this.notifyRecurring = false,
  });

  const WriteOutcome.none()
    : diskIssue = null,
      syncPlatform = false,
      syncRemindersForPosted = false,
      notifyRecurring = false;

  final DiskIssueUpdate? diskIssue;
  final bool syncPlatform;
  final bool syncRemindersForPosted;
  final bool notifyRecurring;
}

/// Coordinates concurrent save generations, platform sync eligibility,
/// unresolved failure reporting, and one-shot recurring notification delivery.
class WriteCoordinator {
  int _writeNumber = 0;
  int _activeWrites = 0;

  int _syncRequest = 0;
  bool _syncSucceeded = false;
  Object? _syncLedger;

  Object? _failureLedger;
  int _latestFullRequest = 0;
  int _latestFullSuccess = 0;
  int _latestAnySuccess = 0;
  ({int request, WriteStage stage})? _unresolvedFullFailure;
  ({int request, WriteStage stage})? _unresolvedSettingsFailure;

  int get writeNumber => _writeNumber;
  int get activeWrites => _activeWrites;
  WriteStage? get unresolvedFailure => _effectiveFailureStage();

  static int _severity(WriteStage stage) => switch (stage) {
    WriteStage.book => 3,
    WriteStage.settings => 2,
    WriteStage.backup => 1,
  };

  void _resetFailuresFor(Object? ledger) {
    _failureLedger = ledger;
    _latestFullRequest = 0;
    _latestFullSuccess = 0;
    _latestAnySuccess = 0;
    _unresolvedFullFailure = null;
    _unresolvedSettingsFailure = null;
  }

  WriteStage? _effectiveFailureStage() {
    final full = _unresolvedFullFailure?.stage;
    final settings = _unresolvedSettingsFailure?.stage;
    if (full == null) return settings;
    if (settings == null) return full;
    return _severity(full) >= _severity(settings) ? full : settings;
  }

  /// Records a full-write failure raised outside [begin]/[finish] (such as a
  /// failed midnight rollover) so a concurrent settings save cannot clear it.
  void recordFailure({required Object? ledger, required WriteStage stage}) {
    if (!identical(_failureLedger, ledger)) {
      _resetFailuresFor(ledger);
    }
    final current = _unresolvedFullFailure;
    if (current == null ||
        _writeNumber > current.request ||
        (_writeNumber == current.request &&
            _severity(stage) > _severity(current.stage))) {
      _unresolvedFullFailure = (request: _writeNumber, stage: stage);
    }
  }

  /// Clears tracked failures when disk-issue state is reset externally.
  void clearFailures() {
    _unresolvedFullFailure = null;
    _unresolvedSettingsFailure = null;
  }

  WriteTicket begin({
    required Object? ledger,
    bool settingsOnly = false,
    bool sync = true,
    bool diskIssue = false,
    bool hasPosted = false,
  }) {
    if (!identical(_failureLedger, ledger)) {
      _resetFailuresFor(ledger);
    }
    final request = ++_writeNumber;
    _activeWrites++;
    final hasPendingNewerFull =
        _unresolvedFullFailure != null &&
        _latestFullRequest > _unresolvedFullFailure!.request;
    final full =
        !settingsOnly ||
        diskIssue ||
        (_unresolvedFullFailure != null && !hasPendingNewerFull);
    if (full) _latestFullRequest = request;
    final wantsSync = full || sync;
    if (wantsSync) {
      _syncRequest = request;
      _syncSucceeded = false;
      _syncLedger = ledger;
    }
    return WriteTicket._(
      request: request,
      full: full,
      sync: wantsSync,
      claimPosted: full && hasPosted,
      ledger: ledger,
    );
  }

  WriteOutcome finish(
    WriteTicket ticket, {
    required WriteStage? failure,
    required bool mounted,
    required Object? currentLedger,
    required Object? libraryLedger,
    required bool currentDiskIssue,
  }) {
    if (ticket._finished) return const WriteOutcome.none();
    ticket._finished = true;
    _activeWrites--;

    final sameLedger =
        identical(currentLedger, ticket.ledger) &&
        identical(libraryLedger, ticket.ledger);
    final active = mounted && sameLedger;
    final ok = failure == null;

    if (ok &&
        ticket.request == _syncRequest &&
        identical(ticket.ledger, _syncLedger)) {
      _syncSucceeded = true;
    }

    DiskIssueUpdate? diskIssueUpdate;
    if (sameLedger) {
      if (!identical(_failureLedger, ticket.ledger)) {
        _resetFailuresFor(ticket.ledger);
      }
      final hadTrackedFailure =
          _unresolvedFullFailure != null || _unresolvedSettingsFailure != null;
      if (ok) {
        if (ticket.request > _latestAnySuccess) {
          _latestAnySuccess = ticket.request;
        }
        if (ticket.full) {
          if (ticket.request > _latestFullSuccess) {
            _latestFullSuccess = ticket.request;
          }
          if (_unresolvedFullFailure != null &&
              ticket.request > _unresolvedFullFailure!.request) {
            _unresolvedFullFailure = null;
          }
        }
        if (_unresolvedSettingsFailure != null &&
            ticket.request > _unresolvedSettingsFailure!.request) {
          _unresolvedSettingsFailure = null;
        }
      } else {
        if (ticket.full) {
          if (ticket.request > _latestFullSuccess &&
              (_unresolvedFullFailure == null ||
                  ticket.request > _unresolvedFullFailure!.request)) {
            _unresolvedFullFailure = (request: ticket.request, stage: failure);
          }
        } else {
          if (ticket.request > _latestAnySuccess &&
              (_unresolvedSettingsFailure == null ||
                  ticket.request > _unresolvedSettingsFailure!.request)) {
            _unresolvedSettingsFailure = (
              request: ticket.request,
              stage: failure,
            );
          }
        }
      }

      if (active) {
        final effective = _effectiveFailureStage();
        if (effective != null) {
          final fullExposed =
              _unresolvedFullFailure != null &&
              _latestFullRequest <= _unresolvedFullFailure!.request;
          final settingsExposed =
              _unresolvedSettingsFailure != null &&
              _writeNumber <= _unresolvedSettingsFailure!.request;
          if (_activeWrites == 0 || fullExposed || settingsExposed) {
            diskIssueUpdate = DiskIssueUpdate.failed(effective);
          }
        } else if (currentDiskIssue && (hadTrackedFailure || ticket.full)) {
          diskIssueUpdate = const DiskIssueUpdate.cleared();
        }
      }
    }

    var shouldSyncPlatform = false;
    if (_activeWrites == 0) {
      final ledgerMatchesSync =
          identical(currentLedger, _syncLedger) &&
          identical(libraryLedger, _syncLedger);
      final syncBlockedByFullFailure =
          identical(_failureLedger, _syncLedger) &&
          _unresolvedFullFailure != null;
      shouldSyncPlatform =
          mounted &&
          _syncSucceeded &&
          ledgerMatchesSync &&
          !syncBlockedByFullFailure;
      _syncRequest = 0;
      _syncSucceeded = false;
      _syncLedger = null;
    }

    final notifyRecurring = active && ticket.claimPosted;
    final syncRemindersForPosted =
        notifyRecurring &&
        (failure == WriteStage.backup || failure == WriteStage.settings);

    return WriteOutcome(
      diskIssue: diskIssueUpdate,
      syncPlatform: shouldSyncPlatform,
      syncRemindersForPosted: syncRemindersForPosted,
      notifyRecurring: notifyRecurring,
    );
  }
}
