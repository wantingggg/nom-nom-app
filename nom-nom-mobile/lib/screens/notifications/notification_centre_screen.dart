import 'dart:async';
import 'package:flutter/material.dart';
import '../../models/app_notification.dart';
import '../../services/group_dining_service.dart';
import '../../services/notification_service.dart';
import '../../theme/app_theme.dart';
import '../../utils/notification_text.dart';
import '../../widgets/nom_nom_empty_state.dart';
import '../../widgets/nom_nom_mascot.dart';
import '../group_dining/group_dining_screen.dart';

const _unavailableMessage = 'This group is no longer available.';
const _warmBorder = Color(0xFFE5E0DA);

class NotificationCentreScreen extends StatefulWidget {
  const NotificationCentreScreen({
    super.key,
    required this.service,
    this.activeGroupLoader,
    this.groupBuilder,
    this.now,
  });

  final NotificationService service;

  /// Returns the caller's current group ID, verified by the server. Defaults
  /// to `groupDiningV1` `active`.
  final Future<String?> Function()? activeGroupLoader;
  final WidgetBuilder? groupBuilder;
  final DateTime Function()? now;

  @override
  State<NotificationCentreScreen> createState() =>
      _NotificationCentreScreenState();
}

class _NotificationCentreScreenState extends State<NotificationCentreScreen> {
  final List<AppNotification> _items = [];
  StreamSubscription<String?>? _accounts;
  String? _account;
  bool _unreadOnly = false;
  bool _loading = true;
  bool _loadingMore = false;
  bool _markingAll = false;
  bool _failed = false;
  bool _opening = false;
  String? _cursor;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    // Read now, not lazily: a lazy read inside the listener would see the
    // new account and never close the screen.
    _account = widget.service.uid;
    _accounts = widget.service.accountChanges.listen((uid) {
      // Another account's notifications must never stay on screen.
      if (uid != _account && mounted) Navigator.of(context).maybePop();
    }, onError: (_) {});
    _load();
  }

  @override
  void dispose() {
    _accounts?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final request = ++_request;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final page = await widget.service.list(unreadOnly: _unreadOnly);
      if (!mounted || request != _request) return;
      setState(() {
        _items
          ..clear()
          ..addAll(page.items);
        _cursor = page.nextCursor;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || request != _request) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  Future<void> _loadMore() async {
    final cursor = _cursor;
    if (cursor == null || _loadingMore) return;
    final request = _request;
    setState(() => _loadingMore = true);
    try {
      final page = await widget.service.list(
        unreadOnly: _unreadOnly,
        cursor: cursor,
      );
      if (!mounted || request != _request) return;
      setState(() {
        final seen = _items.map((item) => item.id).toSet();
        _items.addAll(page.items.where((item) => !seen.contains(item.id)));
        _cursor = page.nextCursor;
      });
    } catch (_) {
      _snack('More notifications couldn’t be loaded.');
    } finally {
      if (mounted && request == _request) setState(() => _loadingMore = false);
    }
  }

  void _setFilter(bool unreadOnly) {
    if (unreadOnly == _unreadOnly) return;
    setState(() => _unreadOnly = unreadOnly);
    _load();
  }

  void _applyRead(Set<String> ids) {
    setState(() {
      for (var index = 0; index < _items.length; index++) {
        if (ids.contains(_items[index].id)) {
          _items[index] = _items[index].markedRead();
        }
      }
      if (_unreadOnly) _items.removeWhere((item) => ids.contains(item.id));
    });
  }

  Future<void> _markRead(AppNotification item) async {
    if (item.read) return;
    try {
      await widget.service.markRead([item.id]);
      if (mounted) _applyRead({item.id});
    } catch (_) {
      _snack('Notification couldn’t be updated.');
    }
  }

  Future<void> _markAll() async {
    setState(() => _markingAll = true);
    try {
      await widget.service.markAllRead();
      if (mounted) await _load();
    } catch (_) {
      _snack('Notifications couldn’t be updated.');
    } finally {
      if (mounted) setState(() => _markingAll = false);
    }
  }

  Future<void> _open(AppNotification item) async {
    if (_opening) return;
    _opening = true;
    try {
      unawaited(_markRead(item));
      if (!item.groupAvailable) {
        _snack(_unavailableMessage);
        return;
      }
      // Open only the exact group, and only while the server still reports
      // it as this user's current group.
      String? active;
      try {
        active =
            await (widget.activeGroupLoader ??
                () => GroupDiningService().activeGroup())();
      } catch (_) {
        active = null;
      }
      if (!mounted) return;
      if (active != item.groupId) {
        _snack(_unavailableMessage);
        return;
      }
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: widget.groupBuilder ?? (_) => const GroupDiningScreen(),
        ),
      );
    } finally {
      _opening = false;
    }
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final hasUnread = _items.any((item) => !item.read);
    return Scaffold(
      backgroundColor: AppTheme.background,
      appBar: AppBar(
        title: Text(
          'Notifications',
          style: AppTheme.brandName.copyWith(
            fontSize: 20,
            fontWeight: FontWeight.w400,
          ),
        ),
        backgroundColor: AppTheme.background,
      ),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 0),
              child: Text(
                'Stay updated on your group dining activities.',
                style: TextStyle(
                  fontFamily: AppTheme.poppinsFont,
                  fontSize: 12,
                  color: AppTheme.mutedText,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
              // On narrow screens or with large text, Mark all as read moves
              // below the filters instead of squeezing them.
              child: SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  runSpacing: 4,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        _FilterChip(
                          label: 'All',
                          selected: !_unreadOnly,
                          onSelected: () => _setFilter(false),
                        ),
                        _FilterChip(
                          label: 'Unread',
                          selected: _unreadOnly,
                          onSelected: () => _setFilter(true),
                        ),
                      ],
                    ),
                    TextButton(
                      onPressed: _markingAll || _loading || !hasUnread
                          ? null
                          : _markAll,
                      style: TextButton.styleFrom(
                        foregroundColor: AppTheme.brown,
                        // Text ends in line with the cards below.
                        padding: const EdgeInsets.only(left: 12),
                      ),
                      child: const Text(
                        'Mark all as read',
                        style: TextStyle(
                          fontFamily: AppTheme.poppinsFont,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.2,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(child: _body()),
          ],
        ),
      ),
    );
  }

  Widget _body() {
    if (_loading) {
      return const Center(
        child: CircularProgressIndicator(color: AppTheme.brown),
      );
    }
    if (_failed) {
      return _Message(
        icon: Icons.cloud_off_rounded,
        title: 'Notifications couldn’t be loaded.',
        subtitle: 'Check your connection and try again.',
        action: TextButton(
          onPressed: _load,
          style: TextButton.styleFrom(foregroundColor: AppTheme.brown),
          child: const Text('Try again'),
        ),
      );
    }
    return RefreshIndicator(
      color: AppTheme.brown,
      onRefresh: _load,
      child: _items.isEmpty
          ? ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              children: [
                const SizedBox(height: 60),
                NomNomEmptyState(
                  mascot: const NomNomSleepingMascot(size: 92),
                  title: _unreadOnly
                      ? 'You’re all caught up!'
                      : 'No notifications yet',
                  message: _unreadOnly
                      ? 'There are no unread notifications.'
                      : 'Your group dining updates will appear here.',
                ),
              ],
            )
          : ListView.separated(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
              itemCount: _items.length + (_cursor == null ? 0 : 1),
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (context, index) {
                if (index == _items.length) {
                  return Center(
                    child: _loadingMore
                        ? const Padding(
                            padding: EdgeInsets.all(8),
                            child: CircularProgressIndicator(
                              color: AppTheme.brown,
                            ),
                          )
                        : TextButton(
                            onPressed: _loadMore,
                            style: TextButton.styleFrom(
                              foregroundColor: AppTheme.brown,
                            ),
                            child: const Text('Load more'),
                          ),
                  );
                }
                final item = _items[index];
                return NotificationTile(
                  notification: item,
                  now: (widget.now ?? DateTime.now)(),
                  onTap: () => _open(item),
                  onMarkRead: item.read ? null : () => _markRead(item),
                );
              },
            ),
    );
  }
}

class NotificationTile extends StatelessWidget {
  const NotificationTile({
    super.key,
    required this.notification,
    required this.now,
    required this.onTap,
    this.onMarkRead,
  });

  final AppNotification notification;
  final DateTime now;
  final VoidCallback onTap;
  final VoidCallback? onMarkRead;

  @override
  Widget build(BuildContext context) {
    final text = notificationText(notification);
    final unread = !notification.read;
    return Material(
      // Unread: a very pale yellow card with a brown dot; read: plain white.
      color: unread ? const Color(0xFFFFF9EB) : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: unread ? const Color(0xFFF4D998) : _warmBorder),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: const Color(0xFFFFF3D6),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(text.icon, size: 20, color: AppTheme.brown),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      text.title,
                      style: TextStyle(
                        fontFamily: AppTheme.poppinsFont,
                        fontSize: 13,
                        fontWeight: unread ? FontWeight.w700 : FontWeight.w500,
                        color: AppTheme.darkText,
                        letterSpacing: 0.4,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      text.body,
                      style: const TextStyle(
                        fontFamily: AppTheme.poppinsFont,
                        fontSize: 12,
                        height: 1.35,
                        color: AppTheme.mutedText,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      notificationAge(notification.createdAt, now),
                      style: const TextStyle(
                        fontFamily: AppTheme.poppinsFont,
                        fontSize: 11,
                        color: AppTheme.mutedText,
                      ),
                    ),
                  ],
                ),
              ),
              // Level with the Mark as read icon (a 48 px button). The space
              // stays when read, so the text does not move.
              SizedBox(
                width: 14,
                height: 48,
                child: unread
                    ? const Align(
                        alignment: Alignment.centerRight,
                        child: SizedBox.square(
                          key: Key('unread-dot'),
                          dimension: 8,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: AppTheme.brown,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                      )
                    : null,
              ),
              if (onMarkRead != null)
                IconButton(
                  tooltip: 'Mark as read',
                  onPressed: onMarkRead,
                  icon: const Icon(
                    Icons.mark_email_read_outlined,
                    size: 20,
                    color: AppTheme.brown,
                  ),
                )
              else
                const SizedBox(width: 48),
            ],
          ),
        ),
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.label,
    required this.selected,
    required this.onSelected,
  });

  final String label;
  final bool selected;
  final VoidCallback onSelected;

  @override
  Widget build(BuildContext context) => ChoiceChip(
    selected: selected,
    showCheckmark: false,
    onSelected: (_) => onSelected(),
    label: Text(label),
    labelStyle: TextStyle(
      fontFamily: AppTheme.poppinsFont,
      fontSize: 12,
      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
      color: selected ? Colors.white : AppTheme.mutedText,
    ),
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
    labelPadding: EdgeInsets.zero,
    backgroundColor: Colors.white,
    selectedColor: AppTheme.brown,
    side: BorderSide(
      color: selected ? AppTheme.brown : const Color(0xFFE2E8F0),
    ),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
  );
}

class _Message extends StatelessWidget {
  const _Message({
    this.icon,
    required this.title,
    required this.subtitle,
    this.action,
  });

  final IconData? icon;
  final String title;
  final String subtitle;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null)
            Container(
              width: 64,
              height: 64,
              decoration: const BoxDecoration(
                color: Color(0xFFFFF3D6),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, color: AppTheme.brown, size: 30),
            ),
          if (icon != null) const SizedBox(height: 14),
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontFamily: AppTheme.poppinsFont,
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: AppTheme.darkText,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontFamily: AppTheme.poppinsFont,
              fontSize: 12,
              color: AppTheme.mutedText,
            ),
          ),
          ?action,
        ],
      ),
    ),
  );
}
