/// Release switches for features that are not yet available to users.
class FeatureFlags {
  FeatureFlags._();

  /// Allows builds to disable the XB entry point.
  static const bool xbSubscriptionEnabled = bool.fromEnvironment(
    'XB_SUBSCRIPTION_ENABLED',
    defaultValue: true,
  );
}
