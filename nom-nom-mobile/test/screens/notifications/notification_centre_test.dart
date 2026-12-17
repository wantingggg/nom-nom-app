import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/models/app_notification.dart';
import 'package:nom_nom_mobile/screens/directory/directory_screen.dart';
import 'package:nom_nom_mobile/screens/notifications/notification_centre_screen.dart';
import 'package:nom_nom_mobile/services/notification_service.dart';
import 'package:nom_nom_mobile/utils/notification_text.dart';
import 'package:nom_nom_mobile/widgets/nom_nom_mascot.dart';
import 'package:nom_nom_mobile/widgets/notification_bell_button.dart';

Map<String, Object?> item(
  String id, {
  String type = 'member_joined',
  bool read = false,
  bool available = true,
  String? name = 'Friday Dinner',
  String groupId = 'group-1',
  Map<String, Object?> extra = const {},
}) => {
  'id': id,
  'type': type,
  'groupId': groupId,
  'groupName': name,
  'groupAvailable': available,
  'createdAt': DateTime(2026, 12, 14, 10).millisecondsSinceEpoch,
  'read': read,
  ...extra,
};

/// Records every call; [respond] decides the reply.
class FakeTransport {
  FakeTransport(this.respond);
  final FutureOr<Object?> Function(Map<String, dynamic> data) respond;
  final calls = <Map<String, dynamic>>[];
  Future<Object?> call(Map<String, dynamic> data) async {
    calls.add(Map.of(data));
    return respond(data);
  }

  List<Map<String, dynamic>> actions(String action) =>
      calls.where((call) => call['action'] == action).toList();
}

class Account {
  String? uid = 'user-a';
  final changes = StreamController<String?>.broadcast();
  void switchTo(String? next) {
    uid = next;
    changes.add(next);
  }
}

NotificationService service(FakeTransport transport, [Account? account]) {
  final current = account ?? Account();
  return NotificationService(
    transport: transport.call,
    currentUserId: () => current.uid,
    accountChanges: current.changes.stream,
  );
}

void main() {
  group('model and text', () {
    test('malformed or unknown notifications are dropped', () {
      expect(AppNotification.fromMap(item('a')), isNotNull);
      expect(AppNotification.fromMap(item('a', type: 'vote_cast')), isNull);
      expect(AppNotification.fromMap({...item('a'), 'createdAt': 'x'}), isNull);
      expect(AppNotification.fromMap({...item('a'), 'groupId': ''}), isNull);
      expect(AppNotification.fromMap('x'), isNull);
    });

    test('every type has wording with no amounts, scores or places', () {
      for (final type in AppNotification.types) {
        for (final name in ['Friday Dinner', null]) {
          final text = notificationText(
            AppNotification.fromMap(item('a', type: type, name: name))!,
          );
          expect(text.title, isNotEmpty);
          expect(
            text.body,
            contains(name == null ? 'our group' : '“Friday Dinner”'),
          );
          expect(text.body, isNot(matches(RegExp(r'[0-9%]|RM|km'))));
        }
      }
      String body(Map<String, Object?> extra) => notificationText(
        AppNotification.fromMap(
          item('a', type: 'restaurant_selected', extra: extra),
        )!,
      ).body;
      expect(body({'source': 'assistant'}), contains('AI Assistant'));
      expect(body({'replaced': true}), contains('changed'));
      expect(body({'replaced': false}), contains('selected'));
    });

    test('badge shows nothing at zero and 9+ above nine', () {
      expect(unreadBadgeLabel(0), isNull);
      expect(unreadBadgeLabel(1), '1');
      expect(unreadBadgeLabel(9), '9');
      expect(unreadBadgeLabel(10), '9+');
      expect(unreadBadgeLabel(120), '9+');
    });
  });

  group('service', () {
    test('mark all read continues until the server is done, bounded', () async {
      var rounds = 0;
      final transport = FakeTransport(
        (_) => {'updated': 500, 'hasMore': ++rounds < 3},
      );
      await service(transport).markAllRead();
      expect(transport.actions('markAllRead'), hasLength(3));

      final endless = FakeTransport((_) => {'updated': 500, 'hasMore': true});
      await service(endless).markAllRead();
      expect(
        endless.actions('markAllRead'),
        hasLength(NotificationService.maxMarkAllRounds),
      );
    });

    test('a response for a previous account is discarded', () async {
      final account = Account();
      final transport = FakeTransport((_) {
        account.uid = 'user-b';
        return {'unreadCount': 4};
      });
      await expectLater(
        service(transport, account).unreadCount(),
        throwsA(isA<NotificationAccountChanged>()),
      );
      account.uid = null;
      await expectLater(
        service(FakeTransport((_) => {}), account).unreadCount(),
        throwsA(isA<NotificationAccountChanged>()),
      );
    });

    test('list sends the filter and cursor and parses the page', () async {
      final transport = FakeTransport(
        (_) => {
          'items': [item('a'), item('bad', type: 'nope')],
          'nextCursor': '1:a',
        },
      );
      final page = await service(
        transport,
      ).list(unreadOnly: true, cursor: '2:b');
      expect(transport.calls.single, {
        'action': 'list',
        'filter': 'unread',
        'cursor': '2:b',
      });
      expect(page.items.map((value) => value.id), ['a']);
      expect(page.nextCursor, '1:a');
    });
  });

  group('bell', () {
    Future<void> pumpBell(
      WidgetTester tester,
      NotificationService notifications, {
      Listenable? signal,
    }) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DirectoryHeader(
            locationLabel: 'Subang Jaya',
            onShowMap: () {},
            notificationBell: NotificationBellButton(
              service: notifications,
              refreshSignal: signal,
              centreBuilder: (_) => const Scaffold(body: Text('Centre')),
            ),
          ),
        ),
      ),
    );

    testWidgets('sits immediately left of the Map button in its style', (
      tester,
    ) async {
      await pumpBell(tester, service(FakeTransport((_) => {'unreadCount': 0})));
      await tester.pump();
      final bell = tester.getRect(find.byType(NotificationBellButton));
      final map = tester.getRect(find.byType(DirectoryViewSwitch));
      expect(bell.size, map.size);
      expect(map.left - bell.right, 8);
      expect(bell.top, map.top);
      expect(find.text('Bite Directory'), findsOneWidget);
      final materials = tester
          .widgetList<Material>(
            find.descendant(
              of: find.byType(Row).first,
              matching: find.byType(Material),
            ),
          )
          .where((material) => material.shape is CircleBorder)
          .toList();
      expect(materials, hasLength(2));
      expect(materials[0].shape, materials[1].shape);
      expect(materials[0].color, materials[1].color);
      expect(find.byType(Badge), findsOneWidget);
      expect(tester.widget<Badge>(find.byType(Badge)).isLabelVisible, isFalse);
    });

    testWidgets('shows 9+ and refreshes on activation, resume and return', (
      tester,
    ) async {
      var count = 3;
      final transport = FakeTransport((_) => {'unreadCount': count});
      final signal = ValueNotifier(0);
      await pumpBell(tester, service(transport), signal: signal);
      await tester.pump();
      expect(find.text('3'), findsOneWidget);

      count = 12;
      signal.value++;
      await tester.pumpAndSettle();
      expect(find.text('9+'), findsOneWidget);

      count = 2;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('2'), findsOneWidget);

      count = 0;
      await tester.tap(find.byType(NotificationBellButton));
      await tester.pumpAndSettle();
      expect(find.text('Centre'), findsOneWidget);
      Navigator.of(tester.element(find.text('Centre'))).pop();
      await tester.pumpAndSettle();
      expect(tester.widget<Badge>(find.byType(Badge)).isLabelVisible, isFalse);
      expect(transport.actions('summary').length, 4);
    });

    testWidgets('an older, slower refresh never overwrites a newer count', (
      tester,
    ) async {
      final slow = Completer<Object?>();
      var calls = 0;
      final transport = FakeTransport((_) {
        calls++;
        if (calls == 1) return {'unreadCount': 1};
        if (calls == 2) return slow.future;
        return {'unreadCount': 2};
      });
      final signal = ValueNotifier(0);
      await pumpBell(tester, service(transport), signal: signal);
      await tester.pumpAndSettle();
      signal.value++; // slow request
      signal.value++; // newer request
      await tester.pumpAndSettle();
      expect(find.text('2'), findsOneWidget);
      slow.complete({'unreadCount': 6});
      await tester.pumpAndSettle();
      expect(find.text('2'), findsOneWidget);
      expect(find.text('6'), findsNothing);
    });

    testWidgets('switching accounts clears the count and drops stale replies', (
      tester,
    ) async {
      final account = Account();
      final pending = Completer<Object?>();
      var first = true;
      final transport = FakeTransport((_) {
        if (first) {
          first = false;
          return {'unreadCount': 5};
        }
        return account.uid == 'user-b' ? pending.future : {'unreadCount': 7};
      });
      await pumpBell(tester, service(transport, account));
      await tester.pump();
      expect(find.text('5'), findsOneWidget);
      account.switchTo('user-b');
      await tester.pumpAndSettle();
      expect(tester.widget<Badge>(find.byType(Badge)).isLabelVisible, isFalse);
      // user-b's request is still running when the account changes again.
      account.switchTo('user-c');
      pending.complete({'unreadCount': 8});
      await tester.pumpAndSettle();
      expect(find.text('8'), findsNothing);
      expect(find.text('7'), findsOneWidget);
    });
  });

  group('centre', () {
    Future<void> pumpCentre(
      WidgetTester tester,
      NotificationService notifications, {
      Future<String?> Function()? activeGroup,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => NotificationCentreScreen(
                    service: notifications,
                    activeGroupLoader: activeGroup ?? () async => 'group-1',
                    groupBuilder: (_) =>
                        const Scaffold(body: Text('Group room')),
                    now: () => DateTime(2026, 12, 14, 12),
                  ),
                ),
              ),
              child: const Text('open notifications'),
            ),
          ),
        ),
      );
      // Opened from another screen, as the bell does in the app.
      await tester.tap(find.text('open notifications'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    testWidgets('lists, filters, pages, refreshes and marks read', (
      tester,
    ) async {
      final transport = FakeTransport((data) {
        switch (data['action']) {
          case 'list':
            if (data['cursor'] == '9:a') {
              return {
                'items': [item('c', type: 'group_closed', read: true)],
                'nextCursor': null,
              };
            }
            if (data['filter'] == 'unread') {
              return {
                'items': [item('a')],
                'nextCursor': null,
              };
            }
            return {
              'items': [
                item('a'),
                item('b', type: 'restaurant_confirmed', read: true),
              ],
              'nextCursor': '9:a',
            };
          case 'markRead':
            return {'updated': 1};
          default:
            return {'updated': 0, 'hasMore': false};
        }
      });
      await pumpCentre(tester, service(transport));
      expect(find.text('New member'), findsOneWidget);
      expect(find.text('2h ago'), findsNWidgets(2));
      expect(find.byTooltip('Mark as read'), findsOneWidget);

      await tester.tap(find.text('Load more'));
      await tester.pump();
      expect(find.text('Group closed'), findsOneWidget);
      expect(find.text('Load more'), findsNothing);

      await tester.tap(find.byTooltip('Mark as read'));
      await tester.pump();
      expect(transport.actions('markRead').single['ids'], ['a']);
      expect(find.byTooltip('Mark as read'), findsNothing);

      await tester.tap(find.text('Unread'));
      await tester.pump();
      expect(transport.actions('list').last['filter'], 'unread');
      expect(find.text('Restaurant confirmed'), findsNothing);

      await tester.tap(find.text('Mark all as read'));
      await tester.pump();
      await tester.pump();
      expect(transport.actions('markAllRead'), hasLength(1));

      final before = transport.actions('list').length;
      await tester.fling(
        find.byType(CustomScrollView),
        const Offset(0, 400),
        1000,
      );
      await tester.pumpAndSettle();
      expect(transport.actions('list').length, greaterThan(before));
    });

    testWidgets('empty and error states', (tester) async {
      var fail = true;
      final transport = FakeTransport((data) {
        if (fail) throw Exception('offline');
        return {'items': <Object>[], 'nextCursor': null};
      });
      await pumpCentre(tester, service(transport));
      expect(find.text('Notifications couldn’t be loaded.'), findsOneWidget);
      fail = false;
      await tester.tap(find.text('Try again'));
      await tester.pump();
      expect(find.text('No notifications yet'), findsOneWidget);
      expect(
        find.text('Your group dining updates will appear here.'),
        findsOneWidget,
      );
      expect(find.byType(NomNomSleepingMascot), findsOneWidget);
      await tester.tap(find.text('Unread'));
      await tester.pump();
      expect(find.text('You’re all caught up!'), findsOneWidget);
      expect(find.text('There are no unread notifications.'), findsOneWidget);
      expect(find.byType(NomNomSleepingMascot), findsOneWidget);
    });

    testWidgets('header, filters and unread presentation', (tester) async {
      final transport = FakeTransport(
        (data) => {
          'items': [
            item('a'),
            item('b', type: 'restaurant_confirmed', read: true),
          ],
          'nextCursor': null,
        },
      );
      await pumpCentre(tester, service(transport));

      expect(find.text('Notifications'), findsOneWidget);
      expect(
        find.text('Stay updated on your group dining activities.'),
        findsOneWidget,
      );
      expect(find.byTooltip('Back'), findsOneWidget);
      // No mascot in the header or in a populated list.
      expect(find.byType(NomNomSleepingMascot), findsNothing);
      expect(find.byType(NomNomNotificationMascot), findsNothing);

      final all = tester.widget<ChoiceChip>(
        find.widgetWithText(ChoiceChip, 'All'),
      );
      final unread = tester.widget<ChoiceChip>(
        find.widgetWithText(ChoiceChip, 'Unread'),
      );
      expect(all.selected, isTrue);
      expect(all.selectedColor, const Color(0xFF92400E));
      expect(all.labelStyle!.color, Colors.white);
      expect(unread.selected, isFalse);
      expect(unread.backgroundColor, Colors.white);

      // Exactly one unread card: pale yellow with a dot; the read one is white.
      expect(find.byKey(const Key('unread-dot')), findsOneWidget);
      Color cardColour(String title) => tester
          .widget<Material>(
            find
                .ancestor(of: find.text(title), matching: find.byType(Material))
                .first,
          )
          .color!;
      expect(cardColour('New member'), const Color(0xFFFFF9EB));
      expect(cardColour('Restaurant confirmed'), Colors.white);
    });

    testWidgets('Mark all as read is disabled without unread items', (
      tester,
    ) async {
      final transport = FakeTransport(
        (data) => {
          'items': [item('b', read: true)],
          'nextCursor': null,
        },
      );
      await pumpCentre(tester, service(transport));
      final button = tester.widget<TextButton>(
        find.widgetWithText(TextButton, 'Mark all as read'),
      );
      expect(button.onPressed, isNull);
    });

    for (final scale in [1.0, 1.6]) {
      testWidgets('filter row stays readable at 320 px (text x$scale)', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(960, 1800);
        tester.view.devicePixelRatio = 3;
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final transport = FakeTransport(
          (data) => {
            'items': [item('a')],
            'nextCursor': null,
          },
        );
        await pumpCentre(tester, service(transport));
        expect(tester.takeException(), isNull);
        final unread = tester.getRect(find.text('Unread'));
        final markAll = tester.getRect(find.text('Mark all as read'));
        expect(unread.overlaps(markAll), isFalse);
        expect(markAll.right <= 320, isTrue);
        // Text is not shrunk to fit.
        expect(
          tester.getSize(find.text('Mark all as read')).height,
          greaterThanOrEqualTo(12 * scale),
        );
      });
    }

    testWidgets('a slow reply for the previous filter is ignored', (
      tester,
    ) async {
      final slow = Completer<Object?>();
      final transport = FakeTransport((data) {
        if (data['filter'] == 'all' && slow.isCompleted == false) {
          return slow.future;
        }
        return {
          'items': [item('u', type: 'all_voted')],
          'nextCursor': null,
        };
      });
      await pumpCentre(tester, service(transport));
      await tester.tap(find.text('Unread'));
      await tester.pump();
      slow.complete({
        'items': [item('old', type: 'group_closed')],
        'nextCursor': null,
      });
      await tester.pump();
      expect(find.text('Everyone has voted'), findsOneWidget);
      expect(find.text('Group closed'), findsNothing);
    });

    testWidgets('opens only the exact current group; otherwise explains', (
      tester,
    ) async {
      final transport = FakeTransport(
        (data) => data['action'] == 'list'
            ? {
                'items': [
                  item('open', type: 'all_ready'),
                  item('other', type: 'member_left', groupId: 'group-2'),
                  item('closed', type: 'group_closed', available: false),
                ],
                'nextCursor': null,
              }
            : {'updated': 1},
      );
      var lookups = 0;
      await pumpCentre(
        tester,
        service(transport),
        activeGroup: () async {
          lookups++;
          return 'group-1';
        },
      );
      await tester.tap(find.text('Group closed'));
      await tester.pump();
      expect(find.text('This group is no longer available.'), findsOneWidget);
      expect(lookups, 0);

      await tester.tap(find.text('Member left'));
      await tester.pump();
      expect(lookups, 1);
      expect(find.text('Group room'), findsNothing);

      await tester.tap(find.text('Everyone is ready'));
      await tester.pumpAndSettle();
      expect(find.text('Group room'), findsOneWidget);
      expect(
        transport.actions('markRead').map((call) => call['ids']),
        containsAll([
          ['closed'],
          ['other'],
          ['open'],
        ]),
      );
    });

    testWidgets('leaves the centre when the account changes', (tester) async {
      final account = Account();
      final transport = FakeTransport(
        (_) => {'items': <Object>[], 'nextCursor': null},
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => NotificationCentreScreen(
                    service: service(transport, account),
                  ),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('Notifications'), findsOneWidget);
      account.switchTo('user-b');
      await tester.pumpAndSettle();
      expect(find.text('Notifications'), findsNothing);
    });
  });
}
