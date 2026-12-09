/// Limits for the ecash beta.
///
/// docs/SAKO_SPEC.md D7 leaves the real per-user cap to the product owner
/// and sets no number. Until it is decided, the beta uses the
/// docs/CASHU_PLAN.md proposal of ₦20,000. **This is the one constant to
/// change.**
class EcashLimits {
  EcashLimits._();

  /// Maximum ecash balance during the beta, in naira.
  static const int betaCapNgn = 20000;

  /// [betaCapNgn] in sats at [btcNgnRate] (naira per 1 BTC), rounded down.
  static int capSats(double btcNgnRate) {
    if (btcNgnRate <= 0 || btcNgnRate.isNaN || btcNgnRate.isInfinite) {
      throw ArgumentError.value(btcNgnRate, 'btcNgnRate', 'must be > 0');
    }
    return (betaCapNgn / btcNgnRate * 100000000).floor();
  }

  /// [betaCapNgn] for display, e.g. "₦20,000".
  static String get betaCapNgnLabel => '₦${_group(betaCapNgn)}';

  /// Routing fee to leave room for when paying a real mint's invoice from
  /// the main wallet: 1% of [amountSats], at least 5 sats.
  static int lightningFeeReserveSats(int amountSats) {
    final pct = (amountSats / 100).ceil();
    return pct < 5 ? 5 : pct;
  }

  static String _group(int v) => v.toString().replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (_) => ',',
  );
}
