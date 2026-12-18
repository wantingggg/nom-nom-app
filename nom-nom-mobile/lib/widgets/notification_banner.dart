import 'package:flutter/material.dart';

import '../models/app_notification.dart';
import '../screens/group_dining/group_dining_screen.dart';
import '../services/notification_banner_controller.dart';
import '../theme/app_theme.dart';
import '../utils/notification_group.dart';
import '../utils/notification_text.dart';

/// Shows new notifications at the top of whichever page is open. It sits above
/// the app's navigator, so pushed pages, sheets and dialogs never cover it.
class NotificationBannerHost extends StatefulWidget {
  const NotificationBannerHost({
    super.key,
    required this.controller,
    required this.navigatorKey,
    required this.child,
    this.activeGroupLoader,
    this.groupBuilder,
  });

  final NotificationBannerController controller;
  final GlobalKey<NavigatorState> navigatorKey;
  final Widget child;

  /// Test seams, as in the Notification Centre.
  final Future<String?> Function()? activeGroupLoader;
  final WidgetBuilder? groupBuilder;

  @override
  State<NotificationBannerHost> createState() => _NotificationBannerHostState();
}

class _NotificationBannerHostState extends State<NotificationBannerHost> {
  bool _opening = false;

  Future<void> _open() async {
    if (_opening) return;
    final service = widget.controller.service;
    final account = service.uid;
    final item = widget.controller.open();
    // Already looking at this room: nothing to open.
    if (item == null || GroupRoomScreen.isShowing(item.groupId)) return;
    _opening = true;
    try {
      final current = await isCurrentGroup(
        item.groupId,
        widget.activeGroupLoader,
      );
      if (!mounted || service.uid != account) return;
      if (!current) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(content: Text(groupUnavailableMessage)),
          );
        return;
      }
      // It may have been opened while the server was checking.
      if (GroupRoomScreen.isShowing(item.groupId)) return;
      widget.navigatorKey.currentState?.push(
        MaterialPageRoute<void>(
          builder: widget.groupBuilder ?? (_) => const GroupDiningScreen(),
        ),
      );
    } finally {
      _opening = false;
    }
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.passthrough,
    children: [
      widget.child,
      Positioned(
        top: 0,
        left: 0,
        right: 0,
        child: ListenableBuilder(
          listenable: widget.controller,
          builder: (context, _) => switch (widget.controller.current) {
            final item? => _Banner(
              key: ValueKey(item.id),
              item: item,
              onOpen: _open,
              onDismiss: widget.controller.dismiss,
            ),
            null => const SizedBox.shrink(),
          },
        ),
      ),
    ],
  );
}

class _Banner extends StatelessWidget {
  const _Banner({
    super.key,
    required this.item,
    required this.onOpen,
    required this.onDismiss,
  });

  final AppNotification item;
  final VoidCallback onOpen;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final text = notificationText(item);
    return SafeArea(
      bottom: false,
      minimum: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: 1),
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            builder: (_, value, child) => Opacity(
              opacity: value,
              child: Transform.translate(
                offset: Offset(0, -16 * (1 - value)),
                child: child,
              ),
            ),
            child: Dismissible(
              key: ValueKey(item.id),
              direction: DismissDirection.up,
              resizeDuration: null,
              onDismissed: (_) => onDismiss(),
              child: Semantics(
                container: true,
                liveRegion: true,
                child: Material(
                  color: Colors.white,
                  elevation: 6,
                  shadowColor: const Color(0x4092400E),
                  surfaceTintColor: Colors.transparent,
                  clipBehavior: Clip.antiAlias,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(18),
                    side: const BorderSide(color: Color(0xFFF4D998)),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: InkWell(
                          onTap: onOpen,
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(14, 12, 0, 12),
                            child: Row(
                              children: [
                                Container(
                                  width: 40,
                                  height: 40,
                                  decoration: const BoxDecoration(
                                    color: Color(0xFFFFF1BD),
                                    shape: BoxShape.circle,
                                  ),
                                  child: Icon(
                                    text.icon,
                                    size: 20,
                                    color: AppTheme.brown,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        text.title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontFamily: AppTheme.poppinsFont,
                                          fontSize: 14,
                                          fontWeight: FontWeight.w700,
                                          color: AppTheme.darkText,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        text.body,
                                        maxLines: 3,
                                        overflow: TextOverflow.ellipsis,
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
                            ),
                          ),
                        ),
                      ),
                      // No tooltip: there is no overlay above the navigator.
                      Semantics(
                        button: true,
                        label: 'Dismiss notification',
                        excludeSemantics: true,
                        onTap: onDismiss,
                        child: InkResponse(
                          onTap: onDismiss,
                          radius: 22,
                          child: const SizedBox.square(
                            dimension: 48,
                            child: Icon(
                              Icons.close_rounded,
                              size: 20,
                              color: AppTheme.mutedText,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
