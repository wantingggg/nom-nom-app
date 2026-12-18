import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/screens/assistant/assistant_screen.dart';
import 'package:nom_nom_mobile/services/assistant_service.dart';

class _Auth implements AssistantAuthState {
  @override
  bool get isSignedIn => true;
}

const _session = {
  'sessionId': '123e4567-e89b-42d3-a456-426614174000',
  'revision': 0,
  'updatedAt': '2026-11-18T10:00:00.000Z',
  'expiresAt': '2026-12-18T10:00:00.000Z',
};

class _Client implements AssistantCallableClient {
  _Client(this.items);

  final List<Map<String, Object?>> items;

  @override
  Future<Object?> call(String functionName, Map<String, dynamic> data) async =>
      switch (data['action']) {
        'turn' => {
          'status': 'recommendation',
          'session': {..._session, 'revision': 1},
          'recommendation': {
            'status': 'ranked',
            'origin': {'source': 'gps', 'latitude': 3.0, 'longitude': 101.0},
            'mainResults': [
              for (final item in items)
                if (item['budgetGroup'] == 'main') item,
            ],
            'alternatives': [
              for (final item in items)
                if (item['budgetGroup'] != 'main') item,
            ],
            'counts': {
              'received': items.length,
              'eligible': items.length,
              'main': items.length,
              'alternatives': 0,
              'excluded': 0,
            },
            'exclusionReasons': <String, int>{},
            'retrievalWarnings': <String>[],
            'error': null,
          },
        },
        'new_chat' => {'status': 'session_created', 'session': _session},
        _ => {'status': 'session_list', 'sessions': <Object>[]},
      };
}

Map<String, Object?> _item(
  int rank, {
  bool broader = false,
  String group = 'main',
}) => {
  'restaurant': {
    'placeId': 'place-$rank',
    'name': 'Place $rank',
    'latitude': 3.0,
    'longitude': 101.0,
  },
  'cuisineEvidence': <Object>[],
  'priceAssessments': <Object>[],
  'distanceKm': 1,
  'halalStatus': 'halal_unknown',
  'budgetGroup': group,
  'topsisRank': rank,
  'displayPosition': rank,
  'relativeCloseness': 0.5,
  'explanations': <Object>[],
  'caveats': <Object>[],
  if (broader) 'broaderSuggestion': true,
};

Future<void> _ask(WidgetTester tester, List<Map<String, Object?>> items) async {
  await tester.binding.setSurfaceSize(const Size(500, 2400));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      home: AssistantScreen(
        service: AssistantService(
          callableClient: _Client(items),
          authState: _Auth(),
          enabled: true,
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
  await tester.enterText(find.byType(TextField), 'bingsu');
  await tester.tap(find.byTooltip('Send message'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
}

void main() {
  testWidgets('broader suggestions are marked apart from budget alternatives', (
    tester,
  ) async {
    await _ask(tester, [
      _item(1),
      _item(2, broader: true),
      _item(3, group: 'alternative'),
      _item(4, broader: true, group: 'alternative'),
    ]);
    expect(find.text('Place 1'), findsOneWidget);
    expect(find.textContaining('aren\'t clear matches'), findsOneWidget);
    expect(find.textContaining('km  ·  Broader suggestion'), findsNWidgets(2));
    expect(
      find.textContaining('Broader suggestion  ·  Alternative'),
      findsOneWidget,
    );
  });

  testWidgets('says so when every card is broader', (tester) async {
    await _ask(tester, [_item(1, broader: true), _item(2, broader: true)]);
    expect(
      find.textContaining('I couldn\'t find a clear match'),
      findsOneWidget,
    );
  });

  testWidgets('clear matches carry no label or notice', (tester) async {
    await _ask(tester, [_item(1), _item(2, group: 'alternative')]);
    expect(find.text('Place 1'), findsOneWidget);
    expect(find.textContaining('roader'), findsNothing);
    expect(find.textContaining('clear match'), findsNothing);
  });
}
