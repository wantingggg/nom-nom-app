import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:dropdown_button2/dropdown_button2.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import '../../widgets/keyboard_dismiss_area.dart';
import '../../widgets/restaurant_photo_fallback.dart';
import '../../utils/recommendation_explanation.dart';
import '../../widgets/recommendation_tip.dart';
import '../../config/feature_flags.dart';
import '../../models/malaysian_area.dart';
import '../../models/recommendation_request.dart';
import '../../models/recommendation_response.dart';
import '../../models/restaurant.dart';
import '../../models/restaurant_cuisine.dart';
import '../../services/location_service.dart';
import '../../services/recommendation_service.dart';
import '../../services/restaurant_service.dart';
import '../../services/user_profile_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/bottom_navigation_bar.dart';
import '../../widgets/google_photo_attribution.dart';
import '../../widgets/halal_evidence_label.dart';
import '../../widgets/location_fallback_label.dart';
import '../../widgets/nom_nom_mascot.dart';
import '../favourites/favourites_screen.dart';
import '../home/restaurant_details_screen.dart';
import '../profile/profile_preferences_screen.dart';
import '../assistant/assistant_screen.dart';
import 'directory_recommendation_adapter.dart';
import 'directory_launch_context.dart';
import 'directory_shared_controller.dart';
import '../home/home_preference_policy.dart';
import '../group_dining/group_dining_screen.dart';

enum _DirectorySort { bestMatch, topRated, nearest }

/// Keeps both views mounted when changing the visible presentation.
class DirectoryViewStack extends StatelessWidget {
  const DirectoryViewStack({
    super.key,
    required this.showingMap,
    required this.list,
    required this.map,
  });

  final bool showingMap;
  final Widget list;
  final Widget map;

  @override
  Widget build(BuildContext context) =>
      IndexedStack(index: showingMap ? 1 : 0, children: [list, map]);
}

class DirectoryViewSwitch extends StatelessWidget {
  const DirectoryViewSwitch({
    super.key,
    required this.showingMap,
    required this.onPressed,
  });

  final bool showingMap;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final label = showingMap ? 'Show list view' : 'Show map view';
    return Material(
      color: Colors.white,
      shape: const CircleBorder(side: BorderSide(color: Color(0xFFF4D998))),
      child: IconButton(
        tooltip: label,
        onPressed: onPressed,
        icon: Icon(
          showingMap ? Icons.list_rounded : Icons.map_outlined,
          color: AppTheme.brown,
        ),
        constraints: const BoxConstraints.tightFor(width: 48, height: 48),
      ),
    );
  }
}

class DirectoryFilterButton extends StatelessWidget {
  const DirectoryFilterButton({
    super.key,
    required this.open,
    required this.onPressed,
  });
  final bool open;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Material(
    color: open ? AppTheme.brown : Colors.white,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
      side: const BorderSide(color: Color(0xFFF4D998)),
    ),
    child: IconButton(
      tooltip: 'Refine your bites',
      onPressed: onPressed,
      constraints: const BoxConstraints.tightFor(width: 44, height: 44),
      icon: Icon(
        Icons.tune_rounded,
        size: 18,
        color: open ? Colors.white : AppTheme.brown,
      ),
    ),
  );
}

const double _directoryRefineFieldHeight = 44;

class _DirectoryRefineOption {
  const _DirectoryRefineOption(this.value, this.label, this.emoji);

  final String value;
  final String label;
  final String emoji;
}

class DirectoryScreen extends StatefulWidget {
  const DirectoryScreen({
    super.key,
    this.initialContext,
    this.sharedController,
    this.embedded = false,
    this.onShowMap,
    this.refreshFavourites,
    this.notificationBell,
    this.currentLocationLabel,
    this.usingFallbackLocation = false,
    this.onChooseLocation,
  });

  /// Home's current origin, shown also while its restaurants load or fail.
  final String? currentLocationLabel;

  /// Whether Home is searching from Bandar Sunway only because no valid
  /// location is available.
  final bool usingFallbackLocation;
  final VoidCallback? onChooseLocation;

  final DirectoryLaunchContext? initialContext;
  final DirectorySharedController? sharedController;
  final bool embedded;
  final VoidCallback? onShowMap;
  final Listenable? refreshFavourites;
  final Widget? notificationBell;

  @override
  State<DirectoryScreen> createState() => _DirectoryScreenState();
}

class _DirectoryScreenState extends State<DirectoryScreen> {
  static const _fallbackCenter = LatLng(3.0728, 101.6067);
  static const _halalFilterId = 'halal';

  final RestaurantService _restaurantService = RestaurantService();
  final RecommendationService _recommendationService = RecommendationService();
  final TextEditingController _searchController = TextEditingController();
  final Set<String> _favourites = {};
  final Set<String> _updatingFavouriteIds = {};

  List<Restaurant> _restaurants = const [];
  Map<String, RecommendationResultItem> _recommendations = const {};
  LatLng _searchCenter = _fallbackCenter;
  RecommendationOriginSource _originSource =
      RecommendationOriginSource.selectedArea;
  String _originLabel = 'Bandar Sunway (default search area)';
  List<String> _profileCuisineIds = const [];
  double? _profileBudget;
  double _radiusKm = 5;
  String _searchQuery = '';
  String _selectedCuisineId = 'all';
  List<String>? _explicitCuisineIds;
  RecommendationBudgetMode _budgetMode = RecommendationBudgetMode.flexible;
  String _budgetOption = 'any';
  String _ratingOption = 'any';
  bool _strictHalal = false;
  bool _profileHalalRequired = false;
  double? _hardMaximumDistanceKm;
  bool _filtersOpen = false;
  bool _applyDisplayedPreferences = false;
  bool _cuisineNeutralChosen = false;
  bool _isLoading = true;
  String? _errorMessage;
  int _requestId = 0;
  String? _sharedUid;
  RecommendationRequest? _lastSharedRequest;
  RecommendationResponse? _explanationResponse;
  _DirectorySort _sort = _DirectorySort.bestMatch;

  @override
  void initState() {
    super.initState();
    widget.refreshFavourites?.addListener(_reloadFavouriteIds);
    if (widget.sharedController != null) {
      widget.sharedController!.addListener(_syncShared);
      _syncShared();
      return;
    }
    _initialize();
  }

  @override
  void dispose() {
    widget.refreshFavourites?.removeListener(_reloadFavouriteIds);
    widget.sharedController?.removeListener(_syncShared);
    _searchController.dispose();
    super.dispose();
  }

  void _syncShared() {
    final shared = widget.sharedController;
    if (!mounted || shared == null) return;
    if (!shared.isSession(FirebaseAuth.instance.currentUser?.uid)) {
      setState(() {
        _sharedUid = null;
        _restaurants = const [];
        _recommendations = const {};
        _favourites.clear();
        _updatingFavouriteIds.clear();
        _profileCuisineIds = const [];
        _profileBudget = null;
        _profileHalalRequired = false;
        _selectedCuisineId = 'all';
        _cuisineNeutralChosen = false;
        _explicitCuisineIds = null;
        _budgetOption = 'any';
        _ratingOption = 'any';
        _strictHalal = false;
        _hardMaximumDistanceKm = null;
        _searchCenter = _fallbackCenter;
        _originSource = RecommendationOriginSource.selectedArea;
        _originLabel = 'Bandar Sunway (default search area)';
        _searchQuery = '';
        _searchController.clear();
        _lastSharedRequest = null;
        _explanationResponse = null;
        _isLoading = false;
        _errorMessage = null;
      });
      return;
    }
    final filters = shared.filters;
    final uid = FirebaseAuth.instance.currentUser?.uid;
    final accountChanged = _sharedUid != uid;
    final saved = shared.savedPreferences;
    final origin = shared.confirmedOrigin;
    final response = shared.response;
    setState(() {
      if (_sharedUid != uid) {
        _sharedUid = uid;
        _favourites.clear();
        _updatingFavouriteIds.clear();
        _searchQuery = '';
        _searchController.clear();
        _lastSharedRequest = null;
        _cuisineNeutralChosen = false;
        _searchCenter = _fallbackCenter;
        _originSource = RecommendationOriginSource.selectedArea;
        _originLabel = 'Bandar Sunway (default search area)';
      }
      _profileCuisineIds = saved?.cuisines ?? const [];
      _profileBudget = _optionAmount(saved?.budget ?? 'any');
      _profileHalalRequired = saved?.halalRequired ?? false;
      _explicitCuisineIds = filters.cuisineIds;
      _selectedCuisineId = filters.cuisineIds.isEmpty
          ? (filters.halalRequired ? _halalFilterId : 'all')
          : filters.cuisineIds.first;
      _budgetOption = filters.budgetMyr == null
          ? saved?.budget ?? 'any'
          : 'budget:${filters.budgetMyr}';
      _budgetMode = RecommendationBudgetMode.strict;
      _ratingOption = filters.minimumRating?.toString() ?? 'any';
      _strictHalal = filters.halalRequired || _profileHalalRequired;
      _hardMaximumDistanceKm = filters.maximumDistanceKm;
      if (origin != null) {
        _searchCenter = LatLng(origin.latitude, origin.longitude);
        _originSource = origin.source;
        _originLabel = origin.label ?? 'Selected search location';
      }
      if (shared.hasResults) {
        if (!identical(_lastSharedRequest, shared.request)) {
          _lastSharedRequest = shared.request;
          _searchQuery = shared.request?.searchQuery ?? '';
          _searchController.text = _searchQuery;
        }
        _restaurants = shared.restaurants;
        _explanationResponse = response;
        _recommendations = response == null
            ? const {}
            : {
                for (final item in DirectoryRecommendationAdapter.orderedItems(
                  response,
                ))
                  item.restaurant.placeId: item,
              };
      } else {
        _restaurants = const [];
        _recommendations = const {};
      }
      _isLoading =
          shared.loading || (!shared.hasResults && shared.error == null);
      _errorMessage = shared.error;
    });
    if (accountChanged && uid != null) _reloadFavouriteIds();
  }

  Future<void> _initialize() async {
    try {
      final profileService = UserProfileService();
      final results = await Future.wait([
        profileService.getCurrentUserProfile(),
        profileService.getFavouriteIds(),
      ]);
      final profile = results[0] as Map<String, dynamic>;
      final favourites = results[1] as List<String>;
      final rawCuisines = profile['cuisinePreferences'];
      final savedArea =
          profile['baseArea'] as String? ?? profile['selectedArea'] as String?;
      final area = savedArea == null
          ? null
          : findMalaysianArea(
              savedArea == 'Sunway' ? 'Bandar Sunway' : savedArea,
            );
      final savedDistance = (profile['preferredDistanceKm'] as num?)
          ?.toDouble();

      _profileCuisineIds = rawCuisines is List
          ? rawCuisines.whereType<String>().toList(growable: false)
          : const [];
      _profileBudget = (profile['budgetPerPerson'] as num?)?.toDouble();
      _profileHalalRequired = profile['halalRequired'] == true;
      _radiusKm = savedDistance?.clamp(1, 50) ?? 5;
      _searchCenter = area?.location ?? _fallbackCenter;
      if (area != null) {
        _originSource = RecommendationOriginSource.selectedArea;
        _originLabel = area.name;
      }
      _favourites
        ..clear()
        ..addAll(favourites);

      if (profile['useCurrentLocation'] == true) {
        try {
          final position = await LocationService().requestCurrentPosition();
          _searchCenter = LatLng(position.latitude, position.longitude);
          _originSource = RecommendationOriginSource.gps;
          _originLabel = 'Current location';
        } catch (_) {}
      }
    } catch (_) {}

    final initialContext = widget.initialContext;
    if (initialContext != null && FeatureFlags.recommendationPipelineV1) {
      final origin = initialContext.origin;
      _searchCenter = LatLng(origin.latitude, origin.longitude);
      _originSource = origin.source;
      _originLabel = origin.label ?? 'Selected search location';
      _selectedCuisineId = initialContext.selectedCuisineId;
      _explicitCuisineIds = initialContext.selectedCuisineIds;
      _budgetMode = initialContext.budgetMode;
      _budgetOption = initialContext.budgetMyr == null
          ? 'any'
          : 'budget:${initialContext.budgetMyr!.round()}';
      _ratingOption = initialContext.minimumRating?.toString() ?? 'any';
      _strictHalal = initialContext.halalRequired;
      _hardMaximumDistanceKm = initialContext.maximumDistanceKm;
      if (_hardMaximumDistanceKm != null) {
        _radiusKm = _hardMaximumDistanceKm!;
      }
      _searchQuery = initialContext.searchQuery;
      _searchController.text = initialContext.searchQuery;

      final result = directoryLoadResultFromResponse(initialContext.response);
      if (mounted) {
        setState(() {
          _restaurants = result.restaurants;
          _recommendations = result.recommendations;
          _lastSharedRequest = initialContext.request;
          _explanationResponse = initialContext.response;
          _isLoading = false;
          _errorMessage = _responseMessage(result.response);
        });
      }
      _showRetrievalWarnings(initialContext.response.retrievalWarnings);
      return;
    }

    if (mounted) await _loadRestaurants();
  }

  Future<void> _toggleFavourite(Restaurant restaurant) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    final version = widget.sharedController?.sessionVersion;
    bool currentSession() =>
        widget.sharedController == null ||
        (widget.sharedController!.isSession(uid) &&
            widget.sharedController!.sessionVersion == version &&
            FirebaseAuth.instance.currentUser?.uid == uid);
    if (_updatingFavouriteIds.contains(restaurant.id)) return;

    final wasFavourite = _favourites.contains(restaurant.id);
    setState(() {
      _updatingFavouriteIds.add(restaurant.id);
      if (wasFavourite) {
        _favourites.remove(restaurant.id);
      } else {
        _favourites.add(restaurant.id);
      }
    });

    try {
      final service = UserProfileService();
      if (wasFavourite) {
        await service.removeFavouriteRestaurant(restaurant.id);
      } else {
        await service.saveFavouriteRestaurant(restaurant);
      }
    } catch (error) {
      if (!mounted || !currentSession()) return;
      setState(() {
        if (wasFavourite) {
          _favourites.add(restaurant.id);
        } else {
          _favourites.remove(restaurant.id);
        }
      });
      debugPrint('Unable to update favourite ${restaurant.id}: $error');
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Unable to update favourite. Please try again.'),
        ),
      );
    } finally {
      if (mounted && currentSession()) {
        setState(() => _updatingFavouriteIds.remove(restaurant.id));
      }
    }
  }

  Future<void> _loadRestaurants() async {
    final shared = widget.sharedController;
    if (shared != null) {
      final cuisineIds =
          (_applyDisplayedPreferences &&
              !_cuisineNeutralChosen &&
              _explicitCuisineIds != null &&
              _explicitCuisineIds!.isEmpty &&
              _selectedCuisineId == 'all')
          ? (shared.savedPreferences?.cuisines ?? const <String>[])
          : _explicitCuisineIds ??
                (_selectedCuisineId == 'all' ||
                        _selectedCuisineId == _halalFilterId
                    ? const <String>[]
                    : [_selectedCuisineId]);
      await shared.apply(
        HomeExplicitFilters(
          cuisineIds: cuisineIds,
          budgetMyr: _applyDisplayedPreferences
              ? _optionAmount(_budgetOption)
              : shared.filters.budgetMyr,
          maximumDistanceKm: _hardMaximumDistanceKm,
          minimumRating: _applyDisplayedPreferences
              ? double.tryParse(_ratingOption)
              : shared.filters.minimumRating,
          halalRequired: _applyDisplayedPreferences
              ? (_strictHalal || _selectedCuisineId == _halalFilterId)
              : DirectoryRecommendationAdapter.quickFilterHalal(
                  allBitesSelected: _cuisineNeutralChosen,
                  existingExplicitHalal: shared.filters.halalRequired,
                  halalChipSelected: _selectedCuisineId == _halalFilterId,
                ),
        ),
        _searchQuery,
        FirebaseAuth.instance.currentUser?.uid,
      );
      return;
    }
    final requestId = ++_requestId;
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    RecommendationRequest? issuedRequest;
    try {
      final result = await loadDirectoryRestaurants(
        recommendationEnabled: FeatureFlags.recommendationPipelineV1,
        loadLegacy: () => _restaurantService.findNearby(
          latitude: _searchCenter.latitude,
          longitude: _searchCenter.longitude,
          radiusMeters: _radiusKm * 1000,
          query: _searchQuery,
          cuisineIds:
              _explicitCuisineIds ??
              (_selectedCuisineId == 'all' ||
                      _selectedCuisineId == _halalFilterId
                  ? const []
                  : [_selectedCuisineId]),
          minimumRating: double.tryParse(_ratingOption),
          maxBudget: _optionAmount(_budgetOption),
          strictHalal:
              _profileHalalRequired ||
              _strictHalal ||
              _selectedCuisineId == _halalFilterId,
        ),
        loadRecommendations: () => _recommendationService.recommend(
          issuedRequest = DirectoryRecommendationAdapter.request(
            origin: RecommendationOrigin(
              source: _originSource,
              latitude: _searchCenter.latitude,
              longitude: _searchCenter.longitude,
              label: _originLabel,
            ),
            selectedCuisineId: _selectedCuisineId,
            selectedCuisineIds: _explicitCuisineIds,
            budgetMode: _budgetMode,
            halalFilterId: _halalFilterId,
            budgetMyr: _optionAmount(_budgetOption),
            maximumDistanceKm: _hardMaximumDistanceKm,
            minimumRating: double.tryParse(_ratingOption),
            halalRequired: _profileHalalRequired || _strictHalal,
            searchQuery: _searchQuery,
          ),
        ),
      );

      if (!mounted || requestId != _requestId) return;
      setState(() {
        _restaurants = result.restaurants;
        _recommendations = result.recommendations;
        _lastSharedRequest = issuedRequest;
        _explanationResponse = result.response;
        _isLoading = false;
        _errorMessage = _responseMessage(result.response);
      });
      _showRetrievalWarnings(result.response?.retrievalWarnings ?? const []);
    } on RecommendationServiceException catch (error) {
      if (!mounted || requestId != _requestId) return;
      setState(() {
        _restaurants = const [];
        _recommendations = const {};
        _isLoading = false;
        _errorMessage = error.message;
      });
    } on RestaurantServiceException catch (error) {
      if (!mounted || requestId != _requestId) return;
      setState(() {
        _restaurants = const [];
        _recommendations = const {};
        _isLoading = false;
        _errorMessage = error.message;
      });
    }
  }

  List<Restaurant> get _sortedRestaurants {
    final results = [..._restaurants];
    if (FeatureFlags.recommendationPipelineV1) {
      return _sortRecommendations(results);
    }
    switch (_sort) {
      case _DirectorySort.bestMatch:
        results.sort((a, b) => _matchScore(b).compareTo(_matchScore(a)));
      case _DirectorySort.topRated:
        results.sort((a, b) {
          final rating = (b.rating ?? 0).compareTo(a.rating ?? 0);
          return rating != 0
              ? rating
              : b.userRatingCount.compareTo(a.userRatingCount);
        });
      case _DirectorySort.nearest:
        results.sort((a, b) => _distanceKm(a).compareTo(_distanceKm(b)));
    }
    return results;
  }

  List<Restaurant> _sortRecommendations(List<Restaurant> results) {
    int group(Restaurant restaurant) =>
        _recommendations[restaurant.id]?.budgetGroup == 'alternative' ? 1 : 0;

    results.sort((a, b) {
      final grouped = group(a).compareTo(group(b));
      if (grouped != 0) return grouped;
      switch (_sort) {
        case _DirectorySort.bestMatch:
          return (_recommendations[a.id]?.displayPosition ?? 0).compareTo(
            _recommendations[b.id]?.displayPosition ?? 0,
          );
        case _DirectorySort.topRated:
          final rating = (b.rating ?? -1).compareTo(a.rating ?? -1);
          if (rating != 0) return rating;
          final reviewsA = _recommendations[a.id]?.restaurant.userRatingCount;
          final reviewsB = _recommendations[b.id]?.restaurant.userRatingCount;
          return (reviewsB ?? -1).compareTo(reviewsA ?? -1);
        case _DirectorySort.nearest:
          final distanceA =
              _recommendations[a.id]?.distanceKm ?? _distanceKm(a);
          final distanceB =
              _recommendations[b.id]?.distanceKm ?? _distanceKm(b);
          return distanceA.compareTo(distanceB);
      }
    });
    return results;
  }

  String? _responseMessage(RecommendationResponse? response) {
    if (response == null ||
        response.mainResults.isNotEmpty ||
        response.alternatives.isNotEmpty) {
      return null;
    }
    return switch (response.status) {
      RecommendationResponseStatus.priorityConflict =>
        response.error?.message ?? 'The selected priorities conflict.',
      RecommendationResponseStatus.ahpSolverFailure ||
      RecommendationResponseStatus.ahpValidationFailure =>
        'These recommendations could not be ranked. Please try again.',
      RecommendationResponseStatus.ranked ||
      RecommendationResponseStatus.unranked ||
      RecommendationResponseStatus.noEligibleCandidates => null,
    };
  }

  void _showRetrievalWarnings(List<String> warnings) {
    if (!mounted || warnings.isEmpty) return;
    final message = warnings.contains('halal_verification_unavailable')
        ? halalVerificationUnavailableMessage
        : warnings.contains('google_nearby_radius_capped')
        ? 'Google search coverage was limited to 50 km.'
        : warnings.contains('halal_type_discovery_not_exhaustive')
        ? 'Google-listed Halal discovery may not include every restaurant.'
        : null;
    if (message == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    });
  }

  int _matchScore(Restaurant restaurant) {
    final cuisine = RestaurantCuisineClassifier.classifyByAnyType(restaurant);
    final ratingScore = ((restaurant.rating ?? 3) / 5 * 45).clamp(0, 45);
    final distanceScore =
        (1 - (_distanceKm(restaurant) / _radiusKm).clamp(0, 1)) * 25;
    final cuisineScore = _profileCuisineIds.isEmpty
        ? 12
        : (_profileCuisineIds.contains(cuisine.id) ? 20 : 4);
    final budgetScore = _matchesProfileBudget(restaurant) ? 10 : 2;
    return (ratingScore + distanceScore + cuisineScore + budgetScore)
        .round()
        .clamp(0, 100);
  }

  bool _matchesProfileBudget(Restaurant restaurant) {
    final budget = _profileBudget;
    if (budget == null) return true;
    final range = restaurant.priceRange;
    if (range?.end != null) return range!.end! <= budget;
    if (range?.start != null) return range!.start! <= budget;
    return true;
  }

  double _distanceKm(Restaurant restaurant) {
    return Geolocator.distanceBetween(
          _searchCenter.latitude,
          _searchCenter.longitude,
          restaurant.latitude,
          restaurant.longitude,
        ) /
        1000;
  }

  Future<void> _submitSearch(String value) async {
    FocusManager.instance.primaryFocus?.unfocus();
    _searchQuery = value.trim();
    await _loadRestaurants();
  }

  Future<void> _selectQuickFilter(String id) async {
    setState(() {
      _selectedCuisineId = id;
      _cuisineNeutralChosen = id == 'all';
      _explicitCuisineIds = null;
      _strictHalal = id == _halalFilterId;
    });
    await _loadRestaurants();
  }

  void _resetFilters() {
    setState(() {
      _budgetOption = 'any';
      _ratingOption = 'any';
      _strictHalal = false;
      _selectedCuisineId = 'all';
      _cuisineNeutralChosen = false;
      _explicitCuisineIds = null;
      _budgetMode = RecommendationBudgetMode.flexible;
      _hardMaximumDistanceKm = null;
    });
    final shared = widget.sharedController;
    if (shared != null) {
      shared.apply(
        const HomeExplicitFilters(),
        _searchQuery,
        FirebaseAuth.instance.currentUser?.uid,
      );
    }
  }

  Future<void> _applyFilters() async {
    setState(() {
      _filtersOpen = false;
      if (widget.sharedController == null) {
        if (_strictHalal) _selectedCuisineId = _halalFilterId;
        if (!_strictHalal && _selectedCuisineId == _halalFilterId) {
          _selectedCuisineId = 'all';
        }
      } else if (!_strictHalal && _selectedCuisineId == _halalFilterId) {
        _selectedCuisineId = 'all';
        _explicitCuisineIds = const [];
      }
    });
    _applyDisplayedPreferences = true;
    try {
      await _loadRestaurants();
    } finally {
      _applyDisplayedPreferences = false;
    }
  }

  Future<void> _openDetails(
    Restaurant restaurant, {
    RecommendationExplanationContext? explanationContext,
  }) async {
    final preferredCuisineId =
        _selectedCuisineId == 'all' || _selectedCuisineId == _halalFilterId
        ? (_profileCuisineIds.length == 1 ? _profileCuisineIds.single : null)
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
              maxBudget: _optionAmount(_budgetOption) ?? _profileBudget,
              halalPreferred: _strictHalal,
              halalStatus: _recommendations[restaurant.id]?.halalStatus,
              recommendationContext: explanationContext,
            ),
          ),
        ),
      ),
    );
    if (mounted) await _reloadFavouriteIds();
  }

  Future<void> _reloadFavouriteIds() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    final version = widget.sharedController?.sessionVersion;
    try {
      final favourites = await UserProfileService().getFavouriteIds();
      if (!mounted ||
          FirebaseAuth.instance.currentUser?.uid != uid ||
          (widget.sharedController != null &&
              (widget.sharedController!.sessionVersion != version ||
                  !widget.sharedController!.isSession(uid)))) {
        return;
      }
      setState(() {
        _favourites
          ..clear()
          ..addAll(favourites);
      });
    } catch (_) {}
  }

  double? _optionAmount(String value) {
    if (!value.startsWith('budget:')) return null;
    return double.tryParse(value.substring('budget:'.length));
  }

  @override
  Widget build(BuildContext context) {
    final restaurants = _sortedRestaurants;

    return Scaffold(
      backgroundColor: AppTheme.background,
      body: KeyboardDismissSafeArea(
        bottom: false,
        child: CustomScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    DirectoryHeader(
                      onShowMap: widget.onShowMap,
                      notificationBell: widget.notificationBell,
                      locationLabel:
                          widget.currentLocationLabel ??
                          (widget.sharedController != null &&
                                  widget.sharedController!.confirmedOrigin ==
                                      null
                              ? null
                              : _originLabel),
                      usingFallbackLocation: widget.usingFallbackLocation,
                      onChooseLocation: widget.onChooseLocation,
                    ),
                    const SizedBox(height: 20),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${restaurants.length} restaurant${restaurants.length == 1 ? '' : 's'} found',
                            style: const TextStyle(
                              fontFamily: AppTheme.poppinsFont,
                              fontSize: 12,
                              color: AppTheme.mutedText,
                            ),
                          ),
                        ),
                        _SortMenu(
                          value: _sort,
                          onChanged: (sort) => setState(() => _sort = sort),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: _DirectorySearchField(
                            controller: _searchController,
                            onChanged: (_) => setState(() {}),
                            onSubmitted: _submitSearch,
                            onClear: () async {
                              // Rebuild so the ✕ goes; unsubmitted text needs
                              // no new search.
                              setState(_searchController.clear);
                              if (_searchQuery.isEmpty) return;
                              _searchQuery = '';
                              await _loadRestaurants();
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        DirectoryFilterButton(
                          open: _filtersOpen,
                          onPressed: () =>
                              setState(() => _filtersOpen = !_filtersOpen),
                        ),
                      ],
                    ),
                    if (_filtersOpen) ...[
                      const SizedBox(height: 16),
                      _RecommendationFilters(
                        budgetOption: _budgetOption,
                        ratingOption: _ratingOption,
                        strictHalal: _strictHalal,
                        onBudgetChanged: (value) =>
                            setState(() => _budgetOption = value),
                        onRatingChanged: (value) =>
                            setState(() => _ratingOption = value),
                        onStrictHalalChanged: (value) {
                          if (_profileHalalRequired && !value) return;
                          setState(() => _strictHalal = value);
                        },
                        onReset: _resetFilters,
                        onApply: _applyFilters,
                      ),
                    ],
                    const SizedBox(height: 14),
                  ],
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: DirectoryQuickFilters(
                selectedId: _selectedCuisineId,
                selectedCuisineIds: _explicitCuisineIds,
                onSelected: _selectQuickFilter,
              ),
            ),
            if ((_explicitCuisineIds?.length ?? 0) > 1)
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(20, 8, 20, 0),
                  child: Text(
                    'Multiple cuisine filters are active.',
                    style: TextStyle(
                      fontFamily: AppTheme.poppinsFont,
                      fontSize: 12,
                      color: AppTheme.mutedText,
                    ),
                  ),
                ),
              ),
            const SliverToBoxAdapter(child: SizedBox(height: 18)),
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
            else if (_errorMessage != null || restaurants.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: _DirectoryEmptyState(
                  title: _errorMessage != null
                      ? 'Could not load restaurants'
                      : _searchQuery.isNotEmpty
                      ? 'No results for "$_searchQuery"'
                      : 'No restaurants found',
                  message: _errorMessage != null
                      ? _errorMessage!
                      : _searchQuery.isNotEmpty
                      ? 'Try another restaurant name or cuisine.'
                      : 'Try adjusting your filters or search area.',
                  onRetry: _loadRestaurants,
                  isError: _errorMessage != null,
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
                sliver: SliverList.separated(
                  itemCount: restaurants.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 16),
                  itemBuilder: (context, index) {
                    final restaurant = restaurants[index];
                    final recommendation = _recommendations[restaurant.id];
                    final explanationContext = recommendation == null
                        ? null
                        : RecommendationExplanationContext(
                            recommendation,
                            request: _lastSharedRequest,
                            effectiveContext:
                                _explanationResponse?.explanationContext,
                          );
                    return DirectoryRestaurantCard(
                      restaurant: restaurant,
                      distanceKm:
                          recommendation?.distanceKm ?? _distanceKm(restaurant),
                      matchScore: _matchScore(restaurant),
                      recommendation: recommendation,
                      explanationContext: explanationContext,
                      singleCandidate:
                          _recommendations.length == 1 &&
                          recommendation?.topsisRank == 1,
                      isFavourite: _favourites.contains(restaurant.id),
                      isUpdatingFavourite: _updatingFavouriteIds.contains(
                        restaurant.id,
                      ),
                      onFavourite: () => _toggleFavourite(restaurant),
                      onTap: () => _openDetails(
                        restaurant,
                        explanationContext: explanationContext,
                      ),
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
              selectedIndex: 0,
              onSelected: (index) async {
                if (index == 0) {
                  return;
                } else if (index == 1) {
                  await Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const GroupDiningScreen(),
                    ),
                  );
                } else if (index == 2) {
                  await Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => AssistantScreen(
                        sharedDirectory: widget.sharedController,
                      ),
                    ),
                  );
                } else if (index == 4) {
                  await Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => ProfilePreferencesScreen(
                        sharedDirectory: widget.sharedController,
                      ),
                    ),
                  );
                  if (mounted) {
                    await widget.sharedController?.refreshPreferences?.call();
                  }
                } else if (index == 3) {
                  await Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => FavouritesScreen(
                        sharedDirectory: widget.sharedController,
                      ),
                    ),
                  );
                  if (mounted) await _reloadFavouriteIds();
                }
              },
            ),
    );
  }
}

class DirectoryHeader extends StatelessWidget {
  const DirectoryHeader({
    super.key,
    required this.locationLabel,
    this.onShowMap,
    this.notificationBell,
    this.usingFallbackLocation = false,
    this.onChooseLocation,
  });

  final String? locationLabel;
  final bool usingFallbackLocation;
  final VoidCallback? onChooseLocation;
  final VoidCallback? onShowMap;

  /// Shown immediately to the left of the Map button.
  final Widget? notificationBell;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      'Bite Directory',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTheme.brandName.copyWith(
                        fontSize: 20,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                  ),
                  const SizedBox(width: 7),
                  const NomNomMascot(size: 28),
                ],
              ),
              const SizedBox(height: 3),
              const Text(
                'Ranked restaurants based on your taste profile',
                style: TextStyle(
                  fontFamily: AppTheme.poppinsFont,
                  fontSize: 12,
                  color: AppTheme.mutedText,
                ),
              ),
              if (usingFallbackLocation) ...[
                const SizedBox(height: 6),
                LocationFallbackLabel(
                  pin: const Text('📍', style: TextStyle(fontSize: 15)),
                  onChooseArea: onChooseLocation,
                ),
              ] else if (locationLabel != null)
                _DirectoryLocationLabel(
                  label: locationLabel!,
                  onTap: onChooseLocation,
                ),
            ],
          ),
        ),
        if (notificationBell != null || onShowMap != null)
          const SizedBox(width: 12),
        ?notificationBell,
        if (notificationBell != null && onShowMap != null)
          const SizedBox(width: 8),
        if (onShowMap != null)
          DirectoryViewSwitch(showingMap: false, onPressed: onShowMap!),
      ],
    );
  }
}

/// The search location. Opens Select Location, like the label in Map View.
class _DirectoryLocationLabel extends StatelessWidget {
  const _DirectoryLocationLabel({required this.label, required this.onTap});

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final row = Padding(
      // Inside the tap area, so the small label is easier to press.
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        children: [
          const Text('📍', style: TextStyle(fontSize: 15)),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              label,
              style: const TextStyle(
                fontFamily: AppTheme.poppinsFont,
                fontSize: 12,
                color: AppTheme.mutedText,
              ),
            ),
          ),
          if (onTap != null) ...[
            const SizedBox(width: 2),
            const Icon(
              Icons.keyboard_arrow_down_rounded,
              size: 16,
              color: AppTheme.mutedText,
            ),
          ],
        ],
      ),
    );
    if (onTap == null) return row;
    return Semantics(
      button: true,
      child: InkWell(
        key: const Key('directory-location'),
        onTap: onTap,
        overlayColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.pressed) ||
                  states.contains(WidgetState.focused)
              ? AppTheme.brown.withValues(alpha: 0.12)
              : Colors.transparent,
        ),
        borderRadius: BorderRadius.circular(8),
        child: row,
      ),
    );
  }
}

class _DirectorySearchField extends StatelessWidget {
  const _DirectorySearchField({
    required this.controller,
    required this.onChanged,
    required this.onSubmitted,
    required this.onClear,
  });

  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final ValueChanged<String> onSubmitted;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 44,
      child: TextField(
        controller: controller,
        textInputAction: TextInputAction.search,
        onChanged: onChanged,
        onSubmitted: onSubmitted,
        textAlignVertical: TextAlignVertical.center,
        style: const TextStyle(
          fontFamily: AppTheme.poppinsFont,
          fontSize: 12,
          color: AppTheme.darkText,
        ),
        decoration: InputDecoration(
          hintText: 'Find your next bite...',
          hintStyle: const TextStyle(
            fontFamily: AppTheme.poppinsFont,
            fontSize: 14,
            color: Color(0xFF8FA4C5),
          ),
          isDense: true,
          contentPadding: const EdgeInsets.only(right: 14),
          prefixIcon: const Padding(
            padding: EdgeInsets.only(left: 14, right: 0),
            child: Icon(Icons.search_rounded, size: 18, color: AppTheme.brown),
          ),
          prefixIconConstraints: const BoxConstraints(
            minWidth: 38,
            minHeight: 44,
          ),
          suffixIcon: controller.text.isEmpty
              ? null
              : IconButton(
                  onPressed: onClear,
                  icon: const Icon(
                    Icons.close_rounded,
                    size: 18,
                    color: AppTheme.mutedText,
                  ),
                ),
          filled: true,
          fillColor: Colors.white,
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: const BorderSide(color: Color(0xFFF4D998)),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: const BorderSide(color: AppTheme.brown, width: 1.5),
          ),
        ),
      ),
    );
  }
}

class DirectoryQuickFilters extends StatelessWidget {
  const DirectoryQuickFilters({
    super.key,
    required this.selectedId,
    required this.selectedCuisineIds,
    required this.onSelected,
  });

  final String selectedId;
  final List<String>? selectedCuisineIds;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    final options = <({String id, String label, String emoji})>[
      (id: 'all', label: 'All Bites', emoji: '✨'),
      (
        id: _DirectoryScreenState._halalFilterId,
        label: 'Halal Restaurants',
        emoji: '🛡️',
      ),
      ...RestaurantCuisineClassifier.preferenceCuisines.map(
        (cuisine) =>
            (id: cuisine.id, label: cuisine.label, emoji: cuisine.emoji),
      ),
    ];

    return SizedBox(
      height: 42,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        itemCount: options.length,
        separatorBuilder: (_, _) => const SizedBox(width: 7),
        itemBuilder: (context, index) {
          final option = options[index];
          final selected =
              selectedCuisineIds != null && selectedCuisineIds!.isNotEmpty
              ? selectedCuisineIds!.contains(option.id)
              : selectedId == option.id;
          return ChoiceChip(
            selected: selected,
            showCheckmark: false,
            onSelected: (_) => onSelected(option.id),
            label: Text('${option.emoji} ${option.label}'),
            labelStyle: TextStyle(
              fontFamily: AppTheme.poppinsFont,
              fontSize: 12,
              color: selected ? Colors.white : AppTheme.mutedText,
            ),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            labelPadding: EdgeInsets.zero,
            backgroundColor: Colors.white,
            selectedColor: AppTheme.brown,
            side: BorderSide(
              color: selected ? AppTheme.brown : const Color(0xFFE2E8F0),
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(22),
            ),
          );
        },
      ),
    );
  }
}

class _SortMenu extends StatefulWidget {
  const _SortMenu({required this.value, required this.onChanged});

  final _DirectorySort value;
  final ValueChanged<_DirectorySort> onChanged;

  @override
  State<_SortMenu> createState() => _SortMenuState();
}

class _SortMenuState extends State<_SortMenu> {
  late final ValueNotifier<_DirectorySort?> _selectedValue;
  bool _isOpen = false;

  @override
  void initState() {
    super.initState();
    _selectedValue = ValueNotifier(widget.value);
  }

  @override
  void didUpdateWidget(covariant _SortMenu oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value != oldWidget.value) {
      _selectedValue.value = widget.value;
    }
  }

  @override
  void dispose() {
    _selectedValue.dispose();
    super.dispose();
  }

  String _labelFor(_DirectorySort sort) => switch (sort) {
    _DirectorySort.bestMatch => 'Best Match',
    _DirectorySort.topRated => 'Top Rated',
    _DirectorySort.nearest => 'Nearest',
  };

  @override
  Widget build(BuildContext context) {
    return IntrinsicWidth(
      child: DropdownButton2<_DirectorySort>(
        valueListenable: _selectedValue,
        isExpanded: false,
        underline: const SizedBox.shrink(),
        selectedItemBuilder: (context) => _DirectorySort.values
            .map(
              (sort) => Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  _labelFor(sort),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            )
            .toList(),
        items: _DirectorySort.values
            .map(
              (sort) => DropdownItem<_DirectorySort>(
                value: sort,
                child: Text(_labelFor(sort), overflow: TextOverflow.ellipsis),
              ),
            )
            .toList(),
        onMenuStateChange: (isOpen) => setState(() => _isOpen = isOpen),
        onChanged: (newValue) {
          if (newValue == null) return;
          _selectedValue.value = newValue;
          widget.onChanged(newValue);
        },
        style: const TextStyle(
          fontFamily: AppTheme.poppinsFont,
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.3,
          color: Color(0xFF475569),
        ),
        buttonStyleData: ButtonStyleData(
          height: 30,
          decoration: BoxDecoration(
            color: Colors.white,
            border: Border.all(
              color: _isOpen ? AppTheme.brown : const Color(0xFFF4D998),
              width: _isOpen ? 1.5 : 1,
            ),
            borderRadius: BorderRadius.circular(16),
          ),
        ),
        iconStyleData: const IconStyleData(
          icon: Padding(
            padding: EdgeInsets.only(left: 2),
            child: Icon(Icons.keyboard_arrow_down_rounded, size: 14),
          ),
          iconEnabledColor: AppTheme.darkText,
        ),
        dropdownStyleData: DropdownStyleData(
          maxHeight: 190,
          anchoredMinHeight: 1,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
          ),
        ),
        menuItemStyleData: const MenuItemStyleData(
          padding: EdgeInsets.symmetric(horizontal: 12),
        ),
      ),
    );
  }
}

class _RecommendationFilters extends StatelessWidget {
  const _RecommendationFilters({
    required this.budgetOption,
    required this.ratingOption,
    required this.strictHalal,
    required this.onBudgetChanged,
    required this.onRatingChanged,
    required this.onStrictHalalChanged,
    required this.onReset,
    required this.onApply,
  });

  final String budgetOption;
  final String ratingOption;
  final bool strictHalal;
  final ValueChanged<String> onBudgetChanged;
  final ValueChanged<String> onRatingChanged;
  final ValueChanged<bool> onStrictHalalChanged;
  final VoidCallback onReset;
  final VoidCallback onApply;

  static const _budgets = [
    _DirectoryRefineOption('any', 'Any Budget', '💵'),
    _DirectoryRefineOption('budget:25', 'Up to RM25', '💵'),
    _DirectoryRefineOption('budget:45', 'Up to RM45', '💵'),
    _DirectoryRefineOption('budget:65', 'Up to RM65', '💵'),
    _DirectoryRefineOption('budget:100', 'Up to RM100', '💵'),
  ];
  static const _ratings = [
    _DirectoryRefineOption('any', 'Any Rating', '⭐'),
    _DirectoryRefineOption('3.5', '3.5 and above', '⭐'),
    _DirectoryRefineOption('4', '4.0 and above', '⭐'),
    _DirectoryRefineOption('4.5', '4.5 and above', '⭐'),
  ];

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      elevation: 8,
      shadowColor: Colors.black.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(24),
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        decoration: BoxDecoration(
          border: Border.all(color: const Color(0xFFF4D998)),
          borderRadius: BorderRadius.circular(24),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                const Icon(Icons.tune_rounded, size: 20, color: AppTheme.brown),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Refine Recommendations',
                    style: TextStyle(
                      fontFamily: AppTheme.poppinsFont,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.3,
                      color: AppTheme.darkText,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: onReset,
                  style: TextButton.styleFrom(
                    foregroundColor: const Color(0xFFFF2D6F),
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: const Text(
                    'RESET',
                    style: TextStyle(
                      fontFamily: AppTheme.poppinsFont,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.5,
                    ),
                  ),
                ),
              ],
            ),
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 10),
              child: Divider(height: 1, color: Color(0xFFF3E4B6)),
            ),
            Row(
              children: [
                Expanded(
                  child: _FilterDropdown(
                    label: 'BUDGET CATEGORY',
                    value: budgetOption,
                    options: [
                      ..._budgets,
                      if (!_budgets.any(
                        (option) => option.value == budgetOption,
                      ))
                        _DirectoryRefineOption(
                          budgetOption,
                          'Up to RM${budgetOption.substring('budget:'.length)}',
                          '💵',
                        ),
                    ],
                    onChanged: onBudgetChanged,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _FilterDropdown(
                    label: 'MINIMUM RATING',
                    value: ratingOption,
                    options: _ratings,
                    onChanged: onRatingChanged,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            _DirectoryStrictHalalField(
              enabled: strictHalal,
              onChanged: onStrictHalalChanged,
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              height: 40,
              child: FilledButton(
                onPressed: onApply,
                style: FilledButton.styleFrom(
                  backgroundColor: AppTheme.brown,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(18),
                  ),
                  textStyle: const TextStyle(
                    fontFamily: AppTheme.poppinsFont,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                child: Text(
                  'Apply Filters',
                  style: AppTheme.primaryButtonLabel.copyWith(fontSize: 13),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DirectoryStrictHalalField extends StatelessWidget {
  const _DirectoryStrictHalalField({
    required this.enabled,
    required this.onChanged,
  });

  final bool enabled;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => onChanged(!enabled),
      borderRadius: BorderRadius.circular(20),
      child: Container(
        height: 44,
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: enabled ? const Color(0xFFFFF7E6) : Colors.white,
          border: Border.all(
            color: enabled ? AppTheme.brown : const Color(0xFFF4D998),
          ),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          children: [
            const Text('🕌', style: TextStyle(fontSize: 16)),
            const SizedBox(width: 8),
            const Expanded(
              child: Text(
                'Show Halal Restaurants',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: AppTheme.poppinsFont,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.3,
                  color: Color(0xFF475569),
                ),
              ),
            ),
            Transform.scale(
              scale: 0.78,
              child: Switch.adaptive(
                value: enabled,
                onChanged: onChanged,
                activeTrackColor: AppTheme.brown,
                activeThumbColor: Colors.white,
                inactiveTrackColor: AppTheme.switchOffTrack,
                inactiveThumbColor: Colors.white,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FilterDropdown extends StatefulWidget {
  const _FilterDropdown({
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final String label;
  final String value;
  final List<_DirectoryRefineOption> options;
  final ValueChanged<String> onChanged;

  @override
  State<_FilterDropdown> createState() => _FilterDropdownState();
}

class _FilterDropdownState extends State<_FilterDropdown> {
  late final ValueNotifier<String?> _selectedValue;

  @override
  void initState() {
    super.initState();
    _selectedValue = ValueNotifier(widget.value);
  }

  @override
  void didUpdateWidget(covariant _FilterDropdown oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value != oldWidget.value) {
      _selectedValue.value = widget.value;
    }
  }

  @override
  void dispose() {
    _selectedValue.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.label,
          maxLines: 1,
          style: const TextStyle(
            fontFamily: AppTheme.poppinsFont,
            fontSize: 11,
            fontWeight: FontWeight.w700,
            color: Color(0xFF64748B),
            letterSpacing: 0.5,
          ),
        ),
        const SizedBox(height: 5),
        SizedBox(
          height: _directoryRefineFieldHeight,
          child: DropdownButtonFormField2<String>(
            valueListenable: _selectedValue,
            isExpanded: true,
            selectedItemBuilder: (context) => widget.options
                .map(
                  (option) => Row(
                    children: [
                      Text(option.emoji, style: const TextStyle(fontSize: 14)),
                      const SizedBox(width: 7),
                      Expanded(
                        child: Text(
                          option.label,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                )
                .toList(),
            items: widget.options
                .map(
                  (option) => DropdownItem<String>(
                    value: option.value,
                    child: Row(
                      children: [
                        Text(
                          option.emoji,
                          style: const TextStyle(fontSize: 14),
                        ),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Text(
                            option.label,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                )
                .toList(),
            onChanged: (newValue) {
              if (newValue == null) return;
              _selectedValue.value = newValue;
              widget.onChanged(newValue);
            },
            style: const TextStyle(
              fontFamily: AppTheme.poppinsFont,
              fontSize: 12,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.3,
              color: Color(0xFF475569),
            ),
            decoration: InputDecoration(
              isDense: true,
              filled: true,
              fillColor: Colors.white,
              contentPadding: const EdgeInsets.only(right: 0),
              border: _fieldBorder(),
              enabledBorder: _fieldBorder(),
              focusedBorder: _fieldBorder(color: AppTheme.brown, width: 1.5),
            ),
            buttonStyleData: const FormFieldButtonStyleData(
              height: _directoryRefineFieldHeight,
              padding: EdgeInsets.only(right: 8),
            ),
            iconStyleData: const IconStyleData(
              icon: Icon(Icons.keyboard_arrow_down_rounded, size: 18),
              iconEnabledColor: AppTheme.darkText,
            ),
            dropdownStyleData: DropdownStyleData(
              maxHeight: 300,
              anchoredMinHeight: 1,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
              ),
            ),
            menuItemStyleData: const MenuItemStyleData(
              padding: EdgeInsets.symmetric(horizontal: 12),
            ),
          ),
        ),
      ],
    );
  }

  OutlineInputBorder _fieldBorder({
    Color color = const Color(0xFFF4D998),
    double width = 1,
  }) {
    return OutlineInputBorder(
      borderRadius: BorderRadius.circular(20),
      borderSide: BorderSide(color: color, width: width),
    );
  }
}

class DirectoryRestaurantCard extends StatelessWidget {
  const DirectoryRestaurantCard({
    super.key,
    required this.restaurant,
    required this.distanceKm,
    required this.matchScore,
    required this.recommendation,
    this.explanationContext,
    this.singleCandidate = false,
    required this.isFavourite,
    required this.isUpdatingFavourite,
    required this.onFavourite,
    required this.onTap,
  });

  final Restaurant restaurant;
  final double distanceKm;
  final int matchScore;
  final RecommendationResultItem? recommendation;
  final RecommendationExplanationContext? explanationContext;
  final bool singleCandidate;
  final bool isFavourite;
  final bool isUpdatingFavourite;
  final VoidCallback onFavourite;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cuisine = RestaurantCuisineClassifier.classify(restaurant);
    final halalStatus =
        recommendation?.halalStatus ??
        (restaurant.types.contains('halal_restaurant')
            ? 'google_listed_halal'
            : null);
    final rating = recommendation == null
        ? restaurant.rating
        : recommendation!.restaurant.rating;
    final reviewCount = recommendation == null
        ? restaurant.userRatingCount
        : recommendation!.restaurant.userRatingCount;
    final percentage = DirectoryRecommendationAdapter.matchPercentage(
      recommendation?.relativeCloseness,
    );
    final matchLabel = recommendation == null
        ? '$matchScore% Match'
        : percentage == null
        ? (singleCandidate && recommendation?.topsisRank == 1
              ? 'Recommended'
              : 'Not ranked')
        : '$percentage% Match';
    final tip = recommendation == null
        ? null
        : formatRecommendationReasons(
            explanationContext ??
                RecommendationExplanationContext(recommendation!),
          ).short;

    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(24),
      child: InkWell(
        key: ValueKey('directory-details-${restaurant.id}'),
        onTap: onTap,
        borderRadius: BorderRadius.circular(24),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            border: Border.all(color: const Color(0xFFE2E8F0)),
            borderRadius: BorderRadius.circular(24),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Stack(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(17),
                    child: SizedBox(
                      width: double.infinity,
                      height: 176,
                      child: _DirectoryPhoto(restaurant: restaurant),
                    ),
                  ),
                  Positioned(
                    top: 10,
                    right: 10,
                    child: _MatchBadge(label: matchLabel),
                  ),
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
                          key: ValueKey('directory-favourite-${restaurant.id}'),
                          onPressed: isUpdatingFavourite ? null : onFavourite,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints.tightFor(
                            width: 32,
                            height: 32,
                          ),
                          icon: Icon(
                            isFavourite
                                ? Icons.favorite_rounded
                                : Icons.favorite_border_rounded,
                            size: 14,
                            color: isFavourite
                                ? const Color(0xFFFF2D6F)
                                : const Color(0xFF64748B),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (restaurant.photoAttributions.isNotEmpty)
                          GooglePhotoAttributionLabel(
                            attributions: restaurant.photoAttributions,
                          ),
                        const SizedBox(height: 2),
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
              SizedBox(height: restaurant.photoAttributions.isEmpty ? 13 : 8),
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
                  const SizedBox(width: 12),
                  Padding(
                    padding: const EdgeInsets.only(right: 10),
                    child: SizedBox(
                      width: 130,
                      child: Text(
                        restaurant.priceLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.right,
                        style: const TextStyle(
                          fontFamily: AppTheme.poppinsFont,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.mutedText,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 5),
              Text(
                '${cuisine.label} · ${_shortArea(restaurant.address)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontFamily: AppTheme.poppinsFont,
                  fontSize: 11,
                  color: AppTheme.mutedText,
                ),
              ),
              HalalEvidenceLabel(status: halalStatus),
              const SizedBox(height: 9),
              Row(
                children: [
                  const Text(
                    '⭐',
                    style: TextStyle(fontSize: 12, color: Color(0xFFC45100)),
                  ),
                  const SizedBox(width: 3),
                  Text(
                    rating?.toStringAsFixed(1) ?? 'No Google rating',
                    style: const TextStyle(
                      fontFamily: AppTheme.poppinsFont,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFFC45100),
                    ),
                  ),
                  if (reviewCount != null) ...[
                    const SizedBox(width: 7),
                    Flexible(
                      child: Text(
                        '($reviewCount reviews)',
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontFamily: AppTheme.poppinsFont,
                          fontSize: 11,
                          color: AppTheme.mutedText,
                        ),
                      ),
                    ),
                  ],
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 8),
                    child: Text(
                      '·',
                      style: TextStyle(color: AppTheme.mutedText),
                    ),
                  ),
                  const Icon(
                    Icons.location_on_outlined,
                    size: 15,
                    color: AppTheme.mutedText,
                  ),
                  const SizedBox(width: 2),
                  Text(
                    '${distanceKm.toStringAsFixed(1)} km',
                    style: const TextStyle(
                      fontFamily: AppTheme.poppinsFont,
                      fontSize: 11,
                      color: AppTheme.mutedText,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  _AttributeChip(cuisine.label),
                  if (rating != null && rating >= 4.3)
                    const _AttributeChip('Highly Rated'),
                  if (distanceKm <= 2) const _AttributeChip('Nearby'),
                ],
              ),
              if (tip != null) ...[
                const SizedBox(height: 12),
                RecommendationTip(text: tip),
              ],
            ],
          ),
        ),
      ),
    );
  }

  static String _shortArea(String address) {
    final parts = address
        .split(',')
        .map((part) => part.trim())
        .where((part) => part.isNotEmpty)
        .toList();
    if (parts.length >= 2) return parts[parts.length - 2];
    return parts.isEmpty ? 'Nearby' : parts.first;
  }
}

class _DirectoryPhoto extends StatefulWidget {
  const _DirectoryPhoto({required this.restaurant});

  final Restaurant restaurant;

  @override
  State<_DirectoryPhoto> createState() => _DirectoryPhotoState();
}

class _DirectoryPhotoState extends State<_DirectoryPhoto> {
  RestaurantService? _service;
  late Future<String?> _url;

  @override
  void initState() {
    super.initState();
    _url = _load();
  }

  @override
  void didUpdateWidget(covariant _DirectoryPhoto oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.restaurant.photoName != widget.restaurant.photoName ||
        oldWidget.restaurant.photoGoogleMapsUri !=
            widget.restaurant.photoGoogleMapsUri) {
      _url = _load();
    }
  }

  Future<String?> _load() {
    final name = widget.restaurant.photoName;
    return name == null ||
            name.isEmpty ||
            safePhotoSourceUri(widget.restaurant.photoGoogleMapsUri) == null
        ? Future.value()
        : (_service ??= RestaurantService()).getPhotoUrl(name);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<String?>(
      future: _url,
      builder: (context, snapshot) {
        final url = snapshot.data;
        if (url == null || url.isEmpty) return const RestaurantPhotoFallback();
        return Image.network(
          url,
          width: double.infinity,
          height: double.infinity,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => const RestaurantPhotoFallback(),
        );
      },
    );
  }
}

class _MatchBadge extends StatelessWidget {
  const _MatchBadge({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.12),
            blurRadius: 7,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Text(
        label,
        style: const TextStyle(
          fontFamily: AppTheme.poppinsFont,
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: AppTheme.darkText,
        ),
      ),
    );
  }
}

class _AttributeChip extends StatelessWidget {
  const _AttributeChip(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Text(
        label,
        style: const TextStyle(
          fontFamily: AppTheme.poppinsFont,
          fontSize: 9,
          color: Color(0xFF475569),
        ),
      ),
    );
  }
}

class _DirectoryEmptyState extends StatelessWidget {
  const _DirectoryEmptyState({
    required this.title,
    required this.message,
    required this.onRetry,
    required this.isError,
  });

  final String title;
  final String message;
  final VoidCallback onRetry;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const NomNomEmptyMascot(size: 108),
          const SizedBox(height: 14),
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontFamily: AppTheme.poppinsFont,
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: AppTheme.darkText,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontFamily: AppTheme.poppinsFont,
              fontSize: 13,
              color: AppTheme.mutedText,
            ),
          ),
          if (isError) ...[
            const SizedBox(height: 14),
            OutlinedButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('Try again'),
            ),
          ],
        ],
      ),
    );
  }
}
