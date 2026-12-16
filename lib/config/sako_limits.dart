import 'dart:math' as math;

/// Limits for sending ecash by SMS during the beta.
///
/// [maxSendSats] is 5,000 sats per SMS send. Auwal said "Set the limits
/// your self" on 16 Dec 2026, and 5,000 sats was chosen; he approved
/// opening this change for review the same day. docs/SAKO_SPEC.md D7 left
/// the number open before that. Plain tokens in a text are like cash in an
/// envelope, so the limit stays small. **This is the one constant to
/// change.**
class SakoLimits {
  SakoLimits._();

  /// Largest single send by SMS, in sats. null = no Sako limit of its own,
  /// so only the ecash beta cap applies.
  static const int? maxSendSats = 5000;

  /// The limit that applies: [maxSendSats] if set, never above [ecashCapSats]
  /// (the existing ecash beta cap).
  static int effectiveMaxSendSats(int ecashCapSats) =>
      maxSendSats == null ? ecashCapSats : math.min(maxSendSats!, ecashCapSats);
}
