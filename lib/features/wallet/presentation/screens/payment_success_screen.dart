import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/features/wallet/domain/models/send_transaction.dart';
import 'package:sabi_wallet/features/wallet/domain/onchain_rules.dart';
import 'package:sabi_wallet/features/wallet/presentation/widgets/mempool_link_button.dart';
import 'package:sabi_wallet/l10n/app_localizations.dart';
import 'package:sabi_wallet/services/receipt_service.dart';

class PaymentSuccessScreen extends StatefulWidget {
  final SendTransaction transaction;

  const PaymentSuccessScreen({super.key, required this.transaction});

  @override
  State<PaymentSuccessScreen> createState() => _PaymentSuccessScreenState();
}

class _PaymentSuccessScreenState extends State<PaymentSuccessScreen> {
  late final DateTime _completedAt;
  final GlobalKey _receiptKey = GlobalKey();
  bool _isSharing = false;

  @override
  void initState() {
    super.initState();
    _completedAt = DateTime.now();
    HapticFeedback.mediumImpact();
  }

  void _done() {
    HapticFeedback.lightImpact();
    Navigator.of(context).popUntil((route) => route.isFirst);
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
      final tx = widget.transaction;
      final data = ReceiptData(
        type: 'send',
        recipientName: tx.recipient.name,
        recipientIdentifier: tx.recipient.identifier,
        amountSats: tx.amountInSats.toInt(),
        // The receipt labels this amount as Naira.
        amountNgn: tx.amount > 0 && tx.fiatSymbol == '₦' ? tx.amount : null,
        feeSats: tx.feeSats,
        memo: tx.memo,
        timestamp: _completedAt,
        transactionId: tx.transactionId,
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

  String _two(int n) => n.toString().padLeft(2, '0');

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final tx = widget.transaction;
    final sats = tx.amountInSats.round();
    final hasFiat = tx.amount > 0;
    final fiatDecimals = tx.fiatSymbol == '\$' ? 2 : 0;
    final timeText =
        '${_completedAt.day}/${_completedAt.month}/${_completedAt.year} · '
        '${_two(_completedAt.hour)}:${_two(_completedAt.minute)}';

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _done();
      },
      child: Scaffold(
        backgroundColor: AppColors.bgCanvas,
        body: Stack(
          children: [
            SafeArea(
              child: Column(
                children: [
                  Align(
                    alignment: Alignment.centerRight,
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(20.w, 8.h, 20.w, 0),
                      child: SabiHeaderButton(
                        icon: Iconsax.close_circle,
                        tooltip: l10n.backToHome,
                        onTap: _done,
                      ),
                    ),
                  ),
                  Expanded(
                    child: SingleChildScrollView(
                      padding: EdgeInsets.symmetric(horizontal: 20.w),
                      child: RepaintBoundary(
                        key: _receiptKey,
                        child: ColoredBox(
                          color: AppColors.background,
                          child: Column(
                            children: [
                              const SabiResultBadge(icon: Icons.check_rounded),
                              SizedBox(height: 6.h),
                              Text(l10n.paymentSuccess, style: AppText.h1),
                              SizedBox(height: 10.h),
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                child: SabiAmountText(
                                  amount:
                                      hasFiat
                                          ? sabiGroup(
                                            tx.amount,
                                            decimals: fiatDecimals,
                                          )
                                          : sabiGroup(sats),
                                  prefix: hasFiat ? tx.fiatSymbol : null,
                                  suffix: hasFiat ? null : 'sats',
                                  size: 44.sp,
                                ),
                              ),
                              if (hasFiat) ...[
                                SizedBox(height: 6.h),
                                Text(
                                  '${sabiGroup(sats)} sats',
                                  style: AppText.label,
                                ),
                              ],
                              SizedBox(height: 22.h),
                              SabiDetailsCard(
                                rows: [
                                  SabiDetail('To', tx.recipient.name),
                                  SabiDetail(
                                    'Network',
                                    tx.isOnchain
                                        ? 'Bitcoin on-chain'
                                        : 'Lightning',
                                  ),
                                  // Broadcast is not confirmed: the receiver
                                  // only gets it after confirmations.
                                  if (tx.isOnchain)
                                    SabiDetail(
                                      l10n.status,
                                      l10n.onchainStatusConfirming,
                                      valueColor: AppColors.accentYellow,
                                    ),
                                  if (tx.feeSats != null)
                                    SabiDetail(
                                      'Network fee',
                                      sabiSats(tx.feeSats!),
                                    ),
                                  if (tx.memo != null && tx.memo!.isNotEmpty)
                                    SabiDetail('Note', tx.memo!),
                                  SabiDetail('Time', timeText),
                                  if (tx.transactionId != null &&
                                      tx.transactionId!.isNotEmpty)
                                    SabiDetail(
                                      'Reference',
                                      tx.transactionId!,
                                      copyable: true,
                                      mono: true,
                                    ),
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
                      children: [
                        if (tx.isOnchain &&
                            isBitcoinTxid(tx.transactionId)) ...[
                          MempoolLinkButton(txid: tx.transactionId),
                          SizedBox(height: 10.h),
                        ],
                        SabiButton(label: 'Done', onPressed: _done),
                        SizedBox(height: 10.h),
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
      ),
    );
  }
}

/// Row in the "Share receipt" sheet.
class ShareOptionTile extends StatelessWidget {
  const ShareOptionTile({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return SabiCard(
      color: AppColors.surfaceSoft,
      onTap: onTap,
      child: Row(
        children: [
          SabiToneIcon(icon: icon),
          SizedBox(width: 14.w),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: AppText.title),
                SizedBox(height: 2.h),
                Text(subtitle, style: AppText.caption),
              ],
            ),
          ),
          Icon(Iconsax.arrow_right_3, color: AppColors.textMuted, size: 16.sp),
        ],
      ),
    );
  }
}

/// Dimmed overlay with a spinner while a receipt is being generated.
class ReceiptLoadingOverlay extends StatelessWidget {
  const ReceiptLoadingOverlay({super.key});

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: Colors.black.withValues(alpha: 0.55),
      child: Center(
        child: SabiCard(
          padding: EdgeInsets.all(24.w),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(strokeWidth: 2.6),
              SizedBox(height: 16.h),
              Text('Generating receipt…', style: AppText.title),
            ],
          ),
        ),
      ),
    );
  }
}
