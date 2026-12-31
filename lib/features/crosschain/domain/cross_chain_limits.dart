import 'package:breez_sdk_spark_flutter/breez_sdk_spark.dart';
import 'package:sabi_wallet/features/crosschain/domain/cross_chain_models.dart';

/// Whether [asset] is the Spark-side asset for [funding].
bool _isFunding(
  SparkAsset asset,
  CrossChainFunding funding,
  String usdbTokenIdentifier,
) => switch (asset) {
  SparkAsset_Bitcoin() => funding == CrossChainFunding.bitcoin,
  SparkAsset_Token(:final tokenIdentifier) =>
    funding == CrossChainFunding.usdb && tokenIdentifier == usdbTokenIdentifier,
};

/// The route's entry for [funding] (bitcoin, or the USDB token), or null when
/// the route does not take that asset.
CrossChainAcceptedAsset? acceptedAssetFor(
  CrossChainRoutePair route,
  CrossChainFunding funding, {
  required String usdbTokenIdentifier,
}) {
  for (final accepted in route.acceptedAssets) {
    if (_isFunding(accepted.asset, funding, usdbTokenIdentifier)) {
      return accepted;
    }
  }
  return null;
}

/// True when [route] can be paid from (or lands in) [funding].
bool routeSupportsFunding(
  CrossChainRoutePair route,
  CrossChainFunding funding, {
  required String usdbTokenIdentifier,
}) =>
    acceptedAssetFor(
      route,
      funding,
      usdbTokenIdentifier: usdbTokenIdentifier,
    ) !=
    null;

/// Checks [amount] (base units of the asset paid in) against [limits].
///
/// [usdCents] is the order's value in USD cents when known; it is checked
/// against the USD bounds. Either denomination may be unpublished. A missing
/// bound means "no published limit", never zero.
CrossChainLimitResult checkCrossChainLimits(
  CrossChainRouteLimits? limits, {
  required BigInt amount,
  BigInt? usdCents,
}) {
  if (limits == null) {
    return const CrossChainLimitResult(CrossChainLimitStatus.unpublished);
  }
  final minAmount = limits.minAmount;
  final maxAmount = limits.maxAmount;
  final minUsd = limits.minUsdCents;
  final maxUsd = limits.maxUsdCents;
  if (minAmount == null &&
      maxAmount == null &&
      minUsd == null &&
      maxUsd == null) {
    return const CrossChainLimitResult(CrossChainLimitStatus.unpublished);
  }
  if (minAmount != null && amount < minAmount) {
    return CrossChainLimitResult(
      CrossChainLimitStatus.tooSmall,
      boundAmount: minAmount,
      boundUsdCents: minUsd,
    );
  }
  if (usdCents != null && minUsd != null && usdCents < minUsd) {
    return CrossChainLimitResult(
      CrossChainLimitStatus.tooSmall,
      boundAmount: minAmount,
      boundUsdCents: minUsd,
    );
  }
  if (maxAmount != null && amount > maxAmount) {
    return CrossChainLimitResult(
      CrossChainLimitStatus.tooLarge,
      boundAmount: maxAmount,
      boundUsdCents: maxUsd,
    );
  }
  if (usdCents != null && maxUsd != null && usdCents > maxUsd) {
    return CrossChainLimitResult(
      CrossChainLimitStatus.tooLarge,
      boundAmount: maxAmount,
      boundUsdCents: maxUsd,
    );
  }
  return const CrossChainLimitResult(CrossChainLimitStatus.within);
}

/// USD cents of a Spark-side [amount]: USDB is a dollar at parity, bitcoin
/// needs [btcUsdRate] (dollars per BTC) and is null without it.
BigInt? sparkAmountUsdCents(
  CrossChainFunding funding,
  BigInt amount, {
  double? btcUsdRate,
}) {
  switch (funding) {
    case CrossChainFunding.usdb:
      // 6 decimals: 1000000 = 1 USD = 100 cents.
      return amount ~/ BigInt.from(10000);
    case CrossChainFunding.bitcoin:
      if (btcUsdRate == null || btcUsdRate <= 0) return null;
      return amount *
          BigInt.from((btcUsdRate * 100).round()) ~/
          BigInt.from(100000000);
  }
}

/// Checks a send of [amount] (sats or USDB base units, as [funding]) against
/// the bounds [route] publishes for that asset.
CrossChainLimitResult checkSendLimits(
  CrossChainRoutePair route,
  CrossChainFunding funding,
  BigInt amount, {
  required String usdbTokenIdentifier,
  double? btcUsdRate,
}) {
  final accepted = acceptedAssetFor(
    route,
    funding,
    usdbTokenIdentifier: usdbTokenIdentifier,
  );
  return checkCrossChainLimits(
    accepted?.limits,
    amount: amount,
    usdCents: sparkAmountUsdCents(funding, amount, btcUsdRate: btcUsdRate),
  );
}

/// Checks a receive where the sender pays [amount] in the route's external
/// asset (its own decimals), landing in [landing]. The external asset is a USD
/// stablecoin, so its USD value follows from the decimals.
CrossChainLimitResult checkReceiveLimits(
  CrossChainRoutePair route,
  BigInt amount, {
  CrossChainFunding landing = CrossChainFunding.bitcoin,
  required String usdbTokenIdentifier,
}) {
  final accepted = acceptedAssetFor(
    route,
    landing,
    usdbTokenIdentifier: usdbTokenIdentifier,
  );
  var divisor = BigInt.one;
  for (var i = 0; i < route.decimals; i++) {
    divisor *= BigInt.from(10);
  }
  return checkCrossChainLimits(
    accepted?.limits,
    amount: amount,
    usdCents: amount * BigInt.from(100) ~/ divisor,
  );
}
