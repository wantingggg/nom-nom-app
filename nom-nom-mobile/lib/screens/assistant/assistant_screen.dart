import '../../utils/recommendation_explanation.dart';
import '../../widgets/recommendation_tip.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/services.dart';
import 'package:cloud_functions/cloud_functions.dart';
import '../../config/feature_flags.dart';
import '../../models/recommendation_request.dart';
import '../../models/recommendation_response.dart';
import '../../models/assistant_models.dart';
import '../../models/restaurant.dart';
import '../../services/assistant_service.dart';
import '../../services/group_dining_service.dart';
import '../../services/assistant_group_selection_request.dart';
import '../../services/location_service.dart';
import '../../services/restaurant_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/bottom_navigation_bar.dart';
import '../../widgets/google_photo_attribution.dart';
import '../../widgets/halal_evidence_label.dart';
import '../../widgets/nom_nom_mascot.dart';
import '../../widgets/persistent_navigation_shell.dart';
import '../group_dining/group_dining_screen.dart';
import '../directory/directory_shared_controller.dart';
import '../favourites/favourites_screen.dart';
import '../home/home_screen.dart';
import '../home/restaurant_details_screen.dart';
import '../profile/profile_preferences_screen.dart';
import 'assistant_controller.dart';
import 'assistant_followup_answers.dart';
import 'assistant_group_activity.dart';
import 'assistant_host_eligibility.dart';
import 'assistant_historical_recommendations.dart';
import 'assistant_history_sheet.dart';

typedef AssistantPhotoUrlLoader = Future<String?> Function(String photoName);

/// Gets one fix of the device's position. With [allowPrompt] false it must
/// not ask for permission and returns null without existing access.
typedef AssistantLocationLoader =
    Future<AssistantCurrentLocation?> Function({required bool allowPrompt});

Future<AssistantCurrentLocation?> _defaultCurrentLocation({
  required bool allowPrompt,
}) async {
  final service = LocationService();
  if (!allowPrompt && !await service.hasCurrentLocationAccess()) return null;
  final position = await service.requestCurrentPosition();
  return AssistantCurrentLocation(
    latitude: position.latitude,
    longitude: position.longitude,
    accuracyMeters: position.accuracy,
    capturedAt: position.timestamp,
  );
}

class AssistantScreen extends StatefulWidget {
  const AssistantScreen({
    super.key,
    this.service,
    this.sharedDirectory,
    this.embedded = false,
    this.groupService,
    this.onOpenGroup,
    this.refreshSignal,
    this.photoUrlLoader,
    this.historicalDetailsLoader,
    this.locationLoader,
  });
  final AssistantService? service;
  final DirectorySharedController? sharedDirectory;
  final bool embedded;
  final GroupDiningService? groupService;
  final VoidCallback? onOpenGroup;
  final Listenable? refreshSignal;

  /// Resolves a Google photo reference to a URL. Defaults to
  /// [RestaurantService.getPhotoUrl]; tests inject a counting loader.
  final AssistantPhotoUrlLoader? photoUrlLoader;

  /// Loads fresh details for an earlier recommendation's Place ID. Defaults to
  /// [RestaurantService.getDetails]; tests inject a counting loader.
  final AssistantHistoricalDetailsLoader? historicalDetailsLoader;

  /// Device location for the live request origin and the current distances
  /// on restored cards. Defaults to [LocationService].
  final AssistantLocationLoader? locationLoader;

  @override
  State<AssistantScreen> createState() => _AssistantScreenState();
}

class _AssistantScreenState extends State<AssistantScreen> {
  late final AssistantController _controller;
  late final GroupDiningService _groupService =
      widget.groupService ?? GroupDiningService();
  final _textController = TextEditingController();
  final _scrollController = ScrollController();
  final _focusNode = FocusNode();
  late final AssistantGroupActivity _actionActivity;
  late final AssistantHostEligibility _hostEligibility;
  StreamSubscription<String?>? _assistantAuthSubscription;
  bool _assistantSessionValid = true;
  final ValueNotifier<bool> _historySessionValid = ValueNotifier(true);
  RecommendationOrigin? _origin;

  /// Latest GPS fix for current distances on restored cards. In memory only.
  final ValueNotifier<AssistantCurrentLocation?> _currentLocation =
      ValueNotifier(null);
  bool _originAttempted = false;
  bool _locationRefreshing = false;
  String? _startupError;

  // Scroll anchoring for prepended history, by stable message identity.
  final _viewportKey = GlobalKey(debugLabel: 'assistant-conversation');
  final Map<String, GlobalKey> _entryKeys = {};
  _ScrollAnchor? _anchor;
  bool _anchorRestoreScheduled = false;
  int? _positionedEpoch;

  static const _prompts = [
    '🍣 Halal Japanese under RM40 near me',
    '🍰 Popular dessert places nearby',
    '🥢 Something closer and highly rated',
  ];

  @override
  void initState() {
    super.initState();
    _actionActivity = AssistantGroupActivity(_groupService);
    _hostEligibility = AssistantHostEligibility(_groupService, _actionActivity)
      ..setRefreshSignal(widget.refreshSignal);
    _actionActivity.addListener(_refreshLocationOnActivation);
    _controller = AssistantController(widget.service ?? AssistantService());
    try {
      final uid = _groupService.uid;
      _assistantAuthSubscription = _groupService.accountChanges.listen((
        current,
      ) {
        if (current != uid && _assistantSessionValid) {
          _invalidateAssistantSession();
        }
      }, onError: (_) => _invalidateAssistantSession());
    } catch (_) {
      // Standalone injected services may not have a Group Dining auth source.
    }
    _initialize();
  }

  @override
  void didUpdateWidget(covariant AssistantScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    _hostEligibility.setRefreshSignal(widget.refreshSignal);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _actionActivity.setDestination(
      AssistantDestinationVisibility.maybeOf(context),
    );
  }

  void _invalidateAssistantSession() {
    if (!_assistantSessionValid) return;
    _assistantSessionValid = false;
    _historySessionValid.value = false;
    _controller.invalidate();
    _origin = null;
    _currentLocation.value = null;
    _textController.clear();
    if (mounted) setState(() {});
  }

  Future<void> _initialize() async {
    try {
      await _controller.initialize();
      if (_assistantSessionValid) unawaited(_loadOrigin());
    } on AssistantServiceException catch (error) {
      if (_assistantSessionValid) _startupError = error.message;
    } catch (_) {
      if (_assistantSessionValid) {
        _startupError = 'Nom Nom AI could not be loaded. Please try again.';
      }
    }
    if (mounted) setState(() {});
  }

  AssistantLocationLoader get _locationLoader =>
      widget.locationLoader ?? _defaultCurrentLocation;

  Future<void> _loadOrigin() async {
    try {
      final location = await _locationLoader(allowPrompt: true);
      if (!_assistantSessionValid || !mounted) return;
      _origin = location == null ? null : _originFrom(location);
      _currentLocation.value = location;
    } catch (_) {
      if (_assistantSessionValid) {
        _origin = null;
        _currentLocation.value = null;
      }
    } finally {
      _originAttempted = true;
    }
  }

  static RecommendationOrigin _originFrom(AssistantCurrentLocation location) =>
      RecommendationOrigin(
        source: RecommendationOriginSource.gps,
        latitude: location.latitude,
        longitude: location.longitude,
        label: 'Current location',
      );

  /// The latest fix, when recent and accurate enough to call "here".
  AssistantCurrentLocation? get _reliableLocation {
    final location = _currentLocation.value;
    return location != null && location.isReliableAt(DateTime.now())
        ? location
        : null;
  }

  /// A fresh fix for "nearest to me". Never asks for permission.
  Future<AssistantCurrentLocation?> _refreshedLocation() async {
    try {
      final location = await _locationLoader(
        allowPrompt: false,
      ).timeout(const Duration(seconds: 8));
      if (!_assistantSessionValid || !mounted) return null;
      _currentLocation.value = location;
      return _reliableLocation;
    } catch (_) {
      return null;
    }
  }

  /// One location refresh each time the Assistant becomes active again (app
  /// resumed or destination shown), for current distances and as the origin
  /// of new searches while it is reliable. Never asks for permission. A stale fix
  /// is dropped first, so distances disappear rather than show an old value.
  Future<void> _refreshLocationOnActivation() async {
    if (!_actionActivity.value ||
        !_originAttempted ||
        _locationRefreshing ||
        !_assistantSessionValid) {
      return;
    }
    final previous = _currentLocation.value;
    if (previous != null && !previous.isReliableAt(DateTime.now())) {
      _currentLocation.value = null;
    }
    _locationRefreshing = true;
    try {
      final location = await _locationLoader(allowPrompt: false);
      if (!_assistantSessionValid || !mounted) return;
      _currentLocation.value = location;
    } catch (_) {
      if (_assistantSessionValid && mounted) _currentLocation.value = null;
    } finally {
      _locationRefreshing = false;
    }
  }

  @override
  void dispose() {
    _assistantAuthSubscription?.cancel();
    _historySessionValid.value = false;
    _historySessionValid.dispose();
    _controller.invalidate();
    _hostEligibility.dispose();
    _actionActivity.removeListener(_refreshLocationOnActivation);
    _actionActivity.dispose();
    _currentLocation.dispose();
    _textController.dispose();
    _scrollController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  /// Sends the failed message again, keeping any other text being written.
  Future<void> _retry() async {
    final message = _controller.failedMessage;
    if (message == null || _controller.retryEntryId == null) return;
    await _send(message, true);
  }

  Future<void> _send([String? suggested, bool keepDraft = false]) async {
    final message = (suggested ?? _textController.text).trim();
    if (message.isEmpty || _controller.isBusy) return;
    _anchor = null;
    if (!keepDraft || _textController.text.trim() == message) {
      _textController.clear();
    }
    final location = _reliableLocation;
    final request = _controller.sendMessage(
      message,
      origin: location == null ? _origin : _originFrom(location),
      location: location,
      refreshLocation: _refreshedLocation,
    );
    final epoch = _controller.conversationEpoch;
    setState(() {});
    await request;
    if (!mounted) return;
    final failed = _controller.unsentMessage;
    if (failed != null && _textController.text.isEmpty) {
      // Ready to retry by hand; nothing is sent again automatically.
      _textController.value = TextEditingValue(
        text: failed,
        selection: TextSelection.collapsed(offset: failed.length),
      );
    }
    setState(() {});
    _restoreComposerFocus(epoch);
    await _scrollToBottom();
  }

  /// The input is disabled while waiting, which drops its focus. Desktop gets
  /// it back; on phones that would open the keyboard over the reply. Skipped
  /// if the user has left this conversation or page, or focused elsewhere.
  void _restoreComposerFocus(int epoch) {
    if (!_isDesktopPlatform) return;
    // After the frame that enables the input again.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !_assistantSessionValid ||
          !_actionActivity.value ||
          _controller.isBusy ||
          _controller.conversationEpoch != epoch ||
          !(ModalRoute.of(context)?.isCurrent ?? true)) {
        return;
      }
      final focused = FocusManager.instance.primaryFocus;
      if (focused != null && focused is! FocusScopeNode) return;
      _focusNode.requestFocus();
    });
  }

  Future<void> _loadOlderMessages() async {
    if (!_assistantSessionValid || _controller.isLoadingOlderMessages) return;
    final request = _controller.loadOlderMessages();
    setState(() {});
    final result = await request;
    if (!mounted) return;
    if (result == AssistantOlderMessagesResult.loaded) {
      // The tree still shows the previous layout: record which message is
      // visible, and where, before the older messages are inserted above it.
      _anchor = _captureAnchor();
      _scheduleAnchorRestore();
    }
    setState(() {});
  }

  GlobalKey _keyFor(String id) =>
      _entryKeys.putIfAbsent(id, () => GlobalKey(debugLabel: id));

  /// The first message that is at least partly visible, with its offset from
  /// the top of the viewport.
  _ScrollAnchor? _captureAnchor() {
    final viewport = _viewportKey.currentContext?.findRenderObject();
    if (viewport is! RenderBox || !_scrollController.hasClients) return null;
    for (final entry in _controller.entries) {
      final box = _entryKeys[entry.id]?.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      final top = box.localToGlobal(Offset.zero, ancestor: viewport).dy;
      if (top + box.size.height > 0) return _ScrollAnchor(entry.id, top);
    }
    return null;
  }

  void _scheduleAnchorRestore() {
    if (_anchorRestoreScheduled) return;
    _anchorRestoreScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _anchorRestoreScheduled = false;
      _restoreAnchor();
    });
  }

  /// Scrolls so the anchored message is back at its recorded offset.
  void _restoreAnchor() {
    final anchor = _anchor;
    if (!mounted || anchor == null || !_scrollController.hasClients) return;
    final viewport = _viewportKey.currentContext?.findRenderObject();
    final box = _entryKeys[anchor.id]?.currentContext?.findRenderObject();
    if (viewport is! RenderBox || box is! RenderBox || !box.attached) return;
    final delta =
        box.localToGlobal(Offset.zero, ancestor: viewport).dy - anchor.offset;
    if (delta.abs() < .5) return;
    final position = _scrollController.position;
    _scrollController.jumpTo(
      (position.pixels + delta).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      ),
    );
  }

  bool _onConversationScroll(Notification notification) {
    final userScrolled =
        (notification is ScrollStartNotification &&
            notification.dragDetails != null) ||
        (notification is UserScrollNotification &&
            notification.direction != ScrollDirection.idle);
    if (userScrolled) {
      // The user has taken over; stop holding the previous position.
      _anchor = null;
    } else if (notification is ScrollMetricsNotification && _anchor != null) {
      // Content above the anchor changed size (for example, late layout).
      _scheduleAnchorRestore();
    }
    return false;
  }

  /// Opens a newly loaded conversation at its newest message.
  void _positionNewConversation() {
    final epoch = _controller.conversationEpoch;
    if (_controller.isBusy ||
        _controller.session == null ||
        epoch == _positionedEpoch) {
      return;
    }
    _positionedEpoch = epoch;
    _anchor = null;
    _entryKeys.removeWhere(
      (id, _) => !_controller.entries.any((entry) => entry.id == id),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !_scrollController.hasClients ||
          epoch != _controller.conversationEpoch) {
        return;
      }
      _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
    });
  }

  Future<void> _scrollToBottom() async {
    await Future<void>.delayed(const Duration(milliseconds: 80));
    if (!_scrollController.hasClients) return;
    await _scrollController.animateTo(
      _scrollController.position.maxScrollExtent,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOut,
    );
  }

  Future<void> _confirmNewChat() async {
    if (_controller.entries.isNotEmpty) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          title: const Text(
            'Start a new chat?',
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
                    'Your current chat will remain in History, and a fresh conversation will begin.',
                    style: TextStyle(
                      fontFamily: AppTheme.poppinsFont,
                      fontSize: 12,
                      color: AppTheme.mutedText,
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
                      style: AppTheme.primaryButtonLabel.copyWith(fontSize: 13),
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
                      'New Chat',
                      style: AppTheme.primaryButtonLabel.copyWith(fontSize: 13),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
      if (confirmed != true) return;
    }
    final request = _controller.newChat();
    if (mounted) setState(() {});
    try {
      await request;
    } finally {
      if (mounted) setState(() {});
    }
  }

  bool _historyOpen = false;

  /// Opens Chat History as a full-screen page above the navigation bar.
  /// Back leaves the current conversation as it is; choosing a conversation
  /// resumes it before the page closes.
  Future<void> _showHistory() async {
    if (!_assistantSessionValid || _historyOpen) return;
    _historyOpen = true;
    try {
      await Navigator.of(context, rootNavigator: true).push(
        MaterialPageRoute<void>(
          builder: (_) => AssistantHistoryScreen(
            controller: _controller,
            sessionValid: _historySessionValid,
            onChanged: () {
              if (mounted) setState(() {});
            },
          ),
        ),
      );
    } finally {
      _historyOpen = false;
    }
  }

  RestaurantService? _photoService;

  Future<String?> _loadPhotoUrl(String photoName) =>
      (_photoService ??= RestaurantService()).getPhotoUrl(photoName);

  @override
  Widget build(BuildContext context) => _PhotoUrlLoaderScope(
    loader: widget.photoUrlLoader ?? _loadPhotoUrl,
    child: _HistoricalDetailsScope(
      loader: widget.historicalDetailsLoader ?? _defaultHistoricalDetails,
      location: _currentLocation,
      child: _buildScaffold(context),
    ),
  );

  Widget _buildScaffold(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.background,
      resizeToAvoidBottomInset: true,
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _AssistantHeader(
              onNewChat: _controller.isBusy ? null : _confirmNewChat,
              onHistory: _showHistory,
            ),
            Expanded(child: _buildConversation()),
            if (!_controller.isBusy && _controller.entries.isEmpty)
              _PromptStrip(prompts: _prompts, onSelected: _send),
            AssistantComposer(
              controller: _textController,
              focusNode: _focusNode,
              enabled: !_controller.isBusy && _controller.session != null,
              onSend: _send,
            ),
          ],
        ),
      ),
      bottomNavigationBar: widget.embedded
          ? null
          : AppBottomNavigation(selectedIndex: 2, onSelected: _navigate),
    );
  }

  Widget _buildConversation() {
    if (!FeatureFlags.aiAssistantV1 && widget.service == null) {
      return const _CenteredState(
        mascot: NomNomAiGuideMascot(size: 92),
        title: 'AI Assistant is not enabled',
        message: 'Enable the assistant feature flag to try this conversation.',
      );
    }
    if (_startupError != null) {
      return _CenteredState(
        mascot: const NomNomThinkingMascot(size: 72),
        title: 'Could not load your chat',
        message: _startupError!,
        onRetry: () {
          setState(() => _startupError = null);
          _initialize();
        },
      );
    }
    if (_controller.session == null) {
      return const Center(
        child: CircularProgressIndicator(color: AppTheme.brown),
      );
    }
    _positionNewConversation();
    final entries = _controller.entries;
    // The refresh guidance belongs to the exact message the server verified
    // as the current recommendation, when that message is loaded.
    final currentIndex = _controller.recommendationRefreshRequired
        ? entries.indexWhere((entry) => entry.isCurrentRecommendation)
        : -1;
    // Restored references (Phase 3F) already offer that message's cards.
    final restoredCurrent =
        currentIndex >= 0 &&
        (entries[currentIndex].historicalRecommendation?.available ?? false);
    const refreshNotice = Padding(
      padding: EdgeInsets.only(top: 16),
      child: _Bubble(
        text:
            'Earlier recommendation cards are unavailable. '
            'You can ask about your latest recommendations if their references are available.',
        isUser: false,
      ),
    );
    final saved = _controller.savedRecommendation;
    return NotificationListener<Notification>(
      onNotification: _onConversationScroll,
      child: SingleChildScrollView(
        key: _viewportKey,
        controller: _scrollController,
        padding: const EdgeInsets.fromLTRB(24, 26, 24, 18),
        // Every message is laid out so its position can be measured when
        // older messages are inserted above it.
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _WelcomeBubble(),
            _OlderMessagesControl(
              hasOlder: _controller.olderMessagesCursor != null,
              loading: _controller.isLoadingOlderMessages,
              error: _controller.olderMessagesError,
              incomplete: _controller.historyIncomplete,
              onLoad: _loadOlderMessages,
            ),
            for (final (index, entry) in entries.indexed) ...[
              KeyedSubtree(
                key: _keyFor(entry.id),
                child: _MessageGroup(
                  entry: entry,
                  onRetry: entry.id == _controller.retryEntryId ? _retry : null,
                  onRestaurantTap: _openDetails,
                  onHistoricalRestaurantTap: _openHistoricalDetails,
                  groupService: _groupService,
                  onOpenGroup: widget.onOpenGroup,
                  refreshSignal: widget.refreshSignal,
                  currentSessionRevision: _controller.session?.revision,
                  activity: _actionActivity,
                  hostEligibility: _hostEligibility,
                ),
              ),
              if (index == currentIndex && !restoredCurrent) refreshNotice,
            ],
            // A legacy saved card has no verified message, so it is shown on
            // its own and never offers Select for Group.
            if (saved != null)
              _MessageGroup(
                entry: AssistantChatEntry(
                  id: 'saved-recommendation',
                  role: 'assistant',
                  text: 'Your most recent saved recommendations in this chat:',
                  recommendation: saved,
                ),
                onRestaurantTap: _openDetails,
                groupService: _groupService,
                onOpenGroup: null,
                refreshSignal: widget.refreshSignal,
                currentSessionRevision: _controller.session?.revision,
                activity: _actionActivity,
                hostEligibility: _hostEligibility,
              ),
            if (_controller.recommendationRefreshRequired && currentIndex < 0)
              refreshNotice,
            if (_controller.isBusy) const _TypingBubble(),
          ],
        ),
      ),
    );
  }

  void _navigate(int index) {
    if (index == 2) return;
    if (index == 0 && widget.sharedDirectory?.showDirectory != null) {
      widget.sharedDirectory!.showDirectory!();
      return;
    }
    final page = switch (index) {
      0 => const HomeScreen(),
      1 => const GroupDiningScreen(),
      3 => FavouritesScreen(sharedDirectory: widget.sharedDirectory),
      4 => ProfilePreferencesScreen(sharedDirectory: widget.sharedDirectory),
      _ => null,
    };
    if (page != null) {
      Navigator.of(
        context,
      ).pushReplacement(MaterialPageRoute(builder: (_) => page));
    }
  }

  /// Earlier recommendations open with current details only: no stored
  /// distance, Halal status or recommendation explanation is shown.
  Future<void> _openHistoricalDetails(Restaurant restaurant) =>
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) =>
              RestaurantDetailsScreen(restaurant: restaurant, distanceKm: null),
        ),
      );

  Future<void> _openDetails(
    RecommendationResultItem item,
    RecommendationExplanationContext explanationContext,
  ) async {
    final source = item.restaurant;
    final restaurant = Restaurant(
      id: source.placeId,
      name: source.name ?? 'Unnamed restaurant',
      address: source.formattedAddress ?? '',
      latitude: source.latitude,
      longitude: source.longitude,
      rating: source.rating,
      userRatingCount: source.userRatingCount ?? 0,
      priceLevel: source.priceLevel,
      photoName: source.photoName,
      photoGoogleMapsUri: source.photoGoogleMapsUri,
      photoAttributions: source.photoAttributions
          .where((value) => value.displayName.isNotEmpty)
          .map(
            (value) => RestaurantPhotoAttribution(
              displayName: value.displayName,
              uri: value.uri,
            ),
          )
          .toList(growable: false),
      primaryType: source.primaryType,
      types: source.types ?? const [],
    );
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => RestaurantDetailsScreen(
          restaurant: restaurant,
          distanceKm: item.distanceKm,
          recommendationContext: explanationContext,
          halalStatus: item.halalStatus,
        ),
      ),
    );
  }
}

class _AssistantHeader extends StatelessWidget {
  const _AssistantHeader({required this.onNewChat, required this.onHistory});
  final VoidCallback? onNewChat;
  final VoidCallback onHistory;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 12, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          'AI Guide',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTheme.brandName.copyWith(
                            fontSize: 20,
                            fontWeight: FontWeight.w400,
                          ),
                        ),
                      ),
                      const SizedBox(width: 7),
                      const NomNomAiGuideMascot(size: 34),
                    ],
                  ),
                ),
                _HeaderActionButton(
                  tooltip: 'Chat history',
                  onTap: onHistory,
                  icon: Icons.history_rounded,
                ),
                const SizedBox(width: 8),
                _HeaderActionButton(
                  tooltip: 'New chat',
                  onTap: onNewChat,
                  icon: Icons.refresh_rounded,
                ),
              ],
            ),
            Transform.translate(
              offset: const Offset(0, -8),
              child: const Text(
                'Natural language food recommendation',
                style: TextStyle(
                  fontFamily: AppTheme.poppinsFont,
                  fontSize: 12,
                  color: AppTheme.mutedText,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HeaderActionButton extends StatelessWidget {
  const _HeaderActionButton({
    required this.tooltip,
    required this.onTap,
    required this.icon,
  });

  final String tooltip;
  final VoidCallback? onTap;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: Material(
      color: Colors.white,
      shape: const CircleBorder(side: BorderSide(color: Color(0xFFF4D998))),
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: SizedBox(
          width: 44,
          height: 44,
          child: Icon(
            icon,
            size: 21,
            color: onTap == null ? const Color(0xFFC7B8AE) : AppTheme.brown,
          ),
        ),
      ),
    ),
  );
}

class _WelcomeBubble extends StatelessWidget {
  const _WelcomeBubble();
  @override
  Widget build(BuildContext context) => const Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: EdgeInsets.only(top: 8),
        child: NomNomAiGuideMascot(size: 48),
      ),
      SizedBox(width: 12),
      Expanded(
        child: _Bubble(
          text:
              "Hi there! I'm Nom Nom, your AI food guide!\n\nTell me your cuisine, budget, location, Halal preference or dining purpose, and I'll help narrow down suitable restaurants.",
          isUser: false,
        ),
      ),
    ],
  );
}

class _MessageGroup extends StatelessWidget {
  const _MessageGroup({
    required this.entry,
    required this.onRestaurantTap,
    required this.groupService,
    required this.currentSessionRevision,
    required this.activity,
    this.hostEligibility,
    this.onOpenGroup,
    this.refreshSignal,
    this.onHistoricalRestaurantTap,
    this.onRetry,
  });
  final VoidCallback? onRetry;
  final GroupDiningService groupService;
  final void Function(Restaurant restaurant)? onHistoricalRestaurantTap;
  final int? currentSessionRevision;
  final ValueListenable<bool> activity;
  final AssistantHostEligibility? hostEligibility;
  final VoidCallback? onOpenGroup;
  final Listenable? refreshSignal;
  final AssistantChatEntry entry;
  final void Function(
    RecommendationResultItem,
    RecommendationExplanationContext,
  )
  onRestaurantTap;

  /// Select for Group for one card of this message, or null.
  ///
  /// Cards from the session's current revision keep the original eager
  /// eligibility check. Earlier live cards and restored cards need exact
  /// server provenance and check on demand; without provenance (older
  /// servers, flag off) they offer no action, as before.
  AssistantGroupAction? _groupAction(
    String placeId,
    String? name, [
    AssistantRecommendationProvenance? cardProvenance,
  ]) {
    final sessionId = entry.recommendationSessionId;
    final provenance = cardProvenance ?? entry.groupProvenance;
    final latest =
        entry.recommendationSessionRevision != null &&
        entry.recommendationSessionRevision == currentSessionRevision;
    if (onOpenGroup == null ||
        sessionId == null ||
        (!latest && provenance == null)) {
      return null;
    }
    return AssistantGroupAction(
      key: ValueKey(
        '$sessionId:${provenance?.messageId ?? entry.recommendationSessionRevision}:'
        '$placeId:${latest ? 'current' : 'on-demand'}',
      ),
      service: groupService,
      sessionId: sessionId,
      revision: entry.recommendationSessionRevision,
      placeId: placeId,
      restaurantName: name,
      provenance: provenance,
      checkOnDemand: !latest,
      onOpenGroup: onOpenGroup,
      refreshSignal: refreshSignal,
      activity: activity,
      hostEligibility: hostEligibility,
    );
  }

  @override
  Widget build(BuildContext context) {
    final isUser = entry.role == 'user';
    final recommendation = entry.recommendation;
    final results = recommendation == null
        ? const <RecommendationResultItem>[]
        : [...recommendation.mainResults, ...recommendation.alternatives];
    final displayed = switch (entry.recommendationPositions) {
      final positions? => [for (final position in positions) results[position]],
      null => results.take(assistantRecommendationDisplayLimit),
    };
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: isUser
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!isUser) ...[
                const NomNomAiGuideMascot(size: 36),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Align(
                  alignment: isUser
                      ? Alignment.centerRight
                      : Alignment.centerLeft,
                  child: FractionallySizedBox(
                    widthFactor: isUser ? .9 : 1,
                    child: _Bubble(
                      text: entry.text,
                      parts: entry.parts,
                      isUser: isUser,
                      isError: entry.isError,
                      onRetry: onRetry,
                    ),
                  ),
                ),
              ),
              if (isUser) ...[
                const SizedBox(width: 8),
                Container(
                  width: 44,
                  height: 44,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: const Color(0xFFFACC15),
                      width: 1.5,
                    ),
                  ),
                  child: const NomNomProfileMascot(size: 36),
                ),
              ],
            ],
          ),
          if (entry.explanation case final explanation?) ...[
            const SizedBox(height: 8),
            explanation.kind == 'comparison'
                ? _ComparisonCard(points: explanation.points)
                : _ExplanationCard(explanation: explanation),
          ],
          if (recommendation?.retrievalWarnings.contains(
                'halal_verification_unavailable',
              ) ==
              true)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text(
                halalVerificationUnavailableMessage,
                style: TextStyle(fontSize: 12, color: AppTheme.mutedText),
              ),
            ),
          if (results.isNotEmpty) ...[
            const SizedBox(height: 10),
            ...displayed.map((item) {
              final explanationContext = RecommendationExplanationContext(
                item,
                effectiveContext: recommendation?.explanationContext,
              );
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _RecommendationCard(
                  item: item,
                  groupAction: _groupAction(
                    item.restaurant.placeId,
                    item.restaurant.name,
                  ),
                  explanationContext: explanationContext,
                  singleCandidate:
                      results.length == 1 &&
                      recommendation?.counts.eligible == 1 &&
                      item.topsisRank == 1,
                  onTap: () => onRestaurantTap(item, explanationContext),
                ),
              );
            }),
          ],
          if (entry.answerCards.isNotEmpty) ...[
            const SizedBox(height: 10),
            ...entry.answerCards.map((card) {
              final explanationContext = RecommendationExplanationContext(
                card.item,
                effectiveContext: card.segment.response.explanationContext,
              );
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _RecommendationCard(
                  item: card.item,
                  distanceFromUserKm: card.distanceFromUserKm,
                  groupAction: _groupAction(
                    card.item.restaurant.placeId,
                    card.item.restaurant.name,
                    card.provenance ?? card.segment.provenance,
                  ),
                  explanationContext: explanationContext,
                  singleCandidate:
                      card.segment.items.length == 1 &&
                      card.segment.response.counts.eligible == 1 &&
                      card.item.topsisRank == 1,
                  onTap: () => onRestaurantTap(card.item, explanationContext),
                ),
              );
            }),
          ],
          if ((entry.historicalRecommendation, onHistoricalRestaurantTap) case (
            final references?,
            final onOpen?,
          ))
            _HistoricalRecommendationSection(
              key: ValueKey('historical:${entry.id}'),
              references: references,
              onOpen: onOpen,
              groupActionFor: entry.groupProvenance == null
                  ? null
                  : (slot, restaurant) =>
                        _groupAction(slot.placeId, restaurant.name),
            ),
        ],
      ),
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({
    required this.text,
    required this.isUser,
    this.isError = false,
    this.parts,
    this.onRetry,
  });
  final String text;
  final bool isUser;
  final bool isError;

  /// [text] with its bold parts, when the app wrote it.
  final List<AssistantTextPart>? parts;

  /// Shows "Try again" below the message.
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
    decoration: BoxDecoration(
      color: isUser
          ? AppTheme.brown
          : isError
          ? const Color(0xFFFFF1F1)
          : Colors.white,
      border: isUser ? null : Border.all(color: const Color(0xFFE2E8F0)),
      borderRadius: BorderRadius.circular(22),
      boxShadow: isUser
          ? null
          : [
              BoxShadow(
                color: Colors.black.withValues(alpha: .04),
                blurRadius: 3,
                offset: const Offset(0, 2),
              ),
            ],
    ),
    child: onRetry == null
        ? _message
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              _message,
              const SizedBox(height: 4),
              TextButton.icon(
                onPressed: onRetry,
                style: TextButton.styleFrom(
                  foregroundColor: AppTheme.brown,
                  padding: const EdgeInsets.only(right: 12),
                  minimumSize: const Size(44, 44),
                  visualDensity: VisualDensity.standard,
                  alignment: Alignment.centerLeft,
                  textStyle: const TextStyle(
                    fontFamily: AppTheme.poppinsFont,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('Try again'),
              ),
            ],
          ),
  );

  Widget get _message {
    final style = TextStyle(
      fontFamily: AppTheme.poppinsFont,
      fontSize: 12,
      height: 1.55,
      color: isUser ? Colors.white : AppTheme.darkText,
    );
    final parts = this.parts;
    if (parts == null) return Text(text, style: style);
    return Text.rich(
      TextSpan(
        children: [
          for (final part in parts)
            TextSpan(
              text: part.text,
              style: part.bold
                  ? const TextStyle(fontWeight: FontWeight.w700)
                  : null,
            ),
        ],
      ),
      style: style,
    );
  }
}

class _ScrollAnchor {
  const _ScrollAnchor(this.id, this.offset);
  final String id;
  final double offset;
}

/// Compact control above the oldest loaded message.
class _OlderMessagesControl extends StatelessWidget {
  const _OlderMessagesControl({
    required this.hasOlder,
    required this.loading,
    required this.error,
    required this.incomplete,
    required this.onLoad,
  });
  final bool hasOlder;
  final bool loading;
  final String? error;
  final AssistantHistoryIncomplete? incomplete;
  final VoidCallback onLoad;

  static const _textStyle = TextStyle(
    fontFamily: AppTheme.poppinsFont,
    fontSize: 12,
    color: AppTheme.mutedText,
  );

  @override
  Widget build(BuildContext context) {
    final notice = switch (incomplete) {
      AssistantHistoryIncomplete.invalidRecords =>
        "Some earlier messages in this chat couldn't be loaded, so older history isn't shown.",
      AssistantHistoryIncomplete.legacyLimitExceeded =>
        "This chat's earlier history is too long to show here. Your recent messages are still available.",
      null => null,
    };
    if (notice == null && !hasOlder) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Column(
        children: [
          if (notice != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.white,
                border: Border.all(color: const Color(0xFFE2E8F0)),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.info_outline_rounded,
                    size: 18,
                    color: AppTheme.brown,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      notice,
                      style: _textStyle.copyWith(color: AppTheme.darkText),
                    ),
                  ),
                ],
              ),
            ),
          // Every state keeps the button's height, so starting or finishing a
          // request never shifts the messages below it.
          if (hasOlder)
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Center(
                child: loading
                    ? const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppTheme.brown,
                            ),
                          ),
                          SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              'Loading earlier messages...',
                              style: _textStyle,
                            ),
                          ),
                        ],
                      )
                    : error != null
                    ? Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Flexible(child: Text(error!, style: _textStyle)),
                          TextButton(
                            onPressed: onLoad,
                            child: const Text('Retry'),
                          ),
                        ],
                      )
                    : TextButton.icon(
                        onPressed: onLoad,
                        style: TextButton.styleFrom(
                          foregroundColor: AppTheme.brown,
                        ),
                        icon: const Icon(Icons.expand_less_rounded, size: 18),
                        label: const Text('Load earlier messages'),
                      ),
              ),
            ),
        ],
      ),
    );
  }
}

class _TypingBubble extends StatelessWidget {
  const _TypingBubble();
  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.only(top: 16, left: 60),
    child: Align(
      alignment: Alignment.centerLeft,
      child: SizedBox(
        width: 22,
        height: 22,
        child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.brown),
      ),
    ),
  );
}

class _ExplanationCard extends StatelessWidget {
  const _ExplanationCard({required this.explanation});
  final AssistantExplanation explanation;
  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: const Color(0xFFFFF8E6),
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: const Color(0xFFF4D998)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          explanation.title,
          style: const TextStyle(
            fontWeight: FontWeight.w700,
            color: AppTheme.darkText,
          ),
        ),
        const SizedBox(height: 6),
        ...explanation.points.map<Widget>((point) {
          const style = TextStyle(
            fontFamily: AppTheme.poppinsFont,
            fontSize: 12,
            height: 1.45,
            color: AppTheme.mutedText,
          );
          return Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              '• ${point.startsWith('Listed in the official Halal directory when checked on ') ? halalEvidenceLabel('officially_verified') : point}',
              style: style,
            ),
          );
        }),
        // This shows current Google details of a restaurant. Other explanations
        // are about how Nom Nom works. Aligned with the text above.
        if (explanation.kind == 'restaurant_reason')
          Transform.translate(
            offset: const Offset(-10, 0),
            child: const GoogleMapsAttribution(),
          ),
      ],
    ),
  );
}

/// A comparison made after a chat was reopened, from current Google details.
/// The message above it carries the title. Each point is either a restaurant
/// (its name, then "label: value" lines), a sentence, or a note.
class _ComparisonCard extends StatelessWidget {
  const _ComparisonCard({required this.points});
  final List<String> points;

  static const _text = TextStyle(
    fontFamily: AppTheme.poppinsFont,
    fontSize: 12,
    height: 1.45,
    color: AppTheme.darkText,
  );

  @override
  Widget build(BuildContext context) {
    final restaurants = points.where((point) => point.contains('\n')).toList();
    final others = points.where((point) => !point.contains('\n'));
    // Beside restaurants, every sentence is a note about them. Alone, the
    // sentences are the answer, and only these two are notes.
    bool isNote(String point) =>
        restaurants.isNotEmpty ||
        point.startsWith('These are current Google details') ||
        point.startsWith('The original Match scores');
    final answers = others.where((point) => !isNote(point)).toList();
    final notes = others.where(isNote).toList();
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (index, restaurant) in restaurants.indexed) ...[
            if (index > 0)
              const Divider(height: 25, thickness: 1, color: Color(0xFFE2E8F0)),
            ..._restaurant(restaurant.split('\n')),
          ],
          for (final (index, answer) in answers.indexed)
            Padding(
              padding: EdgeInsets.only(top: index == 0 ? 0 : 8),
              child: Text(answer, style: _text),
            ),
          if (notes.isNotEmpty) ...[
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
              decoration: BoxDecoration(
                color: const Color(0xFFFFFBEB),
                border: Border.all(color: const Color(0xFFF4D998)),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.info_outline_rounded,
                    size: 18,
                    color: AppTheme.brown,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      notes.join('\n'),
                      style: _text.copyWith(
                        fontSize: 11,
                        color: AppTheme.brown,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          // In the same corner as on restaurant cards.
          const Align(
            alignment: Alignment.centerRight,
            child: GoogleMapsAttribution(),
          ),
        ],
      ),
    );
  }

  Iterable<Widget> _restaurant(List<String> lines) sync* {
    yield Text(
      lines.first,
      style: _text.copyWith(fontSize: 14, fontWeight: FontWeight.w700),
    );
    for (final line in lines.skip(1)) {
      yield Padding(
        padding: const EdgeInsets.only(top: 6),
        child: _detail(line),
      );
    }
  }

  Widget _detail(String line) {
    final split = line.indexOf(': ');
    if (split < 0) return Text(line, style: _text);
    final label = line.substring(0, split);
    final value = line.substring(split + 2);
    final missing = value == 'Unavailable';
    final isPrice = label == 'Estimated price' || label == 'Google price level';
    return MergeSemantics(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Flexible(
            flex: 2,
            child: Text(
              label == 'Google reviews' ? 'Reviews' : label,
              style: _text.copyWith(color: AppTheme.mutedText),
            ),
          ),
          const SizedBox(width: 12),
          Flexible(
            flex: 3,
            child: Text(
              label == 'Google rating' && value.endsWith(' stars')
                  ? '⭐ ${value.substring(0, value.length - 6)}'
                  : value,
              textAlign: TextAlign.end,
              style: _text.copyWith(
                fontWeight: missing ? null : FontWeight.w500,
                color: missing
                    ? AppTheme.mutedText
                    : isPrice
                    ? AppTheme.brown
                    : null,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

String assistantRecommendationMatchLabel({
  required double? score,
  required bool singleCandidate,
}) => score == null
    ? (singleCandidate ? 'Recommended' : 'Not ranked')
    : '${(score * 100).round()}% Match';

class _RecommendationCard extends StatelessWidget {
  const _RecommendationCard({
    required this.item,
    required this.explanationContext,
    required this.onTap,
    required this.singleCandidate,
    this.groupAction,
    this.distanceFromUserKm,
  });
  final RecommendationResultItem item;
  final RecommendationExplanationContext explanationContext;
  final bool singleCandidate;
  final Widget? groupAction;

  /// Shown instead of the search distance when an answer measured from the
  /// user, so the card and the answer agree.
  final double? distanceFromUserKm;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final restaurant = item.restaurant;
    return _RestaurantCardFrame(
      onTap: onTap,
      photoName: safePhotoSourceUri(restaurant.photoGoogleMapsUri) == null
          ? null
          : restaurant.photoName,
      name: restaurant.name ?? 'Unnamed restaurant',
      details: [
        if (restaurant.rating != null) '⭐ ${restaurant.rating}',
        if (distanceFromUserKm case final km?)
          '${km.toStringAsFixed(1)} km from you'
        else if (item.distanceKm != null)
          '${item.distanceKm!.toStringAsFixed(1)} km',
        if (item.budgetGroup == 'alternative') 'Alternative',
      ],
      badge: assistantRecommendationMatchLabel(
        score: item.relativeCloseness,
        singleCandidate: singleCandidate,
      ),
      halal: HalalEvidenceLabel(status: item.halalStatus),
      trailing: groupAction,
      attributions: restaurant.photoAttributions
          .where((value) => value.displayName.isNotEmpty)
          .map(
            (value) => RestaurantPhotoAttribution(
              displayName: value.displayName,
              uri: value.uri,
            ),
          )
          .toList(growable: false),
      photoSource: restaurant.photoGoogleMapsUri,
      // The tip quotes the search distance, which would contradict this one.
      footer: distanceFromUserKm != null
          ? null
          : RecommendationTip(
              text: formatRecommendationReasons(explanationContext).short,
            ),
    );
  }
}

/// Restaurant card layout shared by live and restored recommendations.
class _RestaurantCardFrame extends StatelessWidget {
  const _RestaurantCardFrame({
    required this.onTap,
    required this.photoName,
    required this.name,
    required this.details,
    required this.badge,
    required this.attributions,
    required this.photoSource,
    this.halal,
    this.trailing,
    this.footer,
  });
  final VoidCallback onTap;
  final String? photoName;
  final String name;
  final List<String> details;
  final String badge;
  final Widget? halal;
  final Widget? trailing;
  final List<RestaurantPhotoAttribution> attributions;
  final String? photoSource;
  final Widget? footer;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.white,
    borderRadius: BorderRadius.circular(18),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: const Color(0xFFE2E8F0)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _RestaurantThumbnail(photoName: photoName),
                const SizedBox(width: 12),

                // Restaurant name, rating, distance and match or rank.
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontFamily: AppTheme.poppinsFont,
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.darkText,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        details.join('  ·  '),
                        style: const TextStyle(
                          fontFamily: AppTheme.poppinsFont,
                          fontSize: 11,
                          color: AppTheme.mutedText,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        badge,
                        style: const TextStyle(
                          fontFamily: AppTheme.poppinsFont,
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.brown,
                        ),
                      ),
                      if (halal != null) ...[const SizedBox(height: 3), halal!],
                    ],
                  ),
                ),

                ?trailing,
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
                      if (attributions.isNotEmpty)
                        GooglePhotoAttributionLabel(attributions: attributions),
                      const SizedBox(height: 2),
                      GooglePhotoSourceLink(source: photoSource),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                const GoogleMapsAttribution(),
              ],
            ),
            if (footer != null) ...[const SizedBox(height: 8), footer!],
          ],
        ),
      ),
    ),
  );
}

/// An earlier recommendation's restaurants (Phase 3F): the original order and
/// grouping, with current Google details fetched only when requested.
/// No Match percentage or explanation. Select for Group (Phase 3F.2B) only
/// through [groupActionFor], for loaded cards of a message with provenance.
class _HistoricalRecommendationSection extends StatefulWidget {
  const _HistoricalRecommendationSection({
    super.key,
    required this.references,
    required this.onOpen,
    this.groupActionFor,
  });
  final AssistantHistoricalRecommendation references;
  final void Function(Restaurant restaurant) onOpen;
  final Widget? Function(HistoricalPlaceSlot slot, Restaurant restaurant)?
  groupActionFor;

  @override
  State<_HistoricalRecommendationSection> createState() =>
      _HistoricalRecommendationSectionState();
}

class _HistoricalRecommendationSectionState
    extends State<_HistoricalRecommendationSection> {
  AssistantHistoricalRecommendationLoader? _loader;

  AssistantHistoricalRecommendationLoader _loaderFor() =>
      _loader ??= AssistantHistoricalRecommendationLoader(
        widget.references,
        context
                .getInheritedWidgetOfExactType<_HistoricalDetailsScope>()
                ?.loader ??
            _defaultHistoricalDetails,
      )..addListener(_changed);

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _loader?.removeListener(_changed);
    _loader?.dispose();
    super.dispose();
  }

  static const _caption = TextStyle(
    fontFamily: AppTheme.poppinsFont,
    fontSize: 11,
    color: AppTheme.mutedText,
  );

  @override
  Widget build(BuildContext context) {
    final references = widget.references;
    if (!references.available) {
      return const Padding(
        padding: EdgeInsets.only(top: 8),
        child: Text(
          'Restaurants from this earlier response are unavailable.',
          style: _caption,
        ),
      );
    }
    if (references.count == 0) return const SizedBox.shrink();
    final shown = historicalRecommendationDisplayCount(references);
    final loader = _loader;
    if (loader == null || loader.visibleCount == 0) {
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: OutlinedButton.icon(
          onPressed: () => _loaderFor().showMore(),
          icon: const Icon(Icons.history_rounded, size: 18),
          label: Text(
            'View $shown earlier '
            '${shown == 1 ? 'recommendation' : 'recommendations'}',
            style: const TextStyle(
              fontFamily: AppTheme.poppinsFont,
              fontSize: 12,
              color: AppTheme.brown,
            ),
          ),
          style: OutlinedButton.styleFrom(
            foregroundColor: AppTheme.brown,
            side: const BorderSide(color: Color(0xFFE2E8F0)),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
        ),
      );
    }
    final visible = loader.visible;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Text(
              'Earlier recommendations · ranks show Nom Nom\'s original '
              'recommendation order; restaurant details and distances are '
              'current.',
              style: _caption,
            ),
          ),
          for (final (index, slot) in visible.indexed) ...[
            if (slot.isAlternative &&
                (index == 0 || !visible[index - 1].isAlternative))
              const Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: Text('Alternatives', style: _caption),
              ),
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _HistoricalPlace(
                slot: slot,
                onOpen: widget.onOpen,
                onRetry: loader.canRetry ? () => loader.retry(slot) : null,
                groupActionFor: widget.groupActionFor,
                location: context
                    .getInheritedWidgetOfExactType<_HistoricalDetailsScope>()
                    ?.location,
              ),
            ),
          ],
          if (loader.hasMore)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: loader.canShowMore ? loader.showMore : null,
                style: TextButton.styleFrom(foregroundColor: AppTheme.brown),
                child: Text('Show more (${loader.remaining} remaining)'),
              ),
            ),
        ],
      ),
    );
  }
}

Future<Restaurant> _defaultHistoricalDetails(String placeId) async {
  final restaurant = historicalRestaurantFromDetails(
    await RestaurantService().getDetails(placeId),
  );
  if (restaurant.id != placeId) {
    throw const AssistantHistoricalPlaceUnavailable();
  }
  return restaurant;
}

class _HistoricalPlace extends StatelessWidget {
  const _HistoricalPlace({
    required this.slot,
    required this.onOpen,
    required this.onRetry,
    this.groupActionFor,
    this.location,
  });
  final HistoricalPlaceSlot slot;
  final void Function(Restaurant restaurant) onOpen;

  /// The screen's current GPS fix; a late or refreshed fix rebuilds the card.
  final ValueListenable<AssistantCurrentLocation?>? location;

  /// Null while the section is at its in-flight limit.
  final VoidCallback? onRetry;
  final Widget? Function(HistoricalPlaceSlot slot, Restaurant restaurant)?
  groupActionFor;

  @override
  Widget build(BuildContext context) {
    final restaurant = slot.restaurant;
    if (slot.status == HistoricalPlaceStatus.loaded && restaurant != null) {
      Widget card(AssistantCurrentLocation? current) {
        final distance = historicalDistanceLabel(current, restaurant);
        return _RestaurantCardFrame(
          onTap: () => onOpen(restaurant),
          photoName: safePhotoSourceUri(restaurant.photoGoogleMapsUri) == null
              ? null
              : restaurant.photoName,
          name: restaurant.name,
          details: [
            if (restaurant.rating != null) '⭐ ${restaurant.rating}',
            ?distance,
            if (slot.isAlternative) 'Alternative',
          ],
          badge: slot.rankLabel,
          trailing: groupActionFor?.call(slot, restaurant),
          attributions: restaurant.photoAttributions
              .where((value) => value.displayName.isNotEmpty)
              .toList(growable: false),
          photoSource: restaurant.photoGoogleMapsUri,
        );
      }

      final source = location;
      return source == null
          ? card(null)
          : ValueListenableBuilder<AssistantCurrentLocation?>(
              valueListenable: source,
              builder: (context, current, _) => card(current),
            );
    }
    final (message, retry) = switch (slot.status) {
      HistoricalPlaceStatus.unavailable => (
        'This restaurant is no longer available.',
        false,
      ),
      HistoricalPlaceStatus.failed => (
        'Current details could not be loaded.',
        true,
      ),
      _ => ('Loading current details…', false),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Row(
        children: [
          Text(
            slot.rankLabel,
            style: const TextStyle(
              fontFamily: AppTheme.poppinsFont,
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: AppTheme.brown,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(
                fontFamily: AppTheme.poppinsFont,
                fontSize: 11,
                color: AppTheme.mutedText,
              ),
            ),
          ),
          if (retry)
            TextButton(
              onPressed: onRetry,
              style: TextButton.styleFrom(foregroundColor: AppTheme.brown),
              child: const Text('Retry'),
            ),
        ],
      ),
    );
  }
}

class _HistoricalDetailsScope extends InheritedWidget {
  const _HistoricalDetailsScope({
    required this.loader,
    required this.location,
    required super.child,
  });
  final AssistantHistoricalDetailsLoader loader;
  final ValueListenable<AssistantCurrentLocation?> location;
  @override
  bool updateShouldNotify(_HistoricalDetailsScope oldWidget) => false;
}

class _PhotoUrlLoaderScope extends InheritedWidget {
  const _PhotoUrlLoaderScope({required this.loader, required super.child});
  final AssistantPhotoUrlLoader loader;
  @override
  bool updateShouldNotify(_PhotoUrlLoaderScope oldWidget) => false;
}

/// Requests a photo URL once per photo reference. Rebuilds of the
/// conversation reuse the pending or completed request; a different
/// reference starts a new request, and FutureBuilder ignores the previous
/// one, so a late response cannot appear on another restaurant card.
class _RestaurantThumbnail extends StatefulWidget {
  const _RestaurantThumbnail({this.photoName});
  final String? photoName;
  @override
  State<_RestaurantThumbnail> createState() => _RestaurantThumbnailState();
}

class _RestaurantThumbnailState extends State<_RestaurantThumbnail> {
  String? _requestedName;
  Future<String?>? _photoUrl;

  Future<String?> _photoUrlFor(String photoName) {
    if (_photoUrl == null || _requestedName != photoName) {
      final loader = context
          .getInheritedWidgetOfExactType<_PhotoUrlLoaderScope>()
          ?.loader;
      _requestedName = photoName;
      _photoUrl = loader == null
          ? RestaurantService().getPhotoUrl(photoName)
          : loader(photoName);
    }
    return _photoUrl!;
  }

  @override
  Widget build(BuildContext context) {
    final photoName = widget.photoName;
    if (photoName == null) {
      _requestedName = null;
      _photoUrl = null;
      return _fallback();
    }
    return FutureBuilder<String?>(
      future: _photoUrlFor(photoName),
      builder: (_, snapshot) {
        final url = snapshot.data;
        if (url == null) return _fallback();
        return ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Image.network(
            url,
            width: 68,
            height: 68,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => _fallback(),
          ),
        );
      },
    );
  }

  Widget _fallback() => Container(
    width: 68,
    height: 68,
    decoration: BoxDecoration(
      color: const Color(0xFFFFF3D6),
      borderRadius: BorderRadius.circular(12),
    ),
    alignment: Alignment.center,
    child: const Icon(Icons.restaurant_rounded, color: AppTheme.brown),
  );
}

class _PromptStrip extends StatelessWidget {
  const _PromptStrip({required this.prompts, required this.onSelected});
  final List<String> prompts;
  final ValueChanged<String> onSelected;
  @override
  Widget build(BuildContext context) => Container(
    height: 56,
    decoration: const BoxDecoration(color: Colors.transparent),
    child: ListView.separated(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
      itemCount: prompts.length,
      separatorBuilder: (_, _) => const SizedBox(width: 8),
      itemBuilder: (_, index) => ActionChip(
        onPressed: () => onSelected(prompts[index]),
        label: Text(prompts[index]),
        backgroundColor: Colors.white,
        side: const BorderSide(color: Color(0xFFE2E8F0)),
        labelStyle: const TextStyle(fontSize: 11, color: AppTheme.mutedText),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
    ),
  );
}

bool get _isDesktopPlatform =>
    defaultTargetPlatform == TargetPlatform.macOS ||
    defaultTargetPlatform == TargetPlatform.windows ||
    defaultTargetPlatform == TargetPlatform.linux;

class AssistantComposer extends StatelessWidget {
  const AssistantComposer({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.enabled,
    required this.onSend,
  });
  final TextEditingController controller;
  final FocusNode focusNode;
  final bool enabled;
  final VoidCallback onSend;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(18, 12, 18, 14),
    decoration: const BoxDecoration(color: Colors.white),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: Focus(
            canRequestFocus: false,
            onKeyEvent: (node, event) {
              if (!_isDesktopPlatform ||
                  event.logicalKey != LogicalKeyboardKey.enter ||
                  HardwareKeyboard.instance.isShiftPressed ||
                  HardwareKeyboard.instance.isControlPressed ||
                  HardwareKeyboard.instance.isAltPressed ||
                  HardwareKeyboard.instance.isMetaPressed ||
                  !controller.value.composing.isCollapsed) {
                return KeyEventResult.ignored;
              }
              if (event is KeyDownEvent &&
                  enabled &&
                  controller.text.trim().isNotEmpty) {
                onSend();
              }
              return event is KeyDownEvent || event is KeyRepeatEvent
                  ? KeyEventResult.handled
                  : KeyEventResult.ignored;
            },
            child: TextField(
              controller: controller,
              focusNode: focusNode,
              enabled: enabled,
              // Autofill must stay off: on web, disabling an autofill field
              // after the browser lost focus leaves it unable to accept text.
              autofillHints: null,
              minLines: 1,
              maxLines: 4,
              maxLength: 1000,
              textInputAction: TextInputAction.newline,
              style: const TextStyle(
                fontFamily: AppTheme.poppinsFont,
                fontSize: 12,
                color: AppTheme.darkText,
              ),
              decoration: InputDecoration(
                counterText: '',
                hintText: "Ask Nom Nom...",
                hintStyle: const TextStyle(
                  fontFamily: AppTheme.poppinsFont,
                  fontSize: 14,
                  color: Color(0xFF8FA4C5),
                ),
                isDense: true,
                filled: true,
                fillColor: Colors.white,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: const BorderSide(color: Color(0xFFF4D998)),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: const BorderSide(color: Color(0xFFF4D998)),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: const BorderSide(
                    color: AppTheme.brown,
                    width: 1.5,
                  ),
                ),
                disabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        IconButton.filled(
          tooltip: 'Send message',
          onPressed: enabled ? onSend : null,
          style: IconButton.styleFrom(
            backgroundColor: AppTheme.brown,
            disabledBackgroundColor: const Color(0xFFD6B4A3),
            minimumSize: const Size(48, 48),
          ),
          icon: const Icon(Icons.send_rounded, color: Colors.white, size: 18),
        ),
      ],
    ),
  );
}

class _CenteredState extends StatelessWidget {
  const _CenteredState({
    required this.mascot,
    required this.title,
    required this.message,
    this.onRetry,
  });
  final Widget mascot;
  final String title;
  final String message;
  final VoidCallback? onRetry;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(32, 20, 32, 90),
    child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        mascot,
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
        if (onRetry != null) ...[
          const SizedBox(height: 16),
          OutlinedButton(onPressed: onRetry, child: const Text('Try again')),
        ],
      ],
    ),
  );
}

/// Select for Group for one Assistant recommendation card.
///
/// - With only [revision] (older servers): the card must be from the
///   session's current revision, as before Phase 3F.2B.
/// - With [provenance]: the exact message and generation are sent and the
///   server resolves them from the stored message; earlier live and
///   restored cards are accepted only where the server allows it.
///
/// [checkOnDemand] cards make no request until the host opens the menu, so
/// earlier and restored cards do not each query eligibility when shown. They
/// show the menu only while the screen's shared [hostEligibility] says the
/// user hosts an eligible group; without it they show nothing.
class AssistantGroupAction extends StatefulWidget {
  const AssistantGroupAction({
    super.key,
    required this.service,
    required this.sessionId,
    this.revision,
    this.item,
    this.placeId,
    this.restaurantName,
    this.provenance,
    this.checkOnDemand = false,
    this.onOpenGroup,
    this.refreshSignal,
    this.activity,
    this.hostEligibility,
  }) : assert(item != null || placeId != null),
       assert(revision != null || provenance != null);
  final GroupDiningService service;
  final String sessionId;
  final int? revision;
  final RecommendationResultItem? item;
  final String? placeId;
  final String? restaurantName;
  final AssistantRecommendationProvenance? provenance;
  final bool checkOnDemand;
  final VoidCallback? onOpenGroup;
  final Listenable? refreshSignal;
  final ValueListenable<bool>? activity;
  final AssistantHostEligibility? hostEligibility;

  String get _placeId => placeId ?? item!.restaurant.placeId;
  String get _name => restaurantName ?? item?.restaurant.name ?? 'Restaurant';
  @override
  State<AssistantGroupAction> createState() => _AssistantGroupActionState();
}

class _AssistantGroupActionState extends State<AssistantGroupAction>
    with WidgetsBindingObserver {
  String? groupId;
  Map<String, dynamic>? contextData;
  Stream<dynamic>? groupStream;
  Stream<dynamic>? selectionStream;
  bool busy = false;
  bool validSession = true;
  StreamSubscription<String?>? subscription;
  AssistantGroupSelectionRequest? retryRequest;
  bool staleSelection = false;
  bool checkingStale = false;
  int requestGeneration = 0;
  bool _foreground = true;
  bool? _visible;
  bool _loadingContext = false;
  bool _reloadPending = false;
  bool _eligibilityVerified = false;
  bool _hadEligibleMenu = false;
  ValueListenable<bool>? _activitySource;
  final _menuAnchor = GlobalKey();
  bool get _active =>
      mounted && validSession && _foreground && _visible == true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    _foreground = assistantLifecycleIsForeground(
      WidgetsBinding.instance.lifecycleState,
    );
    widget.refreshSignal?.addListener(_refresh);
    if (widget.checkOnDemand) widget.hostEligibility?.attach();
    try {
      final uid = widget.service.uid;
      subscription = widget.service.accountChanges.listen(
        (next) {
          if (next != uid && mounted) _invalidateSession();
        },
        onError: (_) {
          if (mounted) _invalidateSession();
        },
      );
    } catch (_) {
      validSession = false;
    }
  }

  void _invalidateSession() {
    requestGeneration++;
    setState(() {
      validSession = false;
      _eligibilityVerified = false;
      _hadEligibleMenu = false;
      groupId = null;
      contextData = null;
      groupStream = null;
      selectionStream = null;
    });
  }

  void _refresh() {
    if (_active && !widget.checkOnDemand) _load();
  }

  /// Eligibility for this exact card. With provenance, the response must
  /// name the same message and generation or it is treated as stale.
  Future<Map<String, dynamic>> _context(String groupId) async {
    final provenance = widget.provenance;
    if (provenance == null) {
      return widget.service.assistantSelectionContext(
        groupId: groupId,
        sessionId: widget.sessionId,
        sessionRevision: widget.revision!,
        placeId: widget._placeId,
      );
    }
    try {
      return await widget.service.assistantSelectionContextForMessage(
        groupId: groupId,
        sessionId: widget.sessionId,
        messageId: provenance.messageId,
        generationId: provenance.generationId,
        placeId: widget._placeId,
        sessionRevision: widget.revision,
      );
    } on StateError {
      throw StateError(
        'The group or recommendation changed. Refresh and try again.',
      );
    }
  }

  void _visibilityChanged() {
    requestGeneration++;
    _eligibilityVerified = false;
    if (widget.checkOnDemand) {
      groupId = null;
      contextData = null;
      if (mounted) setState(() {});
      return;
    }
    if (_active) {
      _load();
    } else {
      // A suspended shared source must be resubscribed on return, even when
      // no frame was rendered while the app was in the background.
      groupStream = null;
      selectionStream = null;
      staleSelection = false;
      if (mounted) setState(() {});
    }
  }

  void _activityChanged() {
    final visible = _activitySource?.value ?? true;
    if (_visible != visible) {
      _visible = visible;
      _visibilityChanged();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final source =
        widget.activity ?? AssistantDestinationVisibility.maybeOf(context);
    if (_activitySource != source) {
      _activitySource?.removeListener(_activityChanged);
      _activitySource = source;
      _activitySource?.addListener(_activityChanged);
    }
    _activityChanged();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (kIsWeb && state == AppLifecycleState.inactive) {
      // Keep the watches and visible menu, but never act on stale eligibility.
      requestGeneration++;
      if (mounted) setState(() => _eligibilityVerified = false);
      return;
    }
    if (kIsWeb && state == AppLifecycleState.resumed && _foreground) {
      _refresh();
      return;
    }
    final foreground = assistantLifecycleIsForeground(state);
    if (_foreground != foreground) {
      _foreground = foreground;
      _visibilityChanged();
    }
  }

  @override
  void didUpdateWidget(covariant AssistantGroupAction oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshSignal != widget.refreshSignal) {
      oldWidget.refreshSignal?.removeListener(_refresh);
      widget.refreshSignal?.addListener(_refresh);
    }
    if (oldWidget.activity != widget.activity) {
      _activitySource?.removeListener(_activityChanged);
      _activitySource =
          widget.activity ?? AssistantDestinationVisibility.maybeOf(context);
      _activitySource?.addListener(_activityChanged);
      _activityChanged();
    }
    if (oldWidget.hostEligibility != widget.hostEligibility ||
        oldWidget.checkOnDemand != widget.checkOnDemand) {
      if (oldWidget.checkOnDemand) oldWidget.hostEligibility?.detach();
      if (widget.checkOnDemand) widget.hostEligibility?.attach();
    }
    if (oldWidget.sessionId != widget.sessionId ||
        oldWidget.revision != widget.revision ||
        oldWidget._placeId != widget._placeId ||
        oldWidget.provenance != widget.provenance ||
        oldWidget.checkOnDemand != widget.checkOnDemand ||
        oldWidget.service != widget.service) {
      requestGeneration++;
      _hadEligibleMenu = false;
      _eligibilityVerified = false;
      groupId = null;
      contextData = null;
      groupStream = null;
      selectionStream = null;
      _refresh();
    }
  }

  Future<void> _load() async {
    if (!_active) return;
    if (_loadingContext) {
      _reloadPending = true;
      _eligibilityVerified = false;
      if (mounted) setState(() {});
      return;
    }
    final generation = ++requestGeneration;

    setState(() {
      _loadingContext = true;
      _eligibilityVerified = false;
    });
    try {
      final id = await widget.service.activeGroup();
      if (!_active || generation != requestGeneration) {
        return;
      }
      if (id == null) {
        setState(() {
          groupId = null;
          contextData = null;
          _hadEligibleMenu = false;
        });
        return;
      }
      final data = await _context(id);
      if (!_active || generation != requestGeneration) {
        return;
      }

      if (data['confirmed'] == true) {
        setState(() {
          groupId = null;
          contextData = null;
          _hadEligibleMenu = false;
        });
        return;
      }
      setState(() {
        if (groupId != id) _hadEligibleMenu = false;
        if (groupId != id || groupStream == null || selectionStream == null) {
          groupStream = widget.service.assistantGroup(id);
          selectionStream = widget.service.assistantSelection(id);
        }
        groupId = id;
        contextData = data;
        staleSelection = false;
        _eligibilityVerified = true;
      });
    } catch (error) {
      if (_active && generation == requestGeneration) {
        final denied =
            error is FirebaseFunctionsException &&
            (error.code == 'permission-denied' ||
                error.code == 'unauthenticated' ||
                error.code == 'failed-precondition');
        setState(() {
          _eligibilityVerified = false;
          if (denied) {
            groupId = null;
            contextData = null;
            _hadEligibleMenu = false;
          }
        });
      }
    } finally {
      _loadingContext = false;
      final shouldReload = _reloadPending && _active;
      _reloadPending = false;
      if (shouldReload) {
        unawaited(_load());
      } else if (mounted) {
        setState(() {});
      }
    }
  }

  Future<void> _select() async {
    final id = groupId;
    if (busy ||
        id == null ||
        !_active ||
        !_eligibilityVerified ||
        _loadingContext) {
      return;
    }
    final actionGeneration = requestGeneration;
    bool stillActive() => _active && actionGeneration == requestGeneration;
    setState(() => busy = true);
    try {
      final context = await _context(id);
      if (!stillActive()) return;
      if (context['confirmed'] == true) {
        throw StateError(
          'Reopen voting before changing the confirmed restaurant.',
        );
      }
      final status = await widget.service.selectionStatus(id);
      if (!stillActive()) return;
      if (status['state'] == 'pending') {
        throw StateError(
          'The current restaurant needs dietary validation first.',
        );
      }
      final selection = status['selection'];
      final current = selection is Map ? selection : null;
      final currentId = current?['selectionId'] as String?;
      final replacing =
          currentId != null && current?['placeId'] != widget._placeId;
      final groupName = await widget.service.groupName(id);
      if (!stillActive()) return;
      final activeId = await widget.service.activeGroup();
      if (!mounted || !stillActive() || activeId != id) return;
      final confirmed = await showDialog<bool>(
        context: this.context,
        builder: (dialogContext) => AlertDialog(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          title: const Text(
            'Select for Group?',
            style: TextStyle(
              fontFamily: AppTheme.displayFont,
              fontSize: 25,
              color: AppTheme.darkText,
            ),
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Share this restaurant with your group for voting.',
                  style: TextStyle(
                    fontFamily: AppTheme.poppinsFont,
                    fontSize: 12,
                    color: AppTheme.mutedText,
                  ),
                ),
                const SizedBox(height: 14),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF7F5F1),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget._name,
                        style: const TextStyle(
                          fontFamily: AppTheme.poppinsFont,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.darkText,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          const Icon(
                            Icons.people_outline,
                            size: 16,
                            color: AppTheme.mutedText,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              'Group: $groupName',
                              style: const TextStyle(
                                fontFamily: AppTheme.poppinsFont,
                                fontSize: 12,
                                color: AppTheme.mutedText,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (replacing) ...[
                  const SizedBox(height: 12),
                  const Text(
                    'Selecting another restaurant will reset the current votes. All group members will need to vote again.',
                    style: TextStyle(
                      fontFamily: AppTheme.poppinsFont,
                      fontSize: 12,
                      color: AppTheme.brown,
                    ),
                  ),
                ],
                if (context['hasUnknownDietaryRequirements'] == true) ...[
                  const SizedBox(height: 12),
                  const Text(
                    'Some group dietary requirements are unknown. Please check with your group before dining.',
                    style: TextStyle(
                      fontFamily: AppTheme.poppinsFont,
                      fontSize: 12,
                      color: AppTheme.brown,
                    ),
                  ),
                ],
              ],
            ),
          ),
          actionsPadding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
          actions: [
            Row(
              children: [
                Expanded(
                  child: TextButton(
                    onPressed: () => Navigator.pop(dialogContext, false),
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
                      style: AppTheme.primaryButtonLabel.copyWith(fontSize: 13),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton(
                    onPressed: () => Navigator.pop(dialogContext, true),
                    style: FilledButton.styleFrom(
                      backgroundColor: AppTheme.brown,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: Text(
                      'Select',
                      style: AppTheme.primaryButtonLabel.copyWith(fontSize: 13),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
      if (confirmed != true || !stillActive()) return;
      final previous = retryRequest;
      final request =
          previous != null &&
              previous.groupId == id &&
              previous.generationId == context['generationId'] &&
              previous.messageId == context['messageId'] &&
              previous.groupVersion == context['groupVersion']
          ? previous
          : AssistantGroupSelectionRequest(
              groupId: id,
              sessionId: widget.sessionId,
              generationId: context['generationId'] as String,
              messageId: context['messageId'] as String,
              placeId: widget._placeId,
              groupVersion: context['groupVersion'] as int,
              expectedSelectionId: currentId,
            );
      retryRequest = request;
      await widget.service.selectAssistantRestaurant(request);
      if (!stillActive()) return;
      final activeAfterSelection = await widget.service.activeGroup();
      if (!stillActive() || activeAfterSelection != id) return;
      widget.onOpenGroup?.call();
    } catch (error) {
      if (mounted && stillActive()) {
        final message = error is StateError
            ? error.message
            : error is FirebaseFunctionsException &&
                  (error.code == 'aborted' ||
                      error.code == 'failed-precondition')
            ? 'The group or recommendation changed. Refresh and try again.'
            : error is FirebaseFunctionsException &&
                  error.code == 'permission-denied'
            ? 'You no longer have access to select for this group.'
            : 'Could not select this restaurant. Please try again.';
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(message)));
      }
    } finally {
      if (mounted && validSession) setState(() => busy = false);
    }
  }

  @override
  void dispose() {
    requestGeneration++;
    WidgetsBinding.instance.removeObserver(this);
    widget.refreshSignal?.removeListener(_refresh);
    _activitySource?.removeListener(_activityChanged);
    if (widget.checkOnDemand) widget.hostEligibility?.detach();
    subscription?.cancel();
    super.dispose();
  }

  /// On-demand cards: check the active group and this exact card only now,
  /// then offer Select for Group if the server accepted it.
  Future<void> _openOnDemand() async {
    if (busy || !_active || widget.hostEligibility?.value != true) return;
    final generation = ++requestGeneration;
    setState(() {
      busy = true;
      _eligibilityVerified = false;
    });
    // Losing host eligibility meanwhile hides the button and ends the check.
    bool current() =>
        _active &&
        generation == requestGeneration &&
        widget.hostEligibility?.value == true;
    String? message;
    var eligible = false;
    var recheckFeature = false;
    try {
      final id = await widget.service.activeGroup();
      if (!current()) return;
      if (id == null) {
        message = 'Host an open group to select restaurants for it.';
      } else {
        final data = await _context(id);
        if (!current()) return;
        if (data['confirmed'] == true) {
          message = 'Reopen voting before changing the confirmed restaurant.';
        } else {
          groupId = id;
          contextData = data;
          _eligibilityVerified = true;
          eligible = true;
        }
      }
    } catch (error) {
      if (!current()) return;
      // AI Group Selection may have been switched off (or the network is
      // down): after telling the user, re-check the shared state once.
      recheckFeature =
          error is FirebaseFunctionsException && error.code == 'unavailable';
      message = error is StateError
          ? error.message
          : error is FirebaseFunctionsException &&
                error.code == 'failed-precondition'
          ? 'This recommendation cannot be selected for your group right now.'
          : error is FirebaseFunctionsException &&
                (error.code == 'permission-denied' ||
                    error.code == 'unauthenticated')
          ? 'Only the host of an open group can select restaurants.'
          : 'Could not check this restaurant for your group. Please try again.';
    } finally {
      if (mounted && validSession) setState(() => busy = false);
    }
    if (!mounted || !current()) return;
    if (!eligible) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message!)));
      if (recheckFeature) widget.hostEligibility?.refresh();
      return;
    }
    final anchor = _menuAnchor.currentContext?.findRenderObject();
    final overlay = Overlay.of(context).context.findRenderObject();
    if (anchor is! RenderBox || overlay is! RenderBox) return;
    final choice = await showMenu<String>(
      context: context,
      color: Colors.white,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      position: RelativeRect.fromRect(
        Rect.fromPoints(
          anchor.localToGlobal(
            anchor.size.bottomLeft(Offset.zero),
            ancestor: overlay,
          ),
          anchor.localToGlobal(
            anchor.size.bottomRight(Offset.zero),
            ancestor: overlay,
          ),
        ),
        Offset.zero & overlay.size,
      ),
      items: const [_selectForGroupItem],
    );
    if (choice == 'select' && current()) await _select();
  }

  Widget _onDemandButton() => IconButton(
    key: _menuAnchor,
    tooltip: 'More actions',
    onPressed: busy ? null : _openOnDemand,
    icon: busy
        ? const SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: AppTheme.brown,
            ),
          )
        : const Icon(Icons.more_vert),
  );

  Widget _disabledMenu() => PopupMenuButton<String>(
    enabled: false,
    tooltip: 'More actions',
    icon: const Icon(Icons.more_vert),
    itemBuilder: (_) => const [
      PopupMenuItem(value: 'select', child: Text('Select for Group')),
    ],
  );

  @override
  Widget build(BuildContext context) {
    if (widget.checkOnDemand) {
      final eligibility = widget.hostEligibility;
      if (!_active || eligibility == null) return const SizedBox.shrink();
      return ValueListenableBuilder<bool>(
        valueListenable: eligibility,
        builder: (context, eligible, _) =>
            eligible ? _onDemandButton() : const SizedBox.shrink(),
      );
    }
    if (!_active || groupId == null || contextData == null) {
      return const SizedBox.shrink();
    }
    return StreamBuilder<dynamic>(
      stream: groupStream,
      builder: (context, groupSnapshot) {
        if (groupSnapshot.hasError) {
          _hadEligibleMenu = false;
          return const SizedBox.shrink();
        }
        if (groupSnapshot.connectionState != ConnectionState.active ||
            !groupSnapshot.hasData ||
            groupSnapshot.data.metadata.isFromCache) {
          return _hadEligibleMenu ? _disabledMenu() : const SizedBox.shrink();
        }
        if (!isEligibleAssistantHostGroup(
          groupSnapshot.data.data(),
          widget.service.uid,
        )) {
          _hadEligibleMenu = false;
          return const SizedBox.shrink();
        }
        return StreamBuilder<dynamic>(
          stream: selectionStream,
          builder: (context, selectionSnapshot) {
            if (selectionSnapshot.hasError) {
              if (!checkingStale && !staleSelection) {
                checkingStale = true;
                final id = groupId!;
                final generation = requestGeneration;
                WidgetsBinding.instance.addPostFrameCallback((_) async {
                  try {
                    final status = await widget.service
                        .assistantSelectionStatus(id);

                    if (_active && generation == requestGeneration) {
                      setState(() {
                        if (status['state'] == 'stale') {
                          staleSelection = true;
                        } else {
                          _hadEligibleMenu = false;
                        }
                      });
                    }
                  } catch (error) {
                    if (_active &&
                        generation == requestGeneration &&
                        error is FirebaseFunctionsException &&
                        (error.code == 'permission-denied' ||
                            error.code == 'unauthenticated')) {
                      setState(() {
                        _hadEligibleMenu = false;
                      });
                    }
                    // Unauthorized and network errors never imply an absent selection.
                  } finally {
                    checkingStale = false;
                  }
                });
              }
              if (!staleSelection) {
                return _hadEligibleMenu
                    ? _disabledMenu()
                    : const SizedBox.shrink();
              }
            } else if (selectionSnapshot.connectionState !=
                    ConnectionState.active ||
                !selectionSnapshot.hasData ||
                selectionSnapshot.data.metadata.isFromCache) {
              return _hadEligibleMenu
                  ? _disabledMenu()
                  : const SizedBox.shrink();
            }
            final selection = selectionSnapshot.hasError
                ? null
                : selectionSnapshot.data.data();
            if (selection is Map && selection['state'] == 'confirmed') {
              _hadEligibleMenu = false;
              return const SizedBox.shrink();
            }
            _hadEligibleMenu = true;

            return PopupMenuButton<String>(
              enabled: !busy && _eligibilityVerified && !_loadingContext,
              tooltip: 'More actions',
              icon: const Icon(Icons.more_vert),
              color: Colors.white,
              surfaceTintColor: Colors.transparent,
              position: PopupMenuPosition.under,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
              onOpened: () async {
                final generation = requestGeneration;
                setState(() => _eligibilityVerified = false);
                try {
                  final checked = await _context(groupId!);
                  if (_active && generation == requestGeneration) {
                    setState(() {
                      if (checked['confirmed'] == true) {
                        groupId = null;
                        contextData = null;
                        _hadEligibleMenu = false;
                      } else {
                        contextData = checked;
                        _eligibilityVerified = true;
                      }
                    });
                  }
                } catch (error) {
                  if (_active && generation == requestGeneration) {
                    final denied =
                        error is FirebaseFunctionsException &&
                        (error.code == 'permission-denied' ||
                            error.code == 'unauthenticated' ||
                            error.code == 'failed-precondition');
                    setState(() {
                      _eligibilityVerified = false;
                      if (denied) {
                        groupId = null;
                        contextData = null;
                        _hadEligibleMenu = false;
                      }
                    });
                  }
                }
              },
              onSelected: (_) => _select(),
              itemBuilder: (_) => const [_selectForGroupItem],
            );
          },
        );
      },
    );
  }
}

const _selectForGroupItem = PopupMenuItem<String>(
  value: 'select',
  child: Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(Icons.people_outline, color: AppTheme.brown, size: 20),
      SizedBox(width: 10),
      Text(
        'Select for Group',
        style: TextStyle(
          fontFamily: AppTheme.poppinsFont,
          fontSize: 13,
          color: AppTheme.darkText,
        ),
      ),
    ],
  ),
);