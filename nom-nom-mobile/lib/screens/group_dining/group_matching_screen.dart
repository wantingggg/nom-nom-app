import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import '../../models/restaurant.dart';
import '../../models/restaurant_cuisine.dart';
import '../../services/group_dining_service.dart';
import '../../services/restaurant_service.dart';
import '../../services/user_profile_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/google_photo_attribution.dart';
import '../home/restaurant_details_screen.dart';
import '../directory/directory_recommendation_adapter.dart';

Map<String, int> matchingGenerationScores(
  Map<String, dynamic>? generated,
  Map<String, dynamic> read,
) {
  if (generated == null ||
      generated['generationId'] is! String ||
      generated['generationId'] != read['generationId'] ||
      generated['groupVersion'] is! int ||
      generated['groupVersion'] != read['groupVersion']) {
    return {};
  }
  final scores = <String, int>{};
  final duplicates = <String>{};
  for (final item in [
    ...(generated['mainResults'] is List
        ? generated['mainResults'] as List
        : []),
    ...(generated['alternatives'] is List
        ? generated['alternatives'] as List
        : []),
  ]) {
    if (item is! Map || item['restaurant'] is! Map) continue;
    final id = (item['restaurant'] as Map)['placeId'];
    final value = item['relativeCloseness'];
    if (id is! String ||
        value is! num ||
        !value.isFinite ||
        value < 0 ||
        value > 1) {
      continue;
    }
    final score = DirectoryRecommendationAdapter.matchPercentage(
      value.toDouble(),
    );
    if (score == null) continue;
    if (scores.containsKey(id)) duplicates.add(id);
    scores[id] = score;
  }
  for (final id in duplicates) {
    scores.remove(id);
  }
  return scores;
}

class GroupMatchingScreen extends StatefulWidget {
  const GroupMatchingScreen({
    super.key,
    required this.service,
    required this.groupId,
  });
  final GroupDiningService service;
  final String groupId;

  @override
  State<GroupMatchingScreen> createState() => _GroupMatchingScreenState();
}

class _GroupMatchingScreenState extends State<GroupMatchingScreen> {
  late final group = widget.service.group(widget.groupId);
  late final members = widget.service.members(widget.groupId);
  Timer? timer;
  String state = 'loading';
  String? error;
  bool busy = false;
  bool polling = false;

  @override
  void initState() {
    super.initState();
    refresh();
    timer = Timer.periodic(const Duration(seconds: 5), (_) => refresh());
  }

  Future<void> refresh({bool clearError = true}) async {
    if (polling || busy) return;
    polling = true;
    try {
      final data = await widget.service.recommendations(
        'status',
        widget.groupId,
      );
      if (mounted) {
        setState(() {
          state = data['state'] as String? ?? 'idle';
          if (clearError) error = null;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => error = 'Unable to check matching. Please try again.');
      }
    } finally {
      polling = false;
    }
  }

  Future<void> generate() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
      state = 'generating';
    });
    try {
      await widget.service.recommendations('generate', widget.groupId);
      if (mounted) setState(() => state = 'ready');
    } catch (_) {
      if (mounted) {
        setState(() {
          state = 'idle';
          error = 'Matching could not be completed. Please try again.';
        });
      }
    } finally {
      if (mounted) {
        setState(() => busy = false);
        await refresh(clearError: false);
      }
    }
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: AppTheme.background,
    appBar: AppBar(
      title: const Text('Group Matching'),
      backgroundColor: AppTheme.background,
    ),
    body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: group,
      builder: (context, groupSnap) {
        if (groupSnap.hasError) {
          return const Center(child: Text('Group unavailable.'));
        }
        if (!groupSnap.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final data = groupSnap.data!.data();
        if (data == null || data['status'] != 'open') {
          return const Center(
            child: Text('This group is closed or unavailable.'),
          );
        }
        return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: members,
          builder: (context, memberSnap) {
            if (memberSnap.hasError) {
              return const Center(child: Text('Group unavailable.'));
            }
            if (!memberSnap.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final list = memberSnap.data!.docs;
            if (!list.any((member) => member.id == widget.service.uid)) {
              return const Center(
                child: Text('You are no longer a member of this group.'),
              );
            }
            final ready =
                !groupSnap.data!.metadata.isFromCache &&
                !memberSnap.data!.metadata.isFromCache &&
                list.isNotEmpty &&
                list.length == data['memberCount'] &&
                list.every((member) => member.data()['ready'] == true) &&
                data['readyCount'] == list.length &&
                data['allReady'] == true;
            final host = data['hostUid'] == widget.service.uid;
            return ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Text(
                  data['name'] as String? ?? 'Group',
                  style: AppTheme.brandName.copyWith(fontSize: 22),
                ),
                const SizedBox(height: 16),
                if (busy || state == 'generating' || state == 'loading')
                  const Center(child: CircularProgressIndicator()),
                const SizedBox(height: 12),
                Text(switch (state) {
                  'generating' => 'Finding recommendations...',
                  'ready' => 'Recommendations are ready',
                  'stale' =>
                    'Group preferences changed. New recommendations are needed.',
                  'loading' => 'Checking matching status...',
                  _ => 'Waiting for recommendations',
                }, style: const TextStyle(color: AppTheme.mutedText)),
                if (error != null) ...[
                  const SizedBox(height: 12),
                  Text(error!),
                  TextButton(
                    onPressed: () => refresh(),
                    child: const Text('Try again'),
                  ),
                ],
                const SizedBox(height: 18),
                if (host)
                  FilledButton(
                    onPressed:
                        ready &&
                            !busy &&
                            state != 'generating' &&
                            state != 'loading'
                        ? generate
                        : null,
                    style: FilledButton.styleFrom(
                      backgroundColor: AppTheme.brown,
                    ),
                    child: const Text('Generate Recommendations'),
                  ),
                if (!ready)
                  const Text(
                    'All current members must be ready.',
                    style: TextStyle(color: AppTheme.mutedText),
                  ),
                if (state == 'ready')
                  OutlinedButton(
                    onPressed: () async {
                      await Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => GroupRecommendationsScreen(
                            service: widget.service,
                            groupId: widget.groupId,
                            location: data['location'] as Map?,
                          ),
                        ),
                      );
                      await refresh();
                    },
                    child: const Text('View Recommendations'),
                  ),
              ],
            );
          },
        );
      },
    ),
  );
}

class GroupRecommendationsScreen extends StatefulWidget {
  const GroupRecommendationsScreen({
    super.key,
    required this.service,
    required this.groupId,
    this.location,
    this.generated,
    this.favouriteLoader,
    this.favouriteUpdater,
  });
  final GroupDiningService service;
  final String groupId;
  final Map? location;
  final Map<String, dynamic>? generated;
  final Future<List<String>> Function()? favouriteLoader;
  final Future<void> Function(Restaurant, bool)? favouriteUpdater;
  @override
  State<GroupRecommendationsScreen> createState() =>
      _GroupRecommendationsScreenState();
}

class _GroupRecommendationsScreenState
    extends State<GroupRecommendationsScreen> {
  final favourites = <String>{};
  final updatingFavourites = <String>{};
  bool favouritesLoaded = false;
  late final String initialUid = widget.service.uid;
  late Future<Map<String, dynamic>> result = widget.service.recommendations(
    'read',
    widget.groupId,
  );
  late final group = widget.service.group(widget.groupId);
  late final members = widget.service.members(widget.groupId);

  @override
  void initState() {
    super.initState();
    loadFavourites();
  }

  Future<void> loadFavourites() async {
    try {
      final ids =
          await (widget.favouriteLoader?.call() ??
              UserProfileService().getFavouriteIds());
      if (mounted && widget.service.uid == initialUid) {
        setState(() {
          favourites.addAll(ids);
          favouritesLoaded = true;
        });
      }
    } catch (_) {
      // Do not show an incorrect favourite state when the profile is unavailable.
    }
  }

  Future<void> toggleFavourite(Restaurant restaurant) async {
    if (updatingFavourites.contains(restaurant.id) ||
        widget.service.uid != initialUid) {
      return;
    }
    final wasFavourite = favourites.contains(restaurant.id);
    setState(() {
      updatingFavourites.add(restaurant.id);
    });
    try {
      if (widget.favouriteUpdater != null) {
        await widget.favouriteUpdater!(restaurant, wasFavourite);
      } else {
        final profile = UserProfileService();
        if (wasFavourite) {
          await profile.removeFavouriteRestaurant(restaurant.id);
        } else {
          await profile.saveFavouriteRestaurant(restaurant);
        }
      }
      if (mounted && widget.service.uid == initialUid) {
        setState(() {
          if (wasFavourite) {
            favourites.remove(restaurant.id);
          } else {
            favourites.add(restaurant.id);
          }
        });
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Unable to update favourite. Please try again.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => updatingFavourites.remove(restaurant.id));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: AppTheme.background,
    appBar: AppBar(
      title: const Text('Group Recommendations'),
      backgroundColor: AppTheme.background,
    ),
    body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: group,
      builder: (context, snapshot) {
        if (snapshot.hasError ||
            (snapshot.hasData && snapshot.data!.data()?['status'] != 'open')) {
          return const Center(
            child: Text('This group is closed or unavailable.'),
          );
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: members,
          builder: (context, memberSnap) {
            if (memberSnap.hasError) {
              return const Center(child: Text('Group unavailable.'));
            }
            if (!memberSnap.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            if (!memberSnap.data!.docs.any(
              (item) => item.id == widget.service.uid,
            )) {
              return const Center(
                child: Text('You are no longer a member of this group.'),
              );
            }
            return FutureBuilder<Map<String, dynamic>>(
              future: result,
              builder: (context, response) {
                if (response.hasError) {
                  return Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text(
                          'Recommendations are unavailable or out of date.',
                        ),
                        TextButton(
                          onPressed: () => setState(
                            () => result = widget.service.recommendations(
                              'read',
                              widget.groupId,
                            ),
                          ),
                          child: const Text('Try again'),
                        ),
                      ],
                    ),
                  );
                }
                if (!response.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final data = response.data!;
                if (data['groupVersion'] != snapshot.data!.data()?['version'] ||
                    snapshot.data!.data()?['allReady'] != true) {
                  return const Center(
                    child: Text(
                      'Group preferences changed. New recommendations are needed.',
                    ),
                  );
                }
                final cards = [
                  ...(data['mainResults'] as List? ?? []),
                  ...(data['alternatives'] as List? ?? []),
                ];
                final scores = matchingGenerationScores(widget.generated, data);
                if (cards.isEmpty) {
                  if (data['status'] != 'no_eligible_candidates') {
                    return const Center(
                      child: Text('Recommendations could not be prepared.'),
                    );
                  }
                  return const Center(
                    child: Text('No eligible restaurants found.'),
                  );
                }
                return ListView(
                  padding: const EdgeInsets.all(20),
                  children: [
                    const Text(
                      'Restaurant details are current and may have changed since matching.',
                      style: TextStyle(color: AppTheme.mutedText),
                    ),
                    ...cards.whereType<Map>().map(
                      (card) => _GroupResultCard(
                        card: card,
                        location: widget.location,
                        matchPercent: scores[card['placeId']],
                        isFavourite: favourites.contains(card['placeId']),
                        favouriteEnabled:
                            favouritesLoaded &&
                            !updatingFavourites.contains(card['placeId']),
                        onFavourite: toggleFavourite,
                      ),
                    ),
                    const GoogleMapsAttribution(),
                  ],
                );
              },
            );
          },
        );
      },
    ),
  );
}

class _GroupResultCard extends StatelessWidget {
  const _GroupResultCard({
    required this.card,
    this.location,
    this.matchPercent,
    required this.isFavourite,
    required this.favouriteEnabled,
    required this.onFavourite,
  });
  final Map card;
  final Map? location;
  final int? matchPercent;
  final bool isFavourite;
  final bool favouriteEnabled;
  final Future<void> Function(Restaurant) onFavourite;
  @override
  Widget build(BuildContext context) {
    final details = card['details'];
    if (details is! Map || details['placeId'] != card['placeId']) {
      return const Card(
        child: ListTile(title: Text('Restaurant details unavailable')),
      );
    }
    final photos = details['photos'] is List
        ? details['photos'] as List
        : const [];
    final photo = photos.isNotEmpty && photos.first is Map
        ? photos.first as Map
        : const {};
    final restaurant = Restaurant.fromMap({
      'id': details['placeId'],
      'name': details['name'],
      'address': details['address'],
      'latitude': details['latitude'],
      'longitude': details['longitude'],
      'rating': details['rating'],
      'userRatingCount': details['userRatingCount'],
      'priceLevel': details['priceLevel'],
      'priceRange': details['priceRange'],
      'types': details['types'],
      'photoName': photo['name'],
      'photoGoogleMapsUri': photo['googleMapsUri'],
      'photoAttributions': photo['attributions'],
    });
    final lat = (location?['latitude'] as num?)?.toDouble();
    final lon = (location?['longitude'] as num?)?.toDouble();
    final distance = lat != null && lon != null
        ? Geolocator.distanceBetween(
                lat,
                lon,
                restaurant.latitude,
                restaurant.longitude,
              ) /
              1000
        : null;
    final halal = details['halalStatus'];
    return Card(
      color: Colors.white,
      margin: const EdgeInsets.only(top: 16),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: Color(0xFFE2E8F0)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (restaurant.photoName != null &&
                safePhotoSourceUri(restaurant.photoGoogleMapsUri) != null &&
                restaurant.photoAttributions.isNotEmpty)
              FutureBuilder<String?>(
                future: RestaurantService().getPhotoUrl(restaurant.photoName!),
                builder: (context, snap) => ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: SizedBox(
                    width: double.infinity,
                    height: 176,
                    child: snap.data == null
                        ? const ColoredBox(color: Color(0xFFF1F5F9))
                        : Image.network(
                            snap.data!,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) =>
                                const ColoredBox(color: Color(0xFFF1F5F9)),
                          ),
                  ),
                ),
              ),
            if (restaurant.photoName == null ||
                safePhotoSourceUri(restaurant.photoGoogleMapsUri) == null ||
                restaurant.photoAttributions.isEmpty)
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: const SizedBox(
                  width: double.infinity,
                  height: 176,
                  child: ColoredBox(color: Color(0xFFF1F5F9)),
                ),
              ),
            if (restaurant.photoAttributions.isNotEmpty)
              GooglePhotoAttributionLabel(
                attributions: restaurant.photoAttributions,
              ),
            GooglePhotoSourceLink(source: restaurant.photoGoogleMapsUri),
            Text(
              restaurant.name,
              style: AppTheme.brandName.copyWith(fontSize: 18),
            ),
            if (restaurant.priceRange?.label != null ||
                restaurant.priceLevel != null)
              Text(
                restaurant.priceLabel,
                style: const TextStyle(
                  color: AppTheme.mutedText,
                  fontWeight: FontWeight.w700,
                ),
              ),
            if (favouriteEnabled)
              IconButton(
                tooltip: isFavourite ? 'Remove favourite' : 'Add favourite',
                onPressed: () => onFavourite(restaurant),
                icon: Icon(
                  isFavourite
                      ? Icons.favorite_rounded
                      : Icons.favorite_border_rounded,
                ),
              ),
            const SizedBox(height: 8),
            Text(
              restaurant.address,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: AppTheme.mutedText),
            ),
            if (details['rating'] is num) Text('Rating: ${details['rating']}'),
            if (details['userRatingCount'] is int &&
                details['userRatingCount'] >= 0)
              Text(
                '(${details['userRatingCount']} reviews)',
                style: const TextStyle(color: AppTheme.mutedText),
              ),
            if (restaurant.types.isNotEmpty)
              Text(RestaurantCuisineClassifier.classify(restaurant).label),
            if (distance != null)
              Text('${distance.toStringAsFixed(1)} km away'),
            if (halal == 'google_listed_halal')
              const Text('Google-listed Halal; not official certification.'),
            if (halal == 'officially_verified')
              const Text('Official Halal evidence verified.'),
            if (matchPercent != null)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFF1BD),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  'Group Match: $matchPercent%',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              )
            else if (card['matchPercent'] is num &&
                (card['matchPercent'] as num).isFinite &&
                (card['matchPercent'] as num) >= 0 &&
                (card['matchPercent'] as num) <= 100)
              Text('Group Match: ${card['matchPercent']}%'),
            if (distance != null)
              TextButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => RestaurantDetailsScreen(
                      restaurant: restaurant,
                      distanceKm: distance,
                      halalStatus: halal as String?,
                    ),
                  ),
                ),
                child: const Text('View Details'),
              ),
          ],
        ),
      ),
    );
  }
}
