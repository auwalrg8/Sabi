import 'package:breez_sdk_spark_flutter/breez_sdk_spark.dart';
import 'package:sabi_wallet/core/utils/date_utils.dart' as date_utils;
import 'package:sabi_wallet/features/wallet/domain/onchain_rules.dart';
import 'package:sabi_wallet/services/breez_spark_service.dart'
    show PaymentRecord;

/// One label/value line on the Payment details screen and receipt.
class PaymentDetailRow {
  const PaymentDetailRow(
    this.label,
    this.value, {
    this.copyValue,
    this.mono = false,
    this.receipt = true,
  });

  final String label;
  final String value;

  /// Full value to copy; null when the row is not worth copying.
  final String? copyValue;
  final bool mono;

  /// False for rows kept off shared receipts (e.g. the preimage).
  final bool receipt;

  @override
  String toString() => '$label: $value';
}

/// Plain-language kind of payment.
String paymentKindLabel(PaymentRecord p) => switch (p.details) {
  PaymentDetails_Lightning() => 'Lightning',
  PaymentDetails_Spark() => 'Spark transfer',
  PaymentDetails_Token(:final metadata) => 'Token (${metadata.ticker})',
  PaymentDetails_Withdraw() => 'Bitcoin on-chain (withdrawal)',
  PaymentDetails_Deposit() => 'Bitcoin on-chain (deposit)',
  null => switch (p.method) {
    PaymentMethod.lightning => 'Lightning',
    PaymentMethod.spark => 'Spark transfer',
    PaymentMethod.token => 'Token',
    PaymentMethod.deposit => 'Bitcoin on-chain (deposit)',
    PaymentMethod.withdraw => 'Bitcoin on-chain (withdrawal)',
    PaymentMethod.unknown ||
    null => isBitcoinTxid(p.txid) ? 'Bitcoin on-chain' : 'Bitcoin',
  },
};

/// Token metadata when this is a token (e.g. USDB) payment.
PaymentTokenMetadata? paymentToken(PaymentRecord p) => switch (p.details) {
  PaymentDetails_Token(:final metadata) => metadata,
  _ => null,
};

String _group(BigInt v) =>
    v.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');

String _decimal(BigInt units, int decimals, String unit) {
  if (decimals <= 0) return '${_group(units)} $unit';
  final base = BigInt.from(10).pow(decimals);
  var frac = (units % base).toString().padLeft(decimals, '0');
  frac = frac.replaceFirst(RegExp(r'0+$'), '');
  if (frac.length < 2) frac = frac.padRight(2, '0');
  return '${_group(units ~/ base)}.$frac $unit';
}

/// Formats a token amount from base units, e.g. 1500000 with 6 decimals and
/// ticker USDB -> "1.50 USDB". Token payments are not sats.
String formatTokenAmount(BigInt units, PaymentTokenMetadata token) =>
    _decimal(units, token.decimals, token.ticker);

String _sats(int v) => '${_group(BigInt.from(v))} sats';

String shortenMiddle(String v, {int keep = 12}) =>
    v.length <= keep * 2 + 1
        ? v
        : '${v.substring(0, keep)}…${v.substring(v.length - keep)}';

String _statusLabel(PaymentRecord p) => switch (p.status) {
  PaymentStatus.pending =>
    isBitcoinTxid(p.txid) ? 'Pending (confirming on-chain)' : 'Pending',
  PaymentStatus.failed => 'Failed',
  PaymentStatus.completed || null => 'Completed',
};

String _conversionStatus(ConversionStatus s) => switch (s) {
  ConversionStatus.pending => 'Pending',
  ConversionStatus.completed => 'Completed',
  ConversionStatus.failed => 'Failed',
  ConversionStatus.refundNeeded => 'Refund needed',
  ConversionStatus.refunded => 'Refunded',
};

ConversionInfo? _conversionInfo(PaymentDetails? d) => switch (d) {
  PaymentDetails_Lightning(:final conversionInfo) => conversionInfo,
  PaymentDetails_Spark(:final conversionInfo) => conversionInfo,
  PaymentDetails_Token(:final conversionInfo) => conversionInfo,
  _ => null,
};

List<PaymentDetailRow> _conversionRows(PaymentRecord p) {
  final rows = <PaymentDetailRow>[];
  switch (_conversionInfo(p.details)) {
    case ConversionInfo_Amm(:final status):
      rows.add(const PaymentDetailRow('Conversion', 'BTC ⇄ stable balance'));
      rows.add(
        PaymentDetailRow('Conversion status', _conversionStatus(status)),
      );
    case ConversionInfo_Boltz(
      :final chain,
      :final asset,
      :final recipientAddress,
      :final estimatedOut,
      :final deliveredAmount,
      :final status,
      :final assetDecimals,
    ):
      rows.addAll(
        _crossChainRows(
          chain: chain,
          asset: asset,
          recipient: recipientAddress,
          amount: deliveredAmount ?? estimatedOut,
          delivered: deliveredAmount != null,
          status: status,
          decimals: assetDecimals,
        ),
      );
    case ConversionInfo_Orchestra(
      :final chain,
      :final asset,
      :final recipientAddress,
      :final estimatedOut,
      :final deliveredAmount,
      :final status,
      :final assetDecimals,
      :final externalTxHash,
    ):
      rows.addAll(
        _crossChainRows(
          chain: chain,
          asset: asset,
          recipient: recipientAddress,
          amount: deliveredAmount ?? estimatedOut,
          delivered: deliveredAmount != null,
          status: status,
          decimals: assetDecimals,
          externalTx: externalTxHash,
        ),
      );
    case null:
      break;
  }
  final cd = p.conversionDetails;
  if (cd != null && rows.isEmpty) {
    rows.add(
      PaymentDetailRow('Conversion status', _conversionStatus(cd.status)),
    );
  }
  return rows;
}

List<PaymentDetailRow> _crossChainRows({
  required String chain,
  required String asset,
  required String recipient,
  required BigInt amount,
  required bool delivered,
  required ConversionStatus status,
  required int decimals,
  String? externalTx,
}) => [
  PaymentDetailRow('Conversion', '$asset on $chain'),
  PaymentDetailRow(
    'Recipient address',
    shortenMiddle(recipient),
    copyValue: recipient,
    mono: true,
  ),
  PaymentDetailRow(
    delivered ? 'Delivered' : 'Estimated to deliver',
    _decimal(amount, decimals, asset),
  ),
  PaymentDetailRow('Conversion status', _conversionStatus(status)),
  if (externalTx != null && externalTx.isNotEmpty)
    PaymentDetailRow(
      '$chain transaction',
      shortenMiddle(externalTx),
      copyValue: externalTx,
      mono: true,
    ),
];

PaymentDetailRow _copyRow(String label, String value) =>
    PaymentDetailRow(label, shortenMiddle(value), copyValue: value, mono: true);

/// Every detail the SDK gives for [p], in display order. [confirmations] is
/// the on-chain confirmation count when known (0 = in the mempool).
List<PaymentDetailRow> paymentDetailRows(
  PaymentRecord p, {
  int? confirmations,
}) {
  final rows = <PaymentDetailRow>[
    PaymentDetailRow('Type', paymentKindLabel(p)),
    PaymentDetailRow('Status', _statusLabel(p)),
    PaymentDetailRow(
      'Date & time',
      date_utils.formatFullDateTime(p.paymentTime),
    ),
  ];

  // Amounts: token payments are in token units, everything else in sats.
  final token = paymentToken(p);
  final rawAmount = p.rawAmount;
  if (token != null && rawAmount != null) {
    final fees = p.rawFees ?? BigInt.zero;
    rows.add(PaymentDetailRow('Amount', formatTokenAmount(rawAmount, token)));
    rows.add(
      PaymentDetailRow(
        'Fee',
        fees > BigInt.zero ? formatTokenAmount(fees, token) : 'Free',
      ),
    );
    if (!p.isIncoming && fees > BigInt.zero) {
      rows.add(
        PaymentDetailRow('Total', formatTokenAmount(rawAmount + fees, token)),
      );
    }
  } else {
    rows.add(PaymentDetailRow('Amount', _sats(p.amountSats)));
    rows.add(
      PaymentDetailRow(
        'Network fee',
        p.feeSats > 0 ? _sats(p.feeSats) : 'Free',
      ),
    );
    if (!p.isIncoming && p.feeSats > 0) {
      rows.add(PaymentDetailRow('Total', _sats(p.amountSats + p.feeSats)));
    }
  }

  if (p.description.isNotEmpty) {
    rows.add(PaymentDetailRow('Description', p.description));
  }

  final toFrom = p.isIncoming ? 'From' : 'To';
  switch (p.details) {
    case PaymentDetails_Lightning(
      :final invoice,
      :final destinationPubkey,
      :final htlcDetails,
      :final lnurlPayInfo,
    ):
      final lnAddress = lnurlPayInfo?.lnAddress;
      if (lnAddress != null && lnAddress.isNotEmpty) {
        rows.add(PaymentDetailRow(toFrom, lnAddress, copyValue: lnAddress));
      }
      rows.add(_copyRow('Invoice', invoice));
      if (!p.isIncoming && destinationPubkey.isNotEmpty) {
        rows.add(_copyRow('Destination node', destinationPubkey));
      }
      rows.addAll(_htlcRows(htlcDetails));
    case PaymentDetails_Spark(:final invoiceDetails, :final htlcDetails):
      if (invoiceDetails != null) {
        rows.add(_copyRow('Spark invoice', invoiceDetails.invoice));
      }
      if (htlcDetails != null) rows.addAll(_htlcRows(htlcDetails));
    case PaymentDetails_Token(
      :final metadata,
      :final txHash,
      :final txType,
      :final invoiceDetails,
    ):
      rows.add(
        PaymentDetailRow('Token', '${metadata.name} (${metadata.ticker})'),
      );
      rows.add(_copyRow('Token ID', metadata.identifier));
      if (txType != TokenTransactionType.transfer) {
        rows.add(PaymentDetailRow('Token action', txType.name));
      }
      if (invoiceDetails != null) {
        rows.add(_copyRow('Spark invoice', invoiceDetails.invoice));
      }
      if (txHash.isNotEmpty) rows.add(_copyRow('Token tx hash', txHash));
    case PaymentDetails_Withdraw(:final txId, :final destinationAddress):
      rows.add(_copyRow('To address', destinationAddress));
      rows.addAll(_onchainRows(txId, confirmations));
    case PaymentDetails_Deposit(:final txId):
      rows.addAll(_onchainRows(txId, confirmations));
    case null:
      final invoice = p.bolt11;
      if (invoice != null && invoice.isNotEmpty) {
        rows.add(_copyRow('Invoice', invoice));
      }
      final txid = p.txid;
      if (txid != null && isBitcoinTxid(txid)) {
        rows.addAll(_onchainRows(txid, confirmations));
      }
  }

  rows.addAll(_conversionRows(p));
  rows.add(_copyRow('Payment ID', p.id));
  return rows;
}

List<PaymentDetailRow> _htlcRows(SparkHtlcDetails h) => [
  _copyRow('Payment hash', h.paymentHash),
  // Proof of payment. Kept off shared receipts: while an HTLC still waits
  // for it, the preimage is what claims the funds.
  if (h.preimage != null && h.preimage!.isNotEmpty)
    PaymentDetailRow(
      'Preimage',
      shortenMiddle(h.preimage!),
      copyValue: h.preimage,
      mono: true,
      receipt: false,
    ),
  if (h.status == SparkHtlcStatus.returned)
    const PaymentDetailRow('HTLC', 'Returned to sender'),
];

List<PaymentDetailRow> _onchainRows(String txid, int? confirmations) => [
  _copyRow('Transaction ID', txid),
  if (confirmations != null)
    PaymentDetailRow(
      'Confirmations',
      confirmations == 0 ? 'Unconfirmed (in mempool)' : '$confirmations',
    ),
];
