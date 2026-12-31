/// Recipient parsing for the Send screen.
///
/// This file is deliberately pure Dart (no Flutter imports) so it can be unit
/// tested without a widget, a wallet or the Breez SDK. The screen maps
/// [ParsedRecipientKind] onto its own `RecipientType` and send flow.
library;

/// What kind of destination the user entered.
enum ParsedRecipientKind {
  lightningInvoice,
  lightningAddress,
  npub,
  sabiName,
  phone,
  bitcoinAddress,
  unknown,
}

/// A parsed Send-screen recipient.
class ParsedRecipient {
  const ParsedRecipient({
    required this.kind,
    required this.value,
    this.amountSats,
  });

  final ParsedRecipientKind kind;

  /// The value to hand to the wallet/SDK: trimmed, with a `lightning:` scheme
  /// or a BIP21 wrapper removed. For a `bitcoin:` URI this is the address.
  final String value;

  /// Amount encoded in a BOLT11 invoice, or null when the invoice has no
  /// amount (or when this is not an invoice).
  final int? amountSats;

  bool get isBitcoinAddress => kind == ParsedRecipientKind.bitcoinAddress;
}

const String _lightningScheme = 'lightning:';
const String _bitcoinScheme = 'bitcoin:';

/// Classifies [raw] the way the Send screen needs.
///
/// Order matters: specific shapes (invoice, npub, lightning address, phone)
/// are checked before the loose on-chain prefix heuristic, so an `npub…` is
/// not mistaken for a testnet address.
ParsedRecipient parseRecipient(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) {
    return const ParsedRecipient(kind: ParsedRecipientKind.unknown, value: '');
  }

  // `lightning:` is a URI scheme and also shows up as a prefix on QR codes.
  // Strip it, but keep the payload's original case for the SDK.
  var input = trimmed;
  if (input.toLowerCase().startsWith(_lightningScheme)) {
    input = input.substring(_lightningScheme.length).trim();
    if (input.isEmpty) {
      return const ParsedRecipient(
        kind: ParsedRecipientKind.unknown,
        value: '',
      );
    }
  }

  // BIP21: bitcoin:<address>?lightning=<invoice>. Prefer the invoice when one
  // is present; otherwise treat it as an on-chain address.
  if (input.toLowerCase().startsWith(_bitcoinScheme)) {
    final uri = Uri.tryParse(input);
    if (uri != null) {
      Map<String, String> params;
      try {
        // Decoding can throw on malformed percent-encoding (e.g. invalid
        // UTF-8 bytes). Refuse the URI instead of crashing the Send screen.
        params = uri.queryParameters;
      } on FormatException {
        return ParsedRecipient(kind: ParsedRecipientKind.unknown, value: input);
      }

      // BIP21/BIP321: an unknown `req-` parameter is required, so a wallet
      // that does not implement it MUST abort the whole URI. We implement
      // none, so any `req-` parameter makes the URI unusable.
      final hasUnsupportedRequired = params.keys.any(
        (key) => key.toLowerCase().startsWith('req-'),
      );
      if (hasUnsupportedRequired) {
        return ParsedRecipient(kind: ParsedRecipientKind.unknown, value: input);
      }

      final invoice = _queryParam(params, 'lightning');
      if (invoice != null && invoice.trim().isNotEmpty) {
        final normalized = invoice.trim();
        return ParsedRecipient(
          kind: ParsedRecipientKind.lightningInvoice,
          value: normalized,
          amountSats: parseBolt11AmountSats(normalized),
        );
      }
      final address = uri.path.trim();
      if (address.isNotEmpty) {
        return ParsedRecipient(
          kind: ParsedRecipientKind.bitcoinAddress,
          value: address,
        );
      }
    }
    return ParsedRecipient(kind: ParsedRecipientKind.unknown, value: input);
  }

  final lower = input.toLowerCase();

  // BOLT11. `lnbcrt` starts with `lnbc` and `lntbs` with `lntb`, so the longer
  // regtest/signet networks are covered here; [parseBolt11AmountSats]
  // validates the network precisely.
  final isInvoice =
      lower.startsWith('lnbc') ||
      lower.startsWith('lntb') ||
      lower.startsWith('lnsb');
  if (isInvoice) {
    return ParsedRecipient(
      kind: ParsedRecipientKind.lightningInvoice,
      value: input,
      amountSats: parseBolt11AmountSats(input),
    );
  }

  // Before the npub check: npubx.cash addresses (`npub1…@npubx.cash`, the
  // Lightning address of every Sabi wallet) start with "npub" too. A bare
  // npub never contains '@'.
  if (input.contains('@') && input.contains('.')) {
    return ParsedRecipient(
      kind: ParsedRecipientKind.lightningAddress,
      value: input,
    );
  }

  if (lower.startsWith('npub')) {
    return ParsedRecipient(kind: ParsedRecipientKind.npub, value: input);
  }

  if (input.startsWith('@')) {
    return ParsedRecipient(kind: ParsedRecipientKind.sabiName, value: input);
  }

  if (RegExp(r'^\+?\d{6,}$').hasMatch(input)) {
    return ParsedRecipient(kind: ParsedRecipientKind.phone, value: input);
  }

  if (_looksLikeBitcoinAddress(input)) {
    return ParsedRecipient(
      kind: ParsedRecipientKind.bitcoinAddress,
      value: input,
    );
  }

  return ParsedRecipient(kind: ParsedRecipientKind.unknown, value: input);
}

/// Reads the amount in a BOLT11 invoice, in sats.
///
/// Returns null when the invoice has no amount, or when the amount is below
/// one satoshi (e.g. `100p`), or when [invoice] is not a BOLT11 invoice.
///
/// The amount lives in the human-readable part:
///
///     ln  <network>  [<amount>][<unit>]  1  <data>
///
/// The data part uses the bech32 charset, which never contains `1`, so the
/// last `1` is always the separator. Anchoring on it avoids reading the
/// separator (or data digits) as part of the amount.
int? parseBolt11AmountSats(String invoice) {
  var input = invoice.trim();
  if (input.toLowerCase().startsWith(_lightningScheme)) {
    input = input.substring(_lightningScheme.length).trim();
  }
  if (input.isEmpty) return null;

  final separator = input.lastIndexOf('1');
  if (separator <= 0) return null;

  // Lowercase only for parsing; the caller keeps the original value.
  final humanReadable = input.substring(0, separator).toLowerCase();
  final match = RegExp(
    r'^ln(bcrt|tbs|bc|tb|sb)(\d*)([munp]?)$',
  ).firstMatch(humanReadable);
  if (match == null) return null;

  final digits = match.group(2) ?? '';
  if (digits.isEmpty) return null; // amountless invoice

  final amount = int.tryParse(digits);
  if (amount == null || amount <= 0) return null;

  return _satsFor(amount, match.group(3) ?? '');
}

/// Total number of satoshis that can ever exist (21,000,000 BTC).
const int _maxSats = 21000000 * 100000000;

/// Sats represented by [amount] of the given BOLT11 [unit], or null when the
/// result rounds below one satoshi (e.g. `100p`) or above the total supply.
///
/// Conversion is integer-only and rounds to the nearest satoshi, away from
/// zero, matching the previous double-based implementation.
///
/// The amount is bounds-checked **before** multiplying, so the fixed-width
/// multiply cannot overflow. Without this, a huge amount would wrap to a small
/// positive value and be returned as a bogus payment amount.
int? _satsFor(int amount, String unit) {
  final (numerator, denominator) = switch (unit) {
    'm' => (100000, 1), // milli-bitcoin (1 mBTC = 100,000 sats)
    'u' => (100, 1), // micro-bitcoin (1 uBTC = 100 sats)
    'n' => (1, 10), // nano-bitcoin (1 sat = 10 nBTC)
    'p' => (1, 10000), // pico-bitcoin (1 sat = 10,000 pBTC)
    _ => (100000000, 1), // whole bitcoin
  };

  // Largest amount in this unit that still fits within the total supply.
  // `p` needs no cap: 10,000 pBTC = 1 sat, so any int64 amount stays under the
  // supply. The other bounds use division (or one multiply) and cannot
  // overflow, so the value checked is exact before `amount * numerator`.
  final maxAmount = switch (unit) {
    'm' => _maxSats ~/ 100000,
    'u' => _maxSats ~/ 100,
    'n' => _maxSats * 10,
    'p' => null,
    _ => _maxSats ~/ 100000000,
  };
  if (maxAmount != null && amount > maxAmount) return null;

  // Round to the nearest satoshi using quotient + remainder. Adding
  // `denominator ~/ 2` to `scaled` would overflow for a pico amount near
  // int64 max; `remainder * 2` is tiny and always safe.
  final scaled = amount * numerator;
  final quotient = scaled ~/ denominator;
  final remainder = scaled % denominator;
  final sats = remainder * 2 >= denominator ? quotient + 1 : quotient;
  if (sats <= 0 || sats > _maxSats) return null;
  return sats;
}

/// Case-insensitive BIP21 query lookup (parameter names are usually lowercase).
String? _queryParam(Map<String, String> params, String name) {
  for (final entry in params.entries) {
    if (entry.key.toLowerCase() == name) return entry.value;
  }
  return null;
}

/// Shape check for a Bitcoin address: bech32/bech32m (bc1, tb1, bcrt1) or
/// base58 legacy/P2SH (1, 3, m, n, 2). The old prefix-only check also matched
/// any word starting with m, n, 1, 2 or 3. The SDK validates the checksum
/// when the payment is prepared.
final RegExp _bech32Address = RegExp(
  r'^(bc1|tb1|bcrt1)[02-9ac-hj-np-z]{8,87}$',
  caseSensitive: false,
);
final RegExp _base58Address = RegExp(r'^[13mn2][a-km-zA-HJ-NP-Z1-9]{25,34}$');

bool _looksLikeBitcoinAddress(String input) =>
    _bech32Address.hasMatch(input) || _base58Address.hasMatch(input);
