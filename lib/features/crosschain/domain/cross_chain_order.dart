import 'package:breez_sdk_spark_flutter/breez_sdk_spark.dart';

/// Where a cross-chain order stands, in the words the app uses.
enum CrossChainOrderStatus {
  /// The Spark transfer is done or under way and the provider is working on
  /// the other chain.
  inProgress,

  /// The funds were delivered (send) or the deposit was credited (receive).
  completed,

  /// The provider rejected the order after the deposit (usually the rate moved
  /// past the slippage limit); the money is on its way back. Send only.
  refundPending,

  /// The money went back to the payer.
  refunded,

  /// Ended without delivery and without a refund pending.
  failed;

  bool get isFinal => this != inProgress && this != refundPending;
}

/// Maps the SDK's cross-chain status to [CrossChainOrderStatus].
CrossChainOrderStatus mapConversionStatus(ConversionStatus status) =>
    switch (status) {
      ConversionStatus.pending => CrossChainOrderStatus.inProgress,
      ConversionStatus.completed => CrossChainOrderStatus.completed,
      ConversionStatus.refundNeeded => CrossChainOrderStatus.refundPending,
      ConversionStatus.refunded => CrossChainOrderStatus.refunded,
      ConversionStatus.failed => CrossChainOrderStatus.failed,
    };

/// One cross-chain payment as the UI shows it, read from a [Payment] whose
/// conversion info came from the Orchestra provider.
class CrossChainOrder {
  const CrossChainOrder({
    required this.paymentId,
    required this.isSend,
    required this.status,
    required this.chain,
    required this.asset,
    required this.decimals,
    required this.counterpartyAddress,
    required this.estimatedOut,
    required this.deliveredAmount,
    required this.externalTxHash,
    required this.refundTxHash,
    required this.feeAmount,
    required this.serviceFeeAmount,
    required this.orderId,
    this.quoteId = '',
    this.chainId,
    this.assetContract,
    this.assetAmountIn,
    this.serviceFeeAsset,
    this.serviceFeeAssetDecimals,
    this.walletSide = CrossChainWalletSide.bitcoin,
    this.walletTicker = 'BTC',
    this.walletDecimals = 0,
    this.walletAmount,
    this.walletFee,
    this.timestamp,
    this.steps = const [],
  });

  final String paymentId;
  final bool isSend;
  final CrossChainOrderStatus status;
  final String chain;
  final String asset;

  /// Decimals of [asset] on [chain].
  final int decimals;

  /// The recipient on the other chain on a send; on a receive the SDK
  /// records the Spark address that was credited.
  final String counterpartyAddress;

  /// Estimate frozen when the order was quoted. In [asset] base units on a
  /// send, in wallet-side units ([walletDecimals]) on a receive.
  final BigInt estimatedOut;

  /// Final amount, set once the order is final. Same units as [estimatedOut].
  final BigInt? deliveredAmount;

  /// Transaction on the other chain: the delivery on a send, the sender's
  /// funding deposit on a receive.
  final String? externalTxHash;
  final String? refundTxHash;

  /// Total conversion fee in [asset] base units: the quote's estimate while
  /// pending, the realized fee once completed.
  final BigInt? feeAmount;

  /// Provider service fee in [serviceFeeAsset] (sats when that is null).
  final BigInt? serviceFeeAmount;
  final String orderId;

  /// The quote the order was created from.
  final String quoteId;
  final String? chainId;

  /// Token contract on [chain]; null for the chain's native asset.
  final String? assetContract;

  /// Amount paid in, in [asset] base units: on a send the Spark amount at the
  /// quote's rate, on a receive what the sender deposited on [chain].
  final BigInt? assetAmountIn;
  final String? serviceFeeAsset;
  final int? serviceFeeAssetDecimals;

  /// Which wallet balance the Spark side of the order moved.
  final CrossChainWalletSide walletSide;

  /// Ticker of the wallet side: "BTC" or the token's ("USDB").
  final String walletTicker;

  /// Decimals of [walletAmount]: 0 for sats, the token's for a token.
  final int walletDecimals;

  /// The Spark payment's own amount and fee, in wallet-side units.
  final BigInt? walletAmount;
  final BigInt? walletFee;

  /// Payment time in seconds since the epoch.
  final BigInt? timestamp;

  /// Conversion legs the SDK recorded on the payment, oldest first.
  final List<CrossChainStep> steps;

  /// Amount to show: what was delivered when known, else the estimate.
  BigInt get shownAmount => deliveredAmount ?? estimatedOut;

  /// True while [shownAmount] is still the quote's estimate.
  bool get isEstimate => deliveredAmount == null;

  /// The USDT (or other [asset]) amount on the other chain: delivered or
  /// estimated on a send, the sender's deposit on a receive. Null when the
  /// SDK did not record it.
  BigInt? get otherChainAmount {
    if (isSend) return shownAmount;
    if (assetAmountIn != null) return assetAmountIn;
    for (final step in steps) {
      if (step.from.isExternal) return step.from.amount;
    }
    return null;
  }

  /// Whether [otherChainAmount] is an estimate (only a send in flight).
  bool get otherChainAmountIsEstimate => isSend && isEstimate;

  /// What the wallet gained (receive) as delivered or estimated, in
  /// wallet-side units.
  BigInt get receivedWalletAmount => deliveredAmount ?? estimatedOut;
}

/// The balance a cross-chain payment moved on the Spark side.
enum CrossChainWalletSide {
  /// Bitcoin, counted in sats.
  bitcoin,

  /// A Spark token such as USDB, counted in its base units.
  token,
}

/// One side of a conversion leg.
class CrossChainStepSide {
  const CrossChainStepSide({
    required this.chainName,
    required this.isExternal,
    required this.ticker,
    required this.decimals,
    required this.amount,
    required this.fee,
  });

  /// "Spark", "Lightning" or the external chain's name.
  final String chainName;
  final bool isExternal;
  final String ticker;
  final int decimals;
  final BigInt amount;
  final BigInt fee;
}

/// One conversion leg from the payment's conversion details.
class CrossChainStep {
  const CrossChainStep({
    required this.provider,
    required this.status,
    required this.from,
    required this.to,
  });

  final ConversionProvider provider;
  final CrossChainOrderStatus status;
  final CrossChainStepSide from;
  final CrossChainStepSide to;
}

CrossChainStepSide _stepSide(ConversionSide side) {
  final (name, external) = switch (side.chain) {
    ConversionChain_Spark() => ('Spark', false),
    ConversionChain_Lightning() => ('Lightning', false),
    ConversionChain_External(:final name) => (name, true),
  };
  return CrossChainStepSide(
    chainName: name,
    isExternal: external,
    ticker: side.asset.ticker,
    decimals: side.asset.decimals,
    amount: side.amount,
    fee: side.fee,
  );
}

/// The conversion legs recorded on [details], oldest first.
List<CrossChainStep> crossChainStepsOf(ConversionDetails? details) => [
  for (final c in details?.conversions ?? const <Conversion>[])
    CrossChainStep(
      provider: c.provider,
      status: mapConversionStatus(c.status),
      from: _stepSide(c.from),
      to: _stepSide(c.to),
    ),
];

ConversionInfo? _conversionInfoOf(PaymentDetails? details) => switch (details) {
  PaymentDetails_Spark(:final conversionInfo) => conversionInfo,
  PaymentDetails_Token(:final conversionInfo) => conversionInfo,
  PaymentDetails_Lightning(:final conversionInfo) => conversionInfo,
  _ => null,
};

/// The cross-chain order behind [payment], or null for an ordinary payment.
///
/// A payment whose own (Spark side) status failed cannot be delivered, so a
/// still-pending order on it is reported as failed.
CrossChainOrder? crossChainOrderOf(Payment payment) {
  final info = _conversionInfoOf(payment.details);
  if (info is! ConversionInfo_Orchestra) return null;
  var status = mapConversionStatus(info.status);
  if (status == CrossChainOrderStatus.inProgress &&
      payment.status == PaymentStatus.failed) {
    status = CrossChainOrderStatus.failed;
  }
  final details = payment.details;
  final token = details is PaymentDetails_Token ? details.metadata : null;
  return CrossChainOrder(
    paymentId: payment.id,
    isSend: payment.paymentType == PaymentType.send,
    status: status,
    chain: info.chain,
    asset: info.asset,
    decimals: info.assetDecimals,
    counterpartyAddress: info.recipientAddress,
    estimatedOut: info.estimatedOut,
    deliveredAmount: info.deliveredAmount,
    externalTxHash: info.externalTxHash,
    refundTxHash: info.refundTxHash,
    feeAmount: info.feeAmount,
    serviceFeeAmount: info.serviceFeeAmount,
    orderId: info.orderId,
    quoteId: info.quoteId,
    chainId: info.chainId,
    assetContract: info.assetContract,
    assetAmountIn: info.assetAmountIn,
    serviceFeeAsset: info.serviceFeeAsset,
    serviceFeeAssetDecimals: info.serviceFeeAssetDecimals,
    walletSide:
        token == null
            ? CrossChainWalletSide.bitcoin
            : CrossChainWalletSide.token,
    walletTicker: token?.ticker ?? 'BTC',
    walletDecimals: token?.decimals ?? 0,
    walletAmount: payment.amount,
    walletFee: payment.fees,
    timestamp: payment.timestamp,
    steps: crossChainStepsOf(payment.conversionDetails),
  );
}

/// The cross-chain orders among [payments], by payment id. Ordinary payments
/// are left out.
Map<String, CrossChainOrder> crossChainOrdersOf(Iterable<Payment> payments) => {
  for (final p in payments)
    if (crossChainOrderOf(p) case final order?) p.id: order,
};
