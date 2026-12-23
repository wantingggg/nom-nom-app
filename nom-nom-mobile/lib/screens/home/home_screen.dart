import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:dropdown_button2/dropdown_button2.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import '../../config/google_maps_config.dart';
import '../../config/feature_flags.dart';
import '../../models/recommendation_request.dart';
import '../../models/recommendation_response.dart';
import '../../models/restaurant.dart';
import '../../models/restaurant_place_suggestion.dart';
import '../../models/restaurant_cuisine.dart';
import '../../widgets/keyboard_dismiss_area.dart';
import '../profile/profile_preferences_screen.dart';
import '../assistant/assistant_screen.dart';
import '../group_dining/group_dining_screen.dart';
import 'location_picker_screen.dart';
import '../../services/location_search_service.dart';
import '../../services/location_service.dart';
import '../../services/notification_banner_controller.dart';
import '../../services/recommendation_service.dart';
import '../../services/restaurant_marker_service.dart';
import '../../services/restaurant_service.dart';
import '../../services/user_location_marker_service.dart';
import '../../services/user_profile_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/persistent_navigation_shell.dart';
import '../../widgets/google_photo_attribution.dart';
import '../../widgets/nom_nom_mascot.dart';
import '../../widgets/halal_evidence_label.dart';
import '../../widgets/location_fallback_label.dart';
import '../directory/directory_screen.dart';
import '../directory/directory_shared_controller.dart';
import '../directory/directory_recommendation_adapter.dart';
import '../favourites/favourites_screen.dart';
import '../../utils/signed_out_redirect.dart';
import 'restaurant_details_screen.dart';
import 'home_origin.dart';
import 'home_search_coordinator.dart';
import 'home_preference_policy.dart';
import 'restaurant_search_matcher.dart';
import '../../widgets/notification_bell_button.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    this.locationService,
    this.profileService,
    this.restaurantService,
    this.searchLocations,
    this.banners,
  });

  /// Test seams; each defaults to the real service.
  final LocationService? locationService;
  final UserProfileService? profileService;
  final RestaurantService? restaurantService;
  final Future<List<LocationSearchResult>> Function(String query)?
  searchLocations;
  final NotificationBannerController? banners;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class GroupDiningMapAction extends StatelessWidget {
  const GroupDiningMapAction({super.key, this.destinationBuilder, this.onTap});
  final WidgetBuilder? destinationBuilder;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => _RoundActionButton(
    icon: Icons.people_alt_outlined,
    size: 44,
    iconSize: 18,
    cornerRadius: 16,
    backgroundColor: const Color(0xFFFFE5EC),
    iconColor: const Color(0xFFBE185D),
    borderColor: const Color(0xFFFBCFE8),
    onTap:
        onTap ??
        () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: destinationBuilder ?? (_) => const GroupDiningScreen(),
          ),
        ),
  );
}

/// The map header's location label: no background until pressed, brown on
/// hover, and an outline only for keyboard focus.
final _locationLabelColor = WidgetStateProperty.resolveWith<Color?>(
  (states) =>
      states.contains(WidgetState.hovered) ||
          states.contains(WidgetState.pressed) ||
          states.contains(WidgetState.focused)
      ? AppTheme.brown
      : AppTheme.mutedText,
);
final _locationLabelStyle = ButtonStyle(
  padding: const WidgetStatePropertyAll(EdgeInsets.zero),
  minimumSize: const WidgetStatePropertyAll(Size.zero),
  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  alignment: Alignment.centerLeft,
  textStyle: WidgetStatePropertyAll(
    AppTheme.splashDescription.copyWith(
      fontSize: 12,
      fontWeight: FontWeight.w500,
      letterSpacing: 0.3,
    ),
  ),
  foregroundColor: _locationLabelColor,
  iconColor: _locationLabelColor,
  overlayColor: WidgetStateProperty.resolveWith(
    (states) => states.contains(WidgetState.pressed)
        ? AppTheme.brown.withValues(alpha: 0.1)
        : Colors.transparent,
  ),
  shape: WidgetStatePropertyAll(
    RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
  ),
  side: WidgetStateProperty.resolveWith(
    (states) => states.contains(WidgetState.focused)
        ? const BorderSide(color: AppTheme.brown, width: 1.5)
        : BorderSide.none,
  ),
);

class _HomeScreenState extends State<HomeScreen> {
  bool _showMap = false;
  int _shellSession = 0;
  bool _profilePreferencesChanged = false;
  bool _profileLocationSaved = false;

  /// The saved location Home last used, to tell when Profile changes it.
  SavedHomeLocation? _savedLocation;
  final ValueNotifier<int?> _shellSelectionRequest = ValueNotifier(null);
  final ValueNotifier<int> _assistantRefresh = ValueNotifier(0);
  final ValueNotifier<int> _favouritesRefresh = ValueNotifier(0);
  final ValueNotifier<int> _directoryFavouritesRefresh = ValueNotifier(0);
  late final NotificationBannerController _banners =
      widget.banners ?? NotificationBannerController.instance;

  /// Whenever Bite Directory becomes active or the banner changes the count.
  late final Listenable _bellRefresh = Listenable.merge([
    _directoryFavouritesRefresh,
    _banners.countChanged,
  ]);
  static const double _textSearchMetroRadiusKm = 25;
  String _selectedFilter = 'All Bites';
  final TextEditingController _searchController = TextEditingController();
  GoogleMapController? _mapController;
  late final LocationService _locationService =
      widget.locationService ?? LocationService();
  late final UserProfileService _profileService =
      widget.profileService ?? UserProfileService();
  late final HomeOriginResolver _originResolver = HomeOriginResolver(
    requestPosition: () async {
      final position = await _locationService.requestCurrentPosition();
      return LatLng(position.latitude, position.longitude);
    },
    lookupLocality: (position) =>
        _locationService.getLocality(position.latitude, position.longitude),
  );
  HomeOrigin get _origin => _originResolver.origin;
  LatLng get _cameraTarget => _origin.target;
  String get _locationLabel => _origin.isResolving
      ? 'Finding your location…'
      : _origin.toRequestOrigin().label ?? _origin.areaName;
  late final RestaurantService _restaurantService =
      widget.restaurantService ?? RestaurantService();
  final RecommendationService _recommendationService = RecommendationService();
  final RestaurantMarkerService _markerService = RestaurantMarkerService();
  final UserLocationMarkerService _userLocationMarkerService =
      UserLocationMarkerService();
  final Set<String> _favouriteIds = {};
  final Set<String> _updatingFavouriteIds = {};
  List<Restaurant> _restaurants = const [];
  Map<String, BitmapDescriptor> _markerIcons = const {};
  LatLng? _currentLocation;
  BitmapDescriptor? _currentLocationIcon;
  LatLng? _pendingSearchTarget;
  CameraPosition? _lastVisibleCamera;
  Restaurant? _selectedRestaurant;
  bool _isLoadingRestaurants = false;
  bool _lastRestaurantSearchWasEmpty = false;
  String? _restaurantLoadError;
  LatLng? _lastRestaurantSearchCenter;
  bool _showSearchThisArea = false;
  bool _suppressNextCameraIdleSearch = false;
  Timer? _autocompleteDebounce;
  int _autocompleteRequestId = 0;
  List<RestaurantPlaceSuggestion> _placeSuggestions = const [];
  bool _isLoadingSuggestions = false;
  DateTime? _preservePreviewUntil;
  late final HomeAuthSessionGuard _authSession;
  late final DirectorySharedController _directoryController;
  StreamSubscription<User?>? _authSubscription;
  // Captured in didChangeDependencies so the sign-out redirect can tell
  // whether this Home has already been removed from navigation.
  Route<dynamic>? _ownRoute;
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? _homeErrorSnack;
  final HomeSearchCoordinator<List<Restaurant>> _searchCoordinator =
      HomeSearchCoordinator<List<Restaurant>>();
  bool _isRefineOpen = false;
  bool _isLoadingRefinePreferences = false;
  bool _hasLoadedRefinePreferences = false;
  String _cuisineId = 'all';
  List<String> _activeCuisineIds = const [];
  String _searchQuery = '';
  String _budgetOption = 'any';
  String _ratingOption = 'any';
  String _distanceOption = 'any';
  bool _strictHalal = false;
  bool _cuisineConstraintActive = false;
  bool _budgetConstraintActive = false;
  bool _ratingConstraintActive = false;
  bool _distanceConstraintActive = false;
  String _appliedBudgetOption = 'any';
  String _appliedRatingOption = 'any';
  String _appliedDistanceOption = 'any';
  bool _appliedHalal = false;
  bool _profileHalalRequired = false;
  bool _profilePreferencesKnown = false;
  List<String> _savedCuisineIds = const [];
  String _savedBudgetOption = 'any';
  String _savedDistanceOption = 'any';
  String get _savedCuisineOption => _savedCuisineIds.isEmpty
      ? 'all'
      : _savedCuisineIds.length == 1
      ? _savedCuisineIds.first
      : 'saved_cuisines';

  void _restoreFilterDisplay() {
    _cuisineId = _cuisineConstraintActive && _activeCuisineIds.isNotEmpty
        ? (_activeCuisineIds.length == 1
              ? _activeCuisineIds.first
              : 'active_cuisines')
        : _savedCuisineOption;
    _budgetOption = _budgetConstraintActive
        ? _appliedBudgetOption
        : _savedBudgetOption;
    _ratingOption = _ratingConstraintActive ? _appliedRatingOption : 'any';
    _distanceOption = _distanceConstraintActive
        ? _appliedDistanceOption
        : _savedDistanceOption;
    _strictHalal = _profileHalalRequired || _appliedHalal;
  }

  RecommendationResponse? _latestRecommendationResponse;

  static const _filters = [
    _HomeFilter('All Bites', '✨'),
    _HomeFilter('Halal Restaurants', '🛡️'),
    _HomeFilter('Local Food', '🇲🇾'),
    _HomeFilter('Japanese', '🍣'),
    _HomeFilter('Cafe & Dessert', '🍰'),
  ];

  static const _cuisineOptions = [
    _RefineOption('all', 'All Bites', '✨'),
    _RefineOption('local_food', 'Local Food', '🇲🇾'),
    _RefineOption('chinese', 'Chinese', '🥡'),
    _RefineOption('indian', 'Indian', '🍛'),
    _RefineOption('japanese', 'Japanese', '🍣'),
    _RefineOption('korean', 'Korean', '🍲'),
    _RefineOption('thai', 'Thai', '🍜'),
    _RefineOption('western', 'Western', '🍔'),
    _RefineOption('indonesian', 'Indonesian', '🍢'),
    _RefineOption('vietnamese', 'Vietnamese', '🍜'),
    _RefineOption('italian', 'Italian', '🍝'),
    _RefineOption('mexican', 'Mexican', '🌮'),
    _RefineOption('middle_eastern', 'Middle Eastern', '🧆'),
    _RefineOption('cafe_dessert', 'Cafe & Dessert', '🍰'),
  ];

  @override
  void initState() {
    super.initState();
    _authSession = HomeAuthSessionGuard(FirebaseAuth.instance.currentUser?.uid);
    _directoryController =
        DirectorySharedController(FirebaseAuth.instance.currentUser?.uid)
          ..search = _searchFromDirectory
          ..showHome = _returnToMap
          ..showDirectory = _returnToDirectory;
    _directoryController.refreshPreferences = () =>
        _refreshHomeAfterProfile(allowCovered: true);
    _authSubscription = FirebaseAuth.instance.authStateChanges().listen((user) {
      if (!_authSession.update(user?.uid)) return;
      _directoryController.updateSession(user?.uid);
      _searchCoordinator.invalidate();
      _autocompleteDebounce?.cancel();
      _autocompleteRequestId++;
      _homeErrorSnack?.close();
      _homeErrorSnack = null;
      if (!mounted) return;
      setState(() {
        if (user != null) _shellSession++;
        _profilePreferencesChanged = false;
        _profileLocationSaved = false;
        _savedLocation = null;
        _showMap = false;
        _profilePreferencesKnown = false;
        _hasLoadedRefinePreferences = false;
        _savedCuisineIds = const [];
        _savedBudgetOption = 'any';
        _savedDistanceOption = 'any';
        _profileHalalRequired = false;
        _activeCuisineIds = const [];
        _cuisineConstraintActive = false;
        _budgetConstraintActive = false;
        _ratingConstraintActive = false;
        _distanceConstraintActive = false;
        _appliedBudgetOption = 'any';
        _appliedRatingOption = 'any';
        _appliedDistanceOption = 'any';
        _appliedHalal = false;
        _selectedFilter = 'All Bites';
        _searchQuery = '';
        _searchController.clear();
        _originResolver.reset();
        _pendingSearchTarget = null;
        _lastVisibleCamera = null;
        _mapController = null;
        _currentLocation = null;
        _currentLocationIcon = null;
        _placeSuggestions = const [];
        _isLoadingSuggestions = false;
        _preservePreviewUntil = null;
        _lastRestaurantSearchCenter = null;
        _showSearchThisArea = false;
        _favouriteIds.clear();
        _updatingFavouriteIds.clear();
        _restoreFilterDisplay();
        _restaurants = const [];
        _markerIcons = const {};
        _latestRecommendationResponse = null;
        _selectedRestaurant = null;
        _restaurantLoadError = null;
        _isLoadingRestaurants = false;
        _isLoadingRefinePreferences = false;
        _lastRestaurantSearchWasEmpty = false;
      });
      if (user != null) {
        _returnToHome();
        unawaited(_initializeMapLocation());
        unawaited(_loadFavouriteIds());
      } else {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || FirebaseAuth.instance.currentUser != null) return;
          // Profile may already have redirected after Log Out or Delete
          // Account; then this Home's route is gone and nothing happens.
          SignedOutRedirect.go(
            () => Navigator.of(context, rootNavigator: true),
            from: _ownRoute,
          );
        });
      }
    });
    _initializeMapLocation();
    _loadFavouriteIds();
    _banners.attach(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _ownRoute = ModalRoute.of(context);
  }

  @override
  void dispose() {
    _banners.detach(this);
    _authSubscription?.cancel();
    _shellSelectionRequest.dispose();
    _assistantRefresh.dispose();
    _favouritesRefresh.dispose();
    _directoryFavouritesRefresh.dispose();
    _directoryController.dispose();
    _autocompleteDebounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _initializeMapLocation() async {
    final session = _authSession.capture(
      FirebaseAuth.instance.currentUser?.uid,
    );
    if (session == null) return;
    final outcome = await _originResolver.resolveSaved(() async {
      final generation = _originResolver.generation;
      final profile = await _profileService.getCurrentUserProfile();
      if (_isCurrentSession(session)) {
        _applyProfilePreferences(profile);
        if (generation == _originResolver.generation) {
          _savedLocation = savedHomeLocation(profile);
        }
      }
      return profile;
    });
    if (!_isCurrentSession(session) ||
        outcome == HomeLocationOutcome.superseded) {
      return;
    }

    final origin = _origin;
    setState(() {});
    if (origin.source == RecommendationOriginSource.gps) {
      unawaited(_showCurrentLocationMarker(origin.target, session));
    }
    _animateTo(origin.target);
    await _loadNearbyRestaurants(center: origin.target);
    if (origin.manualArea && _isCurrentSession(session)) {
      await _loadCurrentLocationMarkerIfAuthorized(session);
    }
  }

  bool _isCurrentSession(HomeAuthSessionToken session) =>
      mounted &&
      _authSession.isCurrent(session, FirebaseAuth.instance.currentUser?.uid);

  void _returnToHome() {
    if (!mounted) return;
    final homeRoute = ModalRoute.of(context);
    if (homeRoute != null) {
      Navigator.of(context).popUntil((route) => identical(route, homeRoute));
    }
  }

  void _returnToDirectory() {
    if (!mounted) return;
    _setShowMap(false);
    _returnToHome();
  }

  void _returnToMap() {
    if (!mounted) return;
    _setShowMap(true);
    _returnToHome();
  }

  void _showHomeError(String message) {
    _homeErrorSnack?.close();
    final controller = ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
    _homeErrorSnack = controller;
    controller.closed.then((_) {
      if (identical(_homeErrorSnack, controller)) _homeErrorSnack = null;
    });
  }

  void _applyProfilePreferences(Map<String, dynamic> profile) {
    if (!mounted) return;
    setState(() {
      final saved = HomeSavedPreferenceValues.fromProfile(
        profile,
        supportedCuisines: _cuisineOptions
            .map((option) => option.value)
            .where((id) => id != 'all')
            .toSet(),
      );
      _profileHalalRequired = saved.halalRequired;
      _savedCuisineIds = saved.cuisines;
      _savedBudgetOption = saved.budget;
      _savedDistanceOption = saved.distance;
      _restoreFilterDisplay();
      _profilePreferencesKnown = true;
      _hasLoadedRefinePreferences = true;
      _directoryController.setPreferences(
        FirebaseAuth.instance.currentUser?.uid,
        saved,
      );
    });
  }

  /// [locationSaved] means Location Settings was saved. When nothing else
  /// changed ([preferencesChanged] false) and the location is the same, the
  /// current results are kept and nothing is searched.
  Future<void> _refreshHomeAfterProfile({
    bool allowCovered = false,
    bool preferencesChanged = true,
    bool locationSaved = false,
  }) {
    final generation = _originResolver.generation;
    return runGuardedHomePreferenceRefresh(
      guard: _authSession,
      currentUid: () => FirebaseAuth.instance.currentUser?.uid,
      canApply: () =>
          mounted &&
          (allowCovered || ModalRoute.of(context)?.isCurrent == true),
      load: _profileService.getCurrentUserProfile,
      apply: (profile) async {
        _applyProfilePreferences(profile);
        var search = preferencesChanged;
        // A location chosen on Home while this was loading is newer.
        if (generation == _originResolver.generation) {
          final adopted = await _adoptSavedLocation(
            savedHomeLocation(profile),
            locationSaved: locationSaved,
          );
          if (adopted == null) return;
          search = search || adopted;
        }
        if (search) {
          await _loadNearbyRestaurants(
            center: _cameraTarget,
            focusExactMatch: false,
          );
        }
      },
      onError: (_) {
        // Tried again the next time Profile is left.
        if (locationSaved) _profileLocationSaved = true;
        setState(() => _profilePreferencesKnown = false);
        _showHomeError('Could not refresh your preferences. Please try again.');
      },
    );
  }

  /// Moves Home to the location saved in Profile if it changed. Returns
  /// whether a new search is needed, or null when something newer (another
  /// choice, an account change) has taken over.
  Future<bool?> _adoptSavedLocation(
    SavedHomeLocation saved, {
    required bool locationSaved,
  }) async {
    final previous = _savedLocation;
    _savedLocation = saved;
    final origin = _origin;
    final inArea = origin.source == RecommendationOriginSource.selectedArea;
    final changed = previous == null ? locationSaved : saved != previous;

    final area = saved.area;
    if (area != null) {
      final sameArea =
          origin.manualArea &&
          !origin.isSearchResult &&
          origin.areaName == area.name;
      if (inArea && sameArea) return false;
      // A position picked on the map is kept unless the saved area changed.
      if (!changed && !origin.isFallback && !(locationSaved && inArea)) {
        return false;
      }
      final sameSearch =
          inArea && !origin.isResolving && origin.target == area.location;
      setState(() => _originResolver.selectArea(area));
      if (sameSearch) return false;
      _showNewSearchArea();
      return true;
    }

    if (!saved.current || origin.source == RecommendationOriginSource.gps) {
      return false;
    }
    // Saving again retries a device location that was unavailable.
    if (!changed && !(locationSaved && inArea && !origin.isResolving)) {
      return false;
    }
    final session = _authSession.capture(
      FirebaseAuth.instance.currentUser?.uid,
    );
    if (session == null) return null;
    final outcome = await _originResolver.useCurrentLocation();
    if (!_isCurrentSession(session) ||
        outcome == HomeLocationOutcome.superseded) {
      return null;
    }
    if (outcome == HomeLocationOutcome.unavailable) {
      if (_origin.isResolving) {
        // This replaced the initial lookup, so finish that one.
        await _initializeMapLocation();
        return null;
      }
      _showHomeError(
        'Your current location isn’t available. Still searching around '
        '$_locationLabel.',
      );
      return false;
    }
    unawaited(_showCurrentLocationMarker(_origin.target, session));
    _showNewSearchArea();
    return true;
  }

  /// Removes the previous area's results, so they cannot reappear if the
  /// search for a newly chosen location fails.
  void _clearPreviousAreaResults() {
    setState(() {
      _dismissSuggestions();
      _restaurants = const [];
      _markerIcons = const {};
      _selectedRestaurant = null;
      _latestRecommendationResponse = null;
    });
    _directoryController.clearResults(FirebaseAuth.instance.currentUser?.uid);
  }

  /// Moves the map to the location saved in Profile.
  void _showNewSearchArea() {
    final camera = CameraPosition(target: _cameraTarget, zoom: 15.5);
    _clearPreviousAreaResults();
    setState(() {
      _pendingSearchTarget = null;
      _showSearchThisArea = false;
      _lastVisibleCamera = camera;
    });
    // Not animated: the map may be hidden behind another tab or the list.
    _mapController?.moveCamera(CameraUpdate.newCameraPosition(camera));
  }

  Future<void> _loadCurrentLocationMarkerIfAuthorized(
    HomeAuthSessionToken session,
  ) async {
    try {
      if (!await _locationService.hasCurrentLocationAccess()) return;
      final position = await _locationService.requestCurrentPosition();
      await _showCurrentLocationMarker(
        LatLng(position.latitude, position.longitude),
        session,
      );
    } catch (_) {}
  }

  Future<void> _showCurrentLocationMarker(
    LatLng location,
    HomeAuthSessionToken session,
  ) async {
    try {
      final markerIcon = await _userLocationMarkerService.create();
      if (!_isCurrentSession(session)) return;
      setState(() {
        _currentLocation = location;
        _currentLocationIcon = markerIcon;
      });
    } catch (_) {
      // The marker is optional; the location itself is still used.
    }
  }

  Future<void> _loadFavouriteIds() async {
    final session = _authSession.capture(
      FirebaseAuth.instance.currentUser?.uid,
    );
    if (session == null) return;
    try {
      final favourites = await _profileService.getFavouriteIds();
      if (!_isCurrentSession(session)) return;
      setState(() {
        _favouriteIds
          ..clear()
          ..addAll(favourites);
      });
    } catch (error) {
      debugPrint('Unable to load favourites on Home: $error');
    }
  }

  Future<void> _toggleFavourite(Restaurant restaurant) async {
    final session = _authSession.capture(
      FirebaseAuth.instance.currentUser?.uid,
    );
    if (session == null) return;
    if (_updatingFavouriteIds.contains(restaurant.id)) return;

    final wasFavourite = _favouriteIds.contains(restaurant.id);
    _preservePreviewUntil = DateTime.now().add(const Duration(seconds: 1));
    setState(() {
      _updatingFavouriteIds.add(restaurant.id);
      if (wasFavourite) {
        _favouriteIds.remove(restaurant.id);
      } else {
        _favouriteIds.add(restaurant.id);
      }
    });

    try {
      final service = _profileService;
      if (wasFavourite) {
        await service.removeFavouriteRestaurant(restaurant.id);
      } else {
        await service.saveFavouriteRestaurant(restaurant);
      }
    } catch (error) {
      if (!mounted || !_isCurrentSession(session)) return;
      setState(() {
        if (wasFavourite) {
          _favouriteIds.add(restaurant.id);
        } else {
          _favouriteIds.remove(restaurant.id);
        }
      });
      debugPrint('Unable to update favourite ${restaurant.id}: $error');
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Unable to update favourite. Please try again.'),
        ),
      );
    } finally {
      if (_isCurrentSession(session)) {
        setState(() => _updatingFavouriteIds.remove(restaurant.id));
      }
    }
  }

  /// The user asked for their current location (map button or picker).
  Future<void> _moveToCurrentLocation({bool clearResults = false}) async {
    final session = _authSession.capture(
      FirebaseAuth.instance.currentUser?.uid,
    );
    if (session == null) return;
    final outcome = await _originResolver.useCurrentLocation();
    if (!mounted ||
        !_isCurrentSession(session) ||
        outcome == HomeLocationOutcome.superseded) {
      return;
    }
    if (outcome == HomeLocationOutcome.unavailable) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Unable to use your current location. Check location permission.',
          ),
        ),
      );
      // This replaced the initial lookup, so finish that one.
      if (_origin.isResolving) await _initializeMapLocation();
      return;
    }

    final location = _origin.target;
    setState(() {});
    if (clearResults) _clearPreviousAreaResults();
    unawaited(_showCurrentLocationMarker(location, session));
    unawaited(
      _saveLocationChoice(
        session,
        () => _profileService.saveLocationPreferences(
          useCurrentLocation: true,
          currentLocation: GeoPoint(location.latitude, location.longitude),
        ),
        (current: true, area: null),
        'Unable to save your location setting.',
      ),
    );
    _animateTo(location);
    await _loadNearbyRestaurants(center: location);
  }

  /// Saved as soon as it is chosen, so choices are stored in the order they
  /// were made and never under a different account.
  Future<void> _saveLocationChoice(
    HomeAuthSessionToken session,
    Future<void> Function() save,
    SavedHomeLocation saved,
    String failureMessage,
  ) async {
    try {
      await save();
      if (_isCurrentSession(session)) _savedLocation = saved;
    } catch (_) {
      if (!mounted || !_isCurrentSession(session)) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(failureMessage)));
    }
  }

  void _animateTo(LatLng location) {
    _mapController?.animateCamera(CameraUpdate.newLatLngZoom(location, 15.5));
  }

  void _handleCameraMove(CameraPosition position) {
    _lastVisibleCamera = position;
    _pendingSearchTarget = position.target;
  }

  void _handleCameraIdle() {
    if (_suppressNextCameraIdleSearch) {
      _suppressNextCameraIdleSearch = false;
      _pendingSearchTarget = null;
      if (_showSearchThisArea && mounted) {
        setState(() => _showSearchThisArea = false);
      }
      return;
    }
    final target = _pendingSearchTarget;
    if (target == null || !mounted) return;

    final distanceMoved = Geolocator.distanceBetween(
      _cameraTarget.latitude,
      _cameraTarget.longitude,
      target.latitude,
      target.longitude,
    );
    final shouldShow = distanceMoved >= 150;

    if (shouldShow != _showSearchThisArea) {
      setState(() => _showSearchThisArea = shouldShow);
    }
  }

  void _handleMapTap() {
    dismissKeyboard();
    if (_isLoadingSuggestions || _placeSuggestions.isNotEmpty) {
      setState(_dismissSuggestions);
    }
    final preserveUntil = _preservePreviewUntil;
    if (preserveUntil != null && DateTime.now().isBefore(preserveUntil)) {
      return;
    }

    if (_selectedRestaurant != null) {
      setState(() => _selectedRestaurant = null);
    }
  }

  Future<void> _searchThisArea() async {
    final target = _pendingSearchTarget;
    if (target == null) return;

    setState(() {
      _originResolver.selectMapPosition(target);
      _pendingSearchTarget = null;
      _showSearchThisArea = false;
      _selectedRestaurant = null;
    });
    await _loadNearbyRestaurants(center: target);
  }

  Future<void> _openLocationPicker() async {
    final session = _authSession.capture(
      FirebaseAuth.instance.currentUser?.uid,
    );
    if (session == null) return;
    final selection = await Navigator.of(context).push<LocationPickerSelection>(
      MaterialPageRoute(
        builder: (_) => LocationPickerScreen(
          selectedArea: _origin.isSearchResult ? '' : _origin.areaName,
          searchLocations:
              widget.searchLocations ??
              (query) => LocationSearchService().search(query),
          useCurrentLocation: !_origin.manualArea && !_origin.isFallback,
          currentSearchArea: switch (_origin) {
            HomeOrigin(isResolving: true) => null,
            HomeOrigin(source: RecommendationOriginSource.mapPosition) =>
              'a selected map position',
            HomeOrigin(areaName: 'Current location') => 'your current location',
            HomeOrigin(:final areaName) => areaName,
          },
        ),
      ),
    );

    if (!_isCurrentSession(session) || selection == null) return;
    setState(_dismissSuggestions);

    if (selection.useCurrentLocation) {
      await _moveToCurrentLocation(
        clearResults: _origin.source != RecommendationOriginSource.gps,
      );
      return;
    }

    final area = selection.area;
    if (area == null) return;

    final newArea = _cameraTarget != area.location;
    setState(
      () => selection.isSearchResult
          ? _originResolver.selectSearchResult(area)
          : _originResolver.selectArea(area),
    );
    if (newArea) _clearPreviousAreaResults();
    // A searched place lasts for this session; the saved location stays.
    if (!selection.isSearchResult) {
      unawaited(
        _saveLocationChoice(
          session,
          () => _profileService.saveSelectedArea(area.name),
          (current: false, area: area),
          'Unable to save the selected area.',
        ),
      );
    }
    _animateTo(area.location);
    await _loadNearbyRestaurants(center: area.location);
  }

  Future<void> _toggleRefineFilter() async {
    if (_isRefineOpen) {
      setState(() => _isRefineOpen = false);
      return;
    }

    setState(() {
      _restoreFilterDisplay();
      _isRefineOpen = true;
    });

    if (_hasLoadedRefinePreferences) return;

    final session = _authSession.capture(
      FirebaseAuth.instance.currentUser?.uid,
    );
    if (session == null) return;
    setState(() => _isLoadingRefinePreferences = true);

    try {
      final profile = await UserProfileService().getCurrentUserProfile();
      if (!_isCurrentSession(session)) return;
      _applyProfilePreferences(profile);
    } catch (_) {
      // Filters remain usable with their neutral defaults offline.
    } finally {
      if (_isCurrentSession(session)) {
        setState(() => _isLoadingRefinePreferences = false);
      }
    }
  }

  void _resetRefineFilters() {
    setState(() {
      _cuisineId = 'all';
      _activeCuisineIds = const [];
      _budgetOption = 'any';
      _ratingOption = 'any';
      _distanceOption = 'any';
      _strictHalal = false;
      _cuisineConstraintActive = false;
      _budgetConstraintActive = false;
      _ratingConstraintActive = false;
      _distanceConstraintActive = false;
      _appliedBudgetOption = 'any';
      _appliedRatingOption = 'any';
      _appliedDistanceOption = 'any';
      _appliedHalal = false;
      _selectedFilter = 'All Bites';
      _restoreFilterDisplay();
    });
    _refreshHomeAfterProfile();
  }

  Future<void> _applyRefineFilters() async {
    final matchingHomeFilter = _filters.where(
      (filter) => _cuisineOptions.any(
        (option) => option.value == _cuisineId && option.label == filter.label,
      ),
    );

    final searchCenter = _cameraTarget;
    setState(() {
      final selected = HomeExplicitFilters.fromDisplayed(
        cuisineOption: _cuisineId,
        savedCuisines: _savedCuisineIds,
        activeCuisines: _activeCuisineIds,
        budgetMyr: _optionAmount(_budgetOption),
        maximumDistanceKm: _optionAmount(_distanceOption),
        minimumRating: double.tryParse(_ratingOption),
        halalRequired: _strictHalal,
      );
      _activeCuisineIds = selected.cuisineIds;
      _cuisineConstraintActive = _activeCuisineIds.isNotEmpty;
      _selectedFilter =
          _cuisineConstraintActive && matchingHomeFilter.isNotEmpty
          ? matchingHomeFilter.first.label
          : (_cuisineConstraintActive ? '' : 'All Bites');
      _appliedBudgetOption = _budgetOption;
      _budgetConstraintActive = selected.budgetMyr != null;
      _appliedRatingOption = _ratingOption;
      _ratingConstraintActive = selected.minimumRating != null;
      _appliedDistanceOption = _distanceOption;
      _distanceConstraintActive = selected.maximumDistanceKm != null;
      _appliedHalal = selected.halalRequired;
      _isRefineOpen = false;
    });

    await _loadNearbyRestaurants(center: searchCenter, focusExactMatch: false);
  }

  Future<void> _submitSearch(String value) async {
    final query = value.trim();
    _autocompleteDebounce?.cancel();
    _autocompleteRequestId++;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _searchQuery = query;
      _placeSuggestions = const [];
      _isLoadingSuggestions = false;
    });
    await _loadNearbyRestaurants();
  }

  void _onSearchChanged(String value) {
    _autocompleteDebounce?.cancel();
    final query = value.trim();
    setState(() {
      _isRefineOpen = false;
      if (query.length < 2) {
        _placeSuggestions = const [];
        _isLoadingSuggestions = false;
      } else {
        _isLoadingSuggestions = true;
      }
    });
    if (query.length < 2) return;
    final requestId = ++_autocompleteRequestId;
    _autocompleteDebounce = Timer(
      const Duration(milliseconds: 350),
      () => _loadRestaurantSuggestions(query, requestId),
    );
  }

  Future<void> _loadRestaurantSuggestions(String query, int requestId) async {
    try {
      final suggestions = await _restaurantService.autocompleteRestaurants(
        query,
      );
      if (!mounted || requestId != _autocompleteRequestId) return;
      setState(() {
        _placeSuggestions = suggestions;
        _isLoadingSuggestions = false;
      });
    } catch (_) {
      if (!mounted || requestId != _autocompleteRequestId) return;
      setState(() {
        _placeSuggestions = const [];
        _isLoadingSuggestions = false;
      });
    }
  }

  Future<void> _selectRestaurantSuggestion(
    RestaurantPlaceSuggestion suggestion,
  ) async {
    _autocompleteDebounce?.cancel();
    _autocompleteRequestId++;
    FocusManager.instance.primaryFocus?.unfocus();
    final searchText = suggestion.mainText;
    setState(() {
      _searchController.text = searchText;
      _searchController.selection = TextSelection.collapsed(
        offset: searchText.length,
      );
      _searchQuery = searchText;
      _placeSuggestions = const [];
      _isLoadingSuggestions = false;
      _isLoadingRestaurants = true;
      _latestRecommendationResponse = null;
    });
    try {
      final details = await _restaurantService.getDetails(suggestion.placeId);
      final restaurant = validateSelectedRestaurant(
        suggestion,
        details.restaurant,
      );
      if (restaurant == null) {
        if (!mounted) return;
        setState(() => _isLoadingRestaurants = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Please select a supported restaurant or cafe.'),
          ),
        );
        return;
      }
      final markerIcons = await _createMarkerIcons([restaurant]);
      if (!mounted) return;
      setState(() {
        _restaurants = [restaurant];
        _markerIcons = markerIcons;
        _selectedRestaurant = restaurant;
        _isLoadingRestaurants = false;
      });
      _focusRestaurant(restaurant);
    } on RestaurantServiceException catch (error) {
      if (!mounted) return;
      setState(() => _isLoadingRestaurants = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error.message)));
    }
  }

  Future<void> _clearSearch() async {
    final hadSubmittedSearch = _searchQuery.isNotEmpty;
    setState(() {
      _searchController.clear();
      _dismissSuggestions();
      _searchQuery = '';
    });
    // Clearing text that was never submitted needs no new search.
    if (!hadSubmittedSearch) return;
    await _loadNearbyRestaurants();
  }

  /// Hides the search suggestions and ignores any autocomplete reply still
  /// pending, so they cannot reappear. Call inside setState; the text stays.
  void _dismissSuggestions() {
    _autocompleteDebounce?.cancel();
    _autocompleteRequestId++;
    _placeSuggestions = const [];
    _isLoadingSuggestions = false;
  }

  void _setShowMap(bool showMap) {
    setState(() {
      _dismissSuggestions();
      _showMap = showMap;
    });
  }

  void _selectQuickFilter(_HomeFilter filter) {
    const cuisineByLabel = {
      'Local Food': 'local_food',
      'Japanese': 'japanese',
      'Cafe & Dessert': 'cafe_dessert',
    };
    final cuisineId = cuisineByLabel[filter.label];

    setState(() {
      _selectedFilter = filter.label;
      if (filter.label == 'All Bites') {
        _cuisineId = 'all';
        _activeCuisineIds = const [];
        _budgetOption = 'any';
        _ratingOption = 'any';
        _distanceOption = 'any';
        _strictHalal = false;
        _cuisineConstraintActive = false;
        _budgetConstraintActive = false;
        _ratingConstraintActive = false;
        _distanceConstraintActive = false;
        _appliedBudgetOption = 'any';
        _appliedRatingOption = 'any';
        _appliedDistanceOption = 'any';
        _appliedHalal = false;
      } else {
        if (filter.label == 'Halal Restaurants') {
          _strictHalal = true;
          _appliedHalal = true;
        }
        if (cuisineId != null) {
          _activeCuisineIds = [cuisineId];
          _cuisineId = cuisineId;
          _cuisineConstraintActive = true;
        }
      }
    });
    _loadNearbyRestaurants();
  }

  Future<void> _loadNearbyRestaurants({
    LatLng? center,
    bool focusExactMatch = true,
  }) async {
    final session = _authSession.capture(
      FirebaseAuth.instance.currentUser?.uid,
    );
    if (session == null) return;
    if (_origin.isResolving) {
      // The initial search runs once the location is known and includes
      // whatever filters or text were entered meanwhile.
      if (mounted) setState(() => _isLoadingRestaurants = true);
      return;
    }
    final uid = FirebaseAuth.instance.currentUser?.uid;
    final sharedToken = _directoryController.begin(
      uid,
      _currentExplicitFilters,
    );
    if (sharedToken == null) return;
    final requestId = _searchCoordinator.begin();
    final searchCenter = center ?? _cameraTarget;
    final capturedRequest = _recommendationRequest();
    final searchOrigin = capturedRequest.origin;
    final distanceKm = _optionAmount(_appliedDistanceOption)?.toDouble() ?? 5;

    if (mounted) {
      setState(() {
        _isLoadingRestaurants = true;
        if (_pendingSearchTarget == null) _showSearchThisArea = false;
        _selectedRestaurant = null;
        _restaurantLoadError = null;
        _lastRestaurantSearchWasEmpty = false;
        _lastRestaurantSearchCenter = searchCenter;
      });
    }

    try {
      RecommendationResponse? recommendationResponse;
      RecommendationRequest? recommendationRequest;
      final List<Restaurant> restaurants;
      if (FeatureFlags.recommendationPipelineV1) {
        recommendationRequest = capturedRequest;
        recommendationResponse = await _recommendationService.recommend(
          recommendationRequest,
        );
        restaurants =
            DirectoryRecommendationAdapter.orderedItems(recommendationResponse)
                .map(DirectoryRecommendationAdapter.restaurant)
                .toList(growable: false);
      } else {
        if (!_profilePreferencesKnown) {
          throw RestaurantServiceException(
            'Unable to load saved preferences. Please try again.',
          );
        }
        final legacyRadiusKm =
            _searchQuery.isNotEmpty && !_distanceConstraintActive
            ? _textSearchMetroRadiusKm
            : distanceKm;
        restaurants = await _restaurantService.findNearby(
          latitude: searchCenter.latitude,
          longitude: searchCenter.longitude,
          radiusMeters: legacyRadiusKm * 1000,
          query: _searchQuery,
          cuisineIds: _activeCuisineIds,
          minimumRating: double.tryParse(_appliedRatingOption),
          maxBudget: _optionAmount(_appliedBudgetOption)?.toDouble(),
          strictHalal: _currentExplicitFilters.effectiveLegacyHalal(
            _profileHalalRequired,
          ),
        );
      }
      final markerIcons = await _createMarkerIcons(restaurants);
      final exactMatch = findExactRestaurantNameMatch(
        restaurants,
        _searchQuery,
      );

      if (!mounted ||
          !_isCurrentSession(session) ||
          !_searchCoordinator.completeSuccess(
            requestId,
            restaurants,
            isEmpty: restaurants.isEmpty,
          )) {
        return;
      }

      setState(() {
        _restaurants = restaurants;
        _latestRecommendationResponse = recommendationResponse;
        _markerIcons = markerIcons;
        _selectedRestaurant = exactMatch;
        _isLoadingRestaurants = false;
        _lastRestaurantSearchWasEmpty = restaurants.isEmpty;
        _restaurantLoadError = null;
      });
      _directoryController.complete(
        uid: uid,
        token: sharedToken,
        origin: searchOrigin,
        sourceRequest: recommendationRequest ?? capturedRequest,
        sourceResponse: recommendationResponse,
        results: restaurants,
      );
      if (exactMatch != null && focusExactMatch) _focusRestaurant(exactMatch);
      if (recommendationResponse?.retrievalWarnings.contains(
            'halal_verification_unavailable',
          ) ==
          true) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text(halalVerificationUnavailableMessage)),
        );
      }
    } on RestaurantServiceException catch (error) {
      if (!_isCurrentSession(session) ||
          !_searchCoordinator.completeFailure(requestId)) {
        return;
      }

      setState(() {
        _isLoadingRestaurants = false;
        _lastRestaurantSearchWasEmpty = false;
        _restaurantLoadError = error.message;
      });
      _showHomeError(error.message);
      _directoryController.fail(uid, sharedToken, error.message);
    } on RecommendationServiceException catch (error) {
      if (!_isCurrentSession(session) ||
          !_searchCoordinator.completeFailure(requestId)) {
        return;
      }
      setState(() {
        _isLoadingRestaurants = false;
        _lastRestaurantSearchWasEmpty = false;
        _restaurantLoadError = error.message;
      });
      _showHomeError(error.message);
      _directoryController.fail(uid, sharedToken, error.message);
    } catch (_) {
      if (!_isCurrentSession(session) ||
          !_searchCoordinator.completeFailure(requestId)) {
        return;
      }
      const message = 'Could not load restaurants. Please try again.';
      setState(() {
        _isLoadingRestaurants = false;
        _lastRestaurantSearchWasEmpty = false;
        _restaurantLoadError = message;
      });
      _directoryController.fail(uid, sharedToken, message);
      _showHomeError(message);
    }
  }

  Future<void> _searchFromDirectory(
    HomeExplicitFilters filters,
    String query,
  ) async {
    if (!mounted || FirebaseAuth.instance.currentUser == null) return;
    String option(String prefix, num? amount) =>
        amount == null ? 'any' : '$prefix:$amount';
    setState(() {
      _activeCuisineIds = List.unmodifiable(filters.cuisineIds);
      _cuisineConstraintActive = filters.cuisineIds.isNotEmpty;
      _cuisineId = filters.cuisineIds.length > 1
          ? 'active_cuisines'
          : filters.cuisineIds.isEmpty
          ? 'all'
          : filters.cuisineIds.first;
      final selectedLabels = _cuisineOptions
          .where((option) => filters.cuisineIds.contains(option.value))
          .map((option) => option.label)
          .toList();
      _selectedFilter =
          selectedLabels.length == 1 &&
              _filters.any((item) => item.label == selectedLabels.single)
          ? selectedLabels.single
          : filters.cuisineIds.isNotEmpty
          ? ''
          : filters.halalRequired
          ? 'Halal Restaurants'
          : 'All Bites';
      _appliedBudgetOption = option('budget', filters.budgetMyr);
      _budgetConstraintActive = filters.budgetMyr != null;
      _appliedDistanceOption = option('distance', filters.maximumDistanceKm);
      _distanceConstraintActive = filters.maximumDistanceKm != null;
      _appliedRatingOption = filters.minimumRating?.toString() ?? 'any';
      _ratingConstraintActive = filters.minimumRating != null;
      _appliedHalal = filters.halalRequired;
      _searchQuery = query.trim();
      _searchController.text = _searchQuery;
      _restoreFilterDisplay();
    });
    await _loadNearbyRestaurants(center: _cameraTarget, focusExactMatch: false);
  }

  Future<void> _retryRestaurantSearch() async {
    await _loadNearbyRestaurants(
      center: _lastRestaurantSearchCenter ?? _cameraTarget,
    );
  }

  void _focusRestaurant(Restaurant restaurant) {
    final controller = _mapController;
    if (controller == null) return;
    _suppressNextCameraIdleSearch = true;
    _pendingSearchTarget = null;
    controller.animateCamera(
      CameraUpdate.newLatLngZoom(
        LatLng(restaurant.latitude, restaurant.longitude),
        17,
      ),
    );
  }

  HomeExplicitFilters get _currentExplicitFilters => HomeExplicitFilters(
    cuisineIds: _cuisineConstraintActive ? _activeCuisineIds : const [],
    budgetMyr: _budgetConstraintActive
        ? _optionAmount(_appliedBudgetOption)?.toDouble()
        : null,
    maximumDistanceKm: _distanceConstraintActive
        ? _optionAmount(_appliedDistanceOption)?.toDouble()
        : null,
    minimumRating: _ratingConstraintActive
        ? double.tryParse(_appliedRatingOption)
        : null,
    halalRequired: _appliedHalal,
  );

  RecommendationRequest _recommendationRequest() => _currentExplicitFilters
      .request(origin: _origin.toRequestOrigin(), searchQuery: _searchQuery);

  Set<Marker> get _restaurantMarkers {
    return _restaurants.map((restaurant) {
      final isSelected = restaurant.id == _selectedRestaurant?.id;
      final iconKey = _markerIconKey(restaurant.id, isSelected);

      return Marker(
        markerId: MarkerId(restaurant.id),
        position: LatLng(restaurant.latitude, restaurant.longitude),
        icon:
            _markerIcons[iconKey] ??
            BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueOrange),
        anchor: const Offset(0.5, 1),
        consumeTapEvents: true,
        zIndexInt: isSelected ? 10 : 1,
        onTap: () {
          dismissKeyboard();
          setState(() {
            _dismissSuggestions();
            _selectedRestaurant = restaurant;
          });
        },
      );
    }).toSet();
  }

  Set<Marker> get _mapMarkers {
    final markers = <Marker>{..._restaurantMarkers};
    final location = _currentLocation;
    final icon = _currentLocationIcon;

    if (location != null && icon != null) {
      markers.add(
        Marker(
          markerId: const MarkerId('current-user-location'),
          position: location,
          icon: icon,
          anchor: const Offset(0.5, 1),
          consumeTapEvents: true,
          zIndexInt: 20,
        ),
      );
    }

    return markers;
  }

  Future<Map<String, BitmapDescriptor>> _createMarkerIcons(
    List<Restaurant> restaurants,
  ) async {
    final icons = <String, BitmapDescriptor>{};

    for (final restaurant in restaurants) {
      final cuisine = RestaurantCuisineClassifier.classify(restaurant);

      try {
        icons[_markerIconKey(restaurant.id, false)] = await _markerService
            .create(
              emoji: cuisine.emoji,
              rating: restaurant.rating,
              selected: false,
            );
        icons[_markerIconKey(restaurant.id, true)] = await _markerService
            .create(
              emoji: cuisine.emoji,
              rating: restaurant.rating,
              selected: true,
            );
      } catch (_) {
        // A default orange marker remains available if bitmap creation fails.
      }
    }

    return icons;
  }

  String _markerIconKey(String restaurantId, bool selected) {
    return '$restaurantId:${selected ? 'selected' : 'normal'}';
  }

  double _distanceFromSearchCenter(Restaurant restaurant) {
    return Geolocator.distanceBetween(
          _cameraTarget.latitude,
          _cameraTarget.longitude,
          restaurant.latitude,
          restaurant.longitude,
        ) /
        1000;
  }

  List<_RefineOption> get _budgetOptions {
    const commonAmounts = <double>[10, 15, 25, 40, 60, 100];
    final selectedAmount = _optionAmount(_budgetOption);
    final amounts = <double>{...commonAmounts, ?selectedAmount}.toList()
      ..sort();

    return [
      const _RefineOption('any', 'Any Price', '💵'),
      ...amounts.map(
        (amount) => _RefineOption(
          'budget:$amount',
          'Up to RM ${_formatAmount(amount)}',
          '💵',
        ),
      ),
    ];
  }

  List<_RefineOption> get _distanceOptions {
    const commonDistances = <double>[1, 3, 5, 10, 15];
    final selectedDistance = _optionAmount(_distanceOption);
    final distances = <double>{...commonDistances, ?selectedDistance}.toList()
      ..sort();

    return [
      const _RefineOption('any', 'Any Distance', '📍'),
      ...distances.map(
        (distance) => _RefineOption(
          'distance:$distance',
          'Within ${_formatAmount(distance)} km',
          '📍',
        ),
      ),
    ];
  }

  String _formatAmount(double value) => value == value.roundToDouble()
      ? value.toInt().toString()
      : value.toString();

  double? _optionAmount(String option) {
    final parts = option.split(':');
    return parts.length == 2 ? double.tryParse(parts.last) : null;
  }

  @override
  Widget build(BuildContext context) {
    final topInset = MediaQuery.paddingOf(context).top;

    return PersistentNavigationShell(
      selectionRequest: _shellSelectionRequest,
      key: ValueKey(_shellSession),
      onDestinationChanged: (previous, next) {
        if (next == 2) _assistantRefresh.value++;
        if (next == 3) _favouritesRefresh.value++;
        if (next == 0) {
          _directoryFavouritesRefresh.value++;
          unawaited(_loadFavouriteIds());
        }
        if (previous == 4 &&
            (_profilePreferencesChanged || _profileLocationSaved)) {
          final preferencesChanged = _profilePreferencesChanged;
          final locationSaved = _profileLocationSaved;
          _profilePreferencesChanged = false;
          _profileLocationSaved = false;
          unawaited(
            _refreshHomeAfterProfile(
              allowCovered: locationSaved,
              preferencesChanged: preferencesChanged,
              locationSaved: locationSaved,
            ),
          );
        }
      },
      groupBuilder: (_) => const GroupDiningScreen(embedded: true),
      assistantBuilder: (_) => AssistantScreen(
        embedded: true,
        sharedDirectory: _directoryController,
        onOpenGroup: () => _shellSelectionRequest.value = 1,
        refreshSignal: _assistantRefresh,
      ),
      favouritesBuilder: (_) => FavouritesScreen(
        embedded: true,
        refreshSignal: _favouritesRefresh,
        sharedDirectory: _directoryController,
      ),
      profileBuilder: (_) => ProfilePreferencesScreen(
        embedded: true,
        sharedDirectory: _directoryController,
        onPreferencesChanged: () => _profilePreferencesChanged = true,
        onLocationSaved: () => _profileLocationSaved = true,
      ),
      directory: DirectoryViewStack(
        showingMap: _showMap,
        list: DirectoryScreen(
          sharedController: _directoryController,
          embedded: true,
          refreshFavourites: _directoryFavouritesRefresh,
          notificationBell: NotificationBellButton(refreshSignal: _bellRefresh),
          onShowMap: () => _setShowMap(true),
          currentLocationLabel: _locationLabel,
          usingFallbackLocation: _origin.isFallback,
          onChooseLocation: _openLocationPicker,
        ),
        map: Stack(
          children: [
            Positioned.fill(
              child: GoogleMap(
                mapId: GoogleMapsConfig.activeMapId,
                initialCameraPosition: selectHomeMapCamera(
                  lastVisibleCamera: _lastVisibleCamera,
                  initialCamera: CameraPosition(
                    target: _cameraTarget,
                    zoom: 14.5,
                  ),
                ),
                onMapCreated: (controller) {
                  _mapController = controller;
                  final lastCamera = _lastVisibleCamera;
                  if (lastCamera != null) {
                    controller.moveCamera(
                      CameraUpdate.newCameraPosition(lastCamera),
                    );
                  } else {
                    _animateTo(_cameraTarget);
                  }
                },
                onTap: (_) => _handleMapTap(),
                onCameraMove: _handleCameraMove,
                onCameraIdle: _handleCameraIdle,
                myLocationEnabled: false,
                myLocationButtonEnabled: false,
                zoomControlsEnabled: false,
                webCameraControlEnabled: false,
                mapToolbarEnabled: false,
                markers: _mapMarkers,
              ),
            ),

            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: KeyboardDismissArea(
                child: Container(
                  height: topInset + 90,
                  padding: EdgeInsets.fromLTRB(16, topInset, 76, 0),
                  color: AppTheme.background,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Row(
                        children: [
                          const NomNomProfileMascot(size: 40),
                          Flexible(
                            child: Text(
                              'Bite Directory',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTheme.brandName.copyWith(fontSize: 20),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Padding(
                        padding: const EdgeInsets.only(left: 12),
                        child: _origin.isFallback
                            ? LocationFallbackLabel(
                                singleLine: true,
                                pin: const Icon(
                                  Icons.location_on_rounded,
                                  color: Color(0xFFE53935),
                                  size: 18,
                                ),
                                onChooseArea: _openLocationPicker,
                              )
                            : TextButton.icon(
                                style: _locationLabelStyle,
                                onPressed: _openLocationPicker,
                                icon: const Icon(
                                  Icons.location_on_rounded,
                                  color: Color(0xFFE53935),
                                  size: 18,
                                ),
                                label: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Flexible(
                                      child: Text(
                                        _locationLabel,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    const SizedBox(width: 2),
                                    const Icon(
                                      Icons.keyboard_arrow_down_rounded,
                                      size: 16,
                                    ),
                                  ],
                                ),
                              ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Positioned(
              top: topInset + 18,
              right: 20,
              child: DirectoryViewSwitch(
                showingMap: true,
                onPressed: () => _setShowMap(false),
              ),
            ),

            Positioned(
              top: topInset + 102,
              left: 16,
              right: 16,
              child: Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 44,
                      child: TextField(
                        controller: _searchController,
                        textInputAction: TextInputAction.search,
                        onChanged: _onSearchChanged,
                        onSubmitted: _submitSearch,
                        textAlignVertical: TextAlignVertical.center,
                        style: const TextStyle(
                          fontFamily: AppTheme.poppinsFont,
                          fontSize: 12,
                          color: AppTheme.darkText,
                        ),
                        decoration: InputDecoration(
                          hintText: 'What are you craving?',
                          hintStyle: const TextStyle(
                            fontFamily: AppTheme.poppinsFont,
                            fontSize: 14,
                            color: Color(0xFF8FA4C5),
                          ),
                          isDense: true,
                          filled: true,
                          fillColor: Colors.white,
                          contentPadding: const EdgeInsets.only(right: 14),
                          prefixIcon: const Padding(
                            padding: EdgeInsets.only(left: 14, right: 0),
                            child: Icon(
                              Icons.search_rounded,
                              size: 18,
                              color: AppTheme.brown,
                            ),
                          ),
                          prefixIconConstraints: const BoxConstraints(
                            minWidth: 38,
                            minHeight: 44,
                          ),
                          suffixIcon: _searchController.text.isEmpty
                              ? null
                              : IconButton(
                                  onPressed: _clearSearch,
                                  icon: const Icon(
                                    Icons.close_rounded,
                                    size: 18,
                                    color: AppTheme.mutedText,
                                  ),
                                ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(16),
                            borderSide: const BorderSide(
                              color: Color(0xFFF4D998),
                            ),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(16),
                            borderSide: const BorderSide(
                              color: AppTheme.brown,
                              width: 1.5,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  DirectoryFilterButton(
                    open: _isRefineOpen,
                    onPressed: _toggleRefineFilter,
                  ),
                ],
              ),
            ),

            if (!_isRefineOpen)
              Positioned(
                top: topInset + 154,
                left: 16,
                right: 0,
                child: SizedBox(
                  height: 44,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.only(right: 16),
                    itemCount: _filters.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 6),
                    itemBuilder: (context, index) {
                      final filter = _filters[index];
                      final isSelected = filter.label == _selectedFilter;

                      return ChoiceChip(
                        selected: isSelected,
                        showCheckmark: false,
                        onSelected: (_) {
                          _selectQuickFilter(filter);
                        },
                        label: Text('${filter.emoji} ${filter.label}'),
                        labelStyle: TextStyle(
                          fontFamily: AppTheme.poppinsFont,
                          fontSize: 12,
                          letterSpacing: 0.3,
                          color: isSelected ? Colors.white : AppTheme.mutedText,
                        ),
                        labelPadding: const EdgeInsets.symmetric(horizontal: 0),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 4,
                        ),
                        backgroundColor: Colors.white,
                        selectedColor: AppTheme.brown,
                        surfaceTintColor: Colors.transparent,
                        side: BorderSide(
                          color: isSelected
                              ? AppTheme.brown
                              : const Color(0xFFE2E8F0),
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(22),
                        ),
                        chipAnimationStyle: ChipAnimationStyle(
                          selectAnimation: AnimationStyle(
                            duration: Duration.zero,
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),

            if (_showSearchThisArea && !_isRefineOpen)
              Positioned(
                top: topInset + 198,
                left: 0,
                right: 0,
                child: Center(
                  child: Material(
                    color: Colors.white,
                    elevation: 4,
                    shadowColor: Colors.black26,
                    borderRadius: BorderRadius.circular(22),
                    child: InkWell(
                      onTap: _searchThisArea,
                      borderRadius: BorderRadius.circular(22),
                      child: const Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 10,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.restaurant_rounded,
                              size: 17,
                              color: AppTheme.brown,
                            ),
                            SizedBox(width: 7),
                            Text(
                              'Search this area',
                              style: TextStyle(
                                fontFamily: AppTheme.poppinsFont,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.darkText,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),

            if (_isLoadingSuggestions || _placeSuggestions.isNotEmpty)
              Positioned(
                top: topInset + 150,
                left: 16,
                right: 68,
                child: _RestaurantSearchSuggestions(
                  suggestions: _placeSuggestions,
                  isLoading: _isLoadingSuggestions,
                  onSelected: _selectRestaurantSuggestion,
                ),
              ),

            if (_isRefineOpen)
              Positioned(
                top: topInset + 154,
                left: 16,
                right: 16,
                child: _RefineBitesPanel(
                  isLoading: _isLoadingRefinePreferences,
                  hasActiveFilters:
                      _cuisineConstraintActive ||
                      _budgetConstraintActive ||
                      _ratingConstraintActive ||
                      _distanceConstraintActive ||
                      _appliedHalal,
                  savedCuisineSummary: _savedCuisineIds.length > 1
                      ? _savedCuisineIds
                            .map(
                              (id) => _cuisineOptions
                                  .firstWhere((option) => option.value == id)
                                  .label,
                            )
                            .join(', ')
                      : null,
                  cuisineId: _cuisineId,
                  budgetOption: _budgetOption,
                  ratingOption: _ratingOption,
                  distanceOption: _distanceOption,
                  strictHalal: _strictHalal,
                  cuisineOptions: [
                    ..._cuisineOptions,
                    if (_activeCuisineIds.length > 1)
                      _RefineOption(
                        'active_cuisines',
                        _activeCuisineIds
                            .map(
                              (id) => _cuisineOptions
                                  .firstWhere((option) => option.value == id)
                                  .label,
                            )
                            .join(', '),
                        '🍽️',
                      ),
                    if (_savedCuisineIds.length > 1)
                      _RefineOption(
                        'saved_cuisines',
                        _savedCuisineIds
                            .map(
                              (id) => _cuisineOptions
                                  .firstWhere((option) => option.value == id)
                                  .label,
                            )
                            .join(', '),
                        '🍽️',
                      ),
                  ],
                  budgetOptions: _budgetOptions,
                  distanceOptions: _distanceOptions,
                  onCuisineChanged: (value) => setState(() {
                    _cuisineId = value;
                  }),
                  onBudgetChanged: (value) => setState(() {
                    _budgetOption = value;
                  }),
                  onRatingChanged: (value) => setState(() {
                    _ratingOption = value;
                  }),
                  onDistanceChanged: (value) => setState(() {
                    _distanceOption = value;
                  }),
                  onStrictHalalChanged: (value) => setState(() {
                    if (_profileHalalRequired && !value) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Halal is required by your saved profile preferences.',
                          ),
                        ),
                      );
                    } else {
                      _strictHalal = value;
                    }
                  }),
                  onReset: _resetRefineFilters,
                  onApply: _applyRefineFilters,
                ),
              ),

            if (_selectedRestaurant == null)
              Positioned(
                right: 20,
                bottom: 20,
                child: _RoundActionButton(
                  icon: Icons.my_location_rounded,
                  size: 56,
                  onTap: _moveToCurrentLocation,
                ),
              ),

            if (!_isLoadingRestaurants &&
                _selectedRestaurant == null &&
                (_restaurantLoadError != null || _lastRestaurantSearchWasEmpty))
              Positioned(
                left: 20,
                right: 20,
                bottom: 88,
                child: _MapSearchStatusCard(
                  message: _restaurantLoadError != null
                      ? (_restaurants.isEmpty
                            ? 'Could not load restaurants in this area.'
                            : 'Could not refresh this area. Showing previous results.')
                      : 'No restaurants match these filters in this area.',
                  isError: _restaurantLoadError != null,
                  onRetry: _retryRestaurantSearch,
                ),
              ),

            if (_isLoadingRestaurants)
              const Positioned(
                right: 38,
                bottom: 88,
                child: SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    color: AppTheme.brown,
                    strokeWidth: 2.5,
                  ),
                ),
              ),

            if (_selectedRestaurant != null)
              Positioned(
                left: 16,
                right: 16,
                bottom: 16,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {},
                  child: _RestaurantPreviewCard(
                    restaurant: _selectedRestaurant!,
                    halalStatus: _halalStatusFor(_selectedRestaurant!),
                    distanceKm: _distanceFromSearchCenter(_selectedRestaurant!),
                    isFavourite: _favouriteIds.contains(
                      _selectedRestaurant!.id,
                    ),
                    isUpdatingFavourite: _updatingFavouriteIds.contains(
                      _selectedRestaurant!.id,
                    ),
                    onFavourite: () => _toggleFavourite(_selectedRestaurant!),
                    onViewDetails: () =>
                        _openRestaurantDetails(_selectedRestaurant!),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _openRestaurantDetails(Restaurant restaurant) async {
    final preferredCuisineId = _activeCuisineIds.length == 1
        ? _activeCuisineIds.single
        : (_savedCuisineIds.length == 1 ? _savedCuisineIds.single : null);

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
              distanceKm: _distanceFromSearchCenter(restaurant),
              preferredCuisineId: preferredCuisineId,
              maxBudget: _optionAmount(
                _budgetConstraintActive
                    ? _appliedBudgetOption
                    : _savedBudgetOption,
              ),
              halalPreferred: _profileHalalRequired || _appliedHalal,
              halalStatus: _halalStatusFor(restaurant),
            ),
          ),
        ),
      ),
    );
    if (mounted) await _loadFavouriteIds();
  }

  String? _halalStatusFor(Restaurant restaurant) {
    final response = _latestRecommendationResponse;
    if (response != null) {
      for (final item in [...response.mainResults, ...response.alternatives]) {
        if (item.restaurant.placeId == restaurant.id) return item.halalStatus;
      }
    }
    return restaurant.types.contains('halal_restaurant')
        ? 'google_listed_halal'
        : null;
  }
}

class _HomeFilter {
  const _HomeFilter(this.label, this.emoji);

  final String label;
  final String emoji;
}

class _RestaurantSearchSuggestions extends StatelessWidget {
  const _RestaurantSearchSuggestions({
    required this.suggestions,
    required this.isLoading,
    required this.onSelected,
  });

  final List<RestaurantPlaceSuggestion> suggestions;
  final bool isLoading;
  final ValueChanged<RestaurantPlaceSuggestion> onSelected;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      elevation: 6,
      shadowColor: Colors.black26,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: isLoading && suggestions.isEmpty
          ? const SizedBox(
              height: 52,
              child: Center(
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: AppTheme.brown,
                  ),
                ),
              ),
            )
          : ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 260),
              child: ListView.separated(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.symmetric(vertical: 5),
                shrinkWrap: true,
                itemCount: suggestions.length,
                separatorBuilder: (_, _) => const Divider(
                  height: 1,
                  indent: 12,
                  endIndent: 12,
                  color: Color(0xFFF1F5F9),
                ),
                itemBuilder: (context, index) {
                  final suggestion = suggestions[index];
                  return ListTile(
                    dense: true,
                    leading: const Icon(
                      Icons.restaurant_rounded,
                      size: 19,
                      color: AppTheme.brown,
                    ),
                    title: Text(
                      suggestion.mainText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: AppTheme.poppinsFont,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.darkText,
                      ),
                    ),
                    subtitle: suggestion.secondaryText == null
                        ? null
                        : Text(
                            suggestion.secondaryText!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontFamily: AppTheme.bodyFont,
                              fontSize: 10,
                              color: AppTheme.mutedText,
                            ),
                          ),
                    onTap: () => onSelected(suggestion),
                  );
                },
              ),
            ),
    );
  }
}

class _RefineOption {
  const _RefineOption(this.value, this.label, this.emoji);

  final String value;
  final String label;
  final String emoji;
}

const double _refineFieldHeight = 44;

class _RefineBitesPanel extends StatelessWidget {
  const _RefineBitesPanel({
    required this.isLoading,
    required this.hasActiveFilters,
    required this.savedCuisineSummary,
    required this.cuisineId,
    required this.budgetOption,
    required this.ratingOption,
    required this.distanceOption,
    required this.strictHalal,
    required this.cuisineOptions,
    required this.budgetOptions,
    required this.distanceOptions,
    required this.onCuisineChanged,
    required this.onBudgetChanged,
    required this.onRatingChanged,
    required this.onDistanceChanged,
    required this.onStrictHalalChanged,
    required this.onReset,
    required this.onApply,
  });

  final bool isLoading;
  final bool hasActiveFilters;
  final String? savedCuisineSummary;
  final String cuisineId;
  final String budgetOption;
  final String ratingOption;
  final String distanceOption;
  final bool strictHalal;
  final List<_RefineOption> cuisineOptions;
  final List<_RefineOption> budgetOptions;
  final List<_RefineOption> distanceOptions;
  final ValueChanged<String> onCuisineChanged;
  final ValueChanged<String> onBudgetChanged;
  final ValueChanged<String> onRatingChanged;
  final ValueChanged<String> onDistanceChanged;
  final ValueChanged<bool> onStrictHalalChanged;
  final VoidCallback onReset;
  final VoidCallback onApply;

  static const _ratingOptions = [
    _RefineOption('any', 'Any Rating', '⭐'),
    _RefineOption('4', '4.0 and above', '⭐'),
    _RefineOption('4.5', '4.5 and above', '⭐'),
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
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: const Color(0xFFF4D998)),
        ),
        child: isLoading
            ? const SizedBox(
                height: 180,
                child: Center(
                  child: SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(
                      color: AppTheme.brown,
                      strokeWidth: 2.5,
                    ),
                  ),
                ),
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.tune_rounded,
                        color: AppTheme.brown,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'Refine Your Bites',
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
                  Container(
                    alignment: Alignment.centerLeft,
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      hasActiveFilters
                          ? 'Filters active. Saved preferences still apply.'
                          : 'Showing saved preferences. Apply to use the selected values as filters.',
                      style: const TextStyle(
                        fontFamily: AppTheme.poppinsFont,
                        fontSize: 11,
                        color: AppTheme.mutedText,
                      ),
                    ),
                  ),
                  if (savedCuisineSummary != null)
                    Container(
                      alignment: Alignment.centerLeft,
                      padding: const EdgeInsets.only(top: 8),
                      child: Text.rich(
                        TextSpan(
                          children: [
                            const TextSpan(
                              text: 'Saved cuisines:',
                              style: TextStyle(fontWeight: FontWeight.w600, fontFamily: AppTheme.poppinsFont),
                            ),
                            TextSpan(
                              text: ' $savedCuisineSummary',
                              style: const TextStyle(fontFamily: AppTheme.poppinsFont),
                            ),
                          ],
                        ),
                        style: const TextStyle(
                          fontSize: 11,
                          color: AppTheme.mutedText,
                        ),
                      ),
                    ),
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 10),
                    child: Divider(height: 1, color: Color(0xFFF3E4B6)),
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: _RefineDropdownField(
                          label: 'CUISINE',
                          value: cuisineId,
                          options: cuisineOptions,
                          onChanged: onCuisineChanged,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: _RefineDropdownField(
                          label: 'BUDGET',
                          value: budgetOption,
                          options: budgetOptions,
                          onChanged: onBudgetChanged,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: _RefineDropdownField(
                          label: 'RATING',
                          value: ratingOption,
                          options: _ratingOptions,
                          onChanged: onRatingChanged,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: _RefineDropdownField(
                          label: 'DISTANCE',
                          value: distanceOption,
                          options: distanceOptions,
                          onChanged: onDistanceChanged,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  _StrictHalalField(
                    enabled: strictHalal,
                    onChanged: onStrictHalalChanged,
                  ),
                  const SizedBox(height: 14),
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
                        style: AppTheme.primaryButtonLabel.copyWith(
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

class _RefineDropdownField extends StatefulWidget {
  const _RefineDropdownField({
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final String label;
  final String value;
  final List<_RefineOption> options;
  final ValueChanged<String> onChanged;

  @override
  State<_RefineDropdownField> createState() => _RefineDropdownFieldState();
}

class _RefineDropdownFieldState extends State<_RefineDropdownField> {
  late final ValueNotifier<String?> _selectedValue;

  @override
  void initState() {
    super.initState();
    _selectedValue = ValueNotifier(widget.value);
  }

  @override
  void didUpdateWidget(covariant _RefineDropdownField oldWidget) {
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
          height: _refineFieldHeight,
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
              height: _refineFieldHeight,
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

class _StrictHalalField extends StatelessWidget {
  const _StrictHalalField({required this.enabled, required this.onChanged});

  final bool enabled;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => onChanged(!enabled),
      borderRadius: BorderRadius.circular(20),
      child: Container(
        height: _refineFieldHeight,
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

class _RoundActionButton extends StatelessWidget {
  const _RoundActionButton({
    required this.icon,
    required this.onTap,
    this.backgroundColor = Colors.white,
    this.iconColor = AppTheme.brown,
    this.borderColor = const Color(0xFFF4D998),
    this.size = 48,
    this.iconSize = 24,
    this.cornerRadius,
  });

  final IconData icon;
  final VoidCallback onTap;
  final Color backgroundColor;
  final Color iconColor;
  final Color borderColor;
  final double size;
  final double iconSize;
  final double? cornerRadius;

  @override
  Widget build(BuildContext context) {
    final ShapeBorder shape = cornerRadius == null
        ? CircleBorder(side: BorderSide(color: borderColor))
        : RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(cornerRadius!),
            side: BorderSide(color: borderColor),
          );

    return SizedBox(
      width: size,
      height: size,
      child: Material(
        color: backgroundColor,
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          customBorder: shape,
          child: Center(
            child: Icon(icon, size: iconSize, color: iconColor),
          ),
        ),
      ),
    );
  }
}

class _RestaurantPreviewCard extends StatelessWidget {
  const _RestaurantPreviewCard({
    required this.restaurant,
    required this.halalStatus,
    required this.distanceKm,
    required this.isFavourite,
    required this.isUpdatingFavourite,
    required this.onFavourite,
    required this.onViewDetails,
  });

  final Restaurant restaurant;
  final String? halalStatus;
  final double distanceKm;
  final bool isFavourite;
  final bool isUpdatingFavourite;
  final VoidCallback onFavourite;
  final VoidCallback onViewDetails;

  String get _typeLabel {
    final value = restaurant.primaryType;
    if (value == null || value.isEmpty) return 'Restaurant';

    return value
        .split('_')
        .map(
          (word) => word.isEmpty
              ? word
              : '${word[0].toUpperCase()}${word.substring(1)}',
        )
        .join(' ');
  }

  String get _foodEmoji {
    return RestaurantCuisineClassifier.classify(restaurant).emoji;
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: const Color(0xFFF3E4B6)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x260F172A),
            blurRadius: 18,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 88,
                height: 88,
                child: _RestaurantPhoto(
                  restaurant: restaurant,
                  fallbackEmoji: _foodEmoji,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFFBEB),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFF4D998)),
                      ),
                      child: const Text(
                        'Popular nearby',
                        style: TextStyle(
                          fontFamily: AppTheme.poppinsFont,
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.brown,
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      restaurant.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: AppTheme.poppinsFont,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.darkText,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Wrap(
                      spacing: 7,
                      runSpacing: 2,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          '⭐ ${restaurant.rating?.toStringAsFixed(1) ?? 'N/A'} '
                          '(${restaurant.userRatingCount})',
                          style: const TextStyle(
                            fontFamily: AppTheme.poppinsFont,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFFF59E0B),
                          ),
                        ),
                        Text(
                          '💵 ${restaurant.priceLabel}',
                          style: AppTheme.splashDescription.copyWith(
                            fontSize: 11,
                          ),
                        ),
                        Text(
                          '⌁ ${distanceKm.toStringAsFixed(1)} km',
                          style: AppTheme.splashDescription.copyWith(
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    Text(
                      _typeLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTheme.splashDescription.copyWith(
                        fontSize: 11,
                        color: const Color(0xFF94A3B8),
                      ),
                    ),
                    HalalEvidenceLabel(status: halalStatus),
                  ],
                ),
              ),
              SizedBox(
                width: 32,
                height: 32,
                child: IconButton(
                  padding: EdgeInsets.zero,
                  onPressed: isUpdatingFavourite ? null : onFavourite,
                  icon: Icon(
                    isFavourite
                        ? Icons.favorite_rounded
                        : Icons.favorite_border_rounded,
                    size: 20,
                    color: isFavourite
                        ? const Color(0xFFFF2D6F)
                        : const Color(0xFF8FA4C5),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          // Same layout as the list and Favourites cards: photo credit and
          // source on the left, Google Maps logo on the right.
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
          if (restaurant.address.isNotEmpty) ...[
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                restaurant.address,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: AppTheme.splashDescription.copyWith(
                  fontSize: 11,
                  color: const Color(0xFF94A3B8),
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: const Color(0xFFFFFCF2),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFF4D998)),
            ),
            child: Row(
              children: [
                const NomNomProfileMascot(size: 26),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    'Nom Nom says: Explore this nearby $_typeLabel option.',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: AppTheme.poppinsFont,
                      fontSize: 11,
                      fontStyle: FontStyle.italic,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF78350F),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            height: 44,
            child: FilledButton(
              onPressed: onViewDetails,
              style: FilledButton.styleFrom(
                backgroundColor: AppTheme.brown,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              child: const Text(
                'View Restaurant Details',
                style: TextStyle(
                  fontFamily: AppTheme.poppinsFont,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RestaurantPhoto extends StatefulWidget {
  const _RestaurantPhoto({
    required this.restaurant,
    required this.fallbackEmoji,
  });

  final Restaurant restaurant;
  final String fallbackEmoji;

  @override
  State<_RestaurantPhoto> createState() => _RestaurantPhotoState();
}

class _RestaurantPhotoState extends State<_RestaurantPhoto> {
  final RestaurantService _restaurantService = RestaurantService();
  late Future<String?> _photoUrl;

  @override
  void initState() {
    super.initState();
    _photoUrl = _loadPhotoUrl();
  }

  @override
  void didUpdateWidget(covariant _RestaurantPhoto oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.restaurant.photoName != widget.restaurant.photoName ||
        oldWidget.restaurant.photoGoogleMapsUri !=
            widget.restaurant.photoGoogleMapsUri) {
      _photoUrl = _loadPhotoUrl();
    }
  }

  Future<String?> _loadPhotoUrl() async {
    final photoName = widget.restaurant.photoName;
    if (photoName == null ||
        photoName.isEmpty ||
        safePhotoSourceUri(widget.restaurant.photoGoogleMapsUri) == null) {
      return null;
    }

    try {
      return await _restaurantService.getPhotoUrl(photoName);
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: const Color(0xFFFFF3D4),
          border: Border.all(color: const Color(0xFFF4D998)),
          borderRadius: BorderRadius.circular(14),
        ),
        child: FutureBuilder<String?>(
          future: _photoUrl,
          builder: (context, snapshot) {
            final photoUrl = snapshot.data;
            if (photoUrl == null || photoUrl.isEmpty) {
              return _RestaurantPhotoFallback(emoji: widget.fallbackEmoji);
            }

            return Image.network(
              photoUrl,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) =>
                  _RestaurantPhotoFallback(emoji: widget.fallbackEmoji),
              loadingBuilder: (context, child, progress) => progress == null
                  ? child
                  : _RestaurantPhotoFallback(
                      emoji: widget.fallbackEmoji,
                      isLoading: true,
                    ),
            );
          },
        ),
      ),
    );
  }
}

class _RestaurantPhotoFallback extends StatelessWidget {
  const _RestaurantPhotoFallback({required this.emoji, this.isLoading = false});

  final String emoji;
  final bool isLoading;

  @override
  Widget build(BuildContext context) {
    return Stack(
      alignment: Alignment.center,
      children: [
        Text(emoji, style: const TextStyle(fontSize: 38)),
        if (isLoading)
          const Positioned(
            right: 7,
            bottom: 7,
            child: SizedBox(
              width: 12,
              height: 12,
              child: CircularProgressIndicator(
                strokeWidth: 1.5,
                color: AppTheme.brown,
              ),
            ),
          ),
      ],
    );
  }
}

class _MapSearchStatusCard extends StatelessWidget {
  const _MapSearchStatusCard({
    required this.message,
    required this.isError,
    required this.onRetry,
  });

  final String message;
  final bool isError;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      elevation: 4,
      shadowColor: Colors.black26,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
        child: Row(
          children: [
            Icon(
              isError ? Icons.cloud_off_outlined : Icons.search_off_rounded,
              size: 19,
              color: AppTheme.brown,
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Text(
                message,
                style: const TextStyle(
                  fontFamily: AppTheme.poppinsFont,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.darkText,
                ),
              ),
            ),
            IconButton(
              tooltip: 'Try again',
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded),
              color: AppTheme.brown,
              iconSize: 20,
              visualDensity: VisualDensity.compact,
            ),
          ],
        ),
      ),
    );
  }
}
