/// Compile-time feature flags.
///
/// Flags are `const`, so code behind a disabled flag is tree-shaken out of
/// release builds. Enable one locally with `--dart-define`, for example:
///
///     flutter run --dart-define=SABI_SAKO_BETA=true
///
/// History: `SABI_ECASH_BETA` used to gate the whole Ecash screen. It was
/// removed when Ecash shipped to everyone (commit 1661c6b0, "Ecash for
/// everyone"); Ecash is now hidden or shown by the "Show Ecash" setting.
class FeatureFlags {
  FeatureFlags._();

  /// Sako: send and claim ecash by text message (docs/SAKO_SPEC.md). Off by
  /// default. With it off the app behaves exactly as before: no Sako UI, no
  /// inbound link, share or clipboard handling, and on Android the share and
  /// link entry point (`SakoInboundActivity`) stays disabled. Read it
  /// through `sakoEnabledProvider` so tests can override it.
  static const bool sakoBeta = bool.fromEnvironment(
    'SABI_SAKO_BETA',
    defaultValue: false,
  );
}
