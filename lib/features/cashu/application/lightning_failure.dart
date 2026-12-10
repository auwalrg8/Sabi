import 'dart:async';

/// Turns a failure from the main Lightning wallet into a short reason that is
/// safe to show and to store in ecash history.
///
/// Known cases get a plain-language reason. Anything else falls back to the
/// error text, trimmed to [maxLength] characters, with invoices, tokens,
/// long hex/base64 blobs and mnemonic-like word runs removed.
String lightningFailureReason(Object error, {int maxLength = 120}) {
  final raw = error.toString();
  final lower = raw.toLowerCase();
  bool has(List<String> words) => words.any(lower.contains);

  if (error is TimeoutException || has(['timeout', 'timed out'])) {
    return 'the payment timed out';
  }
  if (has(['sdk not initialized', 'not initialized', 'not connected'])) {
    return 'your main wallet is not ready yet';
  }
  if (has([
    'insufficient',
    'not enough',
    'balance too low',
    'low balance',
    'exceeds balance',
  ])) {
    return 'not enough sats in your main wallet (including fees)';
  }
  if (has([
    'no route',
    'route not found',
    'routenotfound',
    'unreachable',
    'no path',
    'failed to find route',
    'routing',
  ])) {
    return 'no Lightning route to the mint was found';
  }
  if (has(['expired'])) {
    return 'the mint\'s invoice expired';
  }
  if (has([
    'invalid invoice',
    'invalidinvoice',
    'invalid bolt11',
    'invalid payment request',
    'failed to parse',
    'decode',
  ])) {
    return 'the mint\'s invoice could not be read';
  }

  var text =
      redactSecrets(raw)
          .replaceFirst(RegExp(r'^(Exception|Error|StateError)(:\s*)?'), '')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
  if (text.isEmpty || text.toLowerCase() == 'payment failed') {
    return 'the Lightning payment failed';
  }
  if (text.length > maxLength) {
    text = '${text.substring(0, maxLength - 1).trimRight()}…';
  }
  return text;
}

final _patterns = <RegExp>[
  // BOLT11 invoices (any network), optionally with a lightning: prefix.
  RegExp(
    r'(lightning:)?ln(bc|tb|bcrt|tbs|sb)[0-9a-z]{8,}',
    caseSensitive: false,
  ),
  // Cashu tokens.
  RegExp(r'cashu[AB][0-9A-Za-z_\-+/=]{8,}'),
  // Long hex (payment hashes, preimages, keys).
  RegExp(r'\b[0-9a-fA-F]{32,}\b'),
  // Long base64/bech32-like blobs.
  RegExp(r'[0-9A-Za-z_\-+/=]{40,}'),
  // Runs of 12+ short lowercase words (looks like a mnemonic).
  RegExp(r'\b(?:[a-z]{3,8}\s+){11,}[a-z]{3,8}\b'),
];

/// Removes invoices, tokens, long hex/base64 blobs and mnemonic-like word
/// runs from [text].
String redactSecrets(String text) {
  var out = text;
  for (final p in _patterns) {
    out = out.replaceAll(p, '[redacted]');
  }
  return out;
}
