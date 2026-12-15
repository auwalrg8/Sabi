import 'dart:math' as math;

/// Limits for sending ecash by SMS during the beta.
///
/// **PLACEHOLDER. NOT A DECISION.** docs/SAKO_SPEC.md D7 leaves the number
/// to Auwal. Until he sets [maxSendSats], Sako applies no limit of its own
/// and only the existing ecash beta cap (`EcashLimits`) applies, which
/// already stops a balance above the beta cap. Plain tokens in a text are
/// like cash in an envelope, so Auwal should set a small number here before
/// any real-mint beta. **This is the one constant to change.**
class SakoLimits {
  SakoLimits._();

  /// Largest single send by SMS, in sats. null = not set yet (placeholder).
  static const int? maxSendSats = null;

  /// The limit that applies: [maxSendSats] if set, never above [ecashCapSats]
  /// (the existing ecash beta cap).
  static int effectiveMaxSendSats(int ecashCapSats) =>
      maxSendSats == null ? ecashCapSats : math.min(maxSendSats!, ecashCapSats);
}
