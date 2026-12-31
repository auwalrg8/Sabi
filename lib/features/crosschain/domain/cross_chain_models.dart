import 'package:breez_sdk_spark_flutter/breez_sdk_spark.dart';

/// The Spark-side asset of a cross-chain payment: what a send is paid from,
/// or what a receive lands in. USDT itself never sits in the wallet (Spark has
/// no USDT token): it is delivered to, or received from, another chain.
enum CrossChainFunding {
  /// Bitcoin balance (sats).
  bitcoin,

  /// USDB stable balance (a 6-decimal Spark token).
  usdb,
}

/// Groups asset variants under the name the user knows (USDT0 -> USDT).
String crossChainAssetGroup(String asset) {
  final upper = asset.toUpperCase();
  return upper == 'USDT0' ? 'USDT' : upper;
}

/// True for the routes that deliver or take USDT, on any chain.
bool isUsdtRoute(CrossChainRoutePair route) =>
    crossChainAssetGroup(route.asset) == 'USDT';

/// Exact decimal text for a raw integer [amount] of an asset with [decimals]
/// (1250000 with 6 decimals -> "1.25"). No floating point, trailing zeros
/// dropped but at least [minFractionDigits] kept.
String formatBaseUnits(
  BigInt amount,
  int decimals, {
  int minFractionDigits = 0,
}) {
  final sign = amount.isNegative ? '-' : '';
  final digits = amount.abs().toString();
  if (decimals <= 0) return '$sign$digits';
  final padded = digits.padLeft(decimals + 1, '0');
  final whole = padded.substring(0, padded.length - decimals);
  var fraction = padded.substring(padded.length - decimals);
  while (fraction.length > minFractionDigits && fraction.endsWith('0')) {
    fraction = fraction.substring(0, fraction.length - 1);
  }
  return fraction.isEmpty ? '$sign$whole' : '$sign$whole.$fraction';
}

/// A prepared (quoted) cross-chain send, ready to be confirmed by the user.
///
/// Wraps the SDK's [PrepareSendPaymentResponse] with what the service needs
/// to re-prepare an identical quote after it lapses, and to decide whether a
/// retry is safe.
class CrossChainQuote {
  CrossChainQuote._({
    required this.prepared,
    required this.method,
    required this.funding,
    required this.requestedAmount,
    required this.feePolicy,
    required this.maxSlippageBps,
    required this.preparedAt,
    required this.expiresAt,
    required this.idempotencyKey,
  });

  /// Builds a quote from the SDK response; throws [CrossChainException] when
  /// the response is not a cross-chain one.
  factory CrossChainQuote.fromPrepared({
    required PrepareSendPaymentResponse prepared,
    required CrossChainFunding funding,
    required BigInt requestedAmount,
    required FeePolicy feePolicy,
    required int? maxSlippageBps,
    required DateTime preparedAt,
    String? idempotencyKey,
  }) {
    final method = prepared.paymentMethod;
    if (method is! SendPaymentMethod_CrossChainAddress) {
      throw const CrossChainInvalidRequestException(
        'The SDK did not return a cross-chain quote.',
      );
    }
    return CrossChainQuote._(
      prepared: prepared,
      method: method,
      funding: funding,
      requestedAmount: requestedAmount,
      feePolicy: feePolicy,
      maxSlippageBps: maxSlippageBps,
      preparedAt: preparedAt.toUtc(),
      expiresAt:
          DateTime.tryParse(method.expiresAt)?.toUtc() ??
          preparedAt.toUtc().add(fallbackLifetime),
      idempotencyKey: idempotencyKey,
    );
  }

  /// Lifetime assumed when the SDK's expiry text can't be parsed.
  static const fallbackLifetime = Duration(seconds: 30);

  final PrepareSendPaymentResponse prepared;
  final SendPaymentMethod_CrossChainAddress method;
  final CrossChainFunding funding;

  /// The amount asked for, in base units of the Spark-side asset.
  final BigInt requestedAmount;
  final FeePolicy feePolicy;
  final int? maxSlippageBps;
  final DateTime preparedAt;
  final DateTime expiresAt;

  /// Set only for bitcoin-funded sends, where the SDK can dedupe a retry.
  final String? idempotencyKey;

  CrossChainRoutePair get route => method.route;
  String get recipientAddress => method.recipientAddress;

  /// Spark-side amount that leaves the wallet (sats or USDB base units).
  BigInt get amountIn => method.amountIn;

  /// Estimated amount delivered, in base units of the route asset.
  BigInt get estimatedOut => method.estimatedOut;
  int get decimals => route.decimals;

  /// Provider fee, and the part of it that is the service (partner) fee.
  BigInt get feeAmount => method.feeAmount;
  BigInt get serviceFeeAmount => method.serviceFeeAmount;
  BigInt get sourceTransferFeeSats => method.sourceTransferFeeSats;

  /// Whether calling send again with this quote cannot pay twice. False for
  /// USDB-funded sends: their first leg is a token transfer, which has no
  /// idempotency hook, so a retry could pay twice.
  bool get retrySafe => funding == CrossChainFunding.bitcoin;

  bool isExpired(DateTime now, {Duration skew = Duration.zero}) =>
      !now.toUtc().add(skew).isBefore(expiresAt);
}

/// A cross-chain receive order: the sender pays [depositAmount] to
/// [depositAddress] on [route]'s chain and the wallet is credited.
class CrossChainDeposit {
  const CrossChainDeposit({
    required this.route,
    required this.paymentRequest,
    required this.quoteId,
    required this.depositAddress,
    required this.depositAmount,
    required this.expectedReceivedAmount,
    required this.destinationAsset,
    required this.tokenIdentifier,
    required this.serviceFeeAmount,
    required this.serviceFeeAsset,
    required this.serviceFeeAssetDecimals,
    required this.expiresAt,
  });

  factory CrossChainDeposit.fromResponse(
    CrossChainRoutePair route,
    ReceivePaymentResponse response,
  ) {
    final info = response.crossChainInfo;
    if (info == null) {
      throw const CrossChainInvalidRequestException(
        'The SDK did not return deposit details.',
      );
    }
    return CrossChainDeposit(
      route: route,
      paymentRequest: response.paymentRequest,
      quoteId: info.quoteId,
      depositAddress: info.depositAddress,
      depositAmount: info.depositAmount,
      expectedReceivedAmount: info.expectedReceivedAmount,
      destinationAsset: info.destinationAsset,
      tokenIdentifier: info.tokenIdentifier,
      serviceFeeAmount: info.serviceFeeAmount,
      serviceFeeAsset: info.serviceFeeAsset,
      serviceFeeAssetDecimals: info.serviceFeeAssetDecimals,
      // The SDK reports a Unix timestamp in seconds.
      expiresAt: DateTime.fromMillisecondsSinceEpoch(
        info.expiresAt.toInt() * 1000,
        isUtc: true,
      ),
    );
  }

  final CrossChainRoutePair route;

  /// What to show in the QR code.
  final String paymentRequest;
  final String quoteId;
  final String depositAddress;

  /// Exact amount the sender must pay, in base units of the route asset.
  final BigInt depositAmount;

  /// Amount credited to the wallet, in base units of [destinationAsset].
  final BigInt expectedReceivedAmount;
  final String destinationAsset;
  final String? tokenIdentifier;
  final BigInt serviceFeeAmount;
  final String? serviceFeeAsset;
  final int? serviceFeeAssetDecimals;
  final DateTime expiresAt;

  int get depositDecimals => route.decimals;

  bool isExpired(DateTime now) => !now.toUtc().isBefore(expiresAt);
}

/// Base for the errors the cross-chain service throws itself (SDK errors are
/// passed through as [SdkError]).
sealed class CrossChainException implements Exception {
  const CrossChainException(this.message);
  final String message;

  @override
  String toString() => '$runtimeType: $message';
}

/// The SDK is not connected yet.
class CrossChainNotReadyException extends CrossChainException {
  const CrossChainNotReadyException() : super('SDK not initialized');
}

/// The request itself is wrong (zero amount, slippage out of range, ...).
class CrossChainInvalidRequestException extends CrossChainException {
  const CrossChainInvalidRequestException(super.message);
}

/// The quote lapsed before it was sent; prepare a new one and show it again.
class CrossChainQuoteExpiredException extends CrossChainException {
  const CrossChainQuoteExpiredException()
    : super('The quote expired before it was sent');
}

/// The amount is outside the limits the provider publishes for the route.
class CrossChainLimitException extends CrossChainException {
  CrossChainLimitException(this.result)
    : super('Amount outside the published limits (${result.status.name})');
  final CrossChainLimitResult result;
}

/// The send call did not answer in time. The payment may still go through, so
/// the caller must check the payment list and never blindly send again
/// (unless [retrySafe]).
class CrossChainSendUnknownOutcomeException extends CrossChainException {
  const CrossChainSendUnknownOutcomeException({required this.retrySafe})
    : super('Send may still be processing');
  final bool retrySafe;
}

enum CrossChainLimitStatus {
  /// Inside every published bound.
  within,
  tooSmall,
  tooLarge,

  /// The provider published no bound to check against.
  unpublished,
}

/// Result of checking an amount against a route's published bounds.
class CrossChainLimitResult {
  const CrossChainLimitResult(
    this.status, {
    this.boundAmount,
    this.boundUsdCents,
  });

  final CrossChainLimitStatus status;

  /// The bound that was crossed, in base units of the asset paid in.
  final BigInt? boundAmount;

  /// The bound that was crossed, in USD cents.
  final BigInt? boundUsdCents;

  /// False only when a published bound was crossed. A route can still reject
  /// an amount inside its published band at prepare time.
  bool get allowed =>
      status == CrossChainLimitStatus.within ||
      status == CrossChainLimitStatus.unpublished;
}
