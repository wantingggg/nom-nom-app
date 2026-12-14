// Public constructor parameter names stay readable for callers and tests.
// ignore_for_file: prefer_initializing_formals
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../models/app_notification.dart';

typedef NotificationTransport =
    Future<Object?> Function(Map<String, dynamic> data);

/// Thrown when the signed-in account changed while a request was in flight;
/// the response belonged to the previous account and is discarded.
class NotificationAccountChanged implements Exception {}

/// In-app notifications through `notificationsV1`. Every response is checked
/// against the account that made the request.
class NotificationService {
  NotificationService({
    NotificationTransport? transport,
    String? Function()? currentUserId,
    Stream<String?>? accountChanges,
  }) : _transport = transport,
       _currentUserId = currentUserId,
       _accountChanges = accountChanges;

  static const maxMarkAllRounds = 20;

  final NotificationTransport? _transport;
  final String? Function()? _currentUserId;
  final Stream<String?>? _accountChanges;

  String? get uid => _currentUserId != null
      ? _currentUserId()
      : FirebaseAuth.instance.currentUser?.uid;

  Stream<String?> get accountChanges =>
      _accountChanges ??
      FirebaseAuth.instance.authStateChanges().map((user) => user?.uid);

  Future<Map> _call(Map<String, dynamic> data) async {
    final account = uid;
    if (account == null) throw NotificationAccountChanged();
    final Object? result;
    if (_transport != null) {
      result = await _transport(data);
    } else {
      final response = await FirebaseFunctions.instanceFor(
        region: 'asia-southeast1',
      ).httpsCallable('notificationsV1').call<Object?>(data);
      result = response.data;
    }
    if (uid != account) throw NotificationAccountChanged();
    if (result is! Map) throw StateError('Invalid notification response.');
    return result;
  }

  Future<int> unreadCount() async {
    final count = (await _call({'action': 'summary'}))['unreadCount'];
    if (count is! num || count < 0) {
      throw StateError('Invalid notification response.');
    }
    return count.toInt();
  }

  Future<NotificationPage> list({
    required bool unreadOnly,
    String? cursor,
  }) async {
    final data = await _call({
      'action': 'list',
      'filter': unreadOnly ? 'unread' : 'all',
      'cursor': cursor,
    });
    final items = data['items'];
    final next = data['nextCursor'];
    if (items is! List || (next != null && next is! String)) {
      throw StateError('Invalid notification response.');
    }
    return NotificationPage(
      items.map(AppNotification.fromMap).whereType<AppNotification>().toList(),
      next as String?,
    );
  }

  Future<void> markRead(List<String> ids) async {
    if (ids.isEmpty) return;
    await _call({'action': 'markRead', 'ids': ids});
  }

  /// The server marks a bounded batch per call; repeat until it reports done.
  Future<void> markAllRead() async {
    for (var round = 0; round < maxMarkAllRounds; round++) {
      final data = await _call({'action': 'markAllRead'});
      if (data['hasMore'] != true) return;
    }
  }
}
