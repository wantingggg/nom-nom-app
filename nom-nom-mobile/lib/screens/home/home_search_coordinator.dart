enum HomeSearchOutcome { idle, loading, success, empty, failure }

class HomeSearchCoordinator<T> {
  int _latestRequestId = 0;
  T? _lastSuccessfulValue;
  HomeSearchOutcome _outcome = HomeSearchOutcome.idle;

  T? get lastSuccessfulValue => _lastSuccessfulValue;
  HomeSearchOutcome get outcome => _outcome;

  int begin() {
    _outcome = HomeSearchOutcome.loading;
    return ++_latestRequestId;
  }

  void invalidate() {
    _latestRequestId++;
    _lastSuccessfulValue = null;
    _outcome = HomeSearchOutcome.idle;
  }

  bool completeSuccess(int requestId, T value, {required bool isEmpty}) {
    if (requestId != _latestRequestId) return false;
    _lastSuccessfulValue = value;
    _outcome = isEmpty ? HomeSearchOutcome.empty : HomeSearchOutcome.success;
    return true;
  }

  bool completeFailure(int requestId) {
    if (requestId != _latestRequestId) return false;
    _outcome = HomeSearchOutcome.failure;
    return true;
  }
}

T selectHomeSearchCenter<T>({required T committedCenter, T? visibleCenter}) =>
    visibleCenter ?? committedCenter;

/// Restores the complete last camera value, including zoom, if the map remounts.
T selectHomeMapCamera<T>({required T initialCamera, T? lastVisibleCamera}) =>
    lastVisibleCamera ?? initialCamera;

/// Distinguishes authentication sessions, including signing back into the same account.
class HomeAuthSessionGuard {
  HomeAuthSessionGuard(this._uid);

  String? _uid;
  int _generation = 0;

  bool update(String? uid) {
    if (_uid == uid) return false;
    _uid = uid;
    _generation++;
    return true;
  }

  HomeAuthSessionToken? capture(String? currentUid) {
    return currentUid == null || currentUid != _uid
        ? null
        : HomeAuthSessionToken._(currentUid, _generation);
  }

  bool isCurrent(HomeAuthSessionToken token, String? currentUid) =>
      currentUid != null &&
      currentUid == token.uid &&
      _uid == token.uid &&
      _generation == token._generation;
}

class HomeAuthSessionToken {
  const HomeAuthSessionToken._(this.uid, this._generation);
  final String uid;
  final int _generation;
}

/// Runs a profile refresh only while its authenticated session and route remain valid.
Future<void> runGuardedHomePreferenceRefresh<T>({
  required HomeAuthSessionGuard guard,
  required String? Function() currentUid,
  required bool Function() canApply,
  required Future<T> Function() load,
  required Future<void> Function(T value) apply,
  required void Function(Object error) onError,
}) async {
  final token = guard.capture(currentUid());
  if (token == null || !canApply()) return;
  bool valid() => canApply() && guard.isCurrent(token, currentUid());
  try {
    final value = await load();
    if (!valid()) return;
    await apply(value);
  } catch (error) {
    if (valid()) onError(error);
  }
}
