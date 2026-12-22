import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/utils/date_utils.dart' as date_utils;
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/features/crosschain/domain/cross_chain_format.dart';
import 'package:sabi_wallet/features/crosschain/domain/cross_chain_models.dart';
import 'package:sabi_wallet/features/crosschain/domain/cross_chain_order.dart';
import 'package:sabi_wallet/features/crosschain/presentation/providers/cross_chain_providers.dart';
import 'package:sabi_wallet/l10n/app_localizations.dart';

// ------------------------------------------------------------------ format

String _groupWhole(String text) {
  final parts = text.split('.');
  final whole = parts[0].replaceAllMapped(
    RegExp(r'(\d)(?=(\d{3})+$)'),
    (m) => '${m[1]},',
  );
  return parts.length > 1 ? '$whole.${parts[1]}' : whole;
}

/// An amount on the wallet (Spark) side of [order]: sats for bitcoin, the
/// token's own units for a token such as USDB ("4.90 USDB"), never token
/// base units shown as sats.
String crossChainWalletAmountText(CrossChainOrder order, BigInt amount) {
  if (order.walletSide == CrossChainWalletSide.bitcoin) {
    return sabiSats(amount.toInt());
  }
  final text = formatBaseUnits(
    amount,
    order.walletDecimals,
    minFractionDigits: order.walletDecimals >= 2 ? 2 : order.walletDecimals,
  );
  return '${_groupWhole(text)} ${order.walletTicker}';
}

/// An [asset] amount on the other chain, to two decimals ("4.90 USDT").
String crossChainAssetAmountText(BigInt amount, int decimals, String asset) =>
    '${_groupWhole(formatUsdt(amount, decimals))} $asset';

/// A fee at full precision, at least two decimals ("0.1035 USDT").
String _feeText(BigInt amount, int decimals, String asset) {
  final text = formatBaseUnits(
    amount,
    decimals,
    minFractionDigits: decimals >= 2 ? 2 : decimals,
  );
  return '${_groupWhole(text)} $asset';
}

/// The service fee in its own asset, or null when its decimals are unknown.
String? _serviceFeeText(CrossChainOrder order) {
  final amount = order.serviceFeeAmount;
  if (amount == null || amount == BigInt.zero) return null;
  final asset = order.serviceFeeAsset;
  if (asset == null || asset.isEmpty || asset.toUpperCase() == 'BTC') {
    return sabiSats(amount.toInt());
  }
  final decimals =
      order.serviceFeeAssetDecimals ??
      (asset.toUpperCase() == order.asset.toUpperCase()
          ? order.decimals
          : null);
  if (decimals == null) return null;
  return _feeText(amount, decimals, asset);
}

String _stepSideText(CrossChainStepSide side) {
  final ticker = side.ticker.toUpperCase();
  final amount =
      ticker == 'BTC' || ticker == 'SAT' || ticker == 'SATS'
          ? sabiSats(side.amount.toInt())
          : crossChainAssetAmountText(side.amount, side.decimals, side.ticker);
  final chain = side.isExternal ? chainLabel(side.chainName) : side.chainName;
  return '$amount ($chain)';
}

String _shorten(String value, {int keep = 10}) {
  if (value.length <= keep * 2 + 1) return value;
  return '${value.substring(0, keep)}…${value.substring(value.length - keep)}';
}

// ------------------------------------------------------------------ status

/// The localized label of a cross-chain [status].
String crossChainStatusLabel(
  AppLocalizations l10n,
  CrossChainOrderStatus status,
) => switch (status) {
  CrossChainOrderStatus.inProgress => l10n.crossChainHistoryStatusConverting,
  CrossChainOrderStatus.completed => l10n.crossChainHistoryStatusCompleted,
  CrossChainOrderStatus.refundPending =>
    l10n.crossChainHistoryStatusRefundPending,
  CrossChainOrderStatus.refunded => l10n.crossChainHistoryStatusRefunded,
  CrossChainOrderStatus.failed => l10n.crossChainHistoryStatusFailed,
};

/// The colour family of a cross-chain [status].
SabiTone crossChainStatusTone(CrossChainOrderStatus status) => switch (status) {
  CrossChainOrderStatus.inProgress => SabiTone.yellow,
  CrossChainOrderStatus.completed => SabiTone.green,
  CrossChainOrderStatus.refundPending => SabiTone.orange,
  CrossChainOrderStatus.refunded => SabiTone.purple,
  CrossChainOrderStatus.failed => SabiTone.red,
};

/// Small pill with the status of a cross-chain order.
class CrossChainStatusBadge extends StatelessWidget {
  const CrossChainStatusBadge({super.key, required this.status});

  final CrossChainOrderStatus status;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return SabiBadge(
      key: ValueKey('cross_chain_status_${status.name}'),
      label: crossChainStatusLabel(l10n, status),
      tone: crossChainStatusTone(status),
    );
  }
}

// ------------------------------------------------------------------ row

/// A history row for a cross-chain (USDT) payment: "Sent USDT" / "Received
/// USDT", network and time, a status badge, the wallet-side amount and, when
/// known, the amount on the other chain under it.
class CrossChainActivityRow extends StatelessWidget {
  const CrossChainActivityRow({
    super.key,
    required this.order,
    required this.paymentTimeMillis,
    this.onTap,
    this.sendTone = SabiTone.neutral,
  });

  final CrossChainOrder order;

  /// Payment time in milliseconds since the epoch, as on PaymentRecord.
  final int paymentTimeMillis;
  final VoidCallback? onTap;

  /// Icon tone of a send; each history list keeps its own.
  final SabiTone sendTone;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final inbound = !order.isSend;
    final ended =
        order.status == CrossChainOrderStatus.failed ||
        order.status == CrossChainOrderStatus.refunded;
    // The Spark payment's own amount; a receive whose payment carries none
    // yet falls back to what was delivered or is expected.
    final paid = order.walletAmount ?? BigInt.zero;
    final walletAmount =
        paid > BigInt.zero || !inbound ? paid : order.receivedWalletAmount;
    final other = order.otherChainAmount;
    final secondary =
        other == null || other == BigInt.zero
            ? null
            : '${order.otherChainAmountIsEstimate ? '~' : ''}'
                '${crossChainAssetAmountText(other, order.decimals, order.asset)}';
    return SabiActivityRow(
      key: ValueKey('cross_chain_row_${order.paymentId}'),
      icon: inbound ? Iconsax.arrow_down : Iconsax.arrow_up_3,
      tone: inbound ? SabiTone.green : sendTone,
      title:
          inbound
              ? l10n.crossChainHistoryReceived(order.asset)
              : l10n.crossChainHistorySent(order.asset),
      badge: CrossChainStatusBadge(status: order.status),
      meta: l10n.crossChainHistoryMeta(
        chainLabel(order.chain),
        date_utils.formatTransactionTime(paymentTimeMillis),
      ),
      amount:
          '${inbound ? '+' : '−'}'
          '${crossChainWalletAmountText(order, walletAmount)}',
      amountColor:
          ended
              ? AppColors.textTertiary
              : inbound
              ? AppColors.statusSuccess
              : AppColors.textPrimary,
      secondaryAmount: secondary,
      onTap: onTap,
    );
  }
}

// ------------------------------------------------------------------ details

/// The conversion breakdown on the payment details screen. Renders nothing
/// for an ordinary payment (or while the order cannot be read), and follows
/// an open order until its status is final.
class CrossChainConversionCard extends ConsumerWidget {
  const CrossChainConversionCard({super.key, required this.paymentId});

  final String paymentId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final order = ref.watch(crossChainOrderProvider(paymentId)).valueOrNull;
    if (order == null) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context)!;
    final network = chainLabel(order.chain);
    final status = order.status;
    final delivered =
        status != CrossChainOrderStatus.failed &&
        status != CrossChainOrderStatus.refunded &&
        status != CrossChainOrderStatus.refundPending;
    final note = switch (status) {
      CrossChainOrderStatus.inProgress => l10n.crossChainDetailConvertingNote,
      CrossChainOrderStatus.refundPending =>
        l10n.crossChainDetailRefundPendingNote,
      CrossChainOrderStatus.refunded => l10n.crossChainDetailRefundedNote,
      CrossChainOrderStatus.failed => l10n.crossChainDetailFailedNote,
      CrossChainOrderStatus.completed => null,
    };
    final serviceFee = _serviceFeeText(order);
    final other = order.otherChainAmount;

    final rows = <SabiDetail>[
      SabiDetail(
        l10n.crossChainDetailType,
        order.isSend
            ? l10n.crossChainDetailSentTo(order.asset, network)
            : l10n.crossChainDetailReceivedFrom(order.asset, network),
      ),
      SabiDetail(
        l10n.crossChainDetailStatus,
        crossChainStatusLabel(l10n, status),
        valueColor: crossChainStatusTone(status).color,
      ),
      if (order.isSend) ...[
        if (order.walletAmount != null && order.walletAmount! > BigInt.zero)
          SabiDetail(
            l10n.crossChainDetailYouSent,
            crossChainWalletAmountText(order, order.walletAmount!),
          ),
        if (order.deliveredAmount != null)
          SabiDetail(
            l10n.crossChainDetailRecipientGets,
            crossChainAssetAmountText(
              order.deliveredAmount!,
              order.decimals,
              order.asset,
            ),
          )
        else if (delivered)
          SabiDetail(
            l10n.crossChainDetailRecipientGets,
            l10n.crossChainDetailEstimate(
              '~${crossChainAssetAmountText(order.estimatedOut, order.decimals, order.asset)}',
            ),
          ),
      ] else ...[
        if (other != null && other > BigInt.zero)
          SabiDetail(
            l10n.crossChainDetailSenderDeposited,
            crossChainAssetAmountText(other, order.decimals, order.asset),
          ),
        if (order.deliveredAmount != null)
          SabiDetail(
            l10n.crossChainDetailYouReceived,
            crossChainWalletAmountText(order, order.deliveredAmount!),
          )
        else if (delivered)
          SabiDetail(
            l10n.crossChainDetailYouGet,
            l10n.crossChainDetailEstimate(
              '~${crossChainWalletAmountText(order, order.estimatedOut)}',
            ),
          ),
      ],
      SabiDetail(l10n.crossChainDetailNetwork, network),
      if (order.counterpartyAddress.isNotEmpty)
        SabiDetail(
          order.isSend
              ? l10n.crossChainDetailRecipientAddress
              : l10n.crossChainDetailCreditedTo,
          _shorten(order.counterpartyAddress),
          copyValue: order.counterpartyAddress,
          copyable: true,
          mono: true,
        ),
      if (order.feeAmount != null && order.feeAmount! > BigInt.zero)
        SabiDetail(
          l10n.crossChainDetailConversionFee,
          _feeText(order.feeAmount!, order.decimals, order.asset),
        ),
      if (serviceFee != null)
        SabiDetail(l10n.crossChainDetailServiceFee, serviceFee),
      if (order.steps.length > 1)
        for (var i = 0; i < order.steps.length; i++)
          SabiDetail(
            l10n.crossChainDetailStep(i + 1),
            l10n.crossChainDetailStepValue(
              _stepSideText(order.steps[i].from),
              _stepSideText(order.steps[i].to),
            ),
          ),
      if (order.externalTxHash != null && order.externalTxHash!.isNotEmpty)
        SabiDetail(
          order.isSend
              ? l10n.crossChainDetailDeliveryTx
              : l10n.crossChainDetailDepositTx,
          _shorten(order.externalTxHash!),
          copyValue: order.externalTxHash,
          copyable: true,
          mono: true,
        ),
      if (order.refundTxHash != null && order.refundTxHash!.isNotEmpty)
        SabiDetail(
          l10n.crossChainDetailRefundTx,
          _shorten(order.refundTxHash!),
          copyValue: order.refundTxHash,
          copyable: true,
          mono: true,
        ),
      if (order.orderId.isNotEmpty)
        SabiDetail(
          l10n.crossChainDetailOrderId,
          _shorten(order.orderId),
          copyValue: order.orderId,
          copyable: true,
          mono: true,
        ),
      if (order.quoteId.isNotEmpty)
        SabiDetail(
          l10n.crossChainDetailQuoteId,
          _shorten(order.quoteId),
          copyValue: order.quoteId,
          copyable: true,
          mono: true,
        ),
    ];

    return Padding(
      key: const ValueKey('cross_chain_conversion_card'),
      padding: EdgeInsets.only(bottom: 12.h),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (note != null) ...[
            Text(
              note,
              key: const ValueKey('cross_chain_detail_note'),
              textAlign: TextAlign.center,
              style: AppText.caption.copyWith(
                color: crossChainStatusTone(status).color,
              ),
            ),
            SizedBox(height: 10.h),
          ],
          SabiDetailsCard(title: l10n.crossChainDetailTitle, rows: rows),
        ],
      ),
    );
  }
}
