import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/screens/home/home_search_coordinator.dart';

void main() {
  test('restoring a map keeps its last camera position and zoom', () {
    final visible = (target: 'searched area', zoom: 16.25);
    final fallback = (target: 'profile area', zoom: 14.5);
    expect(
      selectHomeMapCamera(initialCamera: fallback, lastVisibleCamera: visible),
      visible,
    );
    expect(selectHomeMapCamera(initialCamera: fallback), fallback);
  });

  test('Apply uses the visible map centre when one is pending', () {
    expect(
      selectHomeSearchCenter(
        committedCenter: 'device-or-selected-area',
        visibleCenter: 'visible-map-centre',
      ),
      'visible-map-centre',
    );
  });

  test('Apply keeps the committed centre when the map has not moved', () {
    expect(
      selectHomeSearchCenter(committedCenter: 'device-or-selected-area'),
      'device-or-selected-area',
    );
  });

  test('a newer area search makes an older completion stale', () {
    final coordinator = HomeSearchCoordinator<List<String>>();
    final applyRequest = coordinator.begin();
    final movedAreaRequest = coordinator.begin();

    expect(
      coordinator.completeSuccess(applyRequest, [
        'stale restaurant',
      ], isEmpty: false),
      isFalse,
    );
    expect(
      coordinator.completeSuccess(movedAreaRequest, [
        'current restaurant',
      ], isEmpty: false),
      isTrue,
    );
    expect(coordinator.lastSuccessfulValue, ['current restaurant']);
  });

  test('a current failure preserves the last successful markers', () {
    final coordinator = HomeSearchCoordinator<List<String>>();
    final successfulRequest = coordinator.begin();
    coordinator.completeSuccess(successfulRequest, [
      'existing marker',
    ], isEmpty: false);

    final refreshRequest = coordinator.begin();
    expect(coordinator.completeFailure(refreshRequest), isTrue);
    expect(coordinator.lastSuccessfulValue, ['existing marker']);
    expect(coordinator.outcome, HomeSearchOutcome.failure);
  });

  test('successful empty results are distinct from request failures', () {
    final coordinator = HomeSearchCoordinator<List<String>>();
    final emptyRequest = coordinator.begin();
    coordinator.completeSuccess(emptyRequest, const [], isEmpty: true);
    expect(coordinator.outcome, HomeSearchOutcome.empty);

    final failedRequest = coordinator.begin();
    coordinator.completeFailure(failedRequest);
    expect(coordinator.outcome, HomeSearchOutcome.failure);
  });
}
