import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import '../../models/restaurant.dart';
import '../../models/restaurant_cuisine.dart';
import '../../services/restaurant_service.dart';
import '../../services/group_dining_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/google_photo_attribution.dart';
import '../home/restaurant_details_screen.dart';
import 'group_voting_panel.dart';

Map<dynamic, dynamic>? selectedRecommendationCard(
  Map selection,
  Map read,
  int groupVersion,
) {
  if (selection['groupVersion'] != groupVersion ||
      read['groupVersion'] != groupVersion ||
      selection['generationId'] is! String ||
      selection['generationId'] != read['generationId'] ||
      selection['placeId'] is! String) {
    return null;
  }
  final cards =
      [
            if (read['mainResults'] is List) ...read['mainResults'] as List,
            if (read['alternatives'] is List) ...read['alternatives'] as List,
          ]
          .whereType<Map>()
          .where((card) => card['placeId'] == selection['placeId'])
          .toList();
  return cards.length == 1 ? cards.single : null;
}

class SelectedRestaurantCard extends StatelessWidget {
  const SelectedRestaurantCard({
    super.key,
    required this.selection,
    required this.card,
    this.location,
    this.voting,
  });
  final Widget? voting;
  final Map selection;
  final Map card;
  final Map? location;

  @override
  Widget build(BuildContext context) {
    final details = card['details'];
    final title = selection['state'] == 'confirmed'
        ? 'Confirmed Restaurant'
        : 'Selected Restaurant';
    if (details is! Map || details['placeId'] != selection['placeId']) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: AppTheme.brandName.copyWith(fontSize: 18)),
          const SizedBox(height: 10),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('Restaurant details unavailable.'),
                  if (selection['source'] == 'assistant')
                    const Text('AI Suggested'),
                  ?voting,
                ],
              ),
            ),
          ),
        ],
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
    final distance =
        lat != null &&
            lon != null &&
            details['latitude'] is num &&
            details['longitude'] is num
        ? Geolocator.distanceBetween(
                lat,
                lon,
                restaurant.latitude,
                restaurant.longitude,
              ) /
              1000
        : null;
    final score = card['matchPercent'];
    final aiSuggested = selection['source'] == 'assistant';
    final safePhoto =
        restaurant.photoName != null &&
        safePhotoSourceUri(restaurant.photoGoogleMapsUri) != null &&
        restaurant.photoAttributions.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: AppTheme.brandName.copyWith(fontSize: 18)),
        const SizedBox(height: 10),
        Card(
          elevation: 0,
          color: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: const BorderSide(color: Color(0xFFE2E8F0)),
          ),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                InkWell(
                  mouseCursor: SystemMouseCursors.click,
                  hoverColor: Colors.transparent,
                  focusColor: const Color(0x1A8B4513),
                  highlightColor: const Color(0x0D8B4513),
                  splashColor: const Color(0x1A8B4513),
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => RestaurantDetailsScreen(
                        restaurant: restaurant,
                        distanceKm: distance,
                        halalStatus: details['halalStatus'] as String?,
                      ),
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: SizedBox(
                          width: 84,
                          height: 84,
                          child: safePhoto
                              ? FutureBuilder<String?>(
                                  future: RestaurantService().getPhotoUrl(
                                    restaurant.photoName!,
                                  ),
                                  builder: (context, snapshot) =>
                                      snapshot.data == null
                                      ? const ColoredBox(
                                          color: Color(0xFFF1F5F9),
                                        )
                                      : Image.network(
                                          snapshot.data!,
                                          fit: BoxFit.cover,
                                          errorBuilder: (_, _, _) =>
                                              const ColoredBox(
                                                color: Color(0xFFF1F5F9),
                                              ),
                                        ),
                                )
                              : const ColoredBox(color: Color(0xFFF1F5F9)),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: Text(
                                    restaurant.name,
                                    style: const TextStyle(
                                      fontFamily: AppTheme.poppinsFont,
                                      fontWeight: FontWeight.w700,
                                      color: AppTheme.darkText,
                                    ),
                                  ),
                                ),
                                if (aiSuggested)
                                  const Text(
                                    'AI Suggested',
                                    style: TextStyle(
                                      fontFamily: AppTheme.poppinsFont,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: AppTheme.brown,
                                    ),
                                  ),
                                if (!aiSuggested &&
                                    score is num &&
                                    score.isFinite &&
                                    score >= 0 &&
                                    score <= 100) ...[
                                  const SizedBox(width: 8),
                                  Text(
                                    '${score.round()}% Match',
                                    style: const TextStyle(
                                      fontFamily: AppTheme.poppinsFont,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: AppTheme.brown,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              RestaurantCuisineClassifier.classify(
                                restaurant,
                              ).label,
                              style: const TextStyle(
                                fontFamily: AppTheme.poppinsFont,
                                fontSize: 11,
                                fontStyle: FontStyle.italic,
                                color: AppTheme.mutedText,
                              ),
                            ),
                            if (restaurant.priceRange?.label != null ||
                                restaurant.priceLevel != null)
                              Text(
                                restaurant.priceLabel,
                                style: const TextStyle(
                                  fontFamily: AppTheme.poppinsFont,
                                  fontSize: 11,
                                  color: const Color(0xFF475569),
                                ),
                              ),
                            const SizedBox(height: 4),
                            Row(
                              children: [
                                const Icon(
                                  Icons.star_rounded,
                                  size: 20,
                                  color: Color(0xFFFFB000),
                                ),
                                const SizedBox(width: 3),
                                Text(
                                  details['rating'] is num
                                      ? (details['rating'] as num)
                                            .toStringAsFixed(1)
                                      : 'No Google rating',
                                  style: const TextStyle(
                                    fontFamily: AppTheme.poppinsFont,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFFC45100),
                                  ),
                                ),
                                if (details['userRatingCount'] is num) ...[
                                  const SizedBox(width: 7),
                                  Flexible(
                                    child: Text(
                                      '(${details['userRatingCount']} reviews)',
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontFamily: AppTheme.poppinsFont,
                                        fontSize: 11,
                                        color: AppTheme.mutedText,
                                      ),
                                    ),
                                  ),
                                ],
                                if (distance != null) ...[
                                  const Padding(
                                    padding: EdgeInsets.symmetric(
                                      horizontal: 8,
                                    ),
                                    child: Text(
                                      '·',
                                      style: TextStyle(
                                        color: AppTheme.mutedText,
                                      ),
                                    ),
                                  ),
                                  const Icon(
                                    Icons.location_on_outlined,
                                    size: 15,
                                    color: AppTheme.mutedText,
                                  ),
                                  const SizedBox(width: 2),
                                  Text(
                                    '${distance.toStringAsFixed(1)} km',
                                    style: const TextStyle(
                                      fontFamily: AppTheme.poppinsFont,
                                      fontSize: 11,
                                      color: AppTheme.mutedText,
                                    ),
                                  ),
                                ],
                                const Spacer(),
                                const Icon(
                                  Icons.chevron_right,
                                  size: 20,
                                  color: AppTheme.mutedText,
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (safePhoto) ...[
                            GooglePhotoAttributionLabel(
                              attributions: restaurant.photoAttributions,
                            ),
                            GooglePhotoSourceLink(
                              source: restaurant.photoGoogleMapsUri,
                            ),
                          ],
                        ],
                      ),
                    ),
                    const GoogleMapsAttribution(),
                  ],
                ),
                ?voting,
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Displays only a server-backed selection with a matching current result.
class GroupSelectedRestaurant extends StatefulWidget {
  const GroupSelectedRestaurant({
    super.key,
    required this.service,
    required this.groupId,
    required this.groupVersion,
    this.location,
    this.members = const [],
    this.isHost = false,
  });
  final List<Map<String, String>> members;
  final bool isHost;
  final GroupDiningService service;
  final String groupId;
  final int groupVersion;
  final Map? location;
  @override
  State<GroupSelectedRestaurant> createState() =>
      _GroupSelectedRestaurantState();
}

class _GroupSelectedRestaurantState extends State<GroupSelectedRestaurant> {
  late final String initialUid = widget.service.uid;
  late Stream<DocumentSnapshot<Map<String, dynamic>>> stream = widget.service
      .selection(widget.groupId)
      .map((event) => event);
  StreamSubscription<String?>? accountSubscription;
  Timer? retryTimer;
  bool retrying = false;
  bool sessionValid = true;
  String? pendingSelectionId;
  String recoveryMessage = 'Unable to check the selection. Retrying...';
  String? detailsKey;
  Future<Map<String, dynamic>>? details;

  @override
  void initState() {
    super.initState();
    accountSubscription = widget.service.accountChanges.listen((uid) {
      if (uid != initialUid && mounted) {
        retryTimer?.cancel();
        setState(() => sessionValid = false);
      }
    });
  }

  @override
  void dispose() {
    retryTimer?.cancel();
    accountSubscription?.cancel();
    super.dispose();
  }

  void scheduleRecovery() {
    retryTimer ??= Timer.periodic(const Duration(seconds: 5), (_) async {
      if (retrying || !sessionValid) return;
      retrying = true;
      try {
        final status = await widget.service.selectionStatus(widget.groupId);
        if (mounted && sessionValid && status['state'] == 'pending') {
          retryTimer?.cancel();
          retryTimer = null;
          setState(() {
            pendingSelectionId = status['selectionId'] as String?;
            recoveryMessage =
                'Dietary requirements changed. Validate this restaurant before voting.';
          });
        } else if (mounted && sessionValid && status['state'] != 'stale') {
          retryTimer?.cancel();
          retryTimer = null;
          setState(
            () => stream = widget.service
                .selection(widget.groupId)
                .map((event) => event),
          );
        } else if (mounted && sessionValid) {
          setState(
            () => recoveryMessage = 'The previous selection is outdated.',
          );
        }
      } catch (error) {
        if (mounted && sessionValid) {
          setState(
            () => recoveryMessage =
                error is FirebaseFunctionsException &&
                    (error.code == 'permission-denied' ||
                        error.code == 'unauthenticated')
                ? 'Group access is unavailable.'
                : 'Unable to check the selection. Retrying...',
          );
        }
        // Keep the selection hidden and retry; denial is never treated as absent.
      } finally {
        if (mounted && sessionValid) {
          setState(() => retrying = false);
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!sessionValid) return const SizedBox.shrink();
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: stream,
      builder: (context, snapshot) {
        if (snapshot.hasError && pendingSelectionId == null) scheduleRecovery();
        if (snapshot.hasError) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(recoveryMessage, style: AppTheme.splashDescription),
              if (pendingSelectionId != null)
                TextButton(
                  onPressed: retrying
                      ? null
                      : () async {
                          setState(() => retrying = true);
                          try {
                            await widget.service.revalidateAssistant(
                              widget.groupId,
                              pendingSelectionId!,
                            );
                            if (mounted && sessionValid) {
                              setState(() {
                                pendingSelectionId = null;
                                stream = widget.service
                                    .selection(widget.groupId)
                                    .map((event) => event);
                              });
                            }
                          } catch (_) {
                            if (mounted && sessionValid) {
                              setState(
                                () => recoveryMessage =
                                    'Unable to validate this restaurant. Please try again.',
                              );
                            }
                          } finally {
                            if (mounted && sessionValid) {
                              setState(() => retrying = false);
                            }
                          }
                        },
                  child: const Text('Retry validation'),
                ),
            ],
          );
        }
        if (!snapshot.hasData || snapshot.data!.metadata.isFromCache) {
          return const Text('Checking selected restaurant...');
        }
        final selection = snapshot.data!.data();
        final isAssistant = selection?['source'] == 'assistant';
        if (selection == null ||
            (!isAssistant &&
                selection['groupVersion'] != widget.groupVersion) ||
            selection['selectionId'] is! String ||
            (!isAssistant && selection['generationId'] is! String) ||
            selection['placeId'] is! String ||
            (selection['state'] != 'voting' &&
                selection['state'] != 'confirmed')) {
          return const SizedBox.shrink();
        }
        final key =
            '${selection['selectionId']}:${selection['generationId']}:${widget.groupVersion}';
        if (detailsKey != key) {
          detailsKey = key;
          details = isAssistant
              ? widget.service.readAssistantPlace(
                  widget.groupId,
                  selection['selectionId'] as String,
                  selection['placeId'] as String,
                )
              : widget.service.recommendations('read', widget.groupId);
        }
        return FutureBuilder<Map<String, dynamic>>(
          key: ValueKey(key),
          future: details,
          builder: (context, response) {
            if (!sessionValid) {
              return const SizedBox.shrink();
            }
            if (response.hasError) {
              return TextButton(
                onPressed: () => setState(() {
                  details = isAssistant
                      ? widget.service.readAssistantPlace(
                          widget.groupId,
                          selection['selectionId'] as String,
                          selection['placeId'] as String,
                        )
                      : widget.service.recommendations('read', widget.groupId);
                }),
                child: const Text('Unable to load restaurant. Try again'),
              );
            }
            if (!response.hasData) return const Text('Loading restaurant...');
            final card = isAssistant
                ? <String, dynamic>{'details': response.data!['details']}
                : selectedRecommendationCard(
                    selection,
                    response.data!,
                    widget.groupVersion,
                  );
            if (card == null) return const SizedBox.shrink();
            return SelectedRestaurantCard(
              selection: selection,
              card: card,
              location: widget.location,
              voting: GroupVotingPanel(
                key: ValueKey(selection['selectionId']),
                service: widget.service,
                groupId: widget.groupId,
                selection: selection,
                members: widget.members,
                isHost: widget.isHost,
                sessionIsCurrent: () => mounted && sessionValid,
              ),
            );
          },
        );
      },
    );
  }
}
