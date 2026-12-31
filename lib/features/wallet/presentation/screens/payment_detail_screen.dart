import 'package:breez_sdk_spark_flutter/breez_sdk_spark.dart'
    show PaymentStatus;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/features/crosschain/presentation/widgets/cross_chain_history_widgets.dart';
import 'package:sabi_wallet/features/send/data/verified_payee_store.dart';
import 'package:sabi_wallet/features/send/presentation/payee_verification_widgets.dart';
import 'package:sabi_wallet/services/breez_spark_service.dart';
import 'package:sabi_wallet/services/rate_service.dart';
import 'package:sabi_wallet/services/receipt_service.dart';
import 'package:sabi_wallet/l10n/app_localizations.dart';
import 'package:sabi_wallet/features/wallet/domain/onchain_rules.dart';
import 'package:sabi_wallet/features/wallet/domain/payment_detail_rows.dart';
import 'package:sabi_wallet/services/mempool_service.dart';
import 'package:sabi_wallet/features/wallet/presentation/widgets/mempool_link_button.dart';
import 'package:sabi_wallet/features/wallet/presentation/providers/rate_provider.dart';
import 'payment_success_screen.dart'
    show ShareOptionTile, ReceiptLoadingOverlay;

class PaymentDetailScreen extends ConsumerStatefulWidget {
  final PaymentRecord payment;

  const PaymentDetailScreen({super.key, required this.payment});

  @override
  ConsumerState<PaymentDetailScreen> createState() =>
      _PaymentDetailScreenState();
}

class _PaymentDetailScreenState extends ConsumerState<PaymentDetailScreen> {
  double? _btcToFiatRate;
  FiatCurrency _selectedCurrency = FiatCurrency.ngn;
  final GlobalKey _receiptKey = GlobalKey();
  bool _isSharing = false;

  int? _confirmations;

  @override
  void initState() {
    super.initState();
    _loadRate();
    _loadConfirmations();
  }

  /// The SDK has no confirmation count; read it from mempool.space.
  Future<void> _loadConfirmations() async {
    final txid = widget.payment.txid;
    if (txid == null || !isBitcoinTxid(txid)) return;
    final n = await MempoolService.confirmations(txid);
    if (mounted && n != null) setState(() => _confirmations = n);
  }

  SabiDetail _toSabiDetail(PaymentDetailRow r) => SabiDetail(
    r.label,
    r.value,
    copyable: r.copyValue != null,
    copyValue: r.copyValue,
    mono: r.mono,
  );

  Future<void> _loadRate() async {
    _selectedCurrency = ref.read(selectedFiatCurrencyProvider);
    final rate = await RateService.getBtcToFiatRate(_selectedCurrency);
    if (mounted) setState(() => _btcToFiatRate = rate);
  }

  double? _fiat(int sats) =>
      _btcToFiatRate == null ? null : sats / 100000000 * _btcToFiatRate!;

  String _fiatLabel(int sats) {
    final value = _fiat(sats);
    if (value == null) return '';
    return '${_selectedCurrency.symbol}${sabiGroup(value, decimals: 2)}';
  }

  Future<void> _shareAsImage() async {
    setState(() => _isSharing = true);
    try {
      await ReceiptService.shareAsImage(
        _receiptKey,
        subject: 'Sabi Wallet Payment Receipt',
      );
    } finally {
      if (mounted) setState(() => _isSharing = false);
    }
  }

  Future<void> _shareAsPdf() async {
    setState(() => _isSharing = true);
    try {
      final payment = widget.payment;
      final isInbound = payment.isIncoming;
      final data = ReceiptData(
        type: isInbound ? 'receive' : 'send',
        recipientName:
            isInbound
                ? 'You'
                : (payment.description.isNotEmpty
                    ? payment.description
                    : 'Unknown'),
        recipientIdentifier: payment.bolt11 ?? '',
        amountSats: payment.amountSats,
        // The receipt labels this amount as Naira.
        amountNgn:
            _selectedCurrency == FiatCurrency.ngn
                ? _fiat(payment.amountSats)
                : null,
        feeSats: payment.feeSats,
        memo: payment.description.isNotEmpty ? payment.description : null,
        // paymentTime is already in milliseconds.
        timestamp: DateTime.fromMillisecondsSinceEpoch(payment.paymentTime),
        transactionId: payment.txid ?? payment.id,
        // Full details, minus anything that must stay private (preimage).
        extraRows: [
          for (final r in paymentDetailRows(
            payment,
            confirmations: _confirmations,
          ))
            if (r.receipt) (r.label, r.copyValue ?? r.value),
        ],
      );
      await ReceiptService.shareAsPdf(data);
    } finally {
      if (mounted) setState(() => _isSharing = false);
    }
  }

  void _showShareOptions() {
    final l10n = AppLocalizations.of(context)!;
    showModalBottomSheet(
      context: context,
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: EdgeInsets.fromLTRB(20.w, 22.h, 20.w, 16.h),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l10n.shareOptionsTitle, style: AppText.h2),
                SizedBox(height: 14.h),
                ShareOptionTile(
                  icon: Iconsax.gallery,
                  title: l10n.shareImage,
                  subtitle: l10n.shareImageSubtitle,
                  onTap: () {
                    Navigator.pop(sheetContext);
                    _shareAsImage();
                  },
                ),
                SizedBox(height: 8.h),
                ShareOptionTile(
                  icon: Iconsax.document_text,
                  title: l10n.sharePdf,
                  subtitle: l10n.sharePdfSubtitle,
                  onTap: () {
                    Navigator.pop(sheetContext);
                    _shareAsPdf();
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  ({String label, Color color}) get _status => switch (widget.payment.status) {
    PaymentStatus.pending => (label: 'Pending', color: AppColors.accentYellow),
    PaymentStatus.failed => (label: 'Failed', color: AppColors.accentRed),
    _ => (label: 'Completed', color: AppColors.accentGreen),
  };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final payment = widget.payment;
    final isInbound = payment.isIncoming;
    final failed = payment.status == PaymentStatus.failed;
    final hasTxid = isBitcoinTxid(payment.txid);
    // A pending on-chain payment is waiting for confirmations.
    final status =
        payment.status == PaymentStatus.pending && hasTxid
            ? (
              label: l10n.onchainStatusConfirming,
              color: AppColors.accentYellow,
            )
            : _status;
    final amountColor =
        failed
            ? AppColors.textTertiary
            : isInbound
            ? AppColors.accentGreen
            : AppColors.textPrimary;
    final token = paymentToken(payment);
    final fiat = token == null ? _fiatLabel(payment.amountSats) : '';
    final rows = paymentDetailRows(payment, confirmations: _confirmations);
    final privateRows = rows.where((r) => !r.receipt).toList();
    final headerAmount =
        token != null && payment.rawAmount != null
            ? formatTokenAmount(payment.rawAmount!, token).split(' ').first
            : sabiGroup(payment.amountSats);
    final payee = VerifiedPayeeStore.lookup(
      ref.watch(verifiedPayeesProvider).valueOrNull ?? const {},
      payment,
    );

    return Scaffold(
      backgroundColor: AppColors.bgCanvas,
      body: Stack(
        children: [
          SafeArea(
            child: Column(
              children: [
                const SabiTopBar(title: 'Payment details'),
                Expanded(
                  child: SingleChildScrollView(
                    padding: EdgeInsets.symmetric(horizontal: 20.w),
                    child: RepaintBoundary(
                      key: _receiptKey,
                      child: ColoredBox(
                        color: AppColors.background,
                        child: Column(
                          children: [
                            SizedBox(height: 16.h),
                            SabiToneIcon(
                              icon:
                                  isInbound
                                      ? Iconsax.arrow_down
                                      : Iconsax.arrow_up_3,
                              tone:
                                  isInbound ? SabiTone.green : SabiTone.orange,
                              size: 64.w,
                            ),
                            SizedBox(height: 16.h),
                            Text(
                              isInbound ? 'Received' : 'Sent',
                              style: AppText.label,
                            ),
                            SizedBox(height: 6.h),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: SabiAmountText(
                                amount: '${isInbound ? '+' : '−'}$headerAmount',
                                suffix: token?.ticker ?? 'sats',
                                size: 40.sp,
                                color: amountColor,
                              ),
                            ),
                            if (fiat.isNotEmpty) ...[
                              SizedBox(height: 6.h),
                              Text('≈ $fiat', style: AppText.label),
                            ],
                            SizedBox(height: 14.h),
                            _StatusPill(
                              label: status.label,
                              color: status.color,
                            ),
                            SizedBox(height: 22.h),
                            if (payee != null) ...[
                              VerifiedPayeeDetail(payee: payee),
                              SizedBox(height: 12.h),
                            ],
                            CrossChainConversionCard(paymentId: payment.id),
                            SabiDetailsCard(
                              rows: [
                                for (final row in rows.where((r) => r.receipt))
                                  _toSabiDetail(row),
                              ],
                            ),
                            SizedBox(height: 18.h),
                            Text(
                              'Powered by Sabi Wallet',
                              style: AppText.caption.copyWith(
                                color: AppColors.textMuted,
                              ),
                            ),
                            SizedBox(height: 16.h),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: EdgeInsets.fromLTRB(20.w, 8.h, 20.w, 16.h),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Not part of the shared receipt image.
                      if (privateRows.isNotEmpty) ...[
                        SabiDetailsCard(
                          title: 'Proof of payment (not shared)',
                          rows: [for (final r in privateRows) _toSabiDetail(r)],
                        ),
                        SizedBox(height: 10.h),
                      ],
                      if (hasTxid) ...[
                        MempoolLinkButton(txid: payment.txid),
                        SizedBox(height: 10.h),
                      ],
                      SabiButton(
                        label: l10n.shareReceipt,
                        icon: Iconsax.export_1,
                        secondary: true,
                        onPressed: _isSharing ? null : _showShareOptions,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (_isSharing) const ReceiptLoadingOverlay(),
        ],
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 12.w, vertical: 6.h),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7.w,
            height: 7.w,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          SizedBox(width: 7.w),
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 12.sp,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}
