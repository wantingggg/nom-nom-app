import 'package:flutter/material.dart';

import '../models/app_notification.dart';

class NotificationText {
  const NotificationText(this.title, this.body, this.icon);
  final String title;
  final String body;
  final IconData icon;
}

/// Wording is built here from the event type, so nothing descriptive is stored.
NotificationText notificationText(AppNotification notification) {
  final name = notification.groupName;
  final group = name == null ? 'your group' : '“$name”';
  final groupStart = name == null ? 'Your group' : '“$name”';
  switch (notification.type) {
    case 'member_joined':
      return NotificationText(
        'New member',
        'Someone new joined $group.',
        Icons.person_add_alt_1_rounded,
      );
    case 'member_left':
      return NotificationText(
        'Member left',
        'A member left $group.',
        Icons.person_remove_alt_1_rounded,
      );
    case 'all_ready':
      return NotificationText(
        'Everyone is ready',
        'All members of $group are ready. You can find restaurants now.',
        Icons.check_circle_outline_rounded,
      );
    case 'recommendations_ready':
      return NotificationText(
        'Recommendations ready',
        '$groupStart has new restaurant recommendations.',
        Icons.restaurant_menu_rounded,
      );
    case 'restaurant_selected':
      if (notification.fromAssistant) {
        return NotificationText(
          'AI-suggested restaurant',
          'The host chose a restaurant suggested by the AI Assistant for '
              '$group. Cast your vote.',
          Icons.auto_awesome_rounded,
        );
      }
      return NotificationText(
        notification.replaced == true
            ? 'Restaurant changed'
            : 'Restaurant selected',
        notification.replaced == true
            ? 'The host changed the restaurant for $group. Cast your vote.'
            : 'The host selected a restaurant for $group. Cast your vote.',
        Icons.how_to_vote_rounded,
      );
    case 'all_voted':
      return NotificationText(
        'Everyone has voted',
        'All members of $group have voted. You can confirm the restaurant.',
        Icons.fact_check_rounded,
      );
    case 'restaurant_confirmed':
      return NotificationText(
        'Restaurant confirmed',
        'The restaurant for $group is confirmed.',
        Icons.celebration_rounded,
      );
    default:
      return NotificationText(
        'Group closed',
        'The host closed $group.',
        Icons.group_off_rounded,
      );
  }
}

String notificationAge(DateTime createdAt, DateTime now) {
  final age = now.difference(createdAt);
  if (age.inMinutes < 1) return 'Just now';
  if (age.inHours < 1) return '${age.inMinutes}m ago';
  if (age.inDays < 1) return '${age.inHours}h ago';
  return '${age.inDays}d ago';
}

/// Unread badge text: nothing below one, "9+" above nine.
String? unreadBadgeLabel(int count) =>
    count <= 0 ? null : (count > 9 ? '9+' : '$count');
