import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

import '../../models/assistant_models.dart';
import '../../models/restaurant.dart';
import '../../services/restaurant_service.dart';
import '../../widgets/google_photo_attribution.dart';

/// Loads fresh Google details for one Place ID.
typedef AssistantHistoricalDetailsLoader =
    Future<Restaurant> Function(String placeId);

/// Restaurant cards shown for one Assistant response, live or restored.
/// Restored responses show the same first cards as the live response did:
/// main results, then alternatives, cut at this limit.
const assistantRecommendationDisplayLimit = 5;

/// Number of restaurants a restored response shows: the same as live.
int historicalRecommendationDisplayCount(
  AssistantHistoricalRecommendation references,
) => math.min(references.count, assistantRecommendationDisplayLimit);

/// One GPS fix of the user's own device, used only to show current distances
/// on restored cards. Held in memory; never stored or sent anywhere.
class AssistantCurrentLocation {
  const AssistantCurrentLocation({
    required this.latitude,
    required this.longitude,
    required this.accuracyMeters,
    required this.capturedAt,
  });

  final double latitude;
  final double longitude;
  final double accuracyMeters;
  final DateTime capturedAt;

  /// Worse than this, a straight-line distance would mislead.
  static const maxAccuracyMeters = 1000.0;

  /// Older than this, the fix no longer counts as current.
  static const maxAge = Duration(minutes: 15);

  /// A reported accuracy of zero or less means unknown, so it is not used.
  bool isReliableAt(DateTime now) {
    final age = now.difference(capturedAt);
    return latitude.isFinite &&
        longitude.isFinite &&
        latitude.abs() <= 90 &&
        longitude.abs() <= 180 &&
        accuracyMeters.isFinite &&
        accuracyMeters > 0 &&
        accuracyMeters <= maxAccuracyMeters &&
        age <= maxAge &&
        age >= const Duration(minutes: -1);
  }
}

/// Current straight-line distance from [location] to the freshly loaded
/// [restaurant], formatted like the live cards ("2.3 km"). Null when the
/// location is missing, stale or too inaccurate.
String? historicalDistanceLabel(
  AssistantCurrentLocation? location,
  Restaurant restaurant, {
  DateTime? now,
}) {
  if (location == null || !location.isReliableAt(now ?? DateTime.now())) {
    return null;
  }
  if (!restaurant.latitude.isFinite ||
      !restaurant.longitude.isFinite ||
      restaurant.latitude.abs() > 90 ||
      restaurant.longitude.abs() > 180) {
    return null;
  }
  final meters = Geolocator.distanceBetween(
    location.latitude,
    location.longitude,
    restaurant.latitude,
    restaurant.longitude,
  );
  if (!meters.isFinite) return null;
  return '${(meters / 1000).toStringAsFixed(1)} km';
}

/// The card's [Restaurant] from fresh details, with the first photo whose
/// Google source link is safe, in the same fields the live recommendation
/// cards use (`photoName`, `photoGoogleMapsUri`, `photoAttributions`). The
/// details response carries photos only in its `photos` list, so without this
/// every historical card showed the placeholder. Nothing here is stored.
Restaurant historicalRestaurantFromDetails(RestaurantDetails details) {
  final base = details.restaurant;
  RestaurantPhotoReference? photo;
  for (final candidate in details.photos) {
    if (candidate.name.isNotEmpty &&
        safePhotoSourceUri(candidate.googleMapsUri) != null) {
      photo = candidate;
      break;
    }
  }
  if (photo == null) return base;
  final named = photo.attributions
      .where((value) => value.displayName.isNotEmpty)
      .toList(growable: false);
  final fallback = photo.attributionName;
  final attributions = named.isNotEmpty
      ? named
      : fallback == null || fallback.isEmpty
      ? const <RestaurantPhotoAttribution>[]
      : [
          RestaurantPhotoAttribution(
            displayName: fallback,
            uri: photo.attributionUri,
          ),
        ];
  return Restaurant(
    id: base.id,
    name: base.name,
    address: base.address,
    latitude: base.latitude,
    longitude: base.longitude,
    rating: base.rating,
    userRatingCount: base.userRatingCount,
    priceLevel: base.priceLevel,
    priceRange: base.priceRange,
    photoName: photo.name,
    photoGoogleMapsUri: photo.googleMapsUri,
    photoAttributions: attributions,
    primaryType: base.primaryType,
    types: base.types,
  );
}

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
/// Only the first `displayLimit` positions (main results, then alternatives)
/// become slots, so a restored response shows the same restaurants, order
/// and rank positions as the live one. Stored references are not changed.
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
    int displayLimit = assistantRecommendationDisplayLimit,
  }) : slots = List.unmodifiable(
         [
           for (final (index, id) in references.mainPlaceIds.indexed)
             HistoricalPlaceSlot(
               placeId: id,
               isAlternative: false,
               position: references.mainRanks?[index] ?? index + 1,
             ),
           for (final (index, id) in references.alternativePlaceIds.indexed)
             HistoricalPlaceSlot(
               placeId: id,
               isAlternative: true,
               position: references.alternativeRanks?[index] ?? index + 1,
             ),
         ].take(displayLimit),
       );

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
