import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/models/app_notification.dart';
import 'package:nom_nom_mobile/screens/group_dining/group_dining_screen.dart';
import 'package:nom_nom_mobile/screens/notifications/notification_centre_screen.dart';
import 'package:nom_nom_mobile/services/notification_banner_controller.dart';
import 'package:nom_nom_mobile/services/notification_service.dart';
import 'package:nom_nom_mobile/widgets/notification_banner.dart';

import '../../group_dining_flow_test.dart' show FakeService;
import 'notification_centre_test.dart' show Account, FakeTransport, item;

final _start = DateTime(2026, 12, 18, 12);

AppNotification _note(
  String id, {
  int minute = 0,
  bool read = false,
  String type = 'member_joined',
  String groupId = 'group-1',
}) => AppNotification(
  id: id,
  type: type,
  groupId: groupId,
  groupName: null,
  groupAvailable: true,
  createdAt: _start.add(Duration(minutes: minute)),
  read: read,
);

/// A controller over a fake live listener. Each listen adds to [listens].
class _Feed {
  _Feed() {
    service = NotificationService(
      transport: transport.call,
      currentUserId: () => account.uid,
      accountChanges: account.changes.stream,
      latestLoader: (uid) {
        final stream = StreamController<LatestNotifications>(
          onCancel: () => cancelled++,
        );
        listens.add((uid: uid, stream: stream));
        return stream.stream;
      },
    );
    controller = NotificationBannerController(service: service);
  }

  final account = Account();
  final listens =
      <({String uid, StreamController<LatestNotifications> stream})>[];
  var cancelled = 0;
  int get active => listens.length - cancelled;
  final transport = FakeTransport(
    (data) => data['action'] == 'list'
        ? {
            'items': [item('listed')],
            'nextCursor': null,
          }
        : {'updated': 1, 'unreadCount': 1},
  );
  late final NotificationService service;
  late final NotificationBannerController controller;

  void send(List<AppNotification> items, {bool cached = false}) =>
      listens.last.stream.add((items: items, fromCache: cached));
  String? get shown => controller.current?.id;
}

Future<void> _flush(WidgetTester tester) => tester.pump(Duration.zero);

Future<_Feed> _attached(WidgetTester tester) async {
  final feed = _Feed();
  feed.controller.attach('home');
  _open.add(feed);
  return feed;
}

final _open = <_Feed>[];

/// Detaches like the main screen does, before pending timers are checked.
void _testBanner(String description, WidgetTesterCallback body) =>
    testWidgets(description, (tester) async {
      _open.clear();
      await body(tester);
      for (final feed in _open) {
        feed.controller.detach('home');
      }
      await _flush(tester);
    });

void main() {
  test('a stored document becomes a notification without a group name', () {
    final note = AppNotification.fromDocument('a', {
      'type': 'restaurant_selected',
      'groupId': 'group-1',
      'source': 'assistant',
      'createdAt': Timestamp.fromDate(_start),
      'read': false,
    })!;
    expect(note.id, 'a');
    expect(note.groupName, isNull);
    expect(note.createdAt, _start);
    expect(note.fromAssistant, isTrue);
    expect(AppNotification.fromDocument('a', {'type': 'other'}), isNull);
    expect(
      AppNotification.fromDocument('a', {
        'type': 'x',
        'groupId': 'g',
        'createdAt': Timestamp.now(),
      }),
      isNull,
    );
  });

  group('what is shown', () {
    _testBanner('existing unread notifications are never replayed', (
      tester,
    ) async {
      final feed = await _attached(tester);
      feed.send([_note('old')], cached: true);
      feed.send([_note('b', minute: 1), _note('old')]);
      await _flush(tester);
      expect(feed.shown, isNull);
      feed.send([_note('new', minute: 2), _note('b', minute: 1), _note('old')]);
      await _flush(tester);
      expect(feed.shown, 'new');
    });

    _testBanner('an older one entering after a deletion is not new', (
      tester,
    ) async {
      final feed = await _attached(tester);
      feed.send([for (var i = 9; i > 4; i--) _note('n$i', minute: i)]);
      await _flush(tester);
      feed.send([for (var i = 8; i > 3; i--) _note('n$i', minute: i)]);
      await _flush(tester);
      expect(feed.shown, isNull);
    });

    _testBanner('each is shown once, for 5 seconds, oldest first', (
      tester,
    ) async {
      final feed = await _attached(tester);
      feed.send([]);
      await _flush(tester);
      final batch = [_note('b', minute: 2), _note('a', minute: 1)];
      feed.send(batch);
      feed.send(batch);
      await _flush(tester);
      expect(feed.shown, 'a');
      expect(feed.controller.countChanged.value, 1);
      await tester.pump(const Duration(milliseconds: 4900));
      expect(feed.shown, 'a');
      await tester.pump(const Duration(milliseconds: 200));
      expect(feed.shown, 'b');
      feed.send(batch);
      await tester.pump(const Duration(seconds: 6));
      expect(feed.shown, isNull);
      feed.send(batch);
      await _flush(tester);
      expect(feed.shown, isNull);
      // Disappearing never marks as read.
      expect(feed.transport.calls, isEmpty);
    });

    _testBanner('ones already read elsewhere are dropped', (tester) async {
      final feed = await _attached(tester);
      feed.send([]);
      await _flush(tester);
      feed.send([
        _note('c', minute: 3),
        _note('b', minute: 2),
        _note('a', minute: 1),
      ]);
      await _flush(tester);
      feed.send([
        _note('c', minute: 3),
        _note('b', minute: 2, read: true),
        _note('a', minute: 1, read: true),
      ]);
      await _flush(tester);
      expect(feed.shown, 'c');
    });
  });

  group('listener', () {
    _testBanner('one only, however many main screens are open', (tester) async {
      final feed = await _attached(tester);
      feed.controller.attach('second');
      feed.account.changes.add('user-a');
      await _flush(tester);
      expect(feed.listens, hasLength(1));
      feed.controller.detach('home');
      expect(feed.active, 1);
      feed.controller.detach('second');
      expect(feed.active, 0);
    });

    _testBanner('logout and account switching clear everything', (
      tester,
    ) async {
      final feed = await _attached(tester);
      feed.send([]);
      await _flush(tester);
      feed.send([_note('b', minute: 2), _note('a', minute: 1)]);
      await _flush(tester);
      expect(feed.shown, 'a');

      feed.account.switchTo('user-b');
      await _flush(tester);
      expect(feed.shown, isNull);
      expect(feed.active, 1);
      expect(feed.listens.last.uid, 'user-b');
      // A late result of the first account changes nothing.
      feed.listens.first.stream.add((
        items: [_note('late', minute: 3)],
        fromCache: false,
      ));
      feed.send([_note('theirs')]);
      await tester.pump(const Duration(seconds: 10));
      expect(feed.shown, isNull);

      feed.account.switchTo(null);
      await _flush(tester);
      expect(feed.active, 0);
      expect(feed.controller.open(), isNull);
      expect(feed.transport.calls, isEmpty);
    });

    _testBanner('nothing is shown or opened before the switch is reported', (
      tester,
    ) async {
      final feed = await _attached(tester);
      feed.send([]);
      await _flush(tester);
      feed.send([_note('b', minute: 2), _note('a', minute: 1)]);
      await _flush(tester);
      feed.account.uid = 'user-b';
      expect(feed.controller.open(), isNull);
      expect(feed.shown, isNull);
      expect(feed.transport.calls, isEmpty);
      await _flush(tester);
    });

    _testBanner('background stops it; what arrived meanwhile is not replayed', (
      tester,
    ) async {
      final feed = await _attached(tester);
      feed.send([]);
      await _flush(tester);
      final states = tester.binding.handleAppLifecycleStateChanged;
      states(AppLifecycleState.inactive);
      expect(feed.active, 1);
      feed.send([_note('a', minute: 1)]);
      await _flush(tester);
      expect(feed.shown, 'a');
      states(AppLifecycleState.hidden);
      states(AppLifecycleState.paused);
      await _flush(tester);
      expect(feed.active, 0);
      expect(feed.shown, isNull);

      states(AppLifecycleState.hidden);
      states(AppLifecycleState.inactive);
      expect(feed.active, 0);
      states(AppLifecycleState.resumed);
      expect(feed.active, 1);
      feed.send([_note('while-away', minute: 2), _note('a', minute: 1)]);
      await _flush(tester);
      expect(feed.shown, isNull);
      feed.send([_note('live', minute: 3), _note('while-away', minute: 2)]);
      await _flush(tester);
      expect(feed.shown, 'live');
    });

    _testBanner('reconnecting shows only what is new', (tester) async {
      final feed = await _attached(tester);
      feed.send([_note('old')]);
      await _flush(tester);
      feed.send([_note('old')], cached: true);
      feed.send([_note('missed', minute: 1), _note('old')], cached: true);
      await _flush(tester);
      expect(feed.shown, isNull);
      feed.send([_note('missed', minute: 1), _note('old')]);
      feed.send([_note('missed', minute: 1), _note('old')]);
      await _flush(tester);
      expect(feed.shown, 'missed');
      await tester.pump(const Duration(seconds: 6));
      expect(feed.shown, isNull);
    });

    _testBanner('a permission failure retries a few times, then stops', (
      tester,
    ) async {
      final feed = await _attached(tester);
      final denied = FirebaseException(
        plugin: 'cloud_firestore',
        code: 'permission-denied',
      );
      for (final delay in NotificationBannerController.retryDelays) {
        feed.listens.last.stream.addError(denied);
        await _flush(tester);
        expect(feed.active, 0);
        await tester.pump(delay);
        expect(feed.active, 1);
      }
      feed.listens.last.stream.addError(denied);
      await tester.pump(const Duration(hours: 1));
      expect(feed.listens, hasLength(4));
      expect(feed.active, 0);
      expect(tester.takeException(), isNull);
      // The bell and Notification Centre do not depend on it.
      expect(await feed.service.unreadCount(), 1);
      expect((await feed.service.list(unreadOnly: false)).items, hasLength(1));
    });

    _testBanner('a failure keeps the starting point for the retry', (
      tester,
    ) async {
      final feed = await _attached(tester);
      feed.send([_note('old')]);
      await _flush(tester);
      feed.listens.last.stream.addError(StateError('unavailable'));
      await _flush(tester);
      await tester.pump(const Duration(seconds: 5));
      feed.send([_note('missed', minute: 1), _note('old')]);
      await _flush(tester);
      expect(feed.shown, 'missed');
    });
  });

  group('banner', () {
    final navigator = GlobalKey<NavigatorState>();
    String? activeGroup = 'group-1';

    Future<_Feed> open(
      WidgetTester tester, {
      Widget? home,
      EdgeInsets safe = EdgeInsets.zero,
      double scale = 1,
      Size size = const Size(390, 844),
    }) async {
      activeGroup = 'group-1';
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final feed = await _attached(tester);
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigator,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(padding: safe, textScaler: TextScaler.linear(scale)),
            child: NotificationBannerHost(
              controller: feed.controller,
              navigatorKey: navigator,
              activeGroupLoader: () async => activeGroup,
              groupBuilder: (_) => const Scaffold(body: Text('Opened group')),
              child: child!,
            ),
          ),
          home: home ?? const Scaffold(body: Center(child: Text('Home page'))),
        ),
      );
      feed.send([]);
      await _flush(tester);
      return feed;
    }

    Future<void> show(WidgetTester tester, _Feed feed) async {
      feed.send([_note('a', minute: 1)]);
      await _flush(tester);
      await tester.pump(const Duration(milliseconds: 300));
    }

    _testBanner('covers pushed pages and dialogs, below the safe area', (
      tester,
    ) async {
      final feed = await open(tester, safe: const EdgeInsets.only(top: 59));
      navigator.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('Details page')),
        ),
      );
      await tester.pumpAndSettle();
      showDialog<void>(
        context: navigator.currentContext!,
        builder: (_) => const AlertDialog(title: Text('A dialog')),
      ).ignore();
      await tester.pumpAndSettle();
      await show(tester, feed);
      final title = find.text('New member');
      expect(title.hitTestable(), findsOneWidget);
      expect(find.text('Someone new joined your group.'), findsOneWidget);
      expect(
        tester.getTopLeft(find.byType(Dismissible)).dy,
        greaterThanOrEqualTo(59),
      );
      await tester.pump(const Duration(seconds: 6));
      expect(title, findsNothing);
      expect(find.text('A dialog'), findsOneWidget);
    });

    _testBanner('X and swiping up dismiss it without marking it as read', (
      tester,
    ) async {
      final feed = await open(tester);
      await show(tester, feed);
      await tester.tap(find.byIcon(Icons.close_rounded));
      await _flush(tester);
      expect(find.text('New member'), findsNothing);
      feed.send([_note('b', minute: 2), _note('a', minute: 1)]);
      await _flush(tester);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.fling(find.text('New member'), const Offset(0, -80), 900);
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
      expect(feed.shown, isNull);
      expect(find.text('Home page'), findsOneWidget);
      expect(feed.transport.calls, isEmpty);
      expect(tester.takeException(), isNull);
    });

    _testBanner('tapping marks only that one as read and opens its group', (
      tester,
    ) async {
      final feed = await open(tester);
      await show(tester, feed);
      await tester.tap(find.text('New member'));
      await tester.pumpAndSettle();
      expect(find.text('Opened group'), findsOneWidget);
      expect(feed.transport.calls, [
        {
          'action': 'markRead',
          'ids': ['a'],
        },
      ]);
      expect(feed.controller.countChanged.value, 2);
    });

    _testBanner('a group that is no longer current is not opened', (
      tester,
    ) async {
      final feed = await open(tester);
      activeGroup = 'group-2';
      await show(tester, feed);
      await tester.tap(find.text('New member'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Opened group'), findsNothing);
      expect(find.text('This group is no longer available.'), findsOneWidget);
      await tester.pumpAndSettle();
    });

    _testBanner('the room already on screen is not opened again', (
      tester,
    ) async {
      final feed = await open(
        tester,
        home: GroupRoomScreen(service: FakeService(), groupId: 'group-1'),
      );
      expect(GroupRoomScreen.isShowing('group-1'), isTrue);
      expect(GroupRoomScreen.isShowing('group-2'), isFalse);
      await show(tester, feed);
      await tester.tap(find.text('New member'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Opened group'), findsNothing);
      expect(feed.transport.actions('markRead'), hasLength(1));
      // Behind another page it is no longer showing.
      navigator.currentState!.push(
        MaterialPageRoute<void>(builder: (_) => const Scaffold()),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(GroupRoomScreen.isShowing('group-1'), isFalse);
      await tester.pumpWidget(const SizedBox());
      expect(GroupRoomScreen.isShowing('group-1'), isFalse);
    });

    _testBanner('typing and scrolling continue while it is shown', (
      tester,
    ) async {
      final feed = await open(
        tester,
        home: Scaffold(
          body: ListView(
            children: [
              const SizedBox(height: 200),
              const TextField(),
              for (var i = 0; i < 40; i++) Text('Row $i'),
            ],
          ),
        ),
      );
      await tester.showKeyboard(find.byType(TextField));
      await show(tester, feed);
      tester.testTextInput.enterText('still typing');
      await tester.pump();
      expect(find.text('still typing'), findsOneWidget);
      expect(tester.testTextInput.isVisible, isTrue);
      final row = tester.getTopLeft(find.text('Row 3')).dy;
      await tester.drag(find.text('Row 3'), const Offset(0, -100));
      await tester.pump();
      expect(tester.getTopLeft(find.text('Row 3')).dy, lessThan(row));
      expect(feed.shown, 'a');
    });

    _testBanner('large text fits on a narrow screen', (tester) async {
      final semantics = tester.ensureSemantics();
      final feed = await open(tester, size: const Size(320, 568), scale: 2);
      await show(tester, feed);
      expect(tester.takeException(), isNull);
      expect(find.bySemanticsLabel('Dismiss notification'), findsOneWidget);
      semantics.dispose();
    });

    _testBanner('the Notification Centre works after the listener failed', (
      tester,
    ) async {
      final feed = await open(tester);
      feed.listens.last.stream.addError(StateError('permission-denied'));
      await _flush(tester);
      navigator.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => NotificationCentreScreen(service: feed.service),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('New member'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    _testBanner('removing the main screen hides it safely', (tester) async {
      final feed = _Feed();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigator,
          builder: (_, child) => NotificationBannerHost(
            controller: feed.controller,
            navigatorKey: navigator,
            child: child!,
          ),
          home: _Owner(feed.controller),
        ),
      );
      feed.send([]);
      await _flush(tester);
      await show(tester, feed);
      expect(find.text('New member'), findsOneWidget);
      navigator.currentState!
          .pushAndRemoveUntil(
            MaterialPageRoute<void>(builder: (_) => const Text('Login')),
            (_) => false,
          )
          .ignore();
      await tester.pumpAndSettle();
      expect(feed.active, 0);
      expect(find.text('New member'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}

class _Owner extends StatefulWidget {
  const _Owner(this.controller);
  final NotificationBannerController controller;
  @override
  State<_Owner> createState() => _OwnerState();
}

class _OwnerState extends State<_Owner> {
  @override
  void initState() {
    super.initState();
    widget.controller.attach(this);
  }

  @override
  void dispose() {
    widget.controller.detach(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox();
}
