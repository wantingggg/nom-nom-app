import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../../models/assistant_models.dart';
import '../../models/restaurant.dart';
import '../../services/restaurant_service.dart';

/// Loads fresh Google details for one Place ID.
typedef AssistantHistoricalDetailsLoader =
    Future<Restaurant> Function(String placeId);

/// The place no longer resolves to the requested Place ID.
class AssistantHistoricalPlaceUnavailable implements Exception {
  const AssistantHistoricalPlaceUnavailable();
}

/// True when retrying cannot help: Google confirmed the Place ID no longer
/// exists (the server maps only a Places 404 NOT_FOUND to "not-found"), or
/// the details belong to another place. Anything else, including quota,
/// network, upstream and request errors, is a temporary failure with Retry.
bool isPermanentHistoricalDetailsFailure(Object error) =>
    error is AssistantHistoricalPlaceUnavailable ||
    (error is RestaurantServiceException && error.code == 'not-found');

enum HistoricalPlaceStatus {
  notRequested,
  loading,
  loaded,
  unavailable,
  failed,
}

/// One original position in an earlier recommendation.
class HistoricalPlaceSlot {
  HistoricalPlaceSlot({
    required this.placeId,
    required this.isAlternative,
    required this.position,
  });

  final String placeId;
  final bool isAlternative;

  /// 1-based position within its own group (main or alternative), from the
  /// stored array order. Not a stored score and not a global TOPSIS rank.
  final int position;

  HistoricalPlaceStatus status = HistoricalPlaceStatus.notRequested;
  Restaurant? restaurant;

  String get rankLabel =>
      isAlternative ? 'Alternative rank #$position' : 'Rank #$position';
}

/// Lazily resolves an earlier recommendation's Place IDs, [batchSize] at a
/// time, keeping results in memory for as long as the message is shown.
///
/// Each position is requested at most once unless it failed temporarily and
/// is retried. Results that arrive after [dispose] are ignored, so a response
/// cannot appear in another conversation or account.
///
/// [batchSize] is also this section's limit on details requests in flight:
/// Show More waits until the current requests settle, and Retry is refused
/// while the limit is reached.
class AssistantHistoricalRecommendationLoader extends ChangeNotifier {
  AssistantHistoricalRecommendationLoader(
    AssistantHistoricalRecommendation references,
    this._load, {
    this.batchSize = 5,
  }) : slots = List.unmodifiable([
         for (final (index, id) in references.mainPlaceIds.indexed)
           HistoricalPlaceSlot(
             placeId: id,
             isAlternative: false,
             position: index + 1,
           ),
         for (final (index, id) in references.alternativePlaceIds.indexed)
           HistoricalPlaceSlot(
             placeId: id,
             isAlternative: true,
             position: index + 1,
           ),
       ]);

  final AssistantHistoricalDetailsLoader _load;
  final int batchSize;
  final List<HistoricalPlaceSlot> slots;
  bool _disposed = false;

  /// Positions shown so far; details are requested only for these.
  int visibleCount = 0;

  bool get hasMore => visibleCount < slots.length;
  int get remaining => slots.length - visibleCount;
  List<HistoricalPlaceSlot> get visible => slots.sublist(0, visibleCount);

  /// Details requests of this section still in flight.
  int get inFlight => slots
      .where((slot) => slot.status == HistoricalPlaceStatus.loading)
      .length;

  /// Show More is available only when nothing is loading, so batches never
  /// overlap.
  bool get canShowMore => !_disposed && hasMore && inFlight == 0;

  /// A retry may start only below the in-flight limit.
  bool get canRetry => !_disposed && inFlight < batchSize;

  /// Reveals and requests the next batch.
  void showMore() {
    if (!canShowMore) return;
    final start = visibleCount;
    visibleCount = math.min(slots.length, start + batchSize);
    for (var index = start; index < visibleCount; index++) {
      _fetch(slots[index]);
    }
    notifyListeners();
  }

  /// Requests a visible position again after a temporary failure.
  void retry(HistoricalPlaceSlot slot) {
    if (!canRetry ||
        slot.status != HistoricalPlaceStatus.failed ||
        !visible.contains(slot)) {
      return;
    }
    _fetch(slot);
    notifyListeners();
  }

  Future<void> _fetch(HistoricalPlaceSlot slot) async {
    if (slot.status == HistoricalPlaceStatus.loading ||
        slot.status == HistoricalPlaceStatus.loaded ||
        slot.status == HistoricalPlaceStatus.unavailable) {
      return;
    }
    slot.status = HistoricalPlaceStatus.loading;
    try {
      final restaurant = await _load(slot.placeId);
      if (_disposed) return;
      if (restaurant.id != slot.placeId) {
        slot.status = HistoricalPlaceStatus.unavailable;
      } else {
        slot.restaurant = restaurant;
        slot.status = HistoricalPlaceStatus.loaded;
      }
    } catch (error) {
      if (_disposed) return;
      slot.status = isPermanentHistoricalDetailsFailure(error)
          ? HistoricalPlaceStatus.unavailable
          : HistoricalPlaceStatus.failed;
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
