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
  });

  final String paymentId;
  final bool isSend;
  final CrossChainOrderStatus status;
  final String chain;
  final String asset;

  /// Decimals of [asset] on [chain].
  final int decimals;

  /// The recipient on a send, the sender's deposit address on a receive.
  final String counterpartyAddress;
  final BigInt estimatedOut;

  /// Final amount, set once the order is final.
  final BigInt? deliveredAmount;

  /// Transaction on the other chain: the delivery on a send, the sender's
  /// funding deposit on a receive.
  final String? externalTxHash;
  final String? refundTxHash;
  final BigInt? feeAmount;
  final BigInt? serviceFeeAmount;
  final String orderId;

  /// Amount to show: what was delivered when known, else the estimate.
  BigInt get shownAmount => deliveredAmount ?? estimatedOut;
}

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
  );
}
