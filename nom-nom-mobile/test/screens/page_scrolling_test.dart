import 'dart:io';

// ignore: depend_on_referenced_packages
import 'package:firebase_auth_platform_interface/firebase_auth_platform_interface.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/models/assistant_models.dart';
import 'package:nom_nom_mobile/models/restaurant.dart';
import 'package:nom_nom_mobile/screens/assistant/assistant_history_sheet.dart';
import 'package:nom_nom_mobile/screens/assistant/assistant_screen.dart';
import 'package:nom_nom_mobile/screens/auth/forgot_password_screen.dart';
import 'package:nom_nom_mobile/screens/auth/login_screen.dart';
import 'package:nom_nom_mobile/screens/budget_screen.dart';
import 'package:nom_nom_mobile/screens/distance_screen.dart';
import 'package:nom_nom_mobile/screens/enable_location_screen.dart';
import 'package:nom_nom_mobile/screens/favourites/favourites_screen.dart';
import 'package:nom_nom_mobile/screens/group_dining/group_dining_screen.dart';
import 'package:nom_nom_mobile/screens/group_dining/group_matching_screen.dart';
import 'package:nom_nom_mobile/screens/home/restaurant_details_screen.dart';
import 'package:nom_nom_mobile/screens/notifications/notification_centre_screen.dart';
import 'package:nom_nom_mobile/screens/profile/budget_distance_screen.dart';
import 'package:nom_nom_mobile/screens/profile/food_preferences_screen.dart';
import 'package:nom_nom_mobile/screens/profile/personal_information_screen.dart';
import 'package:nom_nom_mobile/screens/profile/profile_preferences_screen.dart';
import 'package:nom_nom_mobile/theme/app_theme.dart';
import 'package:nom_nom_mobile/widgets/bottom_navigation_bar.dart';
import 'package:nom_nom_mobile/widgets/persistent_navigation_shell.dart';
import 'package:nom_nom_mobile/widgets/scroll_when_needed.dart';
// ignore: depend_on_referenced_packages
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../group_dining_flow_test.dart'
    show Doc, FakeService, GroupDoc, Members, id;
import '../group_dining_flow_test.dart' as rooms show group;
import 'assistant/assistant_history_sheet_test.dart' show HistoryController;
import 'notifications/notification_centre_test.dart' as notices;

class _SignedOut extends FirebaseAuthPlatform with MockPlatformInterfaceMixin {
  _SignedOut() : super();
  @override
  FirebaseAuthPlatform delegateFor({
    required FirebaseApp app,
    Persistence? persistence,
  }) => this;
  @override
  FirebaseAuthPlatform setInitialValues({
    InternalUserDetails? currentUser,
    String? languageCode,
  }) => this;
  @override
  UserPlatform? get currentUser => null;
}

/// A phone. Flutter on the web never reports insets, so these are the only
/// checks of the notch and keyboard short of a device.
typedef _Phone = ({Size size, EdgeInsets safe, double keyboard, double text});

const _iPhone = (
  size: Size(393, 852),
  safe: EdgeInsets.only(top: 59, bottom: 34),
  keyboard: 0.0,
  text: 1.0,
);
const _small = (
  size: Size(375, 667),
  safe: EdgeInsets.only(top: 20),
  keyboard: 0.0,
  text: 1.0,
);
const _landscape = (
  size: Size(852, 393),
  safe: EdgeInsets.fromLTRB(59, 0, 59, 21),
  keyboard: 0.0,
  text: 1.0,
);

const _phones = <String, _Phone>{
  'iPhone': _iPhone,
  'small iPhone': _small,
  'narrow phone': (
    size: Size(320, 568),
    safe: EdgeInsets.only(top: 20),
    keyboard: 0,
    text: 1,
  ),
  'landscape': _landscape,
  'text 1.3': (
    size: Size(393, 852),
    safe: EdgeInsets.only(top: 59, bottom: 34),
    keyboard: 0,
    text: 1.3,
  ),
  'small iPhone, text 2.0': (
    size: Size(375, 667),
    safe: EdgeInsets.only(top: 20),
    keyboard: 0,
    text: 2,
  ),
};

const _withKeyboard = <String, _Phone>{
  'iPhone keyboard': (
    size: Size(393, 852),
    safe: EdgeInsets.only(top: 59, bottom: 34),
    keyboard: 336,
    text: 1,
  ),
  'small iPhone keyboard': (
    size: Size(375, 667),
    safe: EdgeInsets.only(top: 20),
    keyboard: 260,
    text: 1,
  ),
  'landscape keyboard': (
    size: Size(852, 393),
    safe: EdgeInsets.fromLTRB(59, 0, 59, 21),
    keyboard: 209,
    text: 1,
  ),
};

void _use(WidgetTester tester, _Phone phone) {
  FakeViewPadding padding(EdgeInsets value) => FakeViewPadding(
    left: value.left,
    top: value.top,
    right: value.right,
    bottom: value.bottom,
  );
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = phone.size
    ..viewPadding = padding(phone.safe)
    ..padding = padding(
      phone.keyboard > 0 ? phone.safe.copyWith(bottom: 0) : phone.safe,
    )
    ..viewInsets = FakeViewPadding(bottom: phone.keyboard);
  tester.platformDispatcher.textScaleFactorTestValue = phone.text;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

// Not pumpAndSettle: loading indicators never settle.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

Future<void> _open(WidgetTester tester, _Phone phone, Widget page) async {
  _use(tester, phone);
  await tester.pumpWidget(MaterialApp(theme: AppTheme.light, home: page));
  await _settle(tester);
}

/// The part of the screen not under the notch, home indicator or keyboard.
Rect _usable(_Phone phone) => Rect.fromLTRB(
  phone.safe.left,
  phone.safe.top,
  phone.size.width - phone.safe.right,
  phone.size.height - (phone.keyboard > 0 ? phone.keyboard : phone.safe.bottom),
);

ScrollPosition _scroll(WidgetTester tester) => tester
    .stateList<ScrollableState>(find.byType(Scrollable))
    .firstWhere((state) => state.widget.axis == Axis.vertical)
    .position;

Future<void> _expectReachable(
  WidgetTester tester,
  _Phone phone,
  Finder target,
) async {
  await tester.ensureVisible(target);
  await _settle(tester);
  final rect = tester.getRect(target);
  final usable = _usable(phone);
  expect(
    usable.top <= rect.top + 0.01 &&
        usable.bottom >= rect.bottom - 0.01 &&
        usable.left <= rect.left + 0.01 &&
        usable.right >= rect.right - 0.01,
    isTrue,
    reason: '$target at $rect is not inside $usable',
  );
  expect(target.hitTestable(), findsOneWidget);
}

final _pages = <String, ({Widget Function() page, String button})>{
  'Food Preferences': (
    page: () => FoodPreferencesScreen(
      currentUid: () => 'first',
      loadProfile: () async => {'cuisinePreferences': <String>[]},
    ),
    button: 'Save Preferences',
  ),
  'Budget & Distance': (
    page: () => BudgetDistanceScreen(
      currentUid: () => 'first',
      loadProfile: () async => {
        'budgetPerPerson': 60,
        'preferredDistanceKm': 8,
      },
    ),
    button: 'Save Preferences',
  ),
  'Personal Information': (
    page: () => const PersonalInformationScreen(),
    button: 'Save Changes',
  ),
  'Forgot Password': (
    page: () => const ForgotPasswordScreen(),
    button: 'Send reset link',
  ),
  'Enable Location': (
    page: () => const EnableLocationScreen(),
    button: 'Enable location',
  ),
  'onboarding budget': (page: () => const BudgetScreen(), button: 'Set Budget'),
  'onboarding distance': (
    page: () => const DistanceScreen(budget: 30),
    button: 'Set Distance',
  ),
};

const _restaurant = Restaurant(
  id: 'p1',
  name: 'Fictional Cafe',
  address: 'Road',
  latitude: 3,
  longitude: 101,
  userRatingCount: 1,
  types: [],
);

HistoryController _history() => HistoryController()
  ..sessions = [
    for (var i = 0; i < 20; i++)
      AssistantSessionSummary(
        sessionId: 's$i',
        revision: 1,
        updatedAt: DateTime.utc(2026, 1, 28 - i),
        expiresAt: DateTime.utc(2027),
        title: 'Conversation $i',
      ),
  ];

Widget _historyPage(HistoryController controller) => MaterialApp(
  theme: AppTheme.light,
  home: AssistantHistoryScreen(
    controller: controller,
    sessionValid: ValueNotifier(true),
    onChanged: () {},
  ),
);

Future<void> _openGroup(
  WidgetTester tester,
  Widget Function(FakeService) page,
) async {
  final service = FakeService()
    ..recommendationStatus = {'state': 'ready'}
    ..recommendationResults = {
      'generationId': 'g1',
      'groupVersion': 1,
      'mainResults': [
        for (var i = 0; i < 6; i++)
          {
            'placeId': 'place$i',
            'details': {
              'placeId': 'place$i',
              'name': 'Cafe $i',
              'address': 'Road',
              'latitude': 3.0,
              'longitude': 101.0,
              'types': <String>[],
              'photos': <dynamic>[],
            },
          },
      ],
      'alternatives': <dynamic>[],
    };
  await tester.pumpWidget(
    MaterialApp(theme: AppTheme.light, home: page(service)),
  );
  await tester.pump();
  service.groups.add(GroupDoc(rooms.group(count: 8, ready: 8, all: true)));
  await tester.pump();
  service.people.add(
    Members([
      Doc('host', {'name': 'Aina', 'ready': true}),
      for (var i = 1; i < 8; i++) Doc('m$i', {'name': 'Guest', 'ready': true}),
    ]),
  );
  await tester.pump();
}

typedef _SingleScrollPage = ({
  String title,
  Future<void> Function(WidgetTester) open,
  String last,

  /// Distance from the safe area to the title before scrolling.
  double headerTop,
});

const _fitsUpright = {'Group Matching', 'Group Dining entry'};

final _singleScrollPages = <String, _SingleScrollPage>{
  'Chat History': (
    title: 'Chat History',
    open: (tester) => tester.pumpWidget(_historyPage(_history())),
    last: 'Conversation 19',
    headerTop: 72,
  ),
  'Notifications': (
    title: 'Notifications',
    open: (tester) => tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: NotificationCentreScreen(
          service: notices.service(
            notices.FakeTransport(
              (_) => {
                'items': [
                  for (var i = 0; i < 12; i++)
                    notices.item('n$i', type: 'group_closed', name: 'Table $i'),
                ],
                'nextCursor': '9:a',
              },
            ),
          ),
        ),
      ),
    ),
    last: 'Load more',
    headerTop: 72,
  ),
  'Group Recommendations': (
    title: 'Group Recommendations',
    open: (tester) => _openGroup(
      tester,
      (service) => GroupRecommendationsScreen(
        service: service,
        groupId: id,
        favouriteLoader: () async => [],
      ),
    ),
    last: 'Cafe 5',
    headerTop: 72,
  ),
  'Group room': (
    title: 'Cozy Group Dining Room',
    open: (tester) => _openGroup(
      tester,
      (service) => GroupRoomScreen(service: service, groupId: id),
    ),
    last: 'View Recommendations',
    headerTop: 18.3,
  ),
  // These two fit an upright phone.
  'Group Matching': (
    title: 'Group Matching',
    open: (tester) => _openGroup(
      tester,
      (service) => GroupMatchingScreen(service: service, groupId: id),
    ),
    last: 'View Recommendations',
    headerTop: 72,
  ),
  'Group Dining entry': (
    title: 'Cozy Group Dining Room',
    open: (tester) =>
        _openGroup(tester, (service) => GroupDiningScreen(service: service)),
    last: 'Join Group',
    headerTop: 18.3,
  ),
};

/// Text that can be seen and touched, whose top is above [limit].
Iterable<String?> _textAbove(WidgetTester tester, double limit) => limit == 0
    ? const []
    : find
          .byType(Text)
          .evaluate()
          .where((element) {
            final box = element.renderObject! as RenderBox;
            final rect = box.localToGlobal(Offset.zero) & box.size;
            if (rect.top >= limit || rect.bottom <= 0) return false;
            final hit = HitTestResult();
            tester.binding.hitTestInView(
              hit,
              // Halfway down the part above the limit.
              Offset(rect.center.dx, (rect.top.clamp(0, limit) + limit) / 2),
              tester.view.viewId,
            );
            return hit.path.any((entry) => entry.target == box);
          })
          .map((element) => (element.widget as Text).data);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    const fonts = {
      'Roboto': ['Regular', 'Bold'],
      'DMSerifDisplay': ['Regular'],
      'PlusJakartaSans': ['Regular', 'SemiBold', 'Bold'],
      'Roboto_Condensed': ['Regular', 'SemiBold', 'Bold'],
    };
    for (final MapEntry(:key, :value) in fonts.entries) {
      // Tests cannot use iOS's system font; Roboto stands in for it.
      final loader = FontLoader(key == 'Roboto' ? AppTheme.poppinsFont : key);
      for (final weight in value) {
        final bytes = File('assets/fonts/$key-$weight.ttf').readAsBytesSync();
        loader.addFont(Future.value(ByteData.sublistView(bytes)));
      }
      await loader.load();
    }
    setupFirebaseCoreMocks();
    await Firebase.initializeApp();
    FirebaseAuthPlatform.instance = _SignedOut();
  });

  for (final MapEntry(key: name, value: (:page, :button)) in _pages.entries) {
    final hasField =
        name == 'Personal Information' || name == 'Forgot Password';
    for (final MapEntry(key: label, value: phone) in {
      ..._phones,
      if (hasField) ..._withKeyboard,
    }.entries) {
      testWidgets('$name shows everything: $label', (tester) async {
        await _open(tester, phone, page());
        expect(tester.takeException(), isNull);
        final target = find.widgetWithText(FilledButton, button);
        await _expectReachable(tester, phone, target);
        // The label is not cut off inside the button either.
        final label = tester.renderObject<RenderParagraph>(
          find.descendant(of: target, matching: find.byType(RichText)),
        );
        expect(
          label.getMaxIntrinsicHeight(label.size.width),
          lessThanOrEqualTo(tester.getSize(target).height),
        );
        for (
          var i = 0;
          hasField && i < find.byType(TextField).evaluate().length;
          i++
        ) {
          await _expectReachable(tester, phone, find.byType(TextField).at(i));
        }
        await _expectReachable(
          tester,
          phone,
          find.widgetWithIcon(IconButton, Icons.arrow_back_rounded),
        );
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('$name adds no space or scrolling when it fits', (
      tester,
    ) async {
      const tall = (
        size: Size(430, 1100),
        safe: EdgeInsets.only(top: 59, bottom: 34),
        keyboard: 0.0,
        text: 1.0,
      );
      await _open(tester, tall, page());
      expect(_scroll(tester).maxScrollExtent, 0);
      expect(tester.getTopLeft(find.byIcon(Icons.arrow_back_rounded)).dy, 79);
      if (find.byType(ScrollWhenNeeded).evaluate().isNotEmpty &&
          name != 'Forgot Password') {
        // The button stays at the bottom of the page.
        expect(
          tester.getBottomLeft(find.widgetWithText(FilledButton, button)).dy,
          1100 - 34 - 24 - 12,
        );
      }
    });
  }

  for (final MapEntry(key: label, value: phone) in {
    'iPhone': _iPhone,
    'small iPhone': _small,
    'landscape': _landscape,
  }.entries) {
    testWidgets('the group room stays below the notch: $label', (tester) async {
      _use(tester, phone);
      final service = FakeService()..activeId = id;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: PersistentNavigationShell(
            directory: const SizedBox(),
            groupBuilder: (_) =>
                GroupDiningScreen(service: service, embedded: true),
            assistantBuilder: (_) => const SizedBox(),
            favouritesBuilder: (_) => const SizedBox(),
            profileBuilder: (_) => const SizedBox(),
            onDestinationChanged: (_, _) {},
          ),
        ),
      );
      await tester.tap(find.text('Group Dining'));
      await _settle(tester);
      service.groups.add(
        GroupDoc({
          'name': 'Dinner',
          'code': '123456',
          'hostUid': 'host',
          'status': 'open',
          'memberCount': 2,
          'readyCount': 2,
          'allReady': true,
          'version': 1,
          'location': {'label': 'Sunway', 'latitude': 3.0, 'longitude': 101.0},
        }),
      );
      await tester.pump();
      service.people.add(
        Members([
          Doc('host', {'name': 'Aina', 'ready': true}),
          Doc('guest', {'name': 'Mei', 'ready': true}),
        ]),
      );
      await _settle(tester);
      expect(tester.takeException(), isNull);
      // The header starts where Bite Directory's does.
      final title = find.text('Cozy Group Dining Room');
      expect(tester.getTopLeft(title).dy, closeTo(phone.safe.top + 18.3, 1));

      for (var i = 0; i < 12; i++) {
        await tester.dragFrom(
          tester.getCenter(find.byType(CustomScrollView)),
          const Offset(0, -90),
        );
        await _settle(tester);
        expect(_textAbove(tester, phone.safe.top), isEmpty);
      }
      expect(title.hitTestable(), findsNothing);
      final last = find.text('Generate Recommendations');
      expect(last.hitTestable(), findsOneWidget);
      expect(
        tester.getBottomLeft(last).dy,
        lessThan(tester.getTopLeft(find.byType(AppBottomNavigation)).dy),
      );
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final MapEntry(key: name, value: (:title, :open, :last, :headerTop))
      in _singleScrollPages.entries) {
    for (final MapEntry(key: label, value: phone) in {
      if (!_fitsUpright.contains(name)) ...{
        'iPhone': _iPhone,
        'small iPhone': _small,
        'landscape': _landscape,
      },
      'short landscape': (
        size: const Size(568, 300),
        safe: const EdgeInsets.only(top: 20, bottom: 21),
        keyboard: 0.0,
        text: 1.0,
      ),
    }.entries) {
      testWidgets('$name scrolls as one page: $label', (tester) async {
        _use(tester, phone);
        await open(tester);
        await _settle(tester);
        expect(tester.takeException(), isNull);
        // One scroll area, holding the header and the content.
        final vertical = tester
            .stateList<ScrollableState>(find.byType(Scrollable))
            .where(
              (state) =>
                  state.widget.axis == Axis.vertical &&
                  // Selectable text, such as the group code, has its own.
                  state.context.findAncestorWidgetOfExactType<EditableText>() ==
                      null,
            );
        expect(vertical, hasLength(1));
        final header = find.text(title);
        final start = tester.getTopLeft(header).dy;
        expect(start, closeTo(phone.safe.top + headerTop, 1));
        final scroll = _scroll(tester);
        expect(scroll.maxScrollExtent, greaterThan(0));

        // The header moves exactly as far as the content does.
        scroll.jumpTo(20);
        await _settle(tester);
        expect(tester.getTopLeft(header).dy, start - 20);

        for (var offset = 0.0; offset < scroll.maxScrollExtent; offset += 60) {
          scroll.jumpTo(offset);
          await tester.pump();
          expect(_textAbove(tester, phone.safe.top), isEmpty);
        }
        scroll.jumpTo(scroll.maxScrollExtent);
        await _settle(tester);
        scroll.jumpTo(scroll.maxScrollExtent);
        await _settle(tester);
        final end = find.text(last);
        expect(end.hitTestable(), findsOneWidget);
        expect(
          tester.getBottomLeft(end).dy,
          lessThanOrEqualTo(_usable(phone).bottom),
        );

        scroll.jumpTo(0);
        await _settle(tester);
        expect(tester.getTopLeft(header).dy, start);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      });
    }
  }

  // Bite Directory's and Favourites' headers share these numbers; Favourites
  // is the easier of the two to open on its own.
  for (final MapEntry(key: label, value: phone) in {
    'iPhone': _iPhone,
    'small iPhone': _small,
    'mobile Safari': (
      size: const Size(390, 664),
      safe: EdgeInsets.zero,
      keyboard: 0.0,
      text: 1.0,
    ),
    'narrow, large text': (
      size: const Size(320, 740),
      safe: const EdgeInsets.only(top: 20),
      keyboard: 0.0,
      text: 1.35,
    ),
  }.entries) {
    testWidgets('main headers start at the same place: $label', (tester) async {
      _use(tester, phone);
      Future<(Offset, Offset)> header(
        Widget page,
        String title,
        String subtitle,
      ) async {
        await tester.pumpWidget(MaterialApp(theme: AppTheme.light, home: page));
        await _settle(tester);
        expect(tester.takeException(), isNull, reason: title);
        // Centres, because the row is taller than the title beside it.
        final found = (
          Offset(
            tester.getTopLeft(find.text(title)).dx,
            tester.getCenter(find.text(title)).dy,
          ),
          tester.getTopLeft(find.text(subtitle)),
        );
        await tester.pumpWidget(const SizedBox());
        return found;
      }

      final (title, subtitle) = await header(
        FavouritesScreen(
          embedded: true,
          loadProfile: () async => {},
          loadFavourites: () async => [],
        ),
        'Favourite Restaurants',
        'Restaurants saved for later viewing',
      );
      expect(title.dx, 20);
      for (final (page, name, text) in [
        (
          const ProfilePreferencesScreen(embedded: true),
          'Profile & Preferences',
          'A little about you. Better bites for you.',
        ),
        (
          GroupDiningScreen(service: FakeService(), embedded: true),
          'Cozy Group Dining Room',
          'Create a dining room or join friends.',
        ),
        (
          GroupRoomScreen(service: FakeService(), groupId: id, embedded: true),
          'Cozy Group Dining Room',
          'Create a dining room or join friends.',
        ),
        (
          const AssistantScreen(embedded: true),
          'AI Guide',
          'Natural language food recommendation',
        ),
      ]) {
        final (pageTitle, pageSubtitle) = await header(page, name, text);
        expect(pageTitle.dx, title.dx, reason: name);
        // Large text stretches the rows, which hold different mascots.
        final near = phone.text == 1 ? 1 : 4;
        expect(pageTitle.dy, closeTo(title.dy, near), reason: name);
        expect(pageSubtitle.dx, subtitle.dx, reason: name);
        expect(
          pageSubtitle.dy,
          closeTo(subtitle.dy, near == 1 ? 1 : 12),
          reason: name,
        );
      }
    });
  }

  testWidgets('Login keeps its sign-up link on screen with large text', (
    tester,
  ) async {
    _use(tester, (
      size: const Size(320, 740),
      safe: EdgeInsets.zero,
      keyboard: 0.0,
      text: 1.35,
    ));
    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.light, home: const LoginScreen()),
    );
    await _settle(tester);
    expect(tester.takeException(), isNull);
    expect(
      tester.getTopLeft(find.text('Create an account')).dy,
      greaterThan(tester.getTopLeft(find.text('New to Nom Nom? ')).dy + 10),
    );
  });

  testWidgets('Chat History shows progress and errors while scrolled down', (
    tester,
  ) async {
    _use(tester, _iPhone);
    final controller = _history()..fail = false;
    await tester.pumpWidget(_historyPage(controller));
    await _settle(tester);
    _scroll(tester).jumpTo(_scroll(tester).maxScrollExtent);
    await _settle(tester);
    _scroll(tester).jumpTo(_scroll(tester).maxScrollExtent);
    await _settle(tester);
    expect(find.text('Chat History').hitTestable(), findsNothing);
    controller.fail = true;
    await tester.tap(find.byTooltip('Chat options').last);
    await _settle(tester);
    await tester.tap(find.text('Delete').last);
    await _settle(tester);
    await tester.tap(find.text('Delete').last);
    await _settle(tester);
    final error = find.textContaining('Unable to delete');
    expect(error.hitTestable(), findsOneWidget);
    expect(find.text('Try again').hitTestable(), findsOneWidget);
    expect(
      tester.getBottomLeft(error).dy,
      lessThanOrEqualTo(_usable(_iPhone).bottom),
    );
  });

  group('Restaurant Details', () {
    final hero = find.byIcon(Icons.close_rounded);

    for (final MapEntry(key: label, value: phone) in {
      'iPhone': _iPhone,
      'landscape': _landscape,
    }.entries) {
      testWidgets('as a page stays below the notch: $label', (tester) async {
        await _open(
          tester,
          phone,
          const RestaurantDetailsScreen(
            restaurant: _restaurant,
            distanceKm: null,
          ),
        );
        final viewport = tester.getRect(find.byType(CustomScrollView));
        expect(viewport.top, phone.safe.top);
        expect(viewport.left, phone.safe.left);
        // The list continues behind the home indicator and ends above it.
        expect(viewport.bottom, phone.size.height);
        expect(
          tester.getTopLeft(hero).dy,
          inInclusiveRange(phone.safe.top + 28, phone.safe.top + 45),
        );
        _scroll(tester).jumpTo(_scroll(tester).maxScrollExtent);
        await _settle(tester);
        expect(_textAbove(tester, phone.safe.top), isEmpty);
        expect(tester.takeException(), isNull);
      });

      testWidgets('the sheet keeps its layout: $label', (tester) async {
        _use(tester, phone);
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: Builder(
              builder: (context) => TextButton(
                onPressed: () => showModalBottomSheet<void>(
                  context: context,
                  isScrollControlled: true,
                  useSafeArea: false,
                  builder: (sheetContext) => FractionallySizedBox(
                    heightFactor: 0.92,
                    alignment: Alignment.bottomCenter,
                    child: MediaQuery.removePadding(
                      context: sheetContext,
                      removeTop: true,
                      child: const RestaurantDetailsScreen(
                        restaurant: _restaurant,
                        distanceKm: null,
                      ),
                    ),
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        );
        await tester.tap(find.text('open'));
        await _settle(tester);
        // The page fills the sheet, with no inset of its own.
        expect(
          tester.getRect(find.byType(CustomScrollView)),
          tester.getRect(find.byType(RestaurantDetailsScreen)),
        );
        expect(tester.takeException(), isNull);
      });
    }
  });
}
