import '../../widgets/restaurant_photo_fallback.dart';
import 'dart:async';
import 'dart:math' as math;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import '../../models/restaurant.dart';
import '../../models/restaurant_cuisine.dart';
import '../../services/group_dining_service.dart';
import '../../services/group_selection_request.dart';
import '../../services/restaurant_service.dart';
import '../../services/user_profile_service.dart';
import '../../theme/app_theme.dart';
import '../../utils/group_match_explanation.dart';
import '../../widgets/google_photo_attribution.dart';
import '../home/restaurant_details_screen.dart';
import '../directory/directory_recommendation_adapter.dart';
import 'group_session.dart';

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

bool isConfirmedSingleGroupRecommendation(
  Map<String, dynamic>? generated,
  Map<String, dynamic> read,
  List cards,
) {
  if (cards.length != 1 || cards.first is! Map) return false;
  final card = cards.first as Map;
  if (read['historicalRankingAvailable'] == true &&
      card['historicalRank'] == 1) {
    return true;
  }
  if (generated == null ||
      generated['generationId'] is! String ||
      generated['generationId'] != read['generationId'] ||
      generated['groupVersion'] is! int ||
      generated['groupVersion'] != read['groupVersion']) {
    return false;
  }
  final main = generated['mainResults'];
  final alternatives = generated['alternatives'];
  if (main is! List || alternatives is! List) return false;
  final items = [...main, ...alternatives];
  if (items.length != 1 || items.first is! Map) return false;
  final item = items.first as Map;
  final restaurant = item['restaurant'];
  return restaurant is Map &&
      restaurant['placeId'] == card['placeId'] &&
      item['topsisRank'] == 1;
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
  late final GroupSession _session;

  @override
  void initState() {
    super.initState();
    _session = GroupSession(widget.service);
    refresh();
    timer = Timer.periodic(const Duration(seconds: 5), (_) => refresh());
  }

  Future<void> refresh({bool clearError = true}) async {
    if (polling || busy || !_session.isCurrent) return;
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
    if (busy || !_session.isCurrent) return;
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
        if (!_session.isCurrent) return const SizedBox.shrink();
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
            if (!_session.isCurrent) return const SizedBox.shrink();
            if (memberSnap.hasError) {
              return const Center(child: Text('Group unavailable.'));
            }
            if (!memberSnap.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final list = memberSnap.data!.docs;
            if (!list.any((member) => member.id == _session.uid)) {
              return const Center(
                child: Text('You are no longer a member of this group.'),
              );
            }
            final ready =
                !groupSnap.data!.metadata.isFromCache &&
                !memberSnap.data!.metadata.isFromCache &&
                list.length >= 2 &&
                list.length == data['memberCount'] &&
                list.every((member) => member.data()['ready'] == true) &&
                data['readyCount'] == list.length &&
                data['allReady'] == true;
            final host = data['hostUid'] == _session.uid;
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
                if (list.length < 2) ...[
                  const SizedBox(height: 12),
                  const Text(
                    'At least 2 members are required to generate group recommendations.',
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
  late final GroupSession _session;
  late Future<Map<String, dynamic>> result = widget.service.recommendations(
    'read',
    widget.groupId,
  );
  late final group = widget.service.group(widget.groupId);
  late final members = widget.service.members(widget.groupId);
  StreamSubscription<String?>? accountSubscription;
  bool selecting = false;
  GroupSelectionRequest? retryRequest;

  bool get currentSession => mounted && _session.isCurrent;

  Future<void> selectForGroup(Map card, Map<String, dynamic> data) async {
    if (selecting || !currentSession) return;
    final placeId = card['placeId'];
    final generationId = data['generationId'];
    final version = data['groupVersion'];
    if (placeId is! String || generationId is! String || version is! int) {
      return;
    }
    setState(() => selecting = true);
    try {
      final selected = await widget.service.currentSelection(widget.groupId);
      if (!mounted || !currentSession) return;
      if (selected != null &&
          (selected['selectionId'] is! String ||
              (selected['source'] != 'assistant' &&
                  (selected['generationId'] != generationId ||
                      selected['groupVersion'] != version)))) {
        throw StateError('Selection state is out of date.');
      }
      if (selected?['placeId'] == placeId) {
        Navigator.of(context).pop();
        return;
      }
      if (selected?['source'] == 'assistant' &&
          selected?['state'] == 'confirmed') {
        throw StateError(
          'Reopen voting before changing the confirmed restaurant.',
        );
      }
      if (selected != null) {
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            backgroundColor: Colors.white,
            surfaceTintColor: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(24),
            ),
            title: const Text(
              'Change Restaurant?',
              style: TextStyle(
                fontFamily: AppTheme.displayFont,
                fontSize: 25,
                color: AppTheme.darkText,
              ),
            ),
            content: const SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: double.infinity,
                    child: Text(
                      'Selecting another restaurant will reset the current votes. All group members will need to vote again.',
                      style: TextStyle(
                        fontFamily: AppTheme.poppinsFont,
                        fontSize: 12,
                        color: AppTheme.brown,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            actionsPadding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
            actions: [
              Row(
                children: [
                  Expanded(
                    child: TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      style: TextButton.styleFrom(
                        backgroundColor: const Color(0xFFF3F0EB),
                        foregroundColor: AppTheme.darkText,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: Text(
                        'Cancel',
                        style: AppTheme.primaryButtonLabel.copyWith(
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      onPressed: () => Navigator.pop(context, true),
                      style: FilledButton.styleFrom(
                        backgroundColor: AppTheme.brown,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: Text(
                        'Change',
                        style: AppTheme.primaryButtonLabel.copyWith(
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
        if (!mounted || !currentSession || confirmed != true) return;
      }
      final expected = selected?['selectionId'] as String?;
      final old = retryRequest;
      final request =
          old != null &&
              old.placeId == placeId &&
              old.generationId == generationId &&
              old.groupVersion == version &&
              old.expectedSelectionId == expected
          ? old
          : GroupSelectionRequest(
              groupId: widget.groupId,
              placeId: placeId,
              generationId: generationId,
              groupVersion: version,
              expectedSelectionId: expected,
            );
      retryRequest = request;
      await widget.service.selectRestaurant(request);
      if (mounted && currentSession) Navigator.of(context).pop();
    } catch (_) {
      if (mounted && currentSession) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Unable to select this restaurant. Refresh the group and try again.',
            ),
          ),
        );
      }
    } finally {
      if (currentSession) setState(() => selecting = false);
    }
  }

  @override
  void dispose() {
    accountSubscription?.cancel();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _session = GroupSession(widget.service);
    accountSubscription = widget.service.accountChanges.listen((uid) {
      if (uid == _session.uid) return;
      _session.end();
      if (mounted) setState(() {});
    });
    loadFavourites();
  }

  Future<void> loadFavourites() async {
    try {
      final ids =
          await (widget.favouriteLoader?.call() ??
              UserProfileService().getFavouriteIds());
      if (currentSession) {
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
    if (updatingFavourites.contains(restaurant.id) || !currentSession) return;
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
      if (currentSession) {
        setState(() {
          if (wasFavourite) {
            favourites.remove(restaurant.id);
          } else {
            favourites.add(restaurant.id);
          }
        });
      }
    } catch (_) {
      if (mounted && currentSession) {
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
      title: Text(
        'Group Recommendations',
        style: AppTheme.brandName.copyWith(
          fontSize: 20,
          fontWeight: FontWeight.w400,
        ),
      ),
      backgroundColor: AppTheme.background,
    ),
    body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: group,
      builder: (context, snapshot) {
        if (!currentSession) return const SizedBox.shrink();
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
            if (!currentSession) return const SizedBox.shrink();
            if (memberSnap.hasError) {
              return const Center(child: Text('Group unavailable.'));
            }
            if (!memberSnap.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            if (!memberSnap.data!.docs.any((item) => item.id == _session.uid)) {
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
                          onPressed: () {
                            if (!currentSession) return;
                            setState(
                              () => result = widget.service.recommendations(
                                'read',
                                widget.groupId,
                              ),
                            );
                          },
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
                final generatedAt = data['generatedAt'] is String
                    ? DateTime.tryParse(
                        data['generatedAt'] as String,
                      )?.toLocal()
                    : null;
                final localizations = MaterialLocalizations.of(context);
                return ListView(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                  children: [
                    if (generatedAt != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Text(
                          '🕒 Generated ${localizations.formatShortMonthDay(generatedAt)}, ${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(generatedAt))}',
                          style: AppTheme.splashDescription,
                        ),
                      ),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFFBEB),
                        border: Border.all(color: const Color(0xFFF4D998)),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: const Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(Icons.info_outline_rounded, color: AppTheme.brown, size: 18),
                          SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'Restaurant details are current and may have changed since matching.',
                              style: TextStyle(
                                fontFamily: AppTheme.poppinsFont,
                                fontSize: 11,
                                height: 1.4,
                                color: AppTheme.brown,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    ...cards.whereType<Map>().map(
                      (card) => _GroupResultCard(
                        card: card,
                        location: widget.location,
                        matchPercent: scores[card['placeId']],
                        singleCandidate: isConfirmedSingleGroupRecommendation(
                          widget.generated,
                          data,
                          cards,
                        ),
                        isFavourite: favourites.contains(card['placeId']),
                        favouriteEnabled:
                            favouritesLoaded &&
                            !updatingFavourites.contains(card['placeId']),
                        onFavourite: toggleFavourite,
                        onSelect:
                            snapshot.data!.data()?['hostUid'] == _session.uid &&
                                card['placeId'] is String
                            ? () => selectForGroup(card, data)
                            : null,
                        selecting: selecting,
                      ),
                    ),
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
    required this.singleCandidate,
    required this.isFavourite,
    required this.favouriteEnabled,
    required this.onFavourite,
    this.onSelect,
    required this.selecting,
  });
  final VoidCallback? onSelect;
  final bool selecting;
  final Map card;
  final Map? location;
  final int? matchPercent;
  final bool singleCandidate;
  final bool isFavourite;
  final bool favouriteEnabled;
  final Future<void> Function(Restaurant) onFavourite;
  @override
  Widget build(BuildContext context) {
    final rawScore = card['matchPercent'];
    final validSavedScore =
        rawScore is num &&
        rawScore.isFinite &&
        rawScore >= 0 &&
        rawScore <= 100;
    final details = card['details'];
    if (details is! Map || details['placeId'] != card['placeId']) {
      return Card(
        child: ListTile(
          title: const Text('Restaurant details unavailable'),
          subtitle: singleCandidate
              ? const Text('Recommended for your group')
              : null,
        ),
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
      child: InkWell(
        key: ValueKey('group-result-card-${restaurant.id}'),
        borderRadius: BorderRadius.circular(16),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => RestaurantDetailsScreen(
              restaurant: restaurant,
              distanceKm: distance,
              halalStatus: halal as String?,
            ),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Stack(
                children: [
                  if (restaurant.photoName != null &&
                      safePhotoSourceUri(restaurant.photoGoogleMapsUri) !=
                          null &&
                      restaurant.photoAttributions.isNotEmpty)
                    FutureBuilder<String?>(
                      future: RestaurantService().getPhotoUrl(
                        restaurant.photoName!,
                      ),
                      builder: (context, snap) => ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: SizedBox(
                          width: double.infinity,
                          height: 176,
                          child: snap.data == null
                              ? const RestaurantPhotoFallback()
                              : Image.network(
                                  snap.data!,
                                  fit: BoxFit.cover,
                                  loadingBuilder: (context, child, progress) =>
                                      progress == null
                                      ? child
                                      : const RestaurantPhotoFallback(),
                                  errorBuilder: (_, _, _) =>
                                      const RestaurantPhotoFallback(),
                                ),
                        ),
                      ),
                    ),
                  if (restaurant.photoName == null ||
                      safePhotoSourceUri(restaurant.photoGoogleMapsUri) ==
                          null ||
                      restaurant.photoAttributions.isEmpty)
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: const SizedBox(
                        width: double.infinity,
                        height: 176,
                        child: RestaurantPhotoFallback(),
                      ),
                    ),
                  if (singleCandidate ||
                      matchPercent != null ||
                      validSavedScore)
                    Positioned(
                      top: 10,
                      right: 10,
                      child: Builder(
                        builder: (context) {
                          final explanation = groupMatchExplanation(
                            card['currentFit'],
                          );
                          final badge = Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 7,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(18),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  matchPercent != null || validSavedScore
                                      ? 'Group Match: ${matchPercent ?? card['matchPercent']}%'
                                      : 'Recommended for your group',
                                  style: const TextStyle(
                                    fontFamily: AppTheme.poppinsFont,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: AppTheme.darkText,
                                  ),
                                ),
                                if (explanation != null)
                                  const Padding(
                                    padding: EdgeInsets.only(left: 4),
                                    child: Icon(
                                      Icons.info_outline_rounded,
                                      size: 14,
                                      color: AppTheme.mutedText,
                                      semanticLabel: 'Why this Group Match',
                                    ),
                                  ),
                              ],
                            ),
                          );
                          if (explanation == null) {
                            return GestureDetector(onTap: () {}, child: badge);
                          }
                          return GroupMatchInfo(
                            explanation: explanation,
                            child: badge,
                          );
                        },
                      ),
                    ),
                  if (favouriteEnabled)
                    Positioned(
                      right: 10,
                      bottom: 10,
                      child: Material(
                        color: Colors.white.withValues(alpha: 0.9),
                        shape: const CircleBorder(
                          side: BorderSide(color: Color(0xFFE2E8F0)),
                        ),
                        elevation: 2,
                        child: SizedBox(
                          width: 32,
                          height: 32,
                          child: IconButton(
                            tooltip: isFavourite
                                ? 'Remove favourite'
                                : 'Add favourite',
                            onPressed: () => onFavourite(restaurant),
                            padding: EdgeInsets.zero,
                            icon: Icon(
                              isFavourite
                                  ? Icons.favorite_rounded
                                  : Icons.favorite_border_rounded,
                              size: 16,
                              color: isFavourite
                                  ? const Color(0xFFFF2D6F)
                                  : AppTheme.mutedText,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (restaurant.photoAttributions.isNotEmpty)
                          GooglePhotoAttributionLabel(
                            attributions: restaurant.photoAttributions,
                          ),
                        GooglePhotoSourceLink(
                          source: restaurant.photoGoogleMapsUri,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  const GoogleMapsAttribution(),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      restaurant.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: AppTheme.poppinsFont,
                        fontSize: 14,
                        height: 1.25,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.darkText,
                      ),
                    ),
                  ),
                  if (restaurant.priceRange?.label != null ||
                      restaurant.priceLevel != null) ...[
                    const SizedBox(width: 12),
                    Flexible(
                      child: Text(
                        restaurant.priceLabel,
                        textAlign: TextAlign.right,
                        style: const TextStyle(
                          fontFamily: AppTheme.poppinsFont,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.mutedText,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 5),
              Text(
                [
                  if (restaurant.types.isNotEmpty)
                    RestaurantCuisineClassifier.classify(restaurant).label,
                  if (restaurant.address.isNotEmpty) restaurant.address,
                ].join(' · '),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontFamily: AppTheme.poppinsFont,
                  fontSize: 11,
                  fontStyle: FontStyle.italic,
                  color: AppTheme.mutedText,
                ),
              ),
              if (halal == 'google_listed_halal')
                const Text('Google-listed Halal; not official certification.'),
              if (halal == 'officially_verified')
                const Text('Official Halal evidence verified.'),
              if (details['rating'] is num ||
                  details['userRatingCount'] is int ||
                  distance != null) ...[
                const SizedBox(height: 9),
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    if (details['rating'] is num) ...[
                      const Icon(
                        Icons.star_rounded,
                        size: 20,
                        color: Color(0xFFFFB000),
                      ),
                      Text(
                        'Rating: ${details['rating']}',
                        style: const TextStyle(
                          fontFamily: AppTheme.poppinsFont,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFFC45100),
                        ),
                      ),
                    ],
                    if (details['userRatingCount'] is int &&
                        details['userRatingCount'] >= 0)
                      Text(
                        '(${details['userRatingCount']} reviews)',
                        style: const TextStyle(
                          fontFamily: AppTheme.poppinsFont,
                          fontSize: 11,
                          color: AppTheme.mutedText,
                        ),
                      ),
                    if (distance != null) ...[
                      const Icon(
                        Icons.location_on_outlined,
                        size: 15,
                        color: AppTheme.mutedText,
                      ),
                      Text(
                        '${distance.toStringAsFixed(1)} km',
                        style: const TextStyle(
                          fontFamily: AppTheme.poppinsFont,
                          fontSize: 11,
                          color: AppTheme.mutedText,
                        ),
                      ),
                    ],
                  ],
                ),
              ],
              if (restaurant.types.isNotEmpty) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Text(
                    RestaurantCuisineClassifier.classify(restaurant).label,
                    style: const TextStyle(
                      fontFamily: AppTheme.poppinsFont,
                      fontSize: 10,
                      color: Color(0xFF475569),
                    ),
                  ),
                ),
              ],
              if (onSelect != null) ...[
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  height: 40,
                  child: FilledButton(
                    onPressed: selecting ? null : onSelect,
                    style: FilledButton.styleFrom(
                      backgroundColor: AppTheme.brown,
                      foregroundColor: Colors.white,
                      shape: const StadiumBorder(),
                      textStyle: AppTheme.primaryButtonLabel.copyWith(
                        fontSize: 13,
                      ),
                    ),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        selecting ? 'Selecting...' : 'Select for Group',
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// The Group Match info icon: a tap shows one sentence in the same Tooltip
/// the Bite Directory Match badge uses.
class GroupMatchInfo extends StatelessWidget {
  const GroupMatchInfo({required this.explanation, this.child, super.key});
  final String explanation;
  final Widget? child;

  /// Widest the tooltip may be; narrower on small screens.
  static const maxTooltipWidth = 260.0;

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    return Tooltip(
      message: explanation,
      triggerMode: TooltipTriggerMode.tap,
      showDuration: const Duration(seconds: 6),
      constraints: BoxConstraints(
        maxWidth: math.max(0, math.min(maxTooltipWidth, screenWidth - 32)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      margin: const EdgeInsets.symmetric(horizontal: 16),
      preferBelow: true,
      verticalOffset: 14,
      decoration: BoxDecoration(
        color: AppTheme.darkText,
        borderRadius: BorderRadius.circular(10),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.18),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      textStyle: const TextStyle(
        fontFamily: AppTheme.poppinsFont,
        fontSize: 12,
        fontWeight: FontWeight.w500,
        height: 1.4,
        color: Colors.white,
      ),
      textAlign: TextAlign.start,
      child:
          child ??
          const Padding(
            padding: EdgeInsets.only(left: 4),
            child: Icon(
              Icons.info_outline_rounded,
              size: 14,
              color: AppTheme.mutedText,
              semanticLabel: 'Why this Group Match',
            ),
          ),
    );
  }
}
