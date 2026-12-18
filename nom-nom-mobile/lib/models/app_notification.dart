import 'package:cloud_firestore/cloud_firestore.dart';

/// One in-app notification from `notificationsV1`. It holds application-owned
/// fields only: no restaurant details, scores, votes or preferences.
class AppNotification {
  const AppNotification({
    required this.id,
    required this.type,
    required this.groupId,
    required this.groupName,
    required this.groupAvailable,
    required this.createdAt,
    required this.read,
    this.source,
    this.replaced,
  });

  static const types = {
    'member_joined',
    'member_left',
    'all_ready',
    'recommendations_ready',
    'restaurant_selected',
    'all_voted',
    'restaurant_confirmed',
    'group_closed',
  };

  final String id;
  final String type;
  final String groupId;

  /// Only present while the user is still a member of the group.
  final String? groupName;

  /// The group was open and the user a member when the list was read.
  final bool groupAvailable;
  final DateTime createdAt;
  final bool read;
  final String? source;
  final bool? replaced;

  bool get fromAssistant => source == 'assistant';

  /// Null for anything malformed or of an unknown type.
  static AppNotification? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final type = raw['type'];
    final groupId = raw['groupId'];
    final name = raw['groupName'];
    final createdAt = raw['createdAt'];
    if (id is! String ||
        id.isEmpty ||
        type is! String ||
        !types.contains(type) ||
        groupId is! String ||
        groupId.isEmpty ||
        (name != null && name is! String) ||
        createdAt is! num) {
      return null;
    }
    final source = raw['source'];
    final replaced = raw['replaced'];
    return AppNotification(
      id: id,
      type: type,
      groupId: groupId,
      groupName: name is String && name.trim().isNotEmpty ? name.trim() : null,
      groupAvailable: raw['groupAvailable'] == true,
      createdAt: DateTime.fromMillisecondsSinceEpoch(createdAt.toInt()),
      read: raw['read'] == true,
      source: source is String ? source : null,
      replaced: replaced is bool ? replaced : null,
    );
  }

  /// From a stored document, which holds no group name. Whether the group is
  /// still available is checked when the notification is opened.
  static AppNotification? fromDocument(String id, Map<String, dynamic> data) {
    final createdAt = data['createdAt'];
    if (createdAt is! Timestamp) return null;
    return fromMap({
      ...data,
      'id': id,
      'groupName': null,
      'groupAvailable': true,
      'createdAt': createdAt.millisecondsSinceEpoch,
    });
  }

  AppNotification markedRead() => AppNotification(
    id: id,
    type: type,
    groupId: groupId,
    groupName: groupName,
    groupAvailable: groupAvailable,
    createdAt: createdAt,
    read: true,
    source: source,
    replaced: replaced,
  );
}

class NotificationPage {
  const NotificationPage(this.items, this.nextCursor);
  final List<AppNotification> items;
  final String? nextCursor;
}
