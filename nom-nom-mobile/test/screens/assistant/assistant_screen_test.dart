import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/screens/assistant/assistant_screen.dart';
import 'package:nom_nom_mobile/services/assistant_service.dart';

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
  testWidgets('offers a fresh search when saved results need refresh', (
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
        {
          'status': 'clarification',
          'session': session,
          'question': 'Where should I search?',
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
      find.text('Your previous recommendations need to be refreshed.'),
      findsOneWidget,
    );
    await tester.ensureVisible(find.text('Refresh recommendations'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Refresh recommendations'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Where should I search?'), findsOneWidget);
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
    expect(find.text('Home'), findsOneWidget);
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
