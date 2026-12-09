/// Compile-time feature flags.
///
/// Flags are `const`, so code behind a disabled flag is tree-shaken out of
/// release builds. Enable one locally with `--dart-define`, for example:
///
///     flutter run --dart-define=SABI_ECASH_BETA=true
class FeatureFlags {
  FeatureFlags._();

  /// Hidden "Ecash (beta)" screen: a CDK Cashu wallet (via the
  /// `sabi_cashu_ffi` native library) limited to the test mint
  /// `https://testnut.cashudevkit.org`. Off by default; with it off the
  /// entry is hidden and the native library is never loaded
  /// (see docs/CASHU.md).
  static const bool ecashBeta = bool.fromEnvironment(
    'SABI_ECASH_BETA',
    defaultValue: false,
  );
}
