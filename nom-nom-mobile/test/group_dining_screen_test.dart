import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/screens/group_dining/group_dining_screen.dart';
import 'package:nom_nom_mobile/services/group_dining_service.dart';

class FakeGroupService implements GroupDiningService {
  Map<String, dynamic>? request;
  @override
  String get uid => 'member';
  @override
  Future<String> call(Map<String, dynamic> data) async {
    request = data;
    return '12345678901234567890';
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('validates required preferences before contacting backend', (
    tester,
  ) async {
    final service = FakeGroupService();
    await tester.pumpWidget(
      MaterialApp(
        home: GroupPreferencesScreen(
          service: service,
          groupId: '12345678901234567890',
        ),
      ),
    );
    await tester.ensureVisible(find.text('Save & Mark Ready'));
    await tester.tap(find.text('Save & Mark Ready'));
    await tester.pump();
    expect(
      find.text('Choose a cuisine and enter a valid budget and distance.'),
      findsOneWidget,
    );
    expect(service.request, isNull);
  });

  testWidgets('sends group-only preference contract and marks ready', (
    tester,
  ) async {
    final service = FakeGroupService();
    await tester.pumpWidget(
      MaterialApp(
        home: GroupPreferencesScreen(
          service: service,
          groupId: '12345678901234567890',
        ),
      ),
    );
    expect(find.text('Favourite Cuisine'), findsOneWidget);
    expect(find.text('Vegetarian'), findsNothing);
    await tester.tap(find.text('Japanese'));
    await tester.enterText(
      find.widgetWithText(TextField, 'Enter budget per person'),
      '40',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Enter preferred distance'),
      '5',
    );
    await tester.ensureVisible(find.text('Save & Mark Ready'));
    await tester.tap(find.text('Save & Mark Ready'));
    await tester.pumpAndSettle();
    expect(service.request, {
      'action': 'preferences',
      'groupId': '12345678901234567890',
      'preferences': {
        'cuisineIds': ['japanese'],
        'budgetPerPerson': 40.0,
        'preferredDistanceKm': 5.0,
        'halalRequired': false,
      },
    });
  });
}
