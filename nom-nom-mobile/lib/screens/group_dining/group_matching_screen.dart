import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import '../../models/restaurant.dart';
import '../../services/group_dining_service.dart';
import '../../services/restaurant_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/google_photo_attribution.dart';
import '../home/restaurant_details_screen.dart';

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
  });
  final GroupDiningService service;
  final String groupId;
  final Map? location;
  @override
  State<GroupRecommendationsScreen> createState() =>
      _GroupRecommendationsScreenState();
}

class _GroupRecommendationsScreenState
    extends State<GroupRecommendationsScreen> {
  late Future<Map<String, dynamic>> result = widget.service.recommendations(
    'read',
    widget.groupId,
  );
  late final group = widget.service.group(widget.groupId);
  late final members = widget.service.members(widget.groupId);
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
  const _GroupResultCard({required this.card, this.location});
  final Map card;
  final Map? location;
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
                builder: (context, snap) => snap.data == null
                    ? const SizedBox.shrink()
                    : Image.network(
                        snap.data!,
                        height: 140,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => const SizedBox.shrink(),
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
            Text(
              restaurant.address,
              style: const TextStyle(color: AppTheme.mutedText),
            ),
            if (halal == 'google_listed_halal')
              const Text('Google-listed Halal; not official certification.'),
            if (halal == 'officially_verified')
              const Text('Official Halal evidence verified.'),
            if (card['matchPercent'] is num &&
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
