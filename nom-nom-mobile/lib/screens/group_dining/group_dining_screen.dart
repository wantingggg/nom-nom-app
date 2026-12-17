import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../models/malaysian_area.dart';
import '../../models/restaurant_cuisine.dart';
import '../../services/group_dining_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/nom_nom_mascot.dart';
import '../../widgets/nom_nom_confirmation_dialog.dart';
import '../../widgets/nom_nom_page_header.dart';
import '../../widgets/scrolling_page.dart';
import '../home/location_picker_screen.dart';
import 'group_matching_screen.dart';
import 'group_session.dart';
import 'selected_restaurant_card.dart';

String groupError(Object error) {
  if (error is FirebaseFunctionsException) {
    switch (error.code) {
      case 'not-found':
        return 'This invitation is invalid or the group is closed.';
      case 'permission-denied':
        return 'This group is closed or unavailable.';
      case 'resource-exhausted':
        return 'Please wait before trying again.';
      case 'unauthenticated':
        return 'Please sign in again.';
      case 'invalid-argument':
        return 'Please check your details and try again.';
      case 'failed-precondition':
        return 'Your active group needs attention. Please contact support.';
    }
  }
  return 'Could not connect. Please try again.';
}

class GroupDiningScreen extends StatefulWidget {
  const GroupDiningScreen({super.key, this.service, this.embedded = false});
  final GroupDiningService? service;
  final bool embedded;
  @override
  State<GroupDiningScreen> createState() => _GroupDiningScreenState();
}

class _GroupDiningScreenState extends State<GroupDiningScreen> {
  late final GroupDiningService service =
      widget.service ?? GroupDiningService();
  final name = TextEditingController();
  final code = TextEditingController();
  MalaysianArea? area;
  bool busy = false;
  bool restoring = true;
  bool restoreFailed = false;
  String? error;
  @override
  void initState() {
    super.initState();
    _restore();
  }

  Future<void> _restore() async {
    setState(() {
      restoring = true;
      restoreFailed = false;
      error = null;
    });
    try {
      final account = service.uid;
      final id = await service.activeGroup();
      if (!mounted) return;
      if (service.uid != account) throw StateError('Account changed.');
      if (id != null) {
        await _openRoom(id);
        return;
      }
      setState(() => restoring = false);
    } catch (e) {
      if (mounted) {
        setState(() {
          restoring = false;
          restoreFailed = true;
          error = groupError(e);
        });
      }
    }
  }

  Future<void> _openRoom(String id) async {
    await Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => GroupRoomScreen(
          service: service,
          groupId: id,
          embedded: widget.embedded,
        ),
      ),
    );
  }

  Future<void> _submit(bool host) async {
    if (busy) return;
    if (host && (name.text.trim().isEmpty || area == null)) {
      setState(() => error = 'Enter a group name and choose a location.');
      return;
    }
    if (!host && !RegExp(r'^[0-9]{6}$').hasMatch(code.text)) {
      setState(() => error = 'Enter the 6-digit invitation code.');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final account = service.uid;
      final id = await service.call(
        host
            ? {
                'action': 'create',
                'name': name.text.trim(),
                'location': {
                  'latitude': area!.latitude,
                  'longitude': area!.longitude,
                  'label': area!.name,
                },
              }
            : {'action': 'join', 'code': code.text.trim()},
      );
      if (!mounted || service.uid != account) return;
      await service.remember(id);
      if (mounted && service.uid == account) await _openRoom(id);
    } catch (e) {
      if (mounted) setState(() => error = groupError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void dispose() {
    name.dispose();
    code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: AppTheme.background,
    body: SafeArea(
      child: ScrollingPage(
        header: _GroupDiningHeader(
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      'Cozy Group Dining Room',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTheme.brandName.copyWith(
                        fontSize: 20,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                  ),
                  const SizedBox(width: 7),
                  const NomNomGroupDiningMascot(size: 28),
                ],
              ),
              const SizedBox(height: 10),
              const Text(
                'Create a dining room or join friends.',
                style: TextStyle(
                  fontFamily: AppTheme.poppinsFont,
                  fontSize: 12,
                  fontWeight: FontWeight.w400,
                  color: AppTheme.mutedText,
                ),
              ),
            ],
          ),
        ),
        sliver: restoring
            ? const SliverCentered(child: CircularProgressIndicator())
            : restoreFailed
            ? SliverCentered(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(error ?? 'Could not restore your group.'),
                    TextButton(onPressed: _restore, child: const Text('Try again')),
                  ],
                ),
              )
            : SliverPaddedList(
                padding: const EdgeInsets.all(20),
                children: [
                  if (error != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text(
                        error!,
                        style: const TextStyle(color: Colors.red),
                      ),
                    ),
                  _card(
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _heading(
                          'Host a Group',
                          'Create a dining room and share the code with friends.',
                          Icons.add,
                          const Color(0xFFFFF1BD),
                        ),
                        const SizedBox(height: 16),
                        SizedBox(
                          height: 48,
                          child: TextField(
                            key: const Key('group-name-field'),
                            controller: name,
                            maxLength: 60,
                            textAlignVertical: TextAlignVertical.center,
                            style: const TextStyle(
                              fontFamily: AppTheme.poppinsFont,
                              fontSize: 14,
                              color: AppTheme.darkText,
                            ),
                            decoration: _entryInputDecoration('Enter group name'),
                          ),
                        ),
                        const SizedBox(height: 10),
                        _LocationField(
                          label: area?.name,
                          onTap: busy
                              ? null
                              : () async {
                                  final selected = await Navigator.of(context)
                                      .push<LocationPickerSelection>(
                                        MaterialPageRoute(
                                          builder: (_) => LocationPickerScreen(
                                            selectedArea: area?.name ?? '',
                                            useCurrentLocation: false,
                                          ),
                                        ),
                                      );

                                  if (selected?.area != null && mounted) {
                                    setState(() => area = selected!.area);
                                  }

                                  if (selected?.useCurrentLocation == true &&
                                      mounted) {
                                    setState(
                                      () => error =
                                          'Please choose an area for the shared location.',
                                    );
                                  }
                                },
                        ),
                        const SizedBox(height: 14),
                        _entryButton(
                          busy ? 'Please wait...' : 'Create Group',
                          busy ? null : () => _submit(true),
                        ),
                      ],
                    ),
                    _entryCardBorder,
                  ),
                  const SizedBox(height: 14),
                  _card(
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _heading(
                          'Join a Table',
                          'Enter a room code to join an existing group.',
                          Icons.confirmation_number_outlined,
                          const Color(0xFFFFF3D6),
                        ),
                        const SizedBox(height: 16),
                        SizedBox(
                          height: 48,
                          child: TextField(
                            key: const Key('group-code-field'),
                            controller: code,
                            keyboardType: TextInputType.number,
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly,
                            ],
                            maxLength: 6,
                            textAlignVertical: TextAlignVertical.center,
                            style: const TextStyle(
                              fontFamily: AppTheme.poppinsFont,
                              fontSize: 14,
                              color: AppTheme.darkText,
                            ),
                            decoration: _entryInputDecoration('Enter 6-digit code'),
                          ),
                        ),
                        const SizedBox(height: 14),
                        _entryButton(
                          busy ? 'Please wait...' : 'Join Group',
                          busy ? null : () => _submit(false),
                          outlined: true,
                        ),
                      ],
                    ),
                    _entryCardBorder,
                  ),
                ],
              ),
      ),
    ),
  );
}

/// The top of the Group Dining entry and room. It scrolls with the page, and
/// shows a back button when the page was opened from another one.
class _GroupDiningHeader extends StatelessWidget {
  const _GroupDiningHeader({required this.title});

  final Widget title;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 76,
    child: AppBar(
      primary: false,
      toolbarHeight: 76,
      centerTitle: false,
      scrolledUnderElevation: 0,
      surfaceTintColor: Colors.transparent,
      backgroundColor: AppTheme.background,
      title: title,
    ),
  );
}

Widget _card(Widget child, [Color border = const Color(0xFFE3EAF1)]) =>
    Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: border),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Material(color: Colors.transparent, child: child),
    );

/// The warm neutral border of the Host and Join cards. The group room keeps
/// [_card]'s default border.
const _entryCardBorder = Color(0xFFE5E0DA);

/// The Login screen's input style: pale yellow border, brown when focused.
InputDecoration _entryInputDecoration(String hint) {
  final border = OutlineInputBorder(
    borderRadius: BorderRadius.circular(20),
    borderSide: const BorderSide(color: Color(0xFFF4D998)),
  );
  return InputDecoration(
    hintText: hint,
    hintStyle: const TextStyle(
      fontFamily: AppTheme.poppinsFont,
      fontSize: 14,
      color: AppTheme.mutedText,
    ),
    counterText: '',
    isDense: true,
    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    filled: true,
    fillColor: AppTheme.background,
    border: border,
    enabledBorder: border,
    focusedBorder: border.copyWith(
      borderSide: const BorderSide(color: AppTheme.brown, width: 1.5),
    ),
  );
}

/// Create Group is solid brown; Join Group is outlined brown.
Widget _entryButton(
  String text,
  VoidCallback? onPressed, {
  bool outlined = false,
}) {
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(22));
  final label = Text(
    text,
    style: AppTheme.primaryButtonLabel.copyWith(fontSize: 14),
  );
  return SizedBox(
    width: double.infinity,
    height: 48,
    child: outlined
        ? OutlinedButton(
            onPressed: onPressed,
            style: OutlinedButton.styleFrom(
              foregroundColor: AppTheme.brown,
              side: BorderSide(
                color: onPressed == null
                    ? AppTheme.brown.withValues(alpha: 0.4)
                    : AppTheme.brown,
                width: 1.5,
              ),
              shape: shape,
            ),
            child: label,
          )
        : FilledButton(
            onPressed: onPressed,
            style: FilledButton.styleFrom(
              backgroundColor: AppTheme.brown,
              foregroundColor: Colors.white,
              disabledBackgroundColor: AppTheme.brown.withValues(alpha: 0.6),
              disabledForegroundColor: Colors.white,
              shape: shape,
            ),
            child: label,
          ),
  );
}

/// Choose shared location: a tappable field showing the chosen area.
class _LocationField extends StatelessWidget {
  const _LocationField({required this.label, required this.onTap});

  final String? label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: const Color(0xFFFFFCF7),
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(20),
      side: const BorderSide(color: _entryCardBorder),
    ),
    child: InkWell(
      key: const Key('choose-shared-location'),
      borderRadius: BorderRadius.circular(20),
      onTap: onTap,
      child: SizedBox(
        height: 48,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            children: [
              const Icon(
                Icons.location_on_outlined,
                size: 20,
                color: AppTheme.brown,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label ?? 'Choose shared location',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: AppTheme.poppinsFont,
                    fontSize: 13,
                    fontWeight: label == null
                        ? FontWeight.w500
                        : FontWeight.w600,
                    color: label == null
                        ? AppTheme.mutedText
                        : AppTheme.darkText,
                  ),
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                size: 22,
                color: onTap == null ? const Color(0xFFC7B8AE) : AppTheme.brown,
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

Widget _heading(String title, String description, IconData icon, Color color) =>
    Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(icon, color: AppTheme.brown),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: AppTheme.brandName.copyWith(
                  fontSize: 18,
                  fontWeight: FontWeight.w400,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                description,
                style: const TextStyle(
                  fontFamily: AppTheme.poppinsFont,
                  fontSize: 12,
                  color: AppTheme.mutedText,
                ),
              ),
            ],
          ),
        ),
      ],
    );

class GroupRoomScreen extends StatefulWidget {
  const GroupRoomScreen({
    super.key,
    required this.service,
    required this.groupId,
    this.embedded = false,
  });
  final GroupDiningService service;
  final String groupId;
  final bool embedded;
  @override
  State<GroupRoomScreen> createState() => _GroupRoomScreenState();
}

class _GroupRoomScreenState extends State<GroupRoomScreen>
    with WidgetsBindingObserver {
  bool busy = false;
  bool navigatingToEntry = false;
  bool matching = false;
  bool checkingMatch = false;
  String matchState = 'loading';
  String? matchError;
  Timer? matchTimer;
  bool? _destinationVisible;
  bool _foreground = true;
  int _statusGeneration = 0;
  StreamSubscription<String?>? _accountSubscription;
  late final GroupSession _session;
  late final groupStream = widget.service.group(widget.groupId);
  late final memberStream = widget.service.members(widget.groupId);

  @override
  void initState() {
    super.initState();
    _session = GroupSession(widget.service);
    WidgetsBinding.instance.addObserver(this);
    _foreground =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    _accountSubscription = widget.service.accountChanges.listen((uid) {
      if (uid != _session.uid) _endSession();
    }, onError: (_) => _endSession());
  }

  /// Hides the room and stops its requests. Splash is opened by Home.
  void _endSession() {
    _session.end();
    _updatePolling();
    if (mounted) setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = TickerMode.valuesOf(context).enabled;
    if (_destinationVisible == visible) return;
    _destinationVisible = visible;
    _updatePolling();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final foreground = state == AppLifecycleState.resumed;
    if (_foreground == foreground) return;
    _foreground = foreground;
    _updatePolling();
  }

  bool get _canPoll =>
      mounted &&
      _session.isCurrent &&
      _foreground &&
      _destinationVisible == true;

  void _updatePolling() {
    _statusGeneration++;
    matchTimer?.cancel();
    matchTimer = null;
    if (_canPoll) {
      unawaited(refreshMatch());
      matchTimer = Timer.periodic(
        const Duration(seconds: 5),
        (_) => refreshMatch(),
      );
    }
  }

  Future<void> refreshMatch() async {
    if (!_canPoll || checkingMatch || matching) return;
    checkingMatch = true;
    final generation = _statusGeneration;
    try {
      final result = await widget.service.recommendations(
        'status',
        widget.groupId,
      );
      if (_canPoll && generation == _statusGeneration) {
        setState(() {
          if (matchState == 'error') matchError = null;
          matchState = result['state'] as String? ?? 'idle';
        });
      }
    } catch (_) {
      if (_canPoll && generation == _statusGeneration) {
        setState(() {
          matchState = 'error';
          matchError = 'Unable to check recommendations. Please try again.';
        });
      }
    } finally {
      checkingMatch = false;
      if (_canPoll && generation != _statusGeneration) {
        unawaited(refreshMatch());
      }
    }
  }

  Future<void> openRecommendations(
    Map<String, dynamic> group, {
    Map<String, dynamic>? generated,
  }) async {
    if (!_session.isCurrent) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => GroupRecommendationsScreen(
          service: widget.service,
          groupId: widget.groupId,
          location: group['location'] as Map?,
          generated: generated,
        ),
      ),
    );
    if (mounted) await refreshMatch();
  }

  Future<void> generateRecommendations(Map<String, dynamic> group) async {
    if (matching || !_session.isCurrent) return;
    setState(() {
      matching = true;
      matchError = null;
    });
    try {
      final result = await widget.service.recommendations(
        'generate',
        widget.groupId,
      );
      if (result['error'] != null ||
          ![
            'ranked',
            'unranked',
            'no_eligible_candidates',
          ].contains(result['status'])) {
        throw StateError('Matching failed.');
      }
      if (mounted && _session.isCurrent) {
        await openRecommendations(group, generated: result);
      }
    } catch (_) {
      if (mounted) {
        setState(
          () =>
              matchError = 'Matching could not be completed. Please try again.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => matching = false);
        await refreshMatch();
      }
    }
  }

  @override
  void dispose() {
    _statusGeneration++;
    WidgetsBinding.instance.removeObserver(this);
    _accountSubscription?.cancel();
    matchTimer?.cancel();
    super.dispose();
  }

  void _returnToEntry() {
    if (!mounted || navigatingToEntry) return;
    navigatingToEntry = true;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) =>
            GroupDiningScreen(service: widget.service, embedded: true),
      ),
    );
  }

  Widget _unavailableRoom(String message, {bool automatic = true}) {
    if (automatic && !busy && !navigatingToEntry) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && ModalRoute.of(context)?.isCurrent == true) {
          _returnToEntry();
        }
      });
    }
    return SliverCentered(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(message),
          TextButton(
            onPressed: busy ? null : _returnToEntry,
            child: const Text('Return to Group Dining'),
          ),
        ],
      ),
    );
  }

  void _openPreferences() {
    if (!_session.isCurrent) return;
    // Opened once, while signed in, rather than on each rebuild of the page.
    final preferences = widget.service.preferences(widget.groupId);
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
          stream: preferences,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return const Scaffold(
                body: Center(child: Text('Unable to load preferences.')),
              );
            }
            if (!snapshot.hasData || snapshot.data!.metadata.isFromCache) {
              return const Scaffold(
                body: Center(child: CircularProgressIndicator()),
              );
            }
            return GroupPreferencesScreen(
              service: widget.service,
              groupId: widget.groupId,
              initial: snapshot.data!.data(),
            );
          },
        ),
      ),
    );
  }

  /// Nothing is sent unless the user confirms.
  Future<void> confirmLeave(bool isHost) async {
    if (busy || !_session.isCurrent) return;
    final confirmed = await showNomNomConfirmationDialog(
      context,
      title: isHost ? 'Close group?' : 'Leave group?',
      description: isHost
          ? 'This closes the group for every member and clears its recommendations and votes. This can’t be undone.'
          : 'You’ll be removed from this group and will need to join again to take part.',
      confirmLabel: isHost ? 'Close & Leave' : 'Leave Group',
      destructive: true,
    );
    if (!confirmed || !mounted || busy) return;
    await action('leave');
  }

  Future<void> action(String action) async {
    if (!_session.isCurrent) return;
    setState(() => busy = true);
    try {
      await widget.service.call({'action': action, 'groupId': widget.groupId});
      if (!mounted || !_session.isCurrent) return;
      if (action == 'leave') {
        await widget.service.remember(null);
        if (!mounted || !_session.isCurrent) return;
        if (widget.embedded) {
          _returnToEntry();
        } else {
          Navigator.pop(context);
        }
      }
    } catch (e) {
      if (mounted && _session.isCurrent) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(groupError(e))));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: AppTheme.background,
    // Keeps the room below the status bar once the header has scrolled away.
    body: SafeArea(
      child: ScrollingPage(
        header: _GroupDiningHeader(
          title: Transform.translate(
            offset: const Offset(0, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        'Cozy Group Dining Room',
                        style: AppTheme.brandName.copyWith(
                          fontSize: 20,
                          fontWeight: FontWeight.w400,
                        ),
                      ),
                    ),
                    const SizedBox(width: 7),
                    const NomNomGroupDiningMascot(size: 28),
                  ],
                ),
                const SizedBox(height: 8),
                const Text(
                  'Create a dining room or join friends.',
                  style: TextStyle(
                    fontFamily: AppTheme.poppinsFont,
                    fontSize: 12,
                    fontWeight: FontWeight.w400,
                    color: AppTheme.mutedText,
                  ),
                ),
              ],
            ),
          ),
        ),
        sliver: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
          stream: groupStream,
          builder: (context, groupSnap) {
            if (!_session.isCurrent) return const SliverToBoxAdapter();
            if (groupSnap.hasError) {
              final error = groupSnap.error;
              if (widget.embedded &&
                  error is FirebaseException &&
                  error.code == 'permission-denied') {
                return _unavailableRoom(
                  'Group unavailable. Check your connection or membership.',
                  automatic: false,
                );
              }
              return const SliverCentered(
                child: Text(
                  'Group unavailable. Check your connection or membership.',
                ),
              );
            }
            if (!groupSnap.hasData) {
              return const SliverCentered(child: CircularProgressIndicator());
            }
            final group = groupSnap.data!.data();
            if (group == null) {
              if (widget.embedded && groupSnap.data!.metadata.isFromCache) {
                return const SliverCentered(
                  child: Text('Checking group status...'),
                );
              }
              if (widget.embedded) return _unavailableRoom('Group unavailable.');
              return const SliverCentered(child: Text('Group unavailable.'));
            }
            final active = group['status'] == 'open';
            if (!active && widget.embedded) {
              if (groupSnap.data!.metadata.isFromCache) {
                return const SliverCentered(
                  child: Text('Checking group status...'),
                );
              }
              return _unavailableRoom('This group is closed.');
            }
            return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: memberStream,
              builder: (context, memberSnap) {
                if (!_session.isCurrent) return const SliverToBoxAdapter();
                if (memberSnap.hasError) {
                  return const SliverCentered(
                    child: Text('Unable to load members.'),
                  );
                }
                if (!memberSnap.hasData) {
                  return const SliverCentered(
                    child: CircularProgressIndicator(),
                  );
                }
                final members = memberSnap.data!.docs;
                final own = members.where((m) => m.id == _session.uid).toList();
                final consistent =
                    !groupSnap.data!.metadata.isFromCache &&
                    !memberSnap.data!.metadata.isFromCache &&
                    members.length == group['memberCount'] &&
                    members.where((m) => m.data()['ready'] == true).length ==
                        group['readyCount'];
                final ready =
                    active &&
                    consistent &&
                    members.length >= 2 &&
                    members.every((m) => m.data()['ready'] == true) &&
                    group['allReady'] == true;
                final isHost = group['hostUid'] == _session.uid;
                final ownReady =
                    own.isNotEmpty && own.first.data()['ready'] == true;
                return _RoomContent(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _card(
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    group['name'] as String? ?? 'Group',
                                    style: AppTheme.brandName.copyWith(
                                      fontSize: 20,
                                      fontWeight: FontWeight.w400,
                                    ),
                                  ),
                                ),
                                const NomNomGroupDiningMascot(size: 40),
                              ],
                            ),
                            Text(
                              'Hosted by ${group['hostName'] ?? 'Member'} · ${members.length} ${members.length == 1 ? 'member' : 'members'}',
                              style: const TextStyle(
                                fontFamily: AppTheme.poppinsFont,
                                fontSize: 12,
                                color: AppTheme.mutedText,
                              ),
                            ),
                            SizedBox(height: 4),
                            if (group['location'] is Map &&
                                (group['location'] as Map)['label'] is String)
                              Text(
                                '📍 ${(group['location'] as Map)['label']}',
                                style: const TextStyle(
                                  fontFamily: AppTheme.poppinsFont,
                                  fontSize: 12,
                                  color: AppTheme.mutedText,
                                ),
                              ),
                            const SizedBox(height: 16),
                            Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: const Color(0xFFFFFAE8),
                                border: Border.all(
                                  color: const Color(0xFFFFD66B),
                                ),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        const Text(
                                          'DINING GROUP CODE',
                                          style: TextStyle(
                                            fontFamily: AppTheme.poppinsFont,
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                            color: AppTheme.brown,
                                          ),
                                        ),
                                        const SizedBox(height: 3),
                                        SelectableText(
                                          '${group['code'] ?? ''}',
                                          style: const TextStyle(
                                            fontFamily: AppTheme.poppinsFont,
                                            fontSize: 20,
                                            fontWeight: FontWeight.w700,
                                            color: AppTheme.darkText,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  SizedBox(
                                    width: 130,
                                    height: 40,
                                    child: FilledButton(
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
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                        ),
                                      ),
                                      onPressed: () {
                                        Clipboard.setData(
                                          ClipboardData(
                                            text: group['code'] as String? ?? '',
                                          ),
                                        );
                                        ScaffoldMessenger.of(
                                          context,
                                        ).showSnackBar(
                                          const SnackBar(
                                            content: Text('Code copied'),
                                          ),
                                        );
                                      },
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Icon(Icons.copy, size: 17),
                                          const SizedBox(width: 6),
                                          Flexible(
                                            child: Text(
                                              'Copy Code',
                                              overflow: TextOverflow.ellipsis,
                                              style: AppTheme.primaryButtonLabel
                                                  .copyWith(fontSize: 13),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 12),
                            OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: const Color(0xFFB42345),
                                backgroundColor: const Color(0xFFFFF1F3),
                                side: const BorderSide(color: Color(0xFFFFC7D0)),
                                textStyle: const TextStyle(
                                  fontFamily: AppTheme.poppinsFont,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 0.5,
                                ),
                              ),
                              onPressed: busy || !active
                                  ? null
                                  : () => confirmLeave(isHost),
                              child: Text(
                                isHost ? 'Close & Leave Group' : 'Leave Group',
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      if (!active)
                        const Text('This group is closed.')
                      else ...[
                        _card(
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Container(
                                    width: 48,
                                    height: 48,
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: const Color(0xFFFACC15),
                                        width: 1,
                                      ),
                                      color: const Color(0xFFFEF3C7),
                                    ),
                                    child: NomNomProfileMascot(size: 44),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'Your Preference Status',
                                          style: AppTheme.brandName.copyWith(
                                            fontSize: 16,
                                          ),
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          ownReady
                                              ? 'Your dining preferences are ready for group matching.'
                                              : 'Set your dining preferences to get ready.',
                                          style: const TextStyle(
                                            fontFamily: AppTheme.poppinsFont,
                                            fontSize: 12,
                                            color: AppTheme.mutedText,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  _roomStatus(ownReady),
                                ],
                              ),
                              const SizedBox(height: 12),
                              SizedBox(
                                width: double.infinity,
                                height: 40,
                                child: FilledButton(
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
                                  onPressed: busy || own.isEmpty
                                      ? null
                                      : _openPreferences,
                                  child: Text(
                                    ownReady
                                        ? 'Edit Preferences'
                                        : 'Set Preferences',
                                    style: AppTheme.primaryButtonLabel.copyWith(
                                      fontSize: 13,
                                    ),
                                  ),
                                ),
                              ),
                              if (ownReady)
                                Align(
                                  alignment: Alignment.center,
                                  child: TextButton(
                                    onPressed: busy
                                        ? null
                                        : () => action('unready'),
                                    style: TextButton.styleFrom(
                                      padding: EdgeInsets.zero,
                                      foregroundColor: AppTheme.brown,
                                      overlayColor: Colors.transparent,
                                      textStyle: const TextStyle(
                                        fontFamily: AppTheme.poppinsFont,
                                        fontSize: 13,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                    child: const Text('Change to Not Ready'),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 18),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Group Members',
                                style: AppTheme.brandName.copyWith(fontSize: 18),
                              ),
                            ),
                            Text(
                              consistent
                                  ? '${members.where((m) => m.data()['ready'] == true).length}/${members.length} Ready'
                                  : 'Syncing',
                              style: const TextStyle(
                                fontFamily: AppTheme.poppinsFont,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.brown,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        LayoutBuilder(
                          builder: (context, constraints) {
                            final columns = constraints.maxWidth >= 320 ? 2 : 1;
                            final width =
                                (constraints.maxWidth - (columns - 1) * 8) /
                                columns;
                            return Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                for (final member in members)
                                  SizedBox(
                                    width: width,
                                    child: _roomMember(
                                      member.data()['name'] as String? ??
                                          'Member',
                                      member.id == _session.uid,
                                      member.data()['ready'] == true,
                                    ),
                                  ),
                              ],
                            );
                          },
                        ),
                        if (group['version'] is int) ...[
                          const SizedBox(height: 18),
                          GroupSelectedRestaurant(
                            key: ValueKey(
                              'selected-${group['version']}-${widget.groupId}',
                            ),
                            service: widget.service,
                            groupId: widget.groupId,
                            groupVersion: group['version'] as int,
                            location: group['location'] as Map?,
                            members: [
                              for (final member in members)
                                {
                                  'id': member.id,
                                  'name':
                                      member.data()['name'] as String? ??
                                      'Member',
                                },
                            ],
                            isHost: isHost,
                          ),
                        ],
                        const SizedBox(height: 12),
                        _card(
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              const Center(child: NomNomThinkingMascot(size: 50)),
                              const SizedBox(height: 10),
                              if (matchState == 'stale' &&
                                  consistent &&
                                  members.length >= 2) ...[
                                Container(
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFFFFAE8),
                                    border: Border.all(
                                      color: const Color(0xFFFFD66B),
                                    ),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      const Row(
                                        children: [
                                          Icon(
                                            Icons.info_outline,
                                            size: 16,
                                            color: AppTheme.brown,
                                          ),
                                          SizedBox(width: 6),
                                          Expanded(
                                            child: Text(
                                              'Recommendations Outdated',
                                              style: TextStyle(
                                                fontFamily: AppTheme.poppinsFont,
                                                fontWeight: FontWeight.w700,
                                                fontSize: 12,
                                                color: AppTheme.brown,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 5),
                                      Text(
                                        isHost
                                            ? 'Group preferences or membership have changed. Generate new recommendations for your group.'
                                            : 'Group preferences or membership have changed. The host will need to generate new recommendations.',
                                        style: const TextStyle(
                                          fontFamily: AppTheme.poppinsFont,
                                          fontSize: 12,
                                          color: AppTheme.brown,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 12),
                              ],
                              Text(
                                !consistent
                                    ? 'Syncing group status...'
                                    : members.length < 2
                                    ? 'At least 2 members are required to generate group recommendations.'
                                    : !ready
                                    ? 'Waiting for all members to be ready'
                                    : !isHost && matchState == 'stale'
                                    ? 'Waiting for the host to regenerate recommendations'
                                    : !isHost && matchState == 'idle'
                                    ? 'Waiting for the host to generate recommendations'
                                    : 'All members are ready for matching',
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  fontFamily: AppTheme.poppinsFont,
                                  fontSize: 12,
                                  color: AppTheme.mutedText,
                                ),
                              ),
                              const SizedBox(height: 12),
                              if (matchError != null)
                                Text(
                                  matchError!,
                                  style: const TextStyle(color: Colors.red),
                                ),
                              if (matching ||
                                  matchState == 'generating' ||
                                  matchState == 'loading')
                                const Center(child: CircularProgressIndicator())
                              else if (matchState == 'error')
                                TextButton(
                                  onPressed: refreshMatch,
                                  child: const Text('Try again'),
                                )
                              else if (matchState == 'ready' &&
                                  ready &&
                                  own.isNotEmpty)
                                SizedBox(
                                  width: double.infinity,
                                  height: 40,
                                  child: FilledButton(
                                    onPressed: () => openRecommendations(group),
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
                                      'View Recommendations',
                                      style: AppTheme.primaryButtonLabel.copyWith(
                                        fontSize: 13,
                                      ),
                                    ),
                                  ),
                                )
                              else if (group['hostUid'] == _session.uid)
                                SizedBox(
                                  width: double.infinity,
                                  height: 40,
                                  child: FilledButton(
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
                                    onPressed: ready && own.isNotEmpty
                                        ? () => generateRecommendations(group)
                                        : null,
                                    child: Text(
                                      matchState == 'stale'
                                          ? 'Regenerate Recommendations'
                                          : 'Generate Recommendations',
                                      style: AppTheme.primaryButtonLabel.copyWith(
                                        fontSize: 13,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                );
              },
            );
          },
        ),
      ),
    ),
  );
}

/// Built all at once, so the cards keep their state while scrolled away.
class _RoomContent extends StatelessWidget {
  const _RoomContent({required this.padding, required this.child});

  final EdgeInsets padding;
  final Widget child;

  @override
  Widget build(BuildContext context) => SliverToBoxAdapter(
    child: Padding(padding: padding, child: child),
  );
}

Widget _roomStatus(bool ready) => Container(
  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
  decoration: BoxDecoration(
    color: ready ? const Color(0xFFD6F6E6) : const Color(0xFFF1F4F8),
    borderRadius: BorderRadius.circular(8),
  ),
  child: Text(
    ready ? 'READY' : 'NOT READY',
    style: TextStyle(
      fontFamily: AppTheme.poppinsFont,
      fontSize: 10,
      fontWeight: FontWeight.w700,
      color: ready ? const Color(0xFF087554) : AppTheme.mutedText,
    ),
  ),
);

Widget _roomMember(String name, bool isSelf, bool ready) => Container(
  padding: const EdgeInsets.all(10),
  decoration: BoxDecoration(
    color: Colors.white,
    border: Border.all(color: const Color(0xFFE3EAF1)),
    borderRadius: BorderRadius.circular(12),
  ),
  child: Row(
    children: [
      Container(
        width: 40,
        height: 40,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: const Color(0xFFFACC15), width: 1),
          color: const Color(0xFFFEF3C7),
        ),
        child: NomNomProfileMascot(size: 32),
      ),
      const SizedBox(width: 8),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              isSelf ? '$name (You)' : name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontFamily: AppTheme.poppinsFont,
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppTheme.darkText,
              ),
            ),
            Text(
              ready ? 'Ready' : 'Not Ready',
              style: TextStyle(
                fontFamily: AppTheme.poppinsFont,
                fontSize: 11,
                color: ready ? const Color(0xFF087554) : AppTheme.mutedText,
              ),
            ),
          ],
        ),
      ),
    ],
  ),
);

class GroupPreferencesScreen extends StatefulWidget {
  const GroupPreferencesScreen({
    super.key,
    required this.service,
    required this.groupId,
    this.initial,
  });
  final GroupDiningService service;
  final String groupId;
  final Map<String, dynamic>? initial;
  @override
  State<GroupPreferencesScreen> createState() => _GroupPreferencesScreenState();
}

class _GroupPreferencesScreenState extends State<GroupPreferencesScreen> {
  late final Set<String> cuisines =
      (widget.initial?['cuisineIds'] as List<dynamic>? ?? [])
          .whereType<String>()
          .toSet();
  late final budget = TextEditingController(
    text: widget.initial?['budgetPerPerson']?.toString() ?? '',
  );
  late final distance = TextEditingController(
    text: widget.initial?['preferredDistanceKm']?.toString() ?? '',
  );
  late bool halal = widget.initial?['halalRequired'] == true;
  late final GroupSession _session;
  bool busy = false;
  String? error;

  @override
  void initState() {
    super.initState();
    _session = GroupSession(widget.service);
  }

  Future<void> save() async {
    if (!_session.isCurrent) return;
    final b = double.tryParse(budget.text);
    final d = double.tryParse(distance.text);
    if (cuisines.isEmpty ||
        b == null ||
        !b.isFinite ||
        b <= 0 ||
        d == null ||
        !d.isFinite ||
        d <= 0) {
      setState(
        () => error = 'Choose a cuisine and enter a valid budget and distance.',
      );
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.service.call({
        'action': 'preferences',
        'groupId': widget.groupId,
        'preferences': {
          'cuisineIds': cuisines.toList(),
          'budgetPerPerson': b,
          'preferredDistanceKm': d,
          'halalRequired': halal,
        },
      });
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) setState(() => error = groupError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void dispose() {
    budget.dispose();
    distance.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: AppTheme.background,
    body: SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const NomNomPageHeader(
              title: 'My Dining Preferences',
              subtitle: 'Tell Nom Nom what you love to eat.',
            ),
            const SizedBox(height: 36),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Halal Required 🛡️',
                        style: AppTheme.splashDescription.copyWith(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF475569),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Only show places listed as Halal.',
                        style: AppTheme.splashDescription,
                      ),
                    ],
                  ),
                ),
                Switch(
                  value: halal,
                  onChanged: busy ? null : (v) => setState(() => halal = v),
                  activeThumbColor: Colors.white,
                  activeTrackColor: AppTheme.brown,
                ),
              ],
            ),
            const SizedBox(height: 28),
            const Text(
              'Favourite Cuisine',
              style: TextStyle(
                fontFamily: AppTheme.poppinsFont,
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: Color(0xFF475569),
              ),
            ),
            const SizedBox(height: 8),
            Text('Pick as many as you like', style: AppTheme.splashDescription),
            const SizedBox(height: 12),
            Wrap(
              spacing: 6,
              runSpacing: 7,
              children: [
                for (final c in RestaurantCuisineClassifier.preferenceCuisines)
                  _groupCuisineChip(
                    c.label,
                    _groupCuisineEmoji[c.id] ?? '',
                    cuisines.contains(c.id),
                    busy
                        ? null
                        : () => setState(() {
                            if (cuisines.contains(c.id)) {
                              cuisines.remove(c.id);
                            } else {
                              cuisines.add(c.id);
                            }
                          }),
                  ),
              ],
            ),
            const SizedBox(height: 28),
            const Text(
              'Budget per person (RM)',
              style: TextStyle(
                fontFamily: AppTheme.poppinsFont,
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppTheme.darkText,
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: budget,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              style: const TextStyle(
                fontFamily: AppTheme.poppinsFont,
                fontSize: 14,
              ),
              decoration: _groupPreferenceInput(
                'Enter budget per person',
                '💰',
              ),
            ),
            const SizedBox(height: 28),
            const Text(
              'Preferred distance (km)',
              style: TextStyle(
                fontFamily: AppTheme.poppinsFont,
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppTheme.darkText,
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: distance,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              style: const TextStyle(
                fontFamily: AppTheme.poppinsFont,
                fontSize: 14,
              ),
              decoration: _groupPreferenceInput(
                'Enter preferred distance',
                '📍',
              ),
            ),
            if (error != null) ...[
              const SizedBox(height: 12),
              Text(error!, style: const TextStyle(color: Colors.red)),
            ],
            const SizedBox(height: 30),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: FilledButton(
                onPressed: busy ? null : save,
                style: FilledButton.styleFrom(
                  backgroundColor: AppTheme.brown,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(22),
                  ),
                  textStyle: AppTheme.primaryButtonLabel.copyWith(fontSize: 13),
                ),
                child: Text(busy ? 'Saving...' : 'Save & Mark Ready'),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

InputDecoration _groupPreferenceInput(String hint, String emoji) {
  final border = OutlineInputBorder(
    borderRadius: BorderRadius.circular(20),
    borderSide: const BorderSide(color: Color(0xFFF4D998)),
  );
  return InputDecoration(
    hintText: hint,
    hintStyle: const TextStyle(
      fontFamily: AppTheme.poppinsFont,
      fontSize: 14,
      color: AppTheme.mutedText,
    ),
    prefixIcon: Center(
      widthFactor: 1,
      heightFactor: 1,
      child: Text(emoji, style: const TextStyle(fontSize: 20)),
    ),
    filled: true,
    fillColor: AppTheme.background,
    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    border: border,
    enabledBorder: border,
    focusedBorder: border.copyWith(
      borderSide: const BorderSide(color: AppTheme.brown, width: 1.5),
    ),
  );
}

const _groupCuisineEmoji = <String, String>{
  'local_food': '🇲🇾',
  'chinese': '🥡',
  'indian': '🍛',
  'japanese': '🍣',
  'korean': '🍲',
  'thai': '🍜',
  'western': '🍔',
  'indonesian': '🍢',
  'vietnamese': '🍜',
  'italian': '🍝',
  'mexican': '🌮',
  'middle_eastern': '🧆',
  'cafe_dessert': '🍰',
};

Widget _groupCuisineChip(
  String label,
  String emoji,
  bool selected,
  VoidCallback? onTap,
) => Material(
  color: selected ? AppTheme.brown : Colors.white,
  borderRadius: BorderRadius.circular(20),
  child: InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(20),
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: selected ? AppTheme.brown : const Color(0xFFE2E8F0),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: AppTheme.moodChip.copyWith(
              fontWeight: selected ? FontWeight.w500 : FontWeight.w400,
              color: selected
                  ? const Color(0xFFFFF7E6)
                  : const Color(0xFF475569),
            ),
          ),
          if (emoji.isNotEmpty) Text(' $emoji', style: AppTheme.moodChip),
        ],
      ),
    ),
  ),
);