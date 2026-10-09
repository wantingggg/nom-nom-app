import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../models/restaurant.dart';
import '../../models/restaurant_cuisine.dart';
import '../../services/restaurant_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/nom_nom_mascot.dart';

class RestaurantDetailsScreen extends StatefulWidget {
  const RestaurantDetailsScreen({
    required this.restaurant,
    required this.distanceKm,
    this.preferredCuisineId,
    this.maxBudget,
    this.halalPreferred = false,
    super.key,
  });

  final Restaurant restaurant;
  final double distanceKm;
  final String? preferredCuisineId;
  final double? maxBudget;
  final bool halalPreferred;

  @override
  State<RestaurantDetailsScreen> createState() =>
      _RestaurantDetailsScreenState();
}

class _RestaurantDetailsScreenState extends State<RestaurantDetailsScreen> {
  final RestaurantService _restaurantService = RestaurantService();
  late final Future<RestaurantDetails> _details;
  bool _isFavourite = false;

  @override
  void initState() {
    super.initState();
    _details = _restaurantService.getDetails(widget.restaurant.id);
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

          return CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: _RestaurantHero(
                  restaurant: restaurant,
                  photos: details?.photos ?? _fallbackPhotos(restaurant),
                  isFavourite: _isFavourite,
                  onClose: () => Navigator.of(context).pop(),
                  onFavourite: () =>
                      setState(() => _isFavourite = !_isFavourite),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 22, 20, 36),
                sliver: SliverList.list(
                  children: [
                    _RestaurantHeading(
                      restaurant: restaurant,
                      cuisineLabel: cuisine.label,
                      distanceKm: widget.distanceKm,
                      openNow: details?.openNow,
                      isGoogleListedHalal: isGoogleListedHalal,
                    ),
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
        attributionName: restaurant.photoAttribution,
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
  late List<Future<String?>> _photoUrls;
  int _page = 0;

  @override
  void initState() {
    super.initState();
    _photoUrls = _loadPhotoUrls();
  }

  @override
  void didUpdateWidget(covariant _RestaurantHero oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldNames = oldWidget.photos.map((photo) => photo.name).join('|');
    final newNames = widget.photos.map((photo) => photo.name).join('|');
    if (oldNames != newNames) {
      _page = 0;
      _photoUrls = _loadPhotoUrls();
    }
  }

  List<Future<String?>> _loadPhotoUrls() {
    return widget.photos
        .map((photo) => _restaurantService.getPhotoUrl(photo.name))
        .toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    final topPadding = MediaQuery.paddingOf(context).top;
    final cuisine = RestaurantCuisineClassifier.classify(widget.restaurant);

    return SizedBox(
      height: 360 + topPadding,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (_photoUrls.isEmpty)
            _PhotoFallback(emoji: cuisine.emoji)
          else
            PageView.builder(
              itemCount: _photoUrls.length,
              onPageChanged: (value) => setState(() => _page = value),
              itemBuilder: (context, index) => FutureBuilder<String?>(
                future: _photoUrls[index],
                builder: (context, snapshot) {
                  final url = snapshot.data;
                  if (url == null || url.isEmpty) {
                    return _PhotoFallback(
                      emoji: cuisine.emoji,
                      isLoading:
                          snapshot.connectionState != ConnectionState.done,
                    );
                  }
                  return Image.network(
                    url,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) =>
                        _PhotoFallback(emoji: cuisine.emoji),
                  );
                },
              ),
            ),
          Positioned(
            top: topPadding + 16,
            left: 16,
            child: _HeroButton(
              icon: Icons.close_rounded,
              tooltip: 'Close restaurant details',
              onTap: widget.onClose,
            ),
          ),
          Positioned(
            top: topPadding + 16,
            right: 16,
            child: _HeroButton(
              icon: widget.isFavourite
                  ? Icons.favorite_rounded
                  : Icons.favorite_border_rounded,
              iconColor: widget.isFavourite
                  ? const Color(0xFFBE185D)
                  : AppTheme.darkText,
              tooltip: widget.isFavourite
                  ? 'Remove from favourites'
                  : 'Add to favourites',
              onTap: widget.onFavourite,
            ),
          ),
          if (_photoUrls.length > 1)
            Positioned(
              left: 18,
              bottom: 28,
              child: Row(
                children: List.generate(
                  _photoUrls.length,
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
          if (widget.photos.elementAtOrNull(_page)?.attributionName
              case final attribution?)
            Positioned(
              right: 12,
              bottom: 10,
              child: Text(
                'Photo by $attribution',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 9,
                  fontWeight: FontWeight.w600,
                  shadows: [Shadow(color: Colors.black87, blurRadius: 4)],
                ),
              ),
            ),
        ],
      ),
    );
  }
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
  final double distanceKm;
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
            Flexible(
              child: Text(
                '${restaurant.priceLabel} · $cuisineLabel',
                textAlign: TextAlign.right,
                overflow: TextOverflow.ellipsis,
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
                fontSize: 30,
                height: 1.05,
                fontWeight: FontWeight.w700,
                color: AppTheme.darkText,
              ),
            ),
            if (isGoogleListedHalal)
              const _Pill(
                text: 'Google-listed Halal',
                icon: Icons.verified_user_outlined,
                foreground: Color(0xFF047857),
                background: Color(0xFFECFDF5),
                border: Color(0xFF6EE7B7),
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
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: Color(0xFFD97706),
              ),
            ),
            Text(
              '⌖ ${distanceKm.toStringAsFixed(1)} km away',
              style: const TextStyle(
                fontFamily: AppTheme.bodyFont,
                fontSize: 13,
                color: AppTheme.mutedText,
              ),
            ),
            if (openNow != null)
              Text(
                openNow! ? 'Open Now' : 'Closed Now',
                style: TextStyle(
                  fontFamily: AppTheme.bodyFont,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: openNow!
                      ? const Color(0xFF047857)
                      : const Color(0xFFB91C1C),
                ),
              ),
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
  final double distanceKm;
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
      'its ${distanceKm.toStringAsFixed(1)} km distance',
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
                    fontSize: 14,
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
                    fontSize: 13,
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
              fontSize: 13,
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
              if (isGoogleListedHalal)
                const _Pill(
                  text: 'Google-listed Halal',
                  foreground: Color(0xFF047857),
                  background: Color(0xFFECFDF5),
                  border: Color(0xFF6EE7B7),
                ),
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
                  fontSize: 13,
                  height: 1.45,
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
    required this.tooltip,
    required this.onTap,
    this.iconColor = AppTheme.darkText,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final Color iconColor;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: SizedBox.square(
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
