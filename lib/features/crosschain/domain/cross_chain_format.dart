import 'package:breez_sdk_spark_flutter/breez_sdk_spark.dart';
import 'package:sabi_wallet/features/crosschain/domain/cross_chain_limits.dart';
import 'package:sabi_wallet/features/crosschain/domain/cross_chain_models.dart';

final _evm = RegExp(r'^0x[0-9a-fA-F]{40}$');
final _base58 = RegExp(r'^[1-9A-HJ-NP-Za-km-z]{32,44}$');
const _uriSchemes = ['ethereum:', 'solana:', 'tron:'];

/// Cheap check that [input] could be an address on another chain (EVM,
/// Solana or Tron, bare or as a payment URI), so the Send screen only asks
/// the SDK about inputs worth asking about. The SDK has the final word: a
/// legacy Bitcoin address is also base58 text of this length.
bool looksLikeCrossChainAddress(String input) {
  final text = input.trim();
  if (text.isEmpty) return false;
  final lower = text.toLowerCase();
  if (_uriSchemes.any(lower.startsWith)) return true;
  return _evm.hasMatch(text) || _base58.hasMatch(text);
}

/// Exact base units of a decimal [text] typed by the user ("5", "5.25",
/// "5."), or null when it is not a plain positive-or-zero number or has more
/// than [decimals] fraction digits.
BigInt? parseDecimalToBase(String text, int decimals) {
  final match = RegExp(r'^(\d*)(?:\.(\d*))?$').firstMatch(text.trim());
  if (match == null) return null;
  final whole = match.group(1) ?? '';
  final fraction = match.group(2) ?? '';
  if (whole.isEmpty && fraction.isEmpty) return null;
  if (fraction.length > decimals) return null;
  final padded = fraction.padRight(decimals, '0');
  return BigInt.parse('${whole.isEmpty ? '0' : whole}$padded');
}

/// Sats worth [usdBase6] (dollars in 6-decimal base units) at [btcUsdRate]
/// dollars per bitcoin, rounded to the nearest sat.
BigInt satsForUsd(BigInt usdBase6, double btcUsdRate) => BigInt.from(
  (usdBase6.toDouble() / 1000000 / btcUsdRate * 100000000).round(),
);

/// Dollars worth [sats] at [btcUsdRate], as 6-decimal base units.
BigInt usdBase6ForSats(BigInt sats, double btcUsdRate) =>
    BigInt.from((sats.toDouble() / 100000000 * btcUsdRate * 1000000).round());

/// An estimate to two decimals, rounded half up with integer math
/// (4912345 at 6 decimals -> "4.91").
String formatUsdt(BigInt amount, int decimals) {
  if (decimals <= 2) {
    return formatBaseUnits(amount, decimals, minFractionDigits: 2);
  }
  var scale = BigInt.one;
  for (var i = 0; i < decimals - 2; i++) {
    scale *= BigInt.from(10);
  }
  final hundredths = (amount + scale ~/ BigInt.two) ~/ scale;
  return formatBaseUnits(hundredths, 2, minFractionDigits: 2);
}

/// "$1,234.50" from USD cents.
String formatUsdCents(BigInt cents) {
  final text = formatBaseUnits(cents, 2, minFractionDigits: 2);
  final parts = text.split('.');
  final whole = parts[0].replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (_) => ',',
  );
  return '\$$whole.${parts[1]}';
}

/// "m:ss" for a countdown; never negative.
String formatCountdown(Duration remaining) {
  final total = remaining.isNegative ? 0 : remaining.inSeconds;
  final seconds = (total % 60).toString().padLeft(2, '0');
  return '${total ~/ 60}:$seconds';
}

/// The chain name as the user knows it ("tron" -> "Tron").
String chainLabel(String chain) {
  final lower = chain.toLowerCase();
  if (lower == 'bsc') return 'BNB Smart Chain';
  if (chain.isEmpty) return chain;
  return chain[0].toUpperCase() + chain.substring(1);
}

/// USD bounds a route publishes, as (minimum, maximum) cents. With [funding]
/// only that asset's bounds; otherwise the widest across the assets it
/// accepts. A null side is unpublished.
({BigInt? min, BigInt? max}) routeUsdBounds(
  CrossChainRoutePair route, {
  CrossChainFunding? funding,
  String usdbTokenIdentifier = '',
}) {
  Iterable<CrossChainRouteLimits> limits;
  if (funding != null) {
    final accepted = acceptedAssetFor(
      route,
      funding,
      usdbTokenIdentifier: usdbTokenIdentifier,
    );
    limits = [if (accepted?.limits != null) accepted!.limits!];
  } else {
    limits = [
      for (final a in route.acceptedAssets)
        if (a.limits != null) a.limits!,
    ];
  }
  BigInt? min;
  BigInt? max;
  for (final l in limits) {
    final lo = l.minUsdCents;
    final hi = l.maxUsdCents;
    if (lo != null && (min == null || lo < min)) min = lo;
    if (hi != null && (max == null || hi > max)) max = hi;
  }
  return (min: min, max: max);
}

/// The address family a delivery chain takes: Tron and Solana have their own,
/// every other chain Orchestra lists is Ethereum-style (EVM).
CrossChainAddressFamily chainAddressFamily(String chain) {
  switch (chain.toLowerCase()) {
    case 'tron':
      return CrossChainAddressFamily.tron;
    case 'solana':
      return CrossChainAddressFamily.solana;
    default:
      return CrossChainAddressFamily.evm;
  }
}
