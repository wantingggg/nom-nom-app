import 'dart:async';

import 'package:flutter/material.dart';

import '../screens/notifications/notification_centre_screen.dart';
import '../services/notification_service.dart';
import '../theme/app_theme.dart';
import '../utils/notification_text.dart';

/// Bell beside the Bite Directory Map button, styled like it. The unread count
/// refreshes when the Directory becomes active or the banner reports a change
/// ([refreshSignal]), when the app resumes and after returning from the
/// Notification Centre. No polling.
class NotificationBellButton extends StatefulWidget {
  const NotificationBellButton({
    super.key,
    this.service,
    this.refreshSignal,
    this.centreBuilder,
  });

  final NotificationService? service;
  final Listenable? refreshSignal;

  /// Test seam; defaults to [NotificationCentreScreen].
  final WidgetBuilder? centreBuilder;

  @override
  State<NotificationBellButton> createState() => _NotificationBellButtonState();
}

class _NotificationBellButtonState extends State<NotificationBellButton>
    with WidgetsBindingObserver {
  late final NotificationService _service =
      widget.service ?? NotificationService();
  StreamSubscription<String?>? _accounts;
  String? _account;
  int _count = 0;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.refreshSignal?.addListener(_refresh);
    _account = _service.uid;
    _accounts = _service.accountChanges.listen((uid) {
      if (uid == _account) return;
      _account = uid;
      // Never show the previous account's count, even briefly.
      _request++;
      if (mounted) setState(() => _count = 0);
      _refresh();
    }, onError: (_) {});
    _refresh();
  }

  @override
  void didUpdateWidget(NotificationBellButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshSignal != widget.refreshSignal) {
      oldWidget.refreshSignal?.removeListener(_refresh);
      widget.refreshSignal?.addListener(_refresh);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.refreshSignal?.removeListener(_refresh);
    _accounts?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    final request = ++_request;
    final account = _service.uid;
    if (account == null) {
      if (mounted) setState(() => _count = 0);
      return;
    }
    try {
      final count = await _service.unreadCount();
      if (!mounted || request != _request || _service.uid != account) return;
      setState(() => _count = count);
    } catch (_) {
      // Keep the last known count; the next activation retries.
    }
  }

  Future<void> _open() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder:
            widget.centreBuilder ??
            (_) => NotificationCentreScreen(service: _service),
      ),
    );
    if (mounted) unawaited(_refresh());
  }

  @override
  Widget build(BuildContext context) {
    final label = unreadBadgeLabel(_count);
    return Material(
      color: Colors.white,
      shape: const CircleBorder(side: BorderSide(color: Color(0xFFF4D998))),
      child: IconButton(
        tooltip: label == null
            ? 'Notifications'
            : 'Notifications, $label unread',
        onPressed: _open,
        constraints: const BoxConstraints.tightFor(width: 48, height: 48),
        icon: Badge(
          isLabelVisible: label != null,
          label: Text(label ?? ''),
          backgroundColor: AppTheme.brown,
          textColor: Colors.white,
          textStyle: const TextStyle(
            fontFamily: AppTheme.poppinsFont,
            fontSize: 10,
            fontWeight: FontWeight.w700,
          ),
          child: const Icon(
            Icons.notifications_none_rounded,
            color: AppTheme.brown,
          ),
        ),
      ),
    );
  }
}
