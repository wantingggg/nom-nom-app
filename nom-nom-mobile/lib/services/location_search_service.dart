import 'package:cloud_functions/cloud_functions.dart';

import '../models/malaysian_area.dart';

/// A place found by searching Malaysia. Google Places content: kept in memory
/// only, never saved to a profile or to the device.
class LocationSearchResult {
  const LocationSearchResult({required this.area, this.town});

  final MalaysianArea area;

  /// The town and state, for telling apart places that share a name.
  final String? town;

  /// Null when the reply has no usable name or coordinates.
  static LocationSearchResult? fromMap(Map<String, dynamic> map) {
    final name = map['name'];
    final latitude = map['latitude'];
    final longitude = map['longitude'];
    final town = map['town'];
    if (name is! String || name.trim().isEmpty) return null;
    if (latitude is! num || latitude.abs() > 90) return null;
    if (longitude is! num || longitude.abs() > 180) return null;
    return LocationSearchResult(
      area: MalaysianArea(
        name: name.trim(),
        latitude: latitude.toDouble(),
        longitude: longitude.toDouble(),
      ),
      town: town is String && town.trim().isNotEmpty ? town.trim() : null,
    );
  }
}

class LocationSearchException implements Exception {
  const LocationSearchException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Finds places outside the app's own area list. Each call makes one Google
/// Places request, so call it only when the user asks for a search.
class LocationSearchService {
  LocationSearchService({FirebaseFunctions? functions})
    : _functions =
          functions ?? FirebaseFunctions.instanceFor(region: 'asia-southeast1');

  final FirebaseFunctions _functions;

  Future<List<LocationSearchResult>> search(String query) async {
    try {
      final result = await _functions
          .httpsCallable(
            'locationSearchV1',
            options: HttpsCallableOptions(timeout: const Duration(seconds: 15)),
          )
          .call<Map<String, dynamic>>({'query': query.trim()});
      return parseResults(result.data);
    } on FirebaseFunctionsException catch (error) {
      throw LocationSearchException(messageFor(error.code));
    } catch (_) {
      throw LocationSearchException(messageFor('unavailable'));
    }
  }

  static List<LocationSearchResult> parseResults(Map<String, dynamic> data) {
    final values = data['locations'];
    if (values is! List) return const [];
    return values
        .whereType<Map>()
        .map(
          (value) =>
              LocationSearchResult.fromMap(Map<String, dynamic>.from(value)),
        )
        .whereType<LocationSearchResult>()
        .toList(growable: false);
  }

  static String messageFor(String code) => switch (code) {
    'unauthenticated' => 'Please sign in again to search for a location.',
    'invalid-argument' => 'Try a longer or simpler place name.',
    'deadline-exceeded' => 'The search took too long. Please try again.',
    'resource-exhausted' => 'Location search is busy. Please try again soon.',
    _ =>
      'Couldn’t search for this location. Check your connection and try again.',
  };
}
