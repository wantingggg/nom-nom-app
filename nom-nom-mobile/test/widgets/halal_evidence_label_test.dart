import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/widgets/halal_evidence_label.dart';

void main() {
  testWidgets('shows only supported source-specific evidence labels', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Column(
          children: [
            HalalEvidenceLabel(status: 'officially_verified'),
            HalalEvidenceLabel(status: 'google_listed_halal'),
            HalalEvidenceLabel(status: 'halal_unknown'),
            HalalEvidenceLabel(status: 'unexpected'),
          ],
        ),
      ),
    );
    expect(
      find.text("Listed in Malaysia's Official Halal Directory"),
      findsOneWidget,
    );
    expect(find.text('Halal information from Google'), findsOneWidget);
    expect(find.textContaining('non-Halal'), findsNothing);
  });
}
