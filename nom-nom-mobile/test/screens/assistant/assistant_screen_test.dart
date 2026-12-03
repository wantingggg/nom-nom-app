import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/screens/assistant/assistant_screen.dart';
import 'package:nom_nom_mobile/services/assistant_service.dart';
import 'package:nom_nom_mobile/widgets/nom_nom_mascot.dart';

class _Auth implements AssistantAuthState {
  @override
  bool get isSignedIn => true;
}

class _Client implements AssistantCallableClient {
  final responses = <Object?>[
    {'status': 'session_list', 'sessions': <Object>[]},
    {
      'status': 'session_created',
      'session': {
        'sessionId': '123e4567-e89b-42d3-a456-426614174000',
        'revision': 0,
        'updatedAt': '2026-11-18T10:00:00.000Z',
        'expiresAt': '2026-12-18T10:00:00.000Z',
      },
    },
    {'status': 'session_list', 'sessions': <Object>[]},
  ];

  @override
  Future<Object?> call(String functionName, Map<String, dynamic> data) async =>
      responses.removeAt(0);
}

void main() {
  test('assistant single candidate label does not invent a score', () {
    expect(
      assistantRecommendationMatchLabel(score: null, singleCandidate: true),
      'Recommended',
    );
    expect(
      assistantRecommendationMatchLabel(score: null, singleCandidate: false),
      'Not ranked',
    );
    expect(
      assistantRecommendationMatchLabel(score: 0.83, singleCandidate: true),
      '83% Match',
    );
  });

  testWidgets('restored chat shows aligned mascots and wraps long messages', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final client = _Client();
    final session = {
      'sessionId': '123e4567-e89b-42d3-a456-426614174000',
      'revision': 1,
      'updatedAt': '2026-11-18T10:00:00.000Z',
      'expiresAt': '2026-12-18T10:00:00.000Z',
    };
    const userText =
        'Please find a restaurant with a long description that should wrap safely across several lines.';
    const assistantText =
        'Here is a response with details that should also wrap safely on a narrow phone screen.';
    client.responses
      ..clear()
      ..addAll([
        {
          'status': 'session_list',
          'sessions': [session],
        },
        {
          'status': 'session_loaded',
          'session': session,
          'messages': [
            {
              'role': 'user',
              'text': userText,
              'createdAt': '2026-11-18T10:00:00.000Z',
            },
            {
              'role': 'assistant',
              'text': assistantText,
              'createdAt': '2026-11-18T10:00:01.000Z',
              'responseKind': 'explanation',
              'explanation': {
                'kind': 'restaurant_reason',
                'title': 'Current restaurant',
                'placeId': 'place-one',
                'points': ['It serves Japanese food.'],
              },
            },
          ],
        },
      ]);
    await tester.pumpWidget(
      MaterialApp(
        home: AssistantScreen(
          service: AssistantService(
            callableClient: client,
            authState: _Auth(),
            enabled: true,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text(userText), findsOneWidget);
    expect(find.text(assistantText), findsOneWidget);
    expect(find.textContaining('It serves Japanese food.'), findsOneWidget);
    expect(find.byType(NomNomProfileMascot), findsOneWidget);
    final userRow = find
        .ancestor(of: find.text(userText), matching: find.byType(Row))
        .first;
    final assistantRow = find
        .ancestor(of: find.text(assistantText), matching: find.byType(Row))
        .first;
    final userAvatar = find.descendant(
      of: userRow,
      matching: find.byType(NomNomProfileMascot),
    );
    final assistantAvatar = find.descendant(
      of: assistantRow,
      matching: find.byType(NomNomAiGuideMascot),
    );
    expect(
      tester.getRect(userAvatar).left,
      greaterThan(tester.getRect(find.text(userText)).right),
    );
    expect(
      tester.getRect(assistantAvatar).right,
      lessThan(tester.getRect(find.text(assistantText)).left),
    );
    expect(tester.takeException(), isNull);
  });
  testWidgets('shows guidance without a refresh button for saved results', (
    tester,
  ) async {
    final client = _Client();
    final session = {
      'sessionId': '123e4567-e89b-42d3-a456-426614174000',
      'revision': 1,
      'updatedAt': '2026-11-18T10:00:00.000Z',
      'expiresAt': '2026-12-18T10:00:00.000Z',
    };
    client.responses
      ..clear()
      ..addAll([
        {
          'status': 'session_list',
          'sessions': [session],
        },
        {
          'status': 'session_loaded',
          'session': session,
          'messages': <Object>[],
          'recommendationRefreshRequired': true,
        },
      ]);
    await tester.pumpWidget(
      MaterialApp(
        home: AssistantScreen(
          service: AssistantService(
            callableClient: client,
            authState: _Auth(),
            enabled: true,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      find.text(
        'Earlier recommendation cards are unavailable. '
        'You can ask about your latest recommendations if their references are available.',
      ),
      findsOneWidget,
    );
    expect(find.text('Refresh recommendations'), findsNothing);
    expect(client.responses, isEmpty);
  });
  testWidgets('renders reference header, welcome, prompts and five-tab nav', (
    tester,
  ) async {
    final service = AssistantService(
      callableClient: _Client(),
      authState: _Auth(),
      enabled: true,
    );
    await tester.pumpWidget(
      MaterialApp(home: AssistantScreen(service: service)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('AI Guide'), findsOneWidget);
    expect(find.text('Natural language food recommendation'), findsOneWidget);
    expect(find.textContaining("Hi there! I'm Nom Nom"), findsOneWidget);
    expect(find.textContaining('Halal Japanese under RM40'), findsOneWidget);
    expect(find.text('AI Assistant'), findsOneWidget);
    expect(find.text('Group Dining'), findsOneWidget);
    expect(find.text('Directory'), findsOneWidget);
    expect(find.text('Favourites'), findsOneWidget);
    expect(find.text('Profile'), findsOneWidget);
    expect(find.byTooltip('New chat'), findsOneWidget);
    expect(find.byTooltip('Send message'), findsOneWidget);

    final scaffoldRect = tester.getRect(find.byType(Scaffold).first);
    final newChatCenter = tester.getCenter(find.byIcon(Icons.refresh_rounded));
    expect(newChatCenter.dx, closeTo(scaffoldRect.right - 12 - 22, .1));
  });
}
