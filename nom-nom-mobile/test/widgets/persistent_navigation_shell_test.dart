import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/widgets/persistent_navigation_shell.dart';

class StatefulDestination extends StatefulWidget {
  const StatefulDestination(this.name, {super.key});
  final String name;
  @override
  State<StatefulDestination> createState() => _StatefulDestinationState();
}

class _StatefulDestinationState extends State<StatefulDestination> {
  int count = 0;
  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: TextButton(
        onPressed: () => setState(() => count++),
        child: Text('${widget.name}: $count'),
      ),
    ),
  );
}

Widget shell({
  Key? key,
  void Function(int, int)? onChange,
  ValueNotifier<int?>? selectionRequest,
}) => MaterialApp(
  home: PersistentNavigationShell(
    key: key,
    selectionRequest: selectionRequest,
    directory: const StatefulDestination('Directory state'),
    groupBuilder: (_) => const StatefulDestination('Group state'),
    assistantBuilder: (_) => const StatefulDestination('Assistant state'),
    favouritesBuilder: (_) => const StatefulDestination('Favourites state'),
    profileBuilder: (_) => const StatefulDestination('Profile state'),
    onDestinationChanged: onChange ?? (_, _) {},
  ),
);

void main() {
  testWidgets('existing map action selects the retained Group destination', (
    tester,
  ) async {
    final request = ValueNotifier<int?>(null);
    addTearDown(request.dispose);
    await tester.pumpWidget(shell(selectionRequest: request));
    request.value = 1;
    await tester.pumpAndSettle();
    expect(find.text('Group state: 0'), findsOneWidget);
    await tester.tap(find.text('Group state: 0'));
    await tester.tap(find.text('Directory'));
    await tester.pumpAndSettle();
    request.value = 1;
    await tester.pumpAndSettle();
    expect(find.text('Group state: 1'), findsOneWidget);
  });
  testWidgets(
    'bottom navigation presents the final five destinations in order',
    (tester) async {
      await tester.pumpWidget(shell());
      const labels = [
        'Directory',
        'Group Dining',
        'AI Assistant',
        'Favourites',
        'Profile',
      ];
      final positions = <double>[];
      for (final label in labels) {
        expect(find.text(label), findsOneWidget);
        positions.add(tester.getCenter(find.text(label)).dx);
      }
      for (var i = 1; i < positions.length; i++) {
        expect(positions[i], greaterThan(positions[i - 1]));
      }
    },
  );
  testWidgets('visited destinations retain state across repeated switches', (
    tester,
  ) async {
    final changes = <String>[];
    await tester.pumpWidget(shell(onChange: (a, b) => changes.add('$a->$b')));
    await tester.tap(find.text('Directory state: 0'));
    await tester.pump();
    await tester.tap(find.text('AI Assistant'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Assistant state: 0'));
    await tester.pump();
    await tester.tap(find.text('Favourites'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('AI Assistant'));
    await tester.pumpAndSettle();
    expect(find.text('Assistant state: 1'), findsOneWidget);
    await tester.tap(find.text('Directory'));
    await tester.pumpAndSettle();
    expect(find.text('Directory state: 1'), findsOneWidget);
    expect(changes, ['0->2', '2->3', '3->2', '2->0']);
  });

  testWidgets('back returns to Directory and invokes destination change', (
    tester,
  ) async {
    final changes = <String>[];
    await tester.pumpWidget(shell(onChange: (a, b) => changes.add('$a->$b')));
    await tester.tap(find.text('Profile'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Directory state: 0'), findsOneWidget);
    expect(changes, ['0->4', '4->0']);
  });

  testWidgets('new session key discards visited destination state', (
    tester,
  ) async {
    await tester.pumpWidget(shell(key: const ValueKey('first-session')));
    await tester.tap(find.text('AI Assistant'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Assistant state: 0'));
    await tester.pump();
    await tester.pumpWidget(shell(key: const ValueKey('second-session')));
    await tester.pumpAndSettle();
    expect(find.text('Directory state: 0'), findsOneWidget);
    await tester.tap(find.text('AI Assistant'));
    await tester.pumpAndSettle();
    expect(find.text('Assistant state: 0'), findsOneWidget);
  });

  testWidgets('back closes a secondary route before switching destinations', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: PersistentNavigationShell(
          directory: const StatefulDestination('Directory state'),
          groupBuilder: (_) => const StatefulDestination('Group state'),
          assistantBuilder: (_) => const StatefulDestination('Assistant state'),
          favouritesBuilder: (_) =>
              const StatefulDestination('Favourites state'),
          profileBuilder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) =>
                      const Scaffold(body: Text('Secondary screen')),
                ),
              ),
              child: const Text('Open secondary screen'),
            ),
          ),
          onDestinationChanged: (_, _) {},
        ),
      ),
    );
    await tester.tap(find.text('Profile'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open secondary screen'));
    await tester.pumpAndSettle();
    expect(find.text('Secondary screen'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Open secondary screen'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Directory state: 0'), findsOneWidget);
  });

  testWidgets('logout removes the shell and a new session starts clean', (
    tester,
  ) async {
    var signedIn = true;
    var session = 0;
    late StateSetter changeSession;
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            changeSession = setState;
            return signedIn
                ? PersistentNavigationShell(
                    key: ValueKey(session),
                    directory: const StatefulDestination('Directory state'),
                    groupBuilder: (_) =>
                        const StatefulDestination('Group state'),
                    assistantBuilder: (_) =>
                        const StatefulDestination('Assistant state'),
                    favouritesBuilder: (_) =>
                        const StatefulDestination('Favourites state'),
                    profileBuilder: (_) =>
                        const StatefulDestination('Profile state'),
                    onDestinationChanged: (_, _) {},
                  )
                : const Scaffold(body: Text('Signed out'));
          },
        ),
      ),
    );
    await tester.tap(find.text('AI Assistant'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Assistant state: 0'));
    changeSession(() => signedIn = false);
    await tester.pumpAndSettle();
    expect(find.text('Signed out'), findsOneWidget);
    expect(find.byType(PersistentNavigationShell), findsNothing);
    changeSession(() {
      signedIn = true;
      session++;
    });
    await tester.pumpAndSettle();
    await tester.tap(find.text('AI Assistant'));
    await tester.pumpAndSettle();
    expect(find.text('Assistant state: 0'), findsOneWidget);
  });
}
