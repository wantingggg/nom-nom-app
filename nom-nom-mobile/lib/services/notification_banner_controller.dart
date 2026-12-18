import 'dart:async';
import 'dart:collection';

import 'package:flutter/widgets.dart';

import '../models/app_notification.dart';
import 'notification_service.dart';

/// Decides which notifications appear in the in-app banner.
///
/// It keeps one live listener for the signed-in account while the main app is
/// open and in the foreground. The first reply from the server is only the
/// starting point, so existing notifications are never replayed. Any failure
/// stops the banner only; the bell and Notification Centre do not use this.
class NotificationBannerController extends ChangeNotifier
    with WidgetsBindingObserver {
  NotificationBannerController({NotificationService? service})
    : service = service ?? NotificationService();

  static final instance = NotificationBannerController();

  static const displayTime = Duration(seconds: 5);
  static const retryDelays = [
    Duration(seconds: 5),
    Duration(seconds: 30),
    Duration(minutes: 2),
  ];

  final NotificationService service;

  /// Fires when notifications arrive or one is read here, so that the bell can
  /// refresh its count.
  final ValueNotifier<int> countChanged = ValueNotifier(0);

  AppNotification? get current => _current;
  AppNotification? _current;

  /// Each main screen that is open. Normally one; a second never adds another
  /// listener.
  final Set<Object> _owners = {};
  final Queue<AppNotification> _pending = Queue();

  /// Null until the server has replied.
  Set<String>? _seen;

  /// Older documents can enter the limited result after others are deleted.
  DateTime? _oldestAtStart;

  String? _account;
  bool _foreground = true;
  int _session = 0;
  int _failures = 0;
  Timer? _displayTimer;
  Timer? _retryTimer;
  StreamSubscription<String?>? _accounts;
  StreamSubscription<LatestNotifications>? _updates;

  void attach(Object owner) {
    if (!_owners.add(owner) || _owners.length > 1) return;
    WidgetsBinding.instance.addObserver(this);
    _foreground = !_isBackground(WidgetsBinding.instance.lifecycleState);
    _accounts = service.accountChanges.listen((uid) {
      if (uid == _account) return;
      _restart();
    }, onError: (_) => _stop());
    _restart();
  }

  void detach(Object owner) {
    if (!_owners.remove(owner) || _owners.isNotEmpty) return;
    WidgetsBinding.instance.removeObserver(this);
    _accounts?.cancel();
    _accounts = null;
    _stop();
  }

  static bool _isBackground(AppLifecycleState? state) =>
      state == AppLifecycleState.hidden ||
      state == AppLifecycleState.paused ||
      state == AppLifecycleState.detached;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // `inactive` is only a lost focus, such as Control Centre or a click
    // outside the browser page; the app is still visible.
    final foreground = _isBackground(state)
        ? false
        : state == AppLifecycleState.resumed || _foreground;
    if (foreground == _foreground) return;
    _foreground = foreground;
    foreground ? _restart() : _stop();
  }

  /// Forgets everything, including what is on screen.
  void _stop() {
    _session++;
    _account = null;
    _seen = null;
    _oldestAtStart = null;
    _failures = 0;
    _retryTimer?.cancel();
    _retryTimer = null;
    _updates?.cancel().ignore();
    _updates = null;
    _pending.clear();
    _displayTimer?.cancel();
    _displayTimer = null;
    if (_current == null) return;
    _current = null;
    // This can run while the main screen is being removed, when widgets may
    // not be rebuilt yet.
    scheduleMicrotask(notifyListeners);
  }

  void _restart() {
    _stop();
    _account = service.uid;
    if (_account == null || _owners.isEmpty || !_foreground) return;
    _listen();
  }

  void _listen() {
    final session = _session;
    try {
      _updates = service.latest().listen(
        (update) {
          if (session != _session) return;
          if (service.uid != _account) return _stop();
          // Cached results may be out of date; the server's always follow.
          if (update.fromCache) return;
          _failures = 0;
          _receive(update.items);
        },
        onError: (Object error) {
          if (session == _session) _retry();
        },
      );
    } catch (_) {
      _retry();
    }
  }

  /// A failed listener never restarts by itself. Permission failures use the
  /// same few attempts, so they cannot loop. The starting point is kept.
  void _retry() {
    _updates?.cancel().ignore();
    _updates = null;
    if (_failures >= retryDelays.length) return;
    _retryTimer?.cancel();
    _retryTimer = Timer(retryDelays[_failures++], _listen);
  }

  void _receive(List<AppNotification> items) {
    final seen = _seen;
    if (seen == null) {
      _seen = {for (final item in items) item.id};
      // A full result may have hidden older ones; a short one hid nothing.
      _oldestAtStart = items.length < NotificationService.latestLimit
          ? null
          : items
                .map((item) => item.createdAt)
                .reduce((a, b) => a.isBefore(b) ? a : b);
      return;
    }
    final oldest = _oldestAtStart;
    final arrived = [
      for (final item in items)
        if (seen.add(item.id) &&
            (oldest == null || item.createdAt.isAfter(oldest)))
          item,
    ]..sort((a, b) => a.createdAt.compareTo(b.createdAt));

    // Read elsewhere, such as in the Notification Centre or on another device.
    final read = {
      for (final item in items)
        if (item.read) item.id,
    };
    _pending
      ..removeWhere((item) => read.contains(item.id))
      ..addAll(arrived.where((item) => !item.read));
    if (read.contains(_current?.id)) {
      dismiss();
    } else if (_current == null) {
      _showNext();
    }
    if (arrived.isNotEmpty) countChanged.value++;
  }

  void _showNext() {
    _displayTimer?.cancel();
    _displayTimer = null;
    _current = _pending.isEmpty ? null : _pending.removeFirst();
    if (_current != null) _displayTimer = Timer(displayTime, dismiss);
    notifyListeners();
  }

  /// Hides the banner without marking the notification as read.
  void dismiss() {
    if (_current == null) return;
    // The account listener may not have run yet.
    if (service.uid != _account) return _stop();
    _showNext();
  }

  /// Hides the banner and marks it as read. Returns it, or null when it no
  /// longer belongs to the signed-in account.
  AppNotification? open() {
    final item = _current;
    dismiss();
    if (item == null || service.uid == null || service.uid != _account) {
      return null;
    }
    unawaited(_markRead(item.id));
    return item;
  }

  Future<void> _markRead(String id) async {
    try {
      await service.markRead([id]);
      countChanged.value++;
    } catch (_) {
      // It stays unread in the Notification Centre.
    }
  }
}
