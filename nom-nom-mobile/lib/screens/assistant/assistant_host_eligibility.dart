import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../../services/group_dining_service.dart';

/// Whether a group document lets [uid] select Assistant restaurants for it:
/// an open group they host, with at least two members. Shared by the latest
/// live card and [AssistantHostEligibility] so the two cannot drift apart.
bool isEligibleAssistantHostGroup(Object? group, String? uid) {
  if (uid == null || group is! Map) return false;
  final members = group['memberCount'];
  return group['status'] == 'open' &&
      group['hostUid'] == uid &&
      members is int &&
      members >= 2;
}

/// Screen-level answer to "may this user see Select for Group on earlier and
/// restored recommendation cards?".
///
/// It only decides visibility. Tapping the menu still checks the exact
/// message and place with the server, and the server enforces every rule.
///
/// - Runs only while at least one on-demand card is [attach]ed and [activity]
///   is true; it then makes one `activeGroup()` lookup for all of them and,
///   when there is a group, one AI Group Selection feature-state request.
/// - Hidden while a lookup is unresolved, even for the same group: positive
///   eligibility needs the lookup, the feature state and fresh group and
///   selection snapshots for the resolved group.
/// - Reuses the service's shared group and selection watches, so it adds no
///   Firestore listener of its own.
/// - Overlapping refreshes are coalesced; a response superseded by a later
///   trigger, deactivation or account change is discarded.
/// - Fails closed: unknown, cached-only, errored or changed state is false.
class AssistantHostEligibility extends ValueNotifier<bool> {
  AssistantHostEligibility(this._service, this._activity) : super(false) {
    _activity.addListener(_sync);
    try {
      _uid = _service.uid;
      _accountSubscription = _service.accountChanges.listen((next) {
        if (next != _uid) _invalidate();
      }, onError: (_) => _invalidate());
    } catch (_) {
      // Without a signed-in Group Dining account no card is eligible.
      _valid = false;
    }
  }

  final GroupDiningService _service;
  final ValueListenable<bool> _activity;
  StreamSubscription<String?>? _accountSubscription;
  Listenable? _refreshSignal;
  String? _uid;
  bool _valid = true;
  bool _disposed = false;
  int _users = 0;
  bool _started = false;

  int _generation = 0;
  bool _lookupInFlight = false;
  bool _lookupPending = false;

  /// True from the start of a lookup until its current response is applied.
  bool _resolving = false;

  /// AI Group Selection from the server; null while unknown.
  bool? _featureEnabled;

  String? _groupId;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _groupWatch;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _selectionWatch;
  bool _groupEligible = false;

  /// null: unknown (loading, cached-only or errored); true: no confirmed
  /// selection; false: confirmed.
  bool? _selectionOpen;
  int _statusCheck = 0;

  bool get _running => _valid && !_disposed && _users > 0 && _activity.value;

  /// The group the current answer is about, for tests and diagnostics.
  @visibleForTesting
  String? get groupId => _groupId;

  void attach() {
    _users++;
    _sync();
  }

  void detach() {
    if (_users > 0) _users--;
    _sync();
  }

  void setRefreshSignal(Listenable? signal) {
    if (identical(signal, _refreshSignal)) return;
    _refreshSignal?.removeListener(refresh);
    _refreshSignal = signal;
    _refreshSignal?.addListener(refresh);
  }

  /// Looks the active group up again, e.g. after the Group tab changed it.
  void refresh() {
    if (_running) _lookup();
  }

  void _sync() {
    if (_running) {
      if (!_started) {
        _started = true;
        _lookup();
      }
    } else if (_started) {
      _stop();
    }
  }

  void _invalidate() {
    _valid = false;
    _stop();
  }

  void _stop() {
    _started = false;
    _generation++;
    _lookupPending = false;
    _resolving = false;
    _featureEnabled = null;
    _watch(null);
  }

  Future<void> _lookup() async {
    // Unknown until this lookup resolves: hide now. The group watch is kept,
    // so the same group needs no new listener.
    _resolving = true;
    _featureEnabled = null;
    _update();
    if (_lookupInFlight) {
      // The response in flight may predate this trigger: discard it and look
      // again once it settles.
      _generation++;
      _lookupPending = true;
      return;
    }
    _lookupInFlight = true;
    final generation = ++_generation;
    bool current() => generation == _generation && _running;
    try {
      final id = await _service.activeGroup();
      if (!current()) return;
      final enabled = id == null
          ? null
          : await _service.assistantSelectionFeatureEnabled();
      if (!current()) return;
      _resolving = false;
      _featureEnabled = enabled;
      _watch(id);
    } catch (_) {
      if (current()) {
        _resolving = false;
        _featureEnabled = null;
        _watch(null);
      }
    } finally {
      _lookupInFlight = false;
      final again = _lookupPending && _running;
      _lookupPending = false;
      if (again) unawaited(_lookup());
    }
  }

  void _watch(String? id) {
    if (id != null && id == _groupId && _groupWatch != null) {
      // Same group: its live watch already holds fresh server state.
      _update();
      return;
    }
    _groupWatch?.cancel();
    _selectionWatch?.cancel();
    _groupWatch = null;
    _selectionWatch = null;
    _groupId = id;
    _groupEligible = false;
    _selectionOpen = null;
    _statusCheck++;
    _update();
    if (id == null) return;
    _groupWatch = _service
        .assistantGroup(id)
        .listen(
          (snapshot) {
            _groupEligible =
                !snapshot.metadata.isFromCache &&
                isEligibleAssistantHostGroup(snapshot.data(), _uid);
            _update();
          },
          onError: (Object _) {
            _groupEligible = false;
            _update();
          },
        );
    _selectionWatch = _service
        .assistantSelection(id)
        .listen(
          (snapshot) {
            _statusCheck++;
            _selectionOpen = snapshot.metadata.isFromCache
                ? null
                : snapshot.data()?['state'] != 'confirmed';
            _update();
          },
          onError: (Object _) {
            _selectionOpen = null;
            _update();
            _checkStaleSelection(id);
          },
        );
  }

  /// As on the latest card: a selection that can no longer be read may be
  /// stale rather than confirmed. Uses the service's coalesced status call.
  Future<void> _checkStaleSelection(String id) async {
    final check = ++_statusCheck;
    try {
      final status = await _service.assistantSelectionStatus(id);
      if (check == _statusCheck && id == _groupId && _running) {
        _selectionOpen = status['state'] == 'stale' ? true : null;
        _update();
      }
    } catch (_) {
      // Unknown stays hidden.
    }
  }

  void _update() {
    final next =
        _running &&
        !_resolving &&
        _featureEnabled == true &&
        _groupId != null &&
        _groupEligible &&
        _selectionOpen == true;
    if (!_disposed) value = next;
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _activity.removeListener(_sync);
    _refreshSignal?.removeListener(refresh);
    _accountSubscription?.cancel();
    _groupWatch?.cancel();
    _selectionWatch?.cancel();
    super.dispose();
  }
}
