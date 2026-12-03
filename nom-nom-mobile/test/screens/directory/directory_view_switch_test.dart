import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/screens/directory/directory_screen.dart';
import 'package:nom_nom_mobile/screens/directory/directory_shared_controller.dart';
import 'package:nom_nom_mobile/screens/home/home_preference_policy.dart';
import 'package:nom_nom_mobile/models/recommendation_request.dart';

class ViewHarness extends StatefulWidget {
  const ViewHarness({super.key, required this.scroll, required this.onLoad});
  final ScrollController scroll;
  final VoidCallback onLoad;
  @override
  State<ViewHarness> createState() => _ViewHarnessState();
}

class _ViewHarnessState extends State<ViewHarness> {
  bool map = false;
  @override
  void initState() {
    super.initState();
    widget.onLoad();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: DirectoryViewStack(
      showingMap: map,
      list: Column(
        children: [
          DirectoryViewSwitch(
            showingMap: false,
            onPressed: () => setState(() => map = true),
          ),
          Expanded(
            child: ListView.builder(
              controller: widget.scroll,
              itemCount: 50,
              itemBuilder: (_, index) =>
                  SizedBox(height: 60, child: Text('Restaurant $index')),
            ),
          ),
        ],
      ),
      map: Column(
        children: [
          DirectoryViewSwitch(
            showingMap: true,
            onPressed: () => setState(() => map = false),
          ),
          const Text('Map camera and markers'),
        ],
      ),
    ),
  );
}

void main() {
  testWidgets(
    'Directory header displays an informational confirmed location and map action',
    (tester) async {
      var opened = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DirectoryHeader(
              locationLabel: 'Subang Jaya',
              onShowMap: () => opened = true,
            ),
          ),
        ),
      );
      expect(find.text('Bite Directory'), findsOneWidget);
      expect(
        find.text('Ranked restaurants based on your taste profile'),
        findsOneWidget,
      );
      expect(find.text('Subang Jaya'), findsOneWidget);
      expect(find.byTooltip('Refine your bites'), findsNothing);
      expect(find.byTooltip('Show map view'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Subang Jaya')).dy,
        greaterThan(tester.getTopLeft(find.text('Bite Directory')).dy),
      );
      await tester.tap(find.byTooltip('Show map view'));
      expect(opened, isTrue);
    },
  );
  testWidgets(
    'both views observe the same filters and switching does not search',
    (tester) async {
      final controller = DirectorySharedController('user');
      addTearDown(controller.dispose);
      var requests = 0;
      controller.search = (filters, query) async {
        requests++;
        final token = controller.begin('user', filters)!;
        const origin = RecommendationOrigin(
          source: RecommendationOriginSource.mapPosition,
          latitude: 3,
          longitude: 101,
        );
        controller.complete(
          uid: 'user',
          token: token,
          origin: origin,
          sourceRequest: filters.request(origin: origin, searchQuery: query),
          sourceResponse: null,
          results: const [],
        );
      };
      var map = false;
      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) => Scaffold(
              body: ListenableBuilder(
                listenable: controller,
                builder: (context, _) => DirectoryViewStack(
                  showingMap: map,
                  list: Column(
                    children: [
                      DirectoryViewSwitch(
                        showingMap: false,
                        onPressed: () => setState(() => map = true),
                      ),
                      Text('List: ${controller.filters.cuisineIds.join(',')}'),
                      TextButton(
                        onPressed: () => controller.apply(
                          const HomeExplicitFilters(
                            cuisineIds: ['indian', 'japanese'],
                            budgetMyr: 30,
                            halalRequired: true,
                          ),
                          '',
                          'user',
                        ),
                        child: const Text('Apply'),
                      ),
                    ],
                  ),
                  map: Column(
                    children: [
                      DirectoryViewSwitch(
                        showingMap: true,
                        onPressed: () => setState(() => map = false),
                      ),
                      Text('Map: ${controller.filters.cuisineIds.join(',')}'),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Apply'));
      await tester.pump();
      expect(find.text('List: indian,japanese'), findsOneWidget);
      expect(requests, 1);
      await tester.tap(find.byTooltip('Show map view'));
      await tester.pump();
      expect(find.text('Map: indian,japanese'), findsOneWidget);
      expect(controller.filters.halalRequired, isTrue);
      expect(
        (controller.request!.directory!.budget as UpToRecommendationBudget)
            .mode,
        RecommendationBudgetMode.strict,
      );
      expect(requests, 1);
    },
  );

  testWidgets(
    'defaults to list, switches accessibly and preserves list position without loading again',
    (tester) async {
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      var loads = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: ViewHarness(scroll: scroll, onLoad: () => loads++),
        ),
      );
      expect(find.text('Restaurant 0'), findsOneWidget);
      expect(find.byTooltip('Show map view'), findsOneWidget);
      await tester.drag(find.byType(ListView), const Offset(0, -700));
      await tester.pumpAndSettle();
      final position = scroll.offset;
      expect(position, greaterThan(0));
      await tester.tap(find.byTooltip('Show map view'));
      await tester.pump();
      expect(find.text('Map camera and markers'), findsOneWidget);
      expect(find.byTooltip('Show list view'), findsOneWidget);
      await tester.tap(find.byTooltip('Show list view'));
      await tester.pump();
      expect(scroll.offset, position);
      expect(loads, 1);
    },
  );
}
