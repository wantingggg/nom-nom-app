// ignore_for_file: subtype_of_sealed_class
import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/models/recommendation_response.dart';
import 'package:nom_nom_mobile/screens/assistant/assistant_screen.dart';
import 'package:nom_nom_mobile/widgets/persistent_navigation_shell.dart';
import 'package:nom_nom_mobile/services/group_dining_service.dart';
import 'package:nom_nom_mobile/screens/assistant/assistant_group_activity.dart';
import 'package:nom_nom_mobile/services/assistant_group_selection_request.dart';

class _Meta implements SnapshotMetadata {
  @override
  bool get isFromCache => false;
  @override
  bool get hasPendingWrites => false;
}

class _Doc implements DocumentSnapshot<Map<String, dynamic>> {
  _Doc(this.value);
  final Map<String, dynamic>? value;
  @override
  Map<String, dynamic>? data() => value;
  @override
  SnapshotMetadata get metadata => _Meta();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Service extends GroupDiningService {
  _Service() : super(currentUserId: () => 'host');
  final groups =
      StreamController<DocumentSnapshot<Map<String, dynamic>>>.broadcast(
        sync: true,
      );
  final selections =
      StreamController<DocumentSnapshot<Map<String, dynamic>>>.broadcast(
        sync: true,
      );
  final accounts = StreamController<String?>.broadcast(sync: true);
  Map<String, dynamic> status = {'state': 'none'};
  bool enabled = true;
  bool unknown = false;
  bool host = true;
  bool failStatus = false;
  bool staleCard = false;
  bool confirmed = false;
  String? active = '12345678901234567890';
  int groupWatches = 0;
  int selectionWatches = 0;
  int activeCalls = 0;
  int contextCalls = 0;
  final contextPlaceIds = <String>[];
  final deniedPlaces = <String>{};
  Completer<Map<String, dynamic>>? pending;
  Completer<Map<String, dynamic>>? pendingContext;
  final pendingContexts = <String, Completer<Map<String, dynamic>>>{};
  final requests = <AssistantGroupSelectionRequest>[];
  @override
  Stream<String?> get accountChanges => accounts.stream;
  @override
  Future<String?> activeGroup() async {
    activeCalls++;
    return active;
  }

  @override
  Stream<DocumentSnapshot<Map<String, dynamic>>> group(String id) {
    groupWatches++;
    return groups.stream;
  }

  @override
  Stream<DocumentSnapshot<Map<String, dynamic>>> selection(String id) {
    selectionWatches++;
    return selections.stream;
  }

  @override
  Future<String> groupName(String id) async => 'Lunch Group';
  @override
  Future<Map<String, dynamic>> selectionStatus(String id) async {
    if (failStatus) {
      throw FirebaseFunctionsException(
        code: 'permission-denied',
        message: 'Denied',
      );
    }
    return status;
  }

  @override
  Future<Map<String, dynamic>> assistantSelectionContext({
    required String groupId,
    required String sessionId,
    required int sessionRevision,
    required String placeId,
  }) async {
    contextCalls++;
    contextPlaceIds.add(placeId);
    if (pendingContexts.containsKey(placeId)) {
      return pendingContexts[placeId]!.future;
    }
    if (pendingContext != null) return pendingContext!.future;
    if (!enabled || !host || staleCard || deniedPlaces.contains(placeId)) {
      throw FirebaseFunctionsException(
        code: 'unavailable',
        message: 'Unavailable',
      );
    }
    return {
      'generationId': 'generation',
      'messageId': 'message',
      'groupVersion': 1,
      'hasUnknownDietaryRequirements': unknown,
      'confirmed': confirmed,
    };
  }

  @override
  Future<Map<String, dynamic>> selectAssistantRestaurant(
    AssistantGroupSelectionRequest request,
  ) {
    requests.add(request);
    return pending?.future ??
        Future.value({
          'selectionId': 'new',
          'source': 'assistant',
          'unchanged': false,
        });
  }

  Future<void> close() async {
    await groups.close();
    await selections.close();
    await accounts.close();
  }
}

final item = RecommendationResultItem.fromJson({
  'restaurant': {
    'placeId': 'place-alpha',
    'name': 'Fictional Cafe',
    'latitude': 3.0,
    'longitude': 101.0,
  },
  'cuisineEvidence': <Object>[],
  'priceAssessments': <Object>[],
  'explanations': <Object>[],
  'caveats': <Object>[],
});
final otherItem = RecommendationResultItem.fromJson({
  'restaurant': {
    'placeId': 'place-beta',
    'name': 'Other Cafe',
    'latitude': 3.0,
    'longitude': 101.0,
  },
  'cuisineEvidence': <Object>[],
  'priceAssessments': <Object>[],
  'explanations': <Object>[],
  'caveats': <Object>[],
});
Future<void> _mount(
  WidgetTester tester,
  _Service service, {
  VoidCallback? onOpen,
  ValueNotifier<int>? refresh,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: AssistantGroupAction(
          service: service,
          sessionId: 'session',
          revision: 1,
          item: item,
          onOpenGroup: onOpen,
          refreshSignal: refresh,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.pump();
  await tester.pump();
  service.groups.add(
    _Doc({
      'status': 'open',
      'hostUid': 'host',
      'memberCount': 2,
      'name': 'Lunch Group',
    }),
  );
  await tester.pumpAndSettle();
  service.selections.add(_Doc(null));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'cards share watches and suspend across visibility and sessions',
    (tester) async {
      final service = _Service();
      final visible = ValueNotifier(true);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ValueListenableBuilder<bool>(
              valueListenable: visible,
              builder: (context, active, _) => TickerMode(
                enabled: active,
                child: Column(
                  children: [
                    AssistantGroupAction(
                      service: service,
                      sessionId: 'session',
                      revision: 1,
                      item: item,
                      activity: visible,
                    ),
                    AssistantGroupAction(
                      service: service,
                      sessionId: 'session',
                      revision: 1,
                      item: otherItem,
                      activity: visible,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.pump();
      await tester.pump();
      expect(service.groupWatches, 1);
      expect(service.activeCalls, 2);
      expect(service.contextCalls, 2);
      expect(
        service.contextPlaceIds,
        containsAll(['place-alpha', 'place-beta']),
      );
      service.groups.add(
        _Doc({'status': 'open', 'hostUid': 'host', 'memberCount': 2}),
      );
      await tester.pumpAndSettle();
      expect(service.selectionWatches, 1);
      service.selections.add(_Doc(null));
      await tester.pumpAndSettle();
      expect(find.byTooltip('More actions'), findsNWidgets(2));
      visible.value = false;
      await tester.pumpAndSettle();
      expect(service.groups.hasListener, isFalse);
      expect(service.selections.hasListener, isFalse);
      visible.value = true;
      await tester.pumpAndSettle();
      expect(service.groupWatches, 2);
      service.groups.add(
        _Doc({'status': 'open', 'hostUid': 'host', 'memberCount': 2}),
      );
      await tester.pumpAndSettle();
      service.selections.add(_Doc(null));
      await tester.pumpAndSettle();
      expect(find.byTooltip('More actions'), findsNWidgets(2));
      service.accounts.add(null);
      await tester.pumpAndSettle();
      expect(find.byTooltip('More actions'), findsNothing);
      expect(service.groups.hasListener, isFalse);
      expect(service.selections.hasListener, isFalse);
      await tester.pumpWidget(const SizedBox());
      visible.dispose();
      await service.close();
    },
  );
  testWidgets('shared group state retains independent card eligibility', (
    tester,
  ) async {
    final service = _Service()..deniedPlaces.add('place-beta');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              AssistantGroupAction(
                service: service,
                sessionId: 'session',
                revision: 1,
                item: item,
              ),
              AssistantGroupAction(
                service: service,
                sessionId: 'session',
                revision: 1,
                item: otherItem,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    service.groups.add(
      _Doc({'status': 'open', 'hostUid': 'host', 'memberCount': 2}),
    );
    await tester.pumpAndSettle();
    service.selections.add(_Doc(null));
    await tester.pumpAndSettle();
    expect(service.contextPlaceIds, containsAll(['place-alpha', 'place-beta']));
    expect(find.byTooltip('More actions'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await service.close();
  });
  testWidgets('covered details route keeps eligible menu and watches stable', (
    tester,
  ) async {
    final service = _Service();
    final visible = ValueNotifier(true);
    final navigatorKey = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        home: AssistantDestinationVisibility(
          visible: visible,
          child: Scaffold(
            body: AssistantGroupAction(
              service: service,
              sessionId: 'session',
              revision: 1,
              item: item,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    service.groups.add(
      _Doc({'status': 'open', 'hostUid': 'host', 'memberCount': 2}),
    );
    await tester.pumpAndSettle();
    service.selections.add(_Doc(null));
    await tester.pumpAndSettle();
    expect(find.byTooltip('More actions'), findsOneWidget);
    expect(
      tester
          .widget<PopupMenuButton<String>>(find.byType(PopupMenuButton<String>))
          .enabled,
      isTrue,
    );
    navigatorKey.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('Restaurant Details')),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Restaurant Details'), findsOneWidget);
    expect(service.groups.hasListener, isTrue);
    expect(service.selections.hasListener, isTrue);
    navigatorKey.currentState!.pop();
    await tester.pumpAndSettle();
    expect(find.byTooltip('More actions'), findsOneWidget);
    expect(
      tester
          .widget<PopupMenuButton<String>>(find.byType(PopupMenuButton<String>))
          .enabled,
      isTrue,
    );
    expect(service.contextCalls, 1);
    expect(service.groupWatches, 1);
    expect(service.selectionWatches, 1);
    await tester.pumpWidget(const SizedBox());
    visible.dispose();
    await service.close();
  });

  testWidgets('verified menu stays disabled until refresh succeeds', (
    tester,
  ) async {
    final service = _Service();
    final refresh = ValueNotifier(0);
    await _mount(tester, service, refresh: refresh);
    final pending = Completer<Map<String, dynamic>>();
    service.pendingContext = pending;
    refresh.value++;
    await tester.pump();
    await tester.pump();
    expect(find.byTooltip('More actions'), findsOneWidget);
    expect(
      tester
          .widget<PopupMenuButton<String>>(find.byType(PopupMenuButton<String>))
          .enabled,
      isFalse,
    );
    await tester.tap(find.byTooltip('More actions'), warnIfMissed: false);
    await tester.pump();
    expect(service.requests, isEmpty);
    service.pendingContext = null;
    pending.complete({
      'generationId': 'generation',
      'messageId': 'message',
      'groupVersion': 1,
      'hasUnknownDietaryRequirements': false,
      'confirmed': false,
    });
    await tester.pumpAndSettle();
    expect(find.byTooltip('More actions'), findsOneWidget);
    expect(
      tester
          .widget<PopupMenuButton<String>>(find.byType(PopupMenuButton<String>))
          .enabled,
      isTrue,
    );
    expect(service.groupWatches, 1);
    expect(service.selectionWatches, 1);
    await tester.pumpWidget(const SizedBox());
    refresh.dispose();
    await service.close();
  });

  testWidgets(
    'failed refresh leaves previous menu disabled and never selects',
    (tester) async {
      final service = _Service();
      final refresh = ValueNotifier(0);
      await _mount(tester, service, refresh: refresh);
      final pending = Completer<Map<String, dynamic>>();
      service.pendingContext = pending;
      refresh.value++;
      await tester.pump();
      await tester.pump();
      service.pendingContext = null;
      pending.completeError(
        FirebaseFunctionsException(code: 'unavailable', message: 'offline'),
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip('More actions'), findsOneWidget);
      expect(
        tester
            .widget<PopupMenuButton<String>>(
              find.byType(PopupMenuButton<String>),
            )
            .enabled,
        isFalse,
      );
      await tester.tap(find.byTooltip('More actions'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(service.requests, isEmpty);
      refresh.value++;
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<PopupMenuButton<String>>(
              find.byType(PopupMenuButton<String>),
            )
            .enabled,
        isTrue,
      );
      await tester.pumpWidget(const SizedBox());
      refresh.dispose();
      await service.close();
    },
  );

  testWidgets('cards refresh independently without dropping shared watches', (
    tester,
  ) async {
    final service = _Service();
    final refresh = ValueNotifier(0);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              AssistantGroupAction(
                key: const ValueKey('alpha'),
                service: service,
                sessionId: 'session',
                revision: 1,
                item: item,
                refreshSignal: refresh,
              ),
              AssistantGroupAction(
                key: const ValueKey('beta'),
                service: service,
                sessionId: 'session',
                revision: 1,
                item: otherItem,
                refreshSignal: refresh,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    service.groups.add(
      _Doc({'status': 'open', 'hostUid': 'host', 'memberCount': 2}),
    );
    await tester.pumpAndSettle();
    service.selections.add(_Doc(null));
    await tester.pumpAndSettle();
    final alpha = Completer<Map<String, dynamic>>();
    final beta = Completer<Map<String, dynamic>>();
    service.pendingContexts.addAll({'place-alpha': alpha, 'place-beta': beta});
    refresh.value++;
    await tester.pump();
    await tester.pump();
    PopupMenuButton<String> menu(String key) => tester.widget(
      find.descendant(
        of: find.byKey(ValueKey(key)),
        matching: find.byType(PopupMenuButton<String>),
      ),
    );
    expect(menu('alpha').enabled, isFalse);
    expect(menu('beta').enabled, isFalse);
    service.pendingContexts.remove('place-alpha');
    alpha.complete({
      'generationId': 'generation',
      'messageId': 'message',
      'groupVersion': 1,
      'hasUnknownDietaryRequirements': false,
      'confirmed': false,
    });
    await tester.pumpAndSettle();
    expect(menu('alpha').enabled, isTrue);
    expect(menu('beta').enabled, isFalse);
    service.pendingContexts.remove('place-beta');
    beta.complete({
      'generationId': 'generation',
      'messageId': 'message',
      'groupVersion': 1,
      'hasUnknownDietaryRequirements': false,
      'confirmed': false,
    });
    await tester.pumpAndSettle();
    expect(menu('beta').enabled, isTrue);
    expect(service.groupWatches, 1);
    expect(service.selectionWatches, 1);
    await tester.pumpWidget(const SizedBox());
    refresh.dispose();
    await service.close();
  });

  testWidgets('logout during eligibility refresh cannot restore the menu', (
    tester,
  ) async {
    final service = _Service();
    final refresh = ValueNotifier(0);
    await _mount(tester, service, refresh: refresh);
    final pending = Completer<Map<String, dynamic>>();
    service.pendingContext = pending;
    refresh.value++;
    await tester.pump();
    await tester.pump();
    service.accounts.add(null);
    await tester.pump();
    service.pendingContext = null;
    pending.complete({
      'generationId': 'generation',
      'messageId': 'message',
      'groupVersion': 1,
      'hasUnknownDietaryRequirements': false,
      'confirmed': false,
    });
    await tester.pumpAndSettle();
    expect(find.byTooltip('More actions'), findsNothing);
    expect(service.requests, isEmpty);
    await tester.pumpWidget(const SizedBox());
    refresh.dispose();
    await service.close();
  });

  test(
    'web inactive remains foreground; real background and mobile do not',
    () {
      expect(
        assistantLifecycleIsForeground(AppLifecycleState.inactive, isWeb: true),
        isTrue,
      );
      for (final state in [
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.detached,
      ]) {
        expect(assistantLifecycleIsForeground(state, isWeb: true), isFalse);
      }
      expect(
        assistantLifecycleIsForeground(
          AppLifecycleState.inactive,
          isWeb: false,
        ),
        isFalse,
      );
      expect(
        assistantLifecycleIsForeground(AppLifecycleState.resumed, isWeb: false),
        isTrue,
      );
    },
  );

  testWidgets(
    'web focus loss keeps menu visible and watches active until refresh',
    (tester) async {
      final service = _Service();
      await _mount(tester, service);
      expect(find.byTooltip('More actions'), findsOneWidget);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(find.byTooltip('More actions'), findsOneWidget);
      expect(
        tester
            .widget<PopupMenuButton<String>>(find.byTooltip('More actions'))
            .enabled,
        isFalse,
      );
      expect(service.groups.hasListener, isTrue);
      expect(service.selections.hasListener, isTrue);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<PopupMenuButton<String>>(find.byTooltip('More actions'))
            .enabled,
        isTrue,
      );
      await tester.pumpWidget(const SizedBox());
      await service.close();
    },
    skip: !kIsWeb,
  );

  test(
    'assistant session suspends watches on tab, background and logout',
    () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final service = _Service();
      final visible = ValueNotifier(true);
      final activity = AssistantGroupActivity(service);
      activity.setDestination(visible);
      final first = service
          .assistantGroup('12345678901234567890')
          .listen((_) {});
      final selection = service
          .assistantSelection('12345678901234567890')
          .listen((_) {});
      expect(service.groups.hasListener, isTrue);
      visible.value = false;
      expect(service.groups.hasListener, isFalse);
      expect(service.selections.hasListener, isFalse);
      await first.cancel();
      await selection.cancel();
      visible.value = true;
      final second = service
          .assistantGroup('12345678901234567890')
          .listen((_) {});
      activity.didChangeAppLifecycleState(AppLifecycleState.paused);
      expect(service.groups.hasListener, isFalse);
      await second.cancel();
      activity.didChangeAppLifecycleState(AppLifecycleState.resumed);
      final third = service
          .assistantGroup('12345678901234567890')
          .listen((_) {});
      service.accounts.add(null);
      expect(service.groups.hasListener, isFalse);
      await third.cancel();
      activity.dispose();
      visible.dispose();
      await service.close();
    },
  );

  testWidgets('menu selection cannot proceed while opening check is pending', (
    tester,
  ) async {
    final service = _Service();
    await _mount(tester, service);
    final pending = Completer<Map<String, dynamic>>();
    service.pendingContext = pending;
    await tester.tap(find.byTooltip('More actions'));
    await tester.pumpAndSettle();
    expect(find.text('Select for Group'), findsOneWidget);
    await tester.tap(find.text('Select for Group'));
    await tester.pump();
    expect(service.requests, isEmpty);
    expect(find.text('Select for Group?'), findsNothing);
    service.pendingContext = null;
    pending.complete({
      'generationId': 'generation',
      'messageId': 'message',
      'groupVersion': 1,
      'hasUnknownDietaryRequirements': false,
      'confirmed': false,
    });
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<PopupMenuButton<String>>(find.byType(PopupMenuButton<String>))
          .enabled,
      isTrue,
    );
    await tester.pumpWidget(const SizedBox());
    await service.close();
  });

  testWidgets('background without a frame reconnects before enabling menu', (
    tester,
  ) async {
    final service = _Service();
    final activity = ValueNotifier(true);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AssistantGroupAction(
            service: service,
            sessionId: 'session',
            revision: 1,
            item: item,
            activity: activity,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    service.groups.add(
      _Doc({'status': 'open', 'hostUid': 'host', 'memberCount': 2}),
    );
    await tester.pumpAndSettle();
    service.selections.add(_Doc(null));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<PopupMenuButton<String>>(find.byType(PopupMenuButton<String>))
          .enabled,
      isTrue,
    );
    activity.value = false;
    service.suspendAssistantWatches();
    activity.value = true;
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(service.groupWatches, 2);
    expect(find.byTooltip('More actions'), findsOneWidget);
    expect(
      tester
          .widget<PopupMenuButton<String>>(find.byType(PopupMenuButton<String>))
          .enabled,
      isFalse,
    );
    service.groups.add(
      _Doc({'status': 'open', 'hostUid': 'host', 'memberCount': 2}),
    );
    await tester.pumpAndSettle();
    service.selections.add(_Doc(null));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<PopupMenuButton<String>>(find.byType(PopupMenuButton<String>))
          .enabled,
      isTrue,
    );
    await tester.pumpWidget(const SizedBox());
    activity.dispose();
    await service.close();
  });

  testWidgets('revoked eligibility hides the previously verified menu', (
    tester,
  ) async {
    final service = _Service();
    final refresh = ValueNotifier(0);
    await _mount(tester, service, refresh: refresh);
    final pending = Completer<Map<String, dynamic>>();
    service.pendingContext = pending;
    refresh.value++;
    await tester.pump();
    await tester.pump();
    expect(find.byTooltip('More actions'), findsOneWidget);
    expect(
      tester
          .widget<PopupMenuButton<String>>(find.byType(PopupMenuButton<String>))
          .enabled,
      isFalse,
    );
    service.pendingContext = null;
    pending.completeError(
      FirebaseFunctionsException(code: 'permission-denied', message: 'revoked'),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('More actions'), findsNothing);
    expect(service.requests, isEmpty);
    await tester.pumpWidget(const SizedBox());
    refresh.dispose();
    await service.close();
  });

  testWidgets(
    'host menu opens confirmation with dietary warning and cancel preserves selection',
    (tester) async {
      final service = _Service()..unknown = true;
      await _mount(tester, service);
      expect(find.byTooltip('More actions'), findsOneWidget);
      await tester.tap(find.byTooltip('More actions'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Select for Group'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Some group dietary requirements are unknown'),
        findsOneWidget,
      );
      expect(find.textContaining('Lunch Group'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(service.requests, isEmpty);
      await tester.pumpWidget(const SizedBox());
      await service.close();
    },
  );
  testWidgets('disabled and non-host contexts remain hidden', (tester) async {
    for (final disabled in [true, false]) {
      final service = _Service()
        ..enabled = !disabled
        ..host = disabled;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AssistantGroupAction(
              service: service,
              sessionId: 's',
              revision: 1,
              item: item,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip('More actions'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await service.close();
    }
  });
  testWidgets(
    'stale listener denial uses status and successful selection opens group',
    (tester) async {
      final service = _Service()..status = {'state': 'stale'};
      var navigated = 0;
      await _mount(tester, service, onOpen: () => navigated++);
      service.selections.addError(
        FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied'),
      );
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expect(find.byTooltip('More actions'), findsOneWidget);
      await tester.tap(find.byTooltip('More actions'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Select for Group'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.widgetWithText(FilledButton, 'Select'),
        ),
      );
      await tester.pumpAndSettle();
      expect(service.requests.single.expectedSelectionId, isNull);
      expect(navigated, 1);
      await tester.pumpWidget(const SizedBox());
      await service.close();
    },
  );
  testWidgets(
    'previous authentication session cannot navigate after selection',
    (tester) async {
      final service = _Service()..pending = Completer<Map<String, dynamic>>();
      var navigated = 0;
      await _mount(tester, service, onOpen: () => navigated++);
      await tester.tap(find.byTooltip('More actions'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Select for Group'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.widgetWithText(FilledButton, 'Select'),
        ),
      );
      await tester.pump();
      service.accounts.add(null);
      service.accounts.add('host');
      service.pending!.complete({
        'selectionId': 'new',
        'source': 'assistant',
        'unchanged': false,
      });
      await tester.pumpAndSettle();
      expect(navigated, 0);
      await tester.pumpWidget(const SizedBox());
      await service.close();
    },
  );
  testWidgets('permission failure is not mistaken for a stale selection', (
    tester,
  ) async {
    final service = _Service()..failStatus = true;
    await _mount(tester, service);
    service.selections.addError(
      FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied'),
    );
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(find.byTooltip('More actions'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await service.close();
  });
  testWidgets('returning to assistant refreshes disabled feature eligibility', (
    tester,
  ) async {
    final service = _Service();
    final refresh = ValueNotifier(0);
    await _mount(tester, service, refresh: refresh);
    expect(find.byTooltip('More actions'), findsOneWidget);
    service.enabled = false;
    refresh.value++;
    await tester.pump();
    await tester.pump();
    expect(find.byTooltip('More actions'), findsOneWidget);
    expect(
      tester
          .widget<PopupMenuButton<String>>(find.byType(PopupMenuButton<String>))
          .enabled,
      isFalse,
    );
    await tester.pumpWidget(const SizedBox());
    refresh.dispose();
    await service.close();
  });
  testWidgets('group closure hides the action', (tester) async {
    final service = _Service();
    await _mount(tester, service);
    service.groups.add(
      _Doc({'status': 'closed', 'hostUid': 'host', 'memberCount': 2}),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('More actions'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await service.close();
  });
  testWidgets('group change during selection cannot navigate to another room', (
    tester,
  ) async {
    final service = _Service()..pending = Completer<Map<String, dynamic>>();
    var navigated = 0;
    await _mount(tester, service, onOpen: () => navigated++);
    await tester.tap(find.byTooltip('More actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select for Group'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(FilledButton, 'Select'),
      ),
    );
    await tester.pump();
    service.active = 'new-group';
    service.pending!.complete({
      'selectionId': 'new',
      'source': 'assistant',
      'unchanged': false,
    });
    await tester.pumpAndSettle();
    expect(navigated, 0);
    await tester.pumpWidget(const SizedBox());
    await service.close();
  });
  testWidgets('replacement warns and sends the current selection ID', (
    tester,
  ) async {
    final service = _Service()
      ..status = {
        'state': 'valid',
        'selection': {
          'selectionId': 'old',
          'placeId': 'place-other',
          'state': 'voting',
        },
      };
    await _mount(tester, service);
    await tester.tap(find.byTooltip('More actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select for Group'));
    await tester.pumpAndSettle();
    expect(find.textContaining('reset the current votes'), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(FilledButton, 'Select'),
      ),
    );
    await tester.pumpAndSettle();
    expect(service.requests.single.expectedSelectionId, 'old');
    await tester.pumpWidget(const SizedBox());
    await service.close();
  });
  testWidgets(
    'same restaurant sends its existing selection ID without a reset warning',
    (tester) async {
      final service = _Service()
        ..status = {
          'state': 'valid',
          'selection': {
            'selectionId': 'old',
            'placeId': 'place-alpha',
            'state': 'voting',
          },
        };
      await _mount(tester, service);
      await tester.tap(find.byTooltip('More actions'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Select for Group'));
      await tester.pumpAndSettle();
      expect(find.textContaining('reset the current votes'), findsNothing);
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.widgetWithText(FilledButton, 'Select'),
        ),
      );
      await tester.pumpAndSettle();
      expect(service.requests.single.expectedSelectionId, 'old');
      await tester.pumpWidget(const SizedBox());
      await service.close();
    },
  );
  testWidgets('stale recommendation and confirmed selection hide the action', (
    tester,
  ) async {
    for (final stale in [true, false]) {
      final service = _Service()
        ..staleCard = stale
        ..confirmed = !stale;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AssistantGroupAction(
              service: service,
              sessionId: 's',
              revision: 1,
              item: item,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip('More actions'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await service.close();
    }
  });
  testWidgets(
    'successful selection switches the persistent shell to Group Dining',
    (tester) async {
      final service = _Service();
      final destination = ValueNotifier<int?>(null);
      await tester.pumpWidget(
        MaterialApp(
          home: PersistentNavigationShell(
            selectionRequest: destination,
            directory: const Text('Directory state'),
            groupBuilder: (_) => const Text('Group room'),
            assistantBuilder: (_) => AssistantGroupAction(
              service: service,
              sessionId: 's',
              revision: 1,
              item: item,
              onOpenGroup: () => destination.value = 1,
            ),
            favouritesBuilder: (_) => const Text('Favourites'),
            profileBuilder: (_) => const Text('Profile'),
            onDestinationChanged: (_, _) {},
          ),
        ),
      );
      destination.value = 2;
      await tester.pump();
      await tester.pump();
      service.groups.add(
        _Doc({'status': 'open', 'hostUid': 'host', 'memberCount': 2}),
      );
      await tester.pump();
      service.selections.add(_Doc(null));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('More actions'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Select for Group'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.widgetWithText(FilledButton, 'Select'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Group room'), findsOneWidget);
      expect(find.byType(PersistentNavigationShell), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      destination.dispose();
      await service.close();
    },
  );
}
