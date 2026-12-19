import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import '../../models/restaurant.dart';
import '../../models/restaurant_cuisine.dart';
import '../../services/location_service.dart';
import '../../services/restaurant_service.dart';
import '../../services/user_profile_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/bottom_navigation_bar.dart';
import '../../widgets/google_photo_attribution.dart';
import '../../widgets/nom_nom_mascot.dart';
import '../group_dining/group_dining_screen.dart';
import '../directory/directory_shared_controller.dart';
import '../home/home_screen.dart';
import '../home/restaurant_details_screen.dart';
import '../profile/location_settings_screen.dart' show resolveSavedArea;
import '../profile/profile_preferences_screen.dart';
import '../assistant/assistant_screen.dart';

class FavouritesScreen extends StatefulWidget {
  const FavouritesScreen({
    super.key,
    this.loadProfile,
    this.loadFavourites,
    this.currentPosition,
    this.sharedDirectory,
    this.embedded = false,
    this.refreshSignal,
  });

  final Future<Map<String, dynamic>> Function()? loadProfile;
  final Future<List<FavouriteLookup>> Function()? loadFavourites;

  /// Test seam; defaults to [LocationService.requestCurrentPosition].
  final Future<LatLng> Function()? currentPosition;
  final DirectorySharedController? sharedDirectory;
  final bool embedded;
  final Listenable? refreshSignal;

  @override
  State<FavouritesScreen> createState() => _FavouritesScreenState();
}

class _FavouritesScreenState extends State<FavouritesScreen> {
  late final UserProfileService _profileService = UserProfileService();
  List<Restaurant> _favourites = const [];
  List<String> _unavailableIds = const [];
  int get _unavailableCount => _unavailableIds.length;
  List<String> _preferredCuisineIds = const [];

  /// Where distances are measured from. Null when no valid location is
  /// available; distances are then hidden rather than guessed.
  ({LatLng location, String label})? _distanceOrigin;
  double? _profileBudget;
  String _selectedCuisineId = 'all';
  bool _strictHalal = false;
  bool _isLoading = true;
  String? _errorMessage;
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    widget.refreshSignal?.addListener(_loadFavourites);
    _loadFavourites();
  }

  @override
  void didUpdateWidget(covariant FavouritesScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshSignal != widget.refreshSignal) {
      oldWidget.refreshSignal?.removeListener(_loadFavourites);
      widget.refreshSignal?.addListener(_loadFavourites);
    }
  }

  @override
  void dispose() {
    widget.refreshSignal?.removeListener(_loadFavourites);
    super.dispose();
  }

  Future<void> _loadFavourites() async {
    final generation = ++_loadGeneration;
    if (mounted) {
      setState(() {
        _isLoading = true;
        _errorMessage = null;
      });
    }

    try {
      final profile =
          await (widget.loadProfile?.call() ??
              _profileService.getCurrentUserProfile());
      final favourites =
          await (widget.loadFavourites?.call() ??
              _profileService.getFavouriteRestaurants());
      final rawCuisines = profile['cuisinePreferences'];
      final useCurrentLocation = profile['useCurrentLocation'] == true;
      final area = useCurrentLocation
          ? null
          : resolveSavedArea(
              profile['baseArea'] as String? ??
                  profile['selectedArea'] as String?,
            );

      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _favourites = favourites
            .map((item) => item.restaurant)
            .whereType<Restaurant>()
            .toList();
        _unavailableIds = favourites
            .where((item) => item.restaurant == null)
            .map((item) => item.id)
            .toList();
        _preferredCuisineIds = rawCuisines is List
            ? rawCuisines.whereType<String>().toList(growable: false)
            : const [];
        _profileBudget = (profile['budgetPerPerson'] as num?)?.toDouble();
        _strictHalal = false;
        _distanceOrigin = area == null
            ? null
            : (location: area.location, label: area.name);
        _isLoading = false;
      });
      // The list is already visible; GPS only adds the distances.
      if (useCurrentLocation && _favourites.isNotEmpty) {
        await _measureFromCurrentLocation(generation);
      }
    } catch (_) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _isLoading = false;
        _errorMessage = 'Unable to load your favourite restaurants.';
      });
    }
  }

  Future<void> _measureFromCurrentLocation(int generation) async {
    try {
      final location = await (widget.currentPosition ?? _devicePosition)();
      if (!mounted || generation != _loadGeneration) return;
      setState(
        () => _distanceOrigin = (
          location: location,
          label: 'your current location',
        ),
      );
    } catch (_) {
      // Without GPS the distances stay hidden.
    }
  }

  static Future<LatLng> _devicePosition() async {
    final position = await LocationService().requestCurrentPosition();
    return LatLng(position.latitude, position.longitude);
  }

  List<Restaurant> get _visibleFavourites {
    if (_selectedCuisineId == 'all') return _favourites;
    return _favourites
        .where(
          (restaurant) =>
              RestaurantCuisineClassifier.classifyByAnyType(restaurant).id ==
              _selectedCuisineId,
        )
        .toList(growable: false);
  }

  List<RestaurantCuisine> get _availableCuisines {
    final ids = _favourites
        .map(RestaurantCuisineClassifier.classifyByAnyType)
        .where((cuisine) => cuisine.id != 'restaurant')
        .map((cuisine) => cuisine.id)
        .toSet();
    return RestaurantCuisineClassifier.preferenceCuisines
        .where((cuisine) => ids.contains(cuisine.id))
        .toList(growable: false);
  }

  Future<void> _removeFavourite(Restaurant restaurant) async {
    final previous = _favourites;
    setState(() {
      _favourites = _favourites
          .where((item) => item.id != restaurant.id)
          .toList(growable: false);
      if (_selectedCuisineId != 'all' &&
          !_availableCuisines.any(
            (cuisine) => cuisine.id == _selectedCuisineId,
          )) {
        _selectedCuisineId = 'all';
      }
    });

    try {
      await _profileService.removeFavouriteRestaurant(restaurant.id);
    } catch (_) {
      if (!mounted) return;
      setState(() => _favourites = previous);
    }
  }

  double? _distanceKm(Restaurant restaurant) {
    final origin = _distanceOrigin?.location;
    if (origin == null) return null;
    return Geolocator.distanceBetween(
          origin.latitude,
          origin.longitude,
          restaurant.latitude,
          restaurant.longitude,
        ) /
        1000;
  }

  Future<void> _openDetails(Restaurant restaurant) async {
    final preferredCuisineId = _selectedCuisineId == 'all'
        ? (_preferredCuisineIds.length == 1
              ? _preferredCuisineIds.single
              : null)
        : _selectedCuisineId;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: false,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.35),
      builder: (sheetContext) => FractionallySizedBox(
        heightFactor: 0.92,
        alignment: Alignment.bottomCenter,
        child: ClipRRect(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(36)),
          child: MediaQuery.removePadding(
            context: sheetContext,
            removeTop: true,
            child: RestaurantDetailsScreen(
              restaurant: restaurant,
              distanceKm: _distanceKm(restaurant),
              preferredCuisineId: preferredCuisineId,
              maxBudget: _profileBudget,
              halalPreferred: _strictHalal,
            ),
          ),
        ),
      ),
    );

    if (mounted) await _loadFavourites();
  }

  @override
  Widget build(BuildContext context) {
    final visibleFavourites = _visibleFavourites;

    return Scaffold(
      backgroundColor: AppTheme.background,
      body: SafeArea(
        bottom: false,
        child: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            'Favourite Restaurants',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTheme.brandName.copyWith(
                              fontSize: 20,
                              fontWeight: FontWeight.w400,
                            ),
                          ),
                        ),
                        const SizedBox(width: 7),
                        const NomNomFavouriteMascot(size: 28),
                        const SizedBox(width: 8),
                        Container(
                          constraints: const BoxConstraints(minWidth: 30),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFFE5EC),
                            borderRadius: BorderRadius.circular(18),
                          ),
                          child: Text(
                            '${_favourites.length + _unavailableCount}',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontFamily: AppTheme.poppinsFont,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFFBE185D),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    const Text(
                      'Restaurants saved for later viewing',
                      style: TextStyle(
                        fontFamily: AppTheme.poppinsFont,
                        fontSize: 12,
                        color: AppTheme.mutedText,
                      ),
                    ),
                    if (!_isLoading &&
                        _errorMessage == null &&
                        _favourites.isNotEmpty &&
                        _distanceOrigin != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        'Distances from ${_distanceOrigin!.label}',
                        key: const Key('distance-origin'),
                        style: const TextStyle(
                          fontFamily: AppTheme.poppinsFont,
                          fontSize: 11,
                          color: AppTheme.mutedText,
                        ),
                      ),
                    ],
                    const SizedBox(height: 20),
                  ],
                ),
              ),
            ),
            if (!_isLoading && _favourites.isNotEmpty)
              SliverToBoxAdapter(
                child: _FavouriteCuisineFilters(
                  totalCount: _favourites.length,
                  cuisines: _availableCuisines,
                  selectedId: _selectedCuisineId,
                  onSelected: (id) => setState(() => _selectedCuisineId = id),
                ),
              ),
            const SliverToBoxAdapter(child: SizedBox(height: 18)),
            if (!_isLoading && _errorMessage == null && _unavailableCount > 0)
              SliverToBoxAdapter(
                child: FavouriteUnavailableNotice(
                  count: _unavailableCount,
                  onRetry: _loadFavourites,
                ),
              ),
            if (!_isLoading &&
                _errorMessage == null &&
                _selectedCuisineId == 'all')
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
                sliver: SliverList.builder(
                  itemCount: _unavailableIds.length,
                  itemBuilder: (context, index) {
                    return Card(
                      child: ListTile(
                        title: const Text(
                          'Unavailable restaurant',
                          style: TextStyle(
                            fontFamily: AppTheme.poppinsFont,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.darkText,
                          ),
                        ),
                        subtitle: const Text(
                          'Restaurant details could not be loaded.',
                          style: TextStyle(
                            fontFamily: AppTheme.poppinsFont,
                            fontSize: 12,
                            color: AppTheme.mutedText,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            if (_isLoading)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: CircularProgressIndicator(
                    color: AppTheme.brown,
                    strokeWidth: 2.5,
                  ),
                ),
              )
            else if (_errorMessage != null)
              SliverFillRemaining(
                hasScrollBody: false,
                child: _FavouriteEmptyState(
                  title: 'Could not load favourites',
                  message: _errorMessage!,
                  onAction: _loadFavourites,
                  actionLabel: 'Try again',
                ),
              )
            else if (_favourites.isEmpty && _unavailableCount > 0)
              const SliverToBoxAdapter(child: SizedBox.shrink())
            else if (_favourites.isEmpty)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: _FavouriteEmptyState(
                  title: 'No favourites yet',
                  message:
                      'Tap the heart on a restaurant to save it here for later.',
                ),
              )
            else if (visibleFavourites.isEmpty)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: _FavouriteEmptyState(
                  title: 'No bites in this category',
                  message:
                      'Try another cuisine filter to see your saved places.',
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
                sliver: SliverList.separated(
                  itemCount: visibleFavourites.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 14),
                  itemBuilder: (context, index) {
                    final restaurant = visibleFavourites[index];
                    return _FavouriteRestaurantCard(
                      restaurant: restaurant,
                      distanceKm: _distanceKm(restaurant),
                      onTap: () => _openDetails(restaurant),
                      onRemove: () => _removeFavourite(restaurant),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
      bottomNavigationBar: widget.embedded
          ? null
          : AppBottomNavigation(
              selectedIndex: 3,
              onSelected: (index) {
                if (index == 0) {
                  if (widget.sharedDirectory?.showDirectory != null) {
                    widget.sharedDirectory!.showDirectory!();
                    return;
                  }
                  Navigator.of(context).pushReplacement(
                    MaterialPageRoute(builder: (_) => const HomeScreen()),
                  );
                } else if (index == 1) {
                  Navigator.of(context).pushReplacement(
                    MaterialPageRoute(
                      builder: (_) => const GroupDiningScreen(),
                    ),
                  );
                } else if (index == 2) {
                  Navigator.of(context).pushReplacement(
                    MaterialPageRoute(
                      builder: (_) => AssistantScreen(
                        sharedDirectory: widget.sharedDirectory,
                      ),
                    ),
                  );
                } else if (index == 4) {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => ProfilePreferencesScreen(
                        sharedDirectory: widget.sharedDirectory,
                      ),
                    ),
                  );
                }
              },
            ),
    );
  }
}

class FavouriteUnavailableNotice extends StatelessWidget {
  const FavouriteUnavailableNotice({
    super.key,
    required this.count,
    required this.onRetry,
  });
  final int count;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
    child: Row(
      children: [
        Expanded(
          child: Text(
            '$count saved ${count == 1 ? "restaurant is" : "restaurants are"} unavailable. Your favourites are still saved.',
            style: AppTheme.splashDescription,
          ),
        ),
        TextButton(onPressed: onRetry, child: const Text('Try again')),
      ],
    ),
  );
}

class _FavouriteCuisineFilters extends StatelessWidget {
  const _FavouriteCuisineFilters({
    required this.totalCount,
    required this.cuisines,
    required this.selectedId,
    required this.onSelected,
  });

  final int totalCount;
  final List<RestaurantCuisine> cuisines;
  final String selectedId;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    final options = <({String id, String label})>[
      (id: 'all', label: '✨ All ($totalCount)'),
      ...cuisines.map(
        (cuisine) =>
            (id: cuisine.id, label: '${cuisine.emoji} ${cuisine.label}'),
      ),
    ];

    return SizedBox(
      height: 42,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        itemCount: options.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final option = options[index];
          final selected = option.id == selectedId;
          return ChoiceChip(
            selected: selected,
            showCheckmark: false,
            onSelected: (_) => onSelected(option.id),
            label: Text(option.label),
            labelStyle: TextStyle(
              fontFamily: AppTheme.poppinsFont,
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: selected ? Colors.white : AppTheme.mutedText,
            ),
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 4),
            labelPadding: EdgeInsets.zero,
            backgroundColor: Colors.white,
            selectedColor: AppTheme.brown,
            surfaceTintColor: Colors.transparent,
            side: BorderSide(
              color: selected ? AppTheme.brown : const Color(0xFFE2E8F0),
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
          );
        },
      ),
    );
  }
}

class _FavouriteRestaurantCard extends StatefulWidget {
  const _FavouriteRestaurantCard({
    required this.restaurant,
    required this.distanceKm,
    required this.onTap,
    required this.onRemove,
  });

  final Restaurant restaurant;

  /// Null hides the distance.
  final double? distanceKm;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  @override
  State<_FavouriteRestaurantCard> createState() =>
      _FavouriteRestaurantCardState();
}

class _FavouriteRestaurantCardState extends State<_FavouriteRestaurantCard> {
  late Future<ResolvedRestaurantPhoto?> _photo;
  Restaurant get restaurant => widget.restaurant;
  double? get distanceKm => widget.distanceKm;
  VoidCallback get onTap => widget.onTap;
  VoidCallback get onRemove => widget.onRemove;

  Future<ResolvedRestaurantPhoto?> _loadPhoto() {
    final service = RestaurantService();
    return resolveRestaurantPhoto(
      restaurant: restaurant,
      loadUrl: service.getPhotoUrl,
      loadDetails: service.getDetails,
    );
  }

  @override
  void initState() {
    super.initState();
    _photo = _loadPhoto();
  }

  @override
  void didUpdateWidget(covariant _FavouriteRestaurantCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.restaurant != widget.restaurant) _photo = _loadPhoto();
  }

  @override
  Widget build(BuildContext context) {
    final cuisine = RestaurantCuisineClassifier.classifyByAnyType(restaurant);
    final isHalal = restaurant.types.contains('halal_restaurant');

    return FutureBuilder<ResolvedRestaurantPhoto?>(
      key: ObjectKey(_photo),
      future: _photo,
      builder: (context, snapshot) {
        final photo = snapshot.data;
        return Material(
          color: Colors.white,
          borderRadius: BorderRadius.circular(24),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(24),
            child: Container(
              decoration: BoxDecoration(
                color: Colors.white,
                border: Border.all(color: const Color(0xFFE2E8F0)),
                borderRadius: BorderRadius.circular(24),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.035),
                    blurRadius: 8,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              child: Stack(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(
                              width: 112,
                              child: _FavouritePhoto(
                                restaurant: restaurant,
                                photo: photo,
                              ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  // Only the name leaves room for the heart.
                                  Padding(
                                    padding: const EdgeInsets.only(right: 32),
                                    child: Text(
                                      restaurant.name,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontFamily: AppTheme.poppinsFont,
                                        fontSize: 14,
                                        fontWeight: FontWeight.w700,
                                        color: AppTheme.darkText,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    '${cuisine.label} · ${restaurant.priceLabel}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontFamily: AppTheme.poppinsFont,
                                      fontSize: 11,
                                      color: AppTheme.mutedText,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    '${isHalal ? 'Google-listed Halal · ' : ''}${_areaFromAddress(restaurant.address)}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontFamily: AppTheme.poppinsFont,
                                      fontSize: 10,
                                      color: Color(0xFF8FA4C5),
                                    ),
                                  ),
                                  const SizedBox(height: 5),
                                  Row(
                                    children: [
                                      const Text(
                                        '⭐',
                                        style: TextStyle(fontSize: 12),
                                      ),
                                      const SizedBox(width: 3),
                                      Text(
                                        restaurant.rating?.toStringAsFixed(1) ??
                                            'New',
                                        style: const TextStyle(
                                          fontFamily: AppTheme.poppinsFont,
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          color: Color(0xFFC45100),
                                        ),
                                      ),
                                      if (distanceKm != null) ...[
                                        const Padding(
                                          padding: EdgeInsets.symmetric(
                                            horizontal: 7,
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
                                        const SizedBox(width: 3),
                                        Text(
                                          '${distanceKm!.toStringAsFixed(1)} km',
                                          style: const TextStyle(
                                            fontFamily: AppTheme.poppinsFont,
                                            fontSize: 10,
                                            color: AppTheme.mutedText,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        if (photo != null && photo.url.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (photo.attributions.isNotEmpty)
                                      GooglePhotoAttributionLabel(
                                        attributions: photo.attributions,
                                      ),
                                    const SizedBox(height: 2),
                                    GooglePhotoSourceLink(
                                      source: photo.googleMapsUri,
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              const GoogleMapsAttribution(),
                            ],
                          ),
                        ] else
                          const Align(
                            alignment: Alignment.centerRight,
                            child: GoogleMapsAttribution(),
                          ),
                      ],
                    ),
                  ),
                  // Centred on the first line of the name.
                  Positioned(
                    top: 4,
                    right: 4,
                    child: IconButton(
                      onPressed: onRemove,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints.tightFor(
                        width: 40,
                        height: 40,
                      ),
                      style: IconButton.styleFrom(
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      icon: const Icon(
                        Icons.favorite_rounded,
                        size: 20,
                        color: Color(0xFFFF2D6F),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  static String _areaFromAddress(String address) {
    final parts = address
        .split(',')
        .map((part) => part.trim())
        .where((part) => part.isNotEmpty)
        .toList();
    if (parts.length >= 2) return parts[parts.length - 2];
    return parts.isEmpty ? 'Nearby' : parts.first;
  }
}

class _FavouritePhoto extends StatelessWidget {
  const _FavouritePhoto({required this.restaurant, required this.photo});
  final Restaurant restaurant;
  final ResolvedRestaurantPhoto? photo;

  @override
  Widget build(BuildContext context) {
    final cuisine = RestaurantCuisineClassifier.classifyByAnyType(restaurant);
    return ClipRRect(
      borderRadius: BorderRadius.circular(15),
      child: SizedBox(
        height: 112,
        child: photo == null || photo!.url.isEmpty
            ? _FavouritePhotoFallback(emoji: cuisine.emoji)
            : Image.network(
                photo!.url,
                width: double.infinity,
                height: double.infinity,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) =>
                    _FavouritePhotoFallback(emoji: cuisine.emoji),
              ),
      ),
    );
  }
}

class _FavouritePhotoFallback extends StatelessWidget {
  const _FavouritePhotoFallback({required this.emoji});

  final String emoji;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: const Color(0xFFFFF3D6),
      child: Center(child: Text(emoji, style: const TextStyle(fontSize: 34))),
    );
  }
}

class _FavouriteEmptyState extends StatelessWidget {
  const _FavouriteEmptyState({
    required this.title,
    required this.message,
    this.onAction,
    this.actionLabel,
  });

  final String title;
  final String message;
  final VoidCallback? onAction;
  final String? actionLabel;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 20, 32, 90),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const NomNomFavouriteMascot(size: 92),
          const SizedBox(height: 16),
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontFamily: AppTheme.poppinsFont,
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: AppTheme.darkText,
            ),
          ),
          const SizedBox(height: 7),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontFamily: AppTheme.poppinsFont,
              fontSize: 12,
              height: 1.5,
              color: AppTheme.mutedText,
            ),
          ),
          if (onAction != null && actionLabel != null) ...[
            const SizedBox(height: 16),
            OutlinedButton(onPressed: onAction, child: Text(actionLabel!)),
          ],
        ],
      ),
    );
  }
}
