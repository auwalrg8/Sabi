import 'package:sabi_wallet/services/breez_spark_service.dart';

/// The money rails Sabi holds funds on, in the order of the Home card stack
/// (front first) and the Wallet tab list.
enum WalletRail {
  /// Spark wallet: Lightning and on-chain Bitcoin, balance in sats.
  bitcoin,

  /// USDB stable balance (a Spark token), balance in dollars.
  usdb,

  /// USDT held as a plain Spark token (receive and hold; no Stable Balance
  /// conversion), balance in dollars. Hidden until the token id is verified,
  /// see `BreezSparkService.usdtRailEnabled`.
  usdt,

  /// Cashu ecash (beta; users can hide it in Settings), balance in sats
  /// across all mints.
  ecash;

  String get title => switch (this) {
    WalletRail.bitcoin => 'Bitcoin & Lightning',
    WalletRail.usdb => 'USDB Stable',
    WalletRail.usdt => 'USDT',
    WalletRail.ecash => 'Cashu Ecash',
  };

  String get subtitle => switch (this) {
    WalletRail.bitcoin => 'Instant Lightning and on-chain Bitcoin',
    WalletRail.usdb => 'Dollar-stable balance',
    WalletRail.usdt => 'Tether dollars on Spark',
    WalletRail.ecash => 'Private ecash tokens · Beta',
  };
}

/// Balance of one token, converted from the SDK's raw integer amount using
/// the token's decimals (e.g. 1250000 with 6 decimals -> 1.25).
double tokenUnits(BigInt raw, int decimals) {
  if (decimals <= 0) return raw.toDouble();
  var divisor = BigInt.one;
  for (var i = 0; i < decimals; i++) {
    divisor *= BigInt.from(10);
  }
  final whole = raw ~/ divisor;
  final fraction = raw.remainder(divisor);
  return whole.toDouble() + fraction.toDouble() / divisor.toDouble();
}

/// Raw token amount for [units] (e.g. 1.25 with 6 decimals -> 1250000).
/// Goes through the decimal string, so there is no floating point error, and
/// rounds to the token's precision.
BigInt tokenRawAmount(double units, int decimals) {
  if (decimals <= 0) return BigInt.from(units.round());
  return BigInt.parse(units.toStringAsFixed(decimals).replaceAll('.', ''));
}

/// Sats converted to fiat at [btcFiatRate] (fiat per BTC).
double satsToFiat(int sats, double btcFiatRate) =>
    sats / 100000000 * btcFiatRate;

/// Sum of every rail in fiat. Rails whose balance or rate is unknown are left
/// out; returns null when nothing could be converted.
double? totalFiat({
  required int? bitcoinSats,
  required double? usdb,
  required int? ecashSats,
  required double? btcFiatRate,
  required double? usdFiatRate,
  double? usdt,
}) {
  double? total;
  void add(double v) => total = (total ?? 0) + v;
  if (btcFiatRate != null) {
    if (bitcoinSats != null) add(satsToFiat(bitcoinSats, btcFiatRate));
    if (ecashSats != null) add(satsToFiat(ecashSats, btcFiatRate));
  }
  if (usdb != null && usdFiatRate != null) add(usdb * usdFiatRate);
  if (usdt != null && usdFiatRate != null) add(usdt * usdFiatRate);
  return total;
}

/// Filters for Recent activity.
enum ActivityFilter {
  all('All'),
  received('Received'),
  sent('Sent'),
  bills('Bills');

  const ActivityFilter(this.label);
  final String label;
}

/// A Utilities (VTU) order as far as matching goes: what it cost in sats and
/// when it was placed.
typedef BillOrder = ({int sats, DateTime createdAt});

/// How long after placing a Utilities order its payment can settle.
const billMatchWindow = Duration(minutes: 15);

/// Ids of outgoing payments that paid a Utilities order. SDK payment records
/// carry no memo, so a payment is matched to an order with the same sats
/// amount placed up to [billMatchWindow] before it (each order and each
/// payment is used at most once, closest in time first).
Set<String> billPaymentIds(List<PaymentRecord> payments, List<BillOrder> orders) {
  final ids = <String>{};
  final used = <int>{};
  final outgoing = [
    for (final p in payments)
      if (!p.isIncoming) p,
  ]..sort((a, b) => a.paymentTime.compareTo(b.paymentTime));
  for (final p in outgoing) {
    final paidAt = DateTime.fromMillisecondsSinceEpoch(p.paymentTime);
    int? best;
    Duration? bestGap;
    for (var i = 0; i < orders.length; i++) {
      if (used.contains(i) || orders[i].sats != p.amountSats) continue;
      final gap = paidAt.difference(orders[i].createdAt);
      // Small negative gaps allow for clock skew between the two timestamps.
      if (gap < const Duration(minutes: -1) || gap > billMatchWindow) continue;
      if (bestGap == null || gap.abs() < bestGap) {
        best = i;
        bestGap = gap.abs();
      }
    }
    if (best != null) {
      used.add(best);
      ids.add(p.id);
    }
  }
  return ids;
}

/// [payments] matching [filter], order kept. [billIds] comes from
/// [billPaymentIds].
List<PaymentRecord> filterActivity(
  List<PaymentRecord> payments,
  ActivityFilter filter, {
  Set<String> billIds = const {},
}) => switch (filter) {
  ActivityFilter.all => payments,
  ActivityFilter.received => [
    for (final p in payments)
      if (p.isIncoming) p,
  ],
  ActivityFilter.sent => [
    for (final p in payments)
      if (!p.isIncoming) p,
  ],
  ActivityFilter.bills => [
    for (final p in payments)
      if (billIds.contains(p.id)) p,
  ],
};
