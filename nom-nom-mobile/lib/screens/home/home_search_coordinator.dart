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
