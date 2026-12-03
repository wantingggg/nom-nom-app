import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../models/restaurant.dart';
import '../../models/restaurant_cuisine.dart';
import '../../services/restaurant_service.dart';
import '../../services/user_profile_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/nom_nom_mascot.dart';
import '../../widgets/google_photo_attribution.dart';
import '../../widgets/halal_evidence_label.dart';

class RestaurantDetailsScreen extends StatefulWidget {
  const RestaurantDetailsScreen({
    required this.restaurant,
    required this.distanceKm,
    this.preferredCuisineId,
    this.maxBudget,
    this.halalPreferred = false,
    this.halalStatus,
    super.key,
  });

  final Restaurant restaurant;
  final double? distanceKm;
  final String? preferredCuisineId;
  final double? maxBudget;
  final bool halalPreferred;
  final String? halalStatus;

  @override
  State<RestaurantDetailsScreen> createState() =>
      _RestaurantDetailsScreenState();
}

class _RestaurantDetailsScreenState extends State<RestaurantDetailsScreen> {
  final RestaurantService _restaurantService = RestaurantService();
  late final Future<RestaurantDetails> _details;
  bool _isFavourite = false;
  bool _isUpdatingFavourite = false;

  @override
  void initState() {
    super.initState();
    _details = _restaurantService.getDetails(widget.restaurant.id);
    _loadFavouriteState();
  }

  Future<void> _loadFavouriteState() async {
    try {
      final favourites = await UserProfileService().getFavouriteIds();
      if (!mounted) return;
      setState(() => _isFavourite = favourites.contains(widget.restaurant.id));
    } catch (_) {}
  }

  Future<void> _toggleFavourite(Restaurant restaurant) async {
    if (_isUpdatingFavourite) return;
    final wasFavourite = _isFavourite;
    setState(() {
      _isFavourite = !wasFavourite;
      _isUpdatingFavourite = true;
    });

    try {
      final service = UserProfileService();
      if (wasFavourite) {
        await service.removeFavouriteRestaurant(restaurant.id);
      } else {
        await service.saveFavouriteRestaurant(restaurant);
      }
    } catch (_) {
      if (mounted) setState(() => _isFavourite = wasFavourite);
    } finally {
      if (mounted) setState(() => _isUpdatingFavourite = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.background,
      body: FutureBuilder<RestaurantDetails>(
        future: _details,
        builder: (context, snapshot) {
          final details = snapshot.data;
          final restaurant = details?.restaurant ?? widget.restaurant;
          final cuisine = RestaurantCuisineClassifier.classify(restaurant);
          final isGoogleListedHalal = restaurant.types.contains(
            'halal_restaurant',
          );
          final halalStatus =
              widget.halalStatus ??
              (isGoogleListedHalal ? 'google_listed_halal' : null);

          return CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: _RestaurantHero(
                  restaurant: restaurant,
                  photos: details?.photos ?? _fallbackPhotos(restaurant),
                  isFavourite: _isFavourite,
                  onClose: () => Navigator.of(context).pop(),
                  onFavourite: () => _toggleFavourite(restaurant),
                ),
              ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  20,
                  22,
                  20,
                  36 + MediaQuery.paddingOf(context).bottom,
                ),
                sliver: SliverList.list(
                  children: [
                    _RestaurantHeading(
                      restaurant: restaurant,
                      cuisineLabel: cuisine.label,
                      distanceKm: widget.distanceKm,
                      openNow: details?.openNow,
                      isGoogleListedHalal: isGoogleListedHalal,
                    ),
                    HalalEvidenceLabel(status: halalStatus),
                    const SizedBox(height: 22),
                    _RecommendationPanel(
                      restaurant: restaurant,
                      cuisineLabel: cuisine.label,
                      distanceKm: widget.distanceKm,
                      preferredCuisineId: widget.preferredCuisineId,
                      maxBudget: widget.maxBudget,
                      halalPreferred: widget.halalPreferred,
                      isGoogleListedHalal: isGoogleListedHalal,
                    ),
                    const SizedBox(height: 18),
                    _SummaryPanel(
                      restaurant: restaurant,
                      cuisineLabel: cuisine.label,
                      openNow: details?.openNow,
                      isGoogleListedHalal: isGoogleListedHalal,
                    ),
                    const SizedBox(height: 18),
                    _ReviewsPanel(
                      restaurant: restaurant,
                      reviews: details?.reviews ?? const [],
                    ),
                    const SizedBox(height: 18),
                    _ContactPanel(
                      restaurant: restaurant,
                      details: details,
                      isLoading:
                          snapshot.connectionState != ConnectionState.done,
                    ),
                    if (snapshot.hasError) ...[
                      const SizedBox(height: 14),
                      const Text(
                        'Some live details could not be loaded. The available nearby information is still shown.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontFamily: AppTheme.bodyFont,
                          fontSize: 11,
                          color: AppTheme.mutedText,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  List<RestaurantPhotoReference> _fallbackPhotos(Restaurant restaurant) {
    final name = restaurant.photoName;
    if (name == null || name.isEmpty) return const [];
    return [
      RestaurantPhotoReference(
        name: name,
        googleMapsUri: restaurant.photoGoogleMapsUri,
        attributions: restaurant.photoAttributions,
        attributionName:
            restaurant.photoAttributions.firstOrNull?.displayName ??
            restaurant.photoAttribution,
        attributionUri: restaurant.photoAttributions.firstOrNull?.uri,
      ),
    ];
  }
}

class _RestaurantHero extends StatefulWidget {
  const _RestaurantHero({
    required this.restaurant,
    required this.photos,
    required this.isFavourite,
    required this.onClose,
    required this.onFavourite,
  });

  final Restaurant restaurant;
  final List<RestaurantPhotoReference> photos;
  final bool isFavourite;
  final VoidCallback onClose;
  final VoidCallback onFavourite;

  @override
  State<_RestaurantHero> createState() => _RestaurantHeroState();
}

class _RestaurantHeroState extends State<_RestaurantHero> {
  final RestaurantService _restaurantService = RestaurantService();
  final Map<int, Future<String?>> _photoUrls = {};
  int _page = 0;

  @override
  void didUpdateWidget(covariant _RestaurantHero oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldNames = oldWidget.photos.map((photo) => photo.name).join('|');
    final newNames = widget.photos.map((photo) => photo.name).join('|');
    if (oldNames != newNames) {
      _page = 0;
      _photoUrls.clear();
    }
  }

  Future<String?> _photoUrlAt(int index) {
    if (safePhotoSourceUri(widget.photos[index].googleMapsUri) == null) {
      return Future.value(null);
    }
    return _photoUrls.putIfAbsent(
      index,
      () => _restaurantService.getPhotoUrl(widget.photos[index].name),
    );
  }

  void _openGallery() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => _RestaurantPhotoGallery(
          restaurantName: widget.restaurant.name,
          photos: widget.photos,
          initialIndex: _page,
          fallbackEmoji: RestaurantCuisineClassifier.classify(
            widget.restaurant,
          ).emoji,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final topPadding = MediaQuery.paddingOf(context).top;
    final cuisine = RestaurantCuisineClassifier.classify(widget.restaurant);
    final currentAttributions = widget.photos.isEmpty
        ? const <RestaurantPhotoAttribution>[]
        : _attributions(widget.photos[_page]);
    final attributionSpace = widget.photos.isEmpty ? 0.0 : 44.0;

    return SizedBox(
      height: 268 + topPadding + attributionSpace,
      child: Stack(
        children: [
          Positioned(
            top: topPadding + 12,
            left: 16,
            right: 16,
            bottom: attributionSpace,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(28),
              child: widget.photos.isEmpty
                  ? _PhotoFallback(emoji: cuisine.emoji)
                  : PageView.builder(
                      itemCount: widget.photos.length,
                      onPageChanged: (value) => setState(() => _page = value),
                      itemBuilder: (context, index) => FutureBuilder<String?>(
                        future: _photoUrlAt(index),
                        builder: (context, snapshot) {
                          final url = snapshot.data;
                          if (url == null || url.isEmpty) {
                            return _PhotoFallback(
                              emoji: cuisine.emoji,
                              isLoading:
                                  snapshot.connectionState !=
                                  ConnectionState.done,
                            );
                          }
                          return Image.network(
                            url,
                            width: double.infinity,
                            height: 256,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) =>
                                _PhotoFallback(emoji: cuisine.emoji),
                          );
                        },
                      ),
                    ),
            ),
          ),
          if (widget.photos.isNotEmpty)
            Positioned(
              left: 20,
              right: 20,
              bottom: 0,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  GooglePhotoAttributionLabel(
                    attributions: currentAttributions,
                  ),
                  GooglePhotoSourceLink(
                    source: widget.photos[_page].googleMapsUri,
                  ),
                ],
              ),
            ),
          Positioned(
            top: topPadding + 28,
            left: 32,
            child: _HeroButton(
              icon: Icons.close_rounded,
              onTap: widget.onClose,
            ),
          ),
          Positioned(
            top: topPadding + 28,
            right: 32,
            child: _HeroButton(
              icon: widget.isFavourite
                  ? Icons.favorite_rounded
                  : Icons.favorite_border_rounded,
              iconColor: widget.isFavourite
                  ? const Color(0xFFBE185D)
                  : AppTheme.darkText,
              onTap: widget.onFavourite,
            ),
          ),
          if (widget.photos.length > 1)
            Positioned(
              left: 34,
              bottom: 16 + attributionSpace,
              child: Row(
                children: List.generate(
                  widget.photos.length,
                  (index) => AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    width: index == _page ? 22 : 7,
                    height: 7,
                    margin: const EdgeInsets.only(right: 6),
                    decoration: BoxDecoration(
                      color: index == _page
                          ? Colors.white
                          : Colors.white.withValues(alpha: 0.6),
                      borderRadius: BorderRadius.circular(8),
                      boxShadow: const [
                        BoxShadow(color: Colors.black26, blurRadius: 4),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          if (widget.photos.length > 1)
            Positioned(
              right: 32,
              bottom: 16 + attributionSpace,
              child: Semantics(
                button: true,
                label: 'View all restaurant photos',
                child: GestureDetector(
                  onTap: _openGallery,
                  behavior: HitTestBehavior.opaque,
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                    child: Text(
                      'View all',
                      style: TextStyle(
                        fontFamily: AppTheme.bodyFont,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                        shadows: [Shadow(color: Colors.black87, blurRadius: 4)],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _RestaurantPhotoGallery extends StatefulWidget {
  const _RestaurantPhotoGallery({
    required this.restaurantName,
    required this.photos,
    required this.initialIndex,
    required this.fallbackEmoji,
  });

  final String restaurantName;
  final List<RestaurantPhotoReference> photos;
  final int initialIndex;
  final String fallbackEmoji;

  @override
  State<_RestaurantPhotoGallery> createState() =>
      _RestaurantPhotoGalleryState();
}

class _RestaurantPhotoGalleryState extends State<_RestaurantPhotoGallery> {
  final RestaurantService _restaurantService = RestaurantService();
  final Map<int, Future<String?>> _photoUrls = {};
  late final PageController _controller;
  late int _page;

  @override
  void initState() {
    super.initState();
    _page = widget.initialIndex;
    _controller = PageController(initialPage: widget.initialIndex);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<String?> _photoUrlAt(int index) {
    if (safePhotoSourceUri(widget.photos[index].googleMapsUri) == null) {
      return Future.value(null);
    }
    return _photoUrls.putIfAbsent(
      index,
      () => _restaurantService.getPhotoUrl(widget.photos[index].name),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(widget.restaurantName),
        actions: [
          Center(
            child: Padding(
              padding: const EdgeInsets.only(right: 18),
              child: Text('${_page + 1}/${widget.photos.length}'),
            ),
          ),
        ],
      ),
      body: PageView.builder(
        controller: _controller,
        itemCount: widget.photos.length,
        onPageChanged: (value) => setState(() => _page = value),
        itemBuilder: (context, index) => FutureBuilder<String?>(
          future: _photoUrlAt(index),
          builder: (context, snapshot) {
            final url = snapshot.data;
            if (url == null || url.isEmpty) {
              return _PhotoFallback(
                emoji: widget.fallbackEmoji,
                isLoading: snapshot.connectionState != ConnectionState.done,
              );
            }
            final attributions = _attributions(widget.photos[index]);
            return Column(
              children: [
                Expanded(
                  child: InteractiveViewer(
                    minScale: 1,
                    maxScale: 4,
                    child: Center(
                      child: Image.network(
                        url,
                        fit: BoxFit.contain,
                        errorBuilder: (_, _, _) =>
                            _PhotoFallback(emoji: widget.fallbackEmoji),
                      ),
                    ),
                  ),
                ),
                if (attributions.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                    child: GooglePhotoAttributionLabel(
                      attributions: attributions,
                      textColor: const Color(0xFF9CA3AF),
                    ),
                  ),
                Container(
                  color: Colors.white,
                  child: GooglePhotoSourceLink(
                    source: widget.photos[index].googleMapsUri,
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

List<RestaurantPhotoAttribution> _attributions(RestaurantPhotoReference photo) {
  if (photo.attributions.isNotEmpty) return photo.attributions;
  final name = photo.attributionName?.trim();
  if (name == null || name.isEmpty) return const [];
  return [
    RestaurantPhotoAttribution(displayName: name, uri: photo.attributionUri),
  ];
}

class _RestaurantHeading extends StatelessWidget {
  const _RestaurantHeading({
    required this.restaurant,
    required this.cuisineLabel,
    required this.distanceKm,
    required this.openNow,
    required this.isGoogleListedHalal,
  });

  final Restaurant restaurant;
  final String cuisineLabel;
  final double? distanceKm;
  final bool? openNow;
  final bool isGoogleListedHalal;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const _Pill(
              text: 'Nearby match',
              icon: Icons.auto_awesome_rounded,
              foreground: AppTheme.brown,
              background: Color(0xFFFFFBEB),
              border: Color(0xFFF4D998),
            ),
            const Spacer(),
            Expanded(
              child: Text(
                '${restaurant.priceLabel} · $cuisineLabel',
                textAlign: TextAlign.right,
                softWrap: true,
                style: const TextStyle(
                  fontFamily: AppTheme.bodyFont,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.mutedText,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 10,
          runSpacing: 8,
          children: [
            Text(
              restaurant.name,
              style: const TextStyle(
                fontFamily: AppTheme.displayFont,
                fontSize: 24,
                height: 1.05,
                fontWeight: FontWeight.w700,
                color: AppTheme.darkText,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 14,
          runSpacing: 8,
          children: [
            Text(
              '⭐ ${restaurant.rating?.toStringAsFixed(1) ?? 'N/A'} '
              '(${restaurant.userRatingCount} reviews)',
              style: const TextStyle(
                fontFamily: AppTheme.bodyFont,
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: Color(0xFFD97706),
              ),
            ),
            if (distanceKm != null)
              Text(
                '📍 ${distanceKm!.toStringAsFixed(1)} km away',
                style: const TextStyle(
                  fontFamily: AppTheme.bodyFont,
                  fontSize: 12,
                  color: AppTheme.mutedText,
                ),
              ),
            if (openNow != null)
              Text(
                openNow! ? 'Open Now' : 'Closed Now',
                style: TextStyle(
                  fontFamily: AppTheme.bodyFont,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: openNow!
                      ? const Color(0xFF047857)
                      : const Color(0xFFB91C1C),
                ),
              ),
            const GoogleMapsAttribution(),
          ],
        ),
      ],
    );
  }
}

class _RecommendationPanel extends StatelessWidget {
  const _RecommendationPanel({
    required this.restaurant,
    required this.cuisineLabel,
    required this.distanceKm,
    required this.preferredCuisineId,
    required this.maxBudget,
    required this.halalPreferred,
    required this.isGoogleListedHalal,
  });

  final Restaurant restaurant;
  final String cuisineLabel;
  final double? distanceKm;
  final String? preferredCuisineId;
  final double? maxBudget;
  final bool halalPreferred;
  final bool isGoogleListedHalal;

  @override
  Widget build(BuildContext context) {
    final reasons = <String>[
      if (preferredCuisineId != null && preferredCuisineId != 'all')
        'your $cuisineLabel preference',
      if (halalPreferred && isGoogleListedHalal) 'Google’s Halal category',
      if (maxBudget != null) 'your RM${maxBudget!.round()} budget',
      if ((restaurant.rating ?? 0) >= 4) 'its strong Google rating',
      if (distanceKm != null)
        'its ${distanceKm!.toStringAsFixed(1)} km distance',
    ];

    return _OutlinedPanel(
      borderColor: const Color(0xFFF4D998),
      backgroundColor: const Color(0xFFFFFCF2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 2),
            child: NomNomThinkingMascot(size: 48),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Nom Nom Recommendation Reason',
                  style: TextStyle(
                    fontFamily: AppTheme.bodyFont,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF54200A),
                  ),
                ),
                const SizedBox(height: 7),
                Text(
                  'This restaurant is suggested based on ${_joinReasons(reasons)}. '
                  'Nom Nom uses available Google restaurant details to explain the match.',
                  style: const TextStyle(
                    fontFamily: AppTheme.bodyFont,
                    fontSize: 12,
                    height: 1.55,
                    color: AppTheme.brown,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static String _joinReasons(List<String> reasons) {
    if (reasons.length == 1) return reasons.single;
    return '${reasons.sublist(0, reasons.length - 1).join(', ')} and ${reasons.last}';
  }
}

class _SummaryPanel extends StatelessWidget {
  const _SummaryPanel({
    required this.restaurant,
    required this.cuisineLabel,
    required this.openNow,
    required this.isGoogleListedHalal,
  });

  final Restaurant restaurant;
  final String cuisineLabel;
  final bool? openNow;
  final bool isGoogleListedHalal;

  @override
  Widget build(BuildContext context) {
    return _OutlinedPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Nom Nom summarises this as a nearby $cuisineLabel option with '
            '${restaurant.rating == null ? 'Google Places information' : 'a ${restaurant.rating!.toStringAsFixed(1)} Google rating'}.',
            style: const TextStyle(
              fontFamily: AppTheme.bodyFont,
              fontSize: 12,
              height: 1.6,
              fontStyle: FontStyle.italic,
              color: AppTheme.mutedText,
            ),
          ),
          const SizedBox(height: 13),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if ((restaurant.rating ?? 0) >= 4)
                const _Pill(text: 'Highly Rated'),
              _Pill(text: restaurant.priceLabel),
              if (openNow != null)
                _Pill(text: openNow! ? 'Open Now' : 'Closed Now'),
            ],
          ),
        ],
      ),
    );
  }
}

class _ReviewsPanel extends StatelessWidget {
  const _ReviewsPanel({required this.restaurant, required this.reviews});

  final Restaurant restaurant;
  final List<RestaurantReview> reviews;

  void _seeAll(BuildContext context) {
    _showReviewsSheet(context, restaurant: restaurant, reviews: reviews);
  }

  @override
  Widget build(BuildContext context) {
    final canSeeAll = reviews.length > 1;

    return _OutlinedPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Ratings & Reviews',
                  style: TextStyle(
                    fontFamily: AppTheme.bodyFont,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.darkText,
                  ),
                ),
              ),
              if (canSeeAll)
                TextButton(
                  onPressed: () => _seeAll(context),
                  child: const Text(
                    'See all ›',
                    style: TextStyle(
                      fontFamily: AppTheme.bodyFont,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFFC2410C),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              const Icon(
                Icons.star_rounded,
                size: 26,
                color: Color(0xFFF59E0B),
              ),
              const SizedBox(width: 8),
              Text(
                '${restaurant.rating?.toStringAsFixed(1) ?? 'N/A'} / 5',
                style: const TextStyle(
                  fontFamily: AppTheme.bodyFont,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.darkText,
                ),
              ),
              const Spacer(),
              Text(
                '${restaurant.userRatingCount} reviews',
                style: const TextStyle(
                  fontFamily: AppTheme.bodyFont,
                  fontSize: 12,
                  color: AppTheme.mutedText,
                ),
              ),
            ],
          ),
          if (reviews.isNotEmpty) ...[
            const Text(
              'Reviews are provided in the order returned by Google Maps.',
            ),
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Divider(height: 1, color: Color(0xFFE2E8F0)),
            ),
            _ReviewTile(review: reviews.first),
          ] else ...[
            const SizedBox(height: 14),
            const Text(
              'No written review sample is available from Google Places.',
              style: TextStyle(
                fontFamily: AppTheme.bodyFont,
                fontSize: 12,
                color: AppTheme.mutedText,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ReviewTile extends StatelessWidget {
  const _ReviewTile({required this.review});

  final RestaurantReview review;

  @override
  Widget build(BuildContext context) {
    final initial = review.authorName.trim().isEmpty
        ? 'G'
        : review.authorName.trim()[0].toUpperCase();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            CircleAvatar(
              radius: 22,
              backgroundColor: const Color(0xFFFFF7ED),
              backgroundImage: review.authorPhotoUri == null
                  ? null
                  : NetworkImage(review.authorPhotoUri!),
              child: review.authorPhotoUri != null
                  ? null
                  : Text(
                      initial,
                      style: const TextStyle(
                        fontFamily: AppTheme.bodyFont,
                        fontSize: 15,
                        color: Color(0xFFC2410C),
                      ),
                    ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: InkWell(
                          onTap: review.authorUri == null
                              ? null
                              : () => _openExternal(review.authorUri!),
                          child: Text(
                            review.authorName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontFamily: AppTheme.bodyFont,
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.darkText,
                            ),
                          ),
                        ),
                      ),
                      ReviewSourceButton(source: review.googleMapsUri),
                    ],
                  ),
                  if (review.relativeTime.isNotEmpty)
                    Text(
                      review.relativeTime,
                      style: const TextStyle(
                        fontFamily: AppTheme.bodyFont,
                        fontSize: 11,
                        color: AppTheme.mutedText,
                      ),
                    ),
                ],
              ),
            ),
            _ReviewStars(rating: review.rating),
          ],
        ),
        if (review.text.isNotEmpty) ...[
          const SizedBox(height: 13),
          Text(
            review.text,
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontFamily: AppTheme.bodyFont,
              fontSize: 12,
              height: 1.5,
              color: AppTheme.darkText,
            ),
          ),
        ],
      ],
    );
  }
}

class ReviewSourceButton extends StatelessWidget {
  const ReviewSourceButton({super.key, required this.source, this.openSource});
  final String? source;
  final void Function(String)? openSource;

  @override
  Widget build(BuildContext context) {
    final uri = safePhotoSourceUri(source);
    if (uri == null) return const SizedBox.shrink();
    return IconButton(
      tooltip: 'View review on Google Maps',
      icon: const Icon(Icons.open_in_new, size: 16, color: AppTheme.mutedText),
      visualDensity: VisualDensity.compact,
      onPressed: () => (openSource ?? _openExternal)(uri.toString()),
    );
  }
}

class _ReviewStars extends StatelessWidget {
  const _ReviewStars({required this.rating});

  final double? rating;

  @override
  Widget build(BuildContext context) {
    final roundedRating = (rating ?? 0).round();
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: List.generate(
        5,
        (index) => Icon(
          index < roundedRating
              ? Icons.star_rounded
              : Icons.star_border_rounded,
          size: 16,
          color: const Color(0xFFF59E0B),
        ),
      ),
    );
  }
}

Future<void> _showReviewsSheet(
  BuildContext context, {
  required Restaurant restaurant,
  required List<RestaurantReview> reviews,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: false,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.35),
    builder: (context) => FractionallySizedBox(
      heightFactor: 0.92,
      alignment: Alignment.bottomCenter,
      child: ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(36)),
        child: Material(
          color: AppTheme.background,
          child: SafeArea(
            top: false,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 18, 12, 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${restaurant.name} reviews',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontFamily: AppTheme.bodyFont,
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.darkText,
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1, color: Color(0xFFE2E8F0)),
                Expanded(
                  child: ListView.separated(
                    padding: const EdgeInsets.all(20),
                    itemCount: reviews.length,
                    separatorBuilder: (_, _) => const Padding(
                      padding: EdgeInsets.symmetric(vertical: 18),
                      child: Divider(height: 1, color: Color(0xFFE2E8F0)),
                    ),
                    itemBuilder: (_, index) =>
                        _ReviewTile(review: reviews[index]),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class _ContactPanel extends StatelessWidget {
  const _ContactPanel({
    required this.restaurant,
    required this.details,
    required this.isLoading,
  });

  final Restaurant restaurant;
  final RestaurantDetails? details;
  final bool isLoading;

  @override
  Widget build(BuildContext context) {
    return _OutlinedPanel(
      child: Column(
        children: [
          if (restaurant.address.isNotEmpty)
            _DetailRow(
              icon: Icons.location_on_outlined,
              text: restaurant.address,
              onTap: details?.googleMapsUri == null
                  ? null
                  : () => _openExternal(details!.googleMapsUri!),
            ),
          if (details?.weekdayDescriptions.isNotEmpty == true)
            _DetailRow(
              icon: Icons.schedule_rounded,
              text: details!.weekdayDescriptions.join('\n'),
            ),
          if (details?.phoneNumber case final phone?)
            _DetailRow(
              icon: Icons.phone_outlined,
              text: phone,
              onTap: () => _openExternal('tel:$phone'),
            ),
          if (details?.websiteUri case final website?)
            _DetailRow(
              icon: Icons.language_rounded,
              text: website,
              isLink: true,
              onTap: () => _openExternal(website),
            )
          else if (details?.googleMapsUri case final mapsUri?)
            _DetailRow(
              icon: Icons.map_outlined,
              text: 'View on Google Maps',
              isLink: true,
              onTap: () => _openExternal(mapsUri),
            ),
          if (isLoading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: LinearProgressIndicator(
                color: AppTheme.brown,
                backgroundColor: Color(0xFFFFF3D4),
              ),
            ),
        ],
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({
    required this.icon,
    required this.text,
    this.onTap,
    this.isLink = false,
  });

  final IconData icon;
  final String text;
  final VoidCallback? onTap;
  final bool isLink;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 20, color: const Color(0xFFCA4A00)),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                text,
                style: TextStyle(
                  fontFamily: AppTheme.bodyFont,
                  fontSize: 12,
                  height: 1.5,
                  color: isLink ? const Color(0xFFB94700) : AppTheme.mutedText,
                  decoration: isLink ? TextDecoration.underline : null,
                  decorationColor: const Color(0xFFB94700),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OutlinedPanel extends StatelessWidget {
  const _OutlinedPanel({
    required this.child,
    this.borderColor = const Color(0xFFE2E8F0),
    this.backgroundColor = Colors.white,
  });

  final Widget child;
  final Color borderColor;
  final Color backgroundColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: borderColor),
      ),
      child: child,
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({
    required this.text,
    this.icon,
    this.foreground = const Color(0xFF475569),
    this.background = const Color(0xFFF1F5F9),
    this.border = Colors.transparent,
  });

  final String text;
  final IconData? icon;
  final Color foreground;
  final Color background;
  final Color border;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 14, color: foreground),
            const SizedBox(width: 5),
          ],
          Text(
            text,
            style: TextStyle(
              fontFamily: AppTheme.bodyFont,
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: foreground,
            ),
          ),
        ],
      ),
    );
  }
}

class _HeroButton extends StatelessWidget {
  const _HeroButton({
    required this.icon,
    required this.onTap,
    this.iconColor = AppTheme.darkText,
  });

  final IconData icon;
  final VoidCallback onTap;
  final Color iconColor;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: 36,
      child: Material(
        color: Colors.white.withValues(alpha: 0.9),
        elevation: 3,
        shadowColor: Colors.black26,
        shape: const CircleBorder(
          side: BorderSide(color: Color(0xFFE2E8F0), width: 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: Center(child: Icon(icon, size: 16, color: iconColor)),
        ),
      ),
    );
  }
}

class _PhotoFallback extends StatelessWidget {
  const _PhotoFallback({required this.emoji, this.isLoading = false});

  final String emoji;
  final bool isLoading;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: const Color(0xFFFFF3D4),
      child: Stack(
        alignment: Alignment.center,
        children: [
          Text(emoji, style: const TextStyle(fontSize: 72)),
          if (isLoading)
            const Positioned(
              bottom: 32,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: AppTheme.brown,
              ),
            ),
        ],
      ),
    );
  }
}

Future<void> _openExternal(String value) async {
  final normalized = value.startsWith('//') ? 'https:$value' : value;
  final uri = Uri.tryParse(normalized);
  if (uri == null) return;
  await launchUrl(uri, mode: LaunchMode.externalApplication);
}
