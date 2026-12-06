/// Compile-time feature flags.
///
/// Flags are `const`, so code behind a disabled flag is tree-shaken out of
/// release builds. Enable one locally with `--dart-define`, for example:
///
///     flutter run --dart-define=SABI_ECASH_BETA=true
class FeatureFlags {
  FeatureFlags._();

  /// Hidden "Ecash (beta)" screen backed by a fake, in-memory Cashu wallet.
  /// Off by default. No real mint and no real funds (see docs/CASHU_PLAN.md).
  static const bool ecashBeta = bool.fromEnvironment(
    'SABI_ECASH_BETA',
    defaultValue: false,
  );
}
