import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/config/feature_flags.dart';

void main() {
  test('recommendation pipeline defaults to off', () {
    expect(FeatureFlags.recommendationPipelineV1, isFalse);
    expect(FeatureFlags.aiAssistantV1, isFalse);
  });
}
