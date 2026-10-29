abstract final class FeatureFlags {
  static const recommendationPipelineV1 = bool.fromEnvironment(
    'NOM_NOM_RECOMMENDATION_V1',
    defaultValue: false,
  );
}
