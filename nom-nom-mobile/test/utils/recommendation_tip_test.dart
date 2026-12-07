import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/widgets/recommendation_tip.dart';

void main() {
  testWidgets('shows the complete explanation and its qualification', (
    tester,
  ) async {
    const message =
        'Available restaurant information supports your Japanese cuisine preference. Available pricing cannot confirm whether it fits your RM30 budget.';
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: RecommendationTip(text: message)),
      ),
    );
    final text = tester.widget<Text>(find.byType(Text).first);
    expect(text.maxLines, isNull);
    expect(text.textSpan!.toPlainText(), 'Nom Nom Tip: $message');
  });
}
