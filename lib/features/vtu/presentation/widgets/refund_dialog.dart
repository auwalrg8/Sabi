import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:share_plus/share_plus.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';

import '../../data/models/models.dart';
import 'bill_widgets.dart';

/// Shows a refund request: the Lightning invoice the agent should pay, or the
/// completed state.
class RefundDialog extends StatelessWidget {
  final VtuOrder order;
  final VoidCallback? onDismiss;

  const RefundDialog({super.key, required this.order, this.onDismiss});

  static Future<void> show(BuildContext context, VtuOrder order) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => RefundDialog(order: order),
    );
  }

  @override
  Widget build(BuildContext context) {
    final invoice = order.refundInvoice ?? '';
    final completed = order.refundStatus == RefundStatus.completed;
    final showInvoice =
        invoice.isNotEmpty && order.refundStatus == RefundStatus.requested;

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.9,
        ),
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(24.w, 24.h, 24.w, 20.h),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(child: Text('Refund', style: AppText.h2)),
                  SabiBadge(
                    label: completed ? 'Completed' : 'Awaiting agent',
                    tone: completed ? SabiTone.green : SabiTone.yellow,
                  ),
                ],
              ),
              SizedBox(height: 4.h),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '${order.serviceName} · ${billNaira(order.amountNaira)}',
                  style: AppText.caption,
                ),
              ),
              SizedBox(height: 20.h),
              if (completed) ...[
                const SabiResultBadge(
                  icon: Icons.check_rounded,
                  tone: SabiTone.green,
                ),
                SizedBox(height: 6.h),
                Text('Refund received', style: AppText.h2),
                SizedBox(height: 8.h),
                Text(
                  '${sabiSats(order.amountSats)} returned to your wallet.',
                  style: AppText.body,
                  textAlign: TextAlign.center,
                ),
                if (order.refundCompletedAt != null) ...[
                  SizedBox(height: 4.h),
                  Text(
                    billDate(order.refundCompletedAt!),
                    style: AppText.caption,
                  ),
                ],
                SizedBox(height: 20.h),
                SabiButton(
                  label: 'Done',
                  onPressed: () => Navigator.pop(context),
                ),
              ] else if (showInvoice) ...[
                SabiAmountText(
                  amount: sabiGroup(order.amountSats),
                  suffix: 'sats',
                  size: 32.sp,
                ),
                SizedBox(height: 16.h),
                SabiQrCard(
                  data: invoice,
                  size: 190.w,
                  caption: 'Lightning invoice',
                  onTap: () => sabiCopy(context, invoice, 'Invoice'),
                ),
                SizedBox(height: 16.h),
                Row(
                  children: [
                    Expanded(
                      child: SabiButton(
                        label: 'Copy',
                        icon: Iconsax.copy,
                        secondary: true,
                        onPressed: () => sabiCopy(context, invoice, 'Invoice'),
                      ),
                    ),
                    SizedBox(width: 10.w),
                    Expanded(
                      child: SabiButton(
                        label: 'Share',
                        icon: Iconsax.export_1,
                        onPressed:
                            () => SharePlus.instance.share(
                              ShareParams(text: invoice),
                            ),
                      ),
                    ),
                  ],
                ),
                SizedBox(height: 14.h),
                const SabiNotice(
                  icon: Iconsax.info_circle,
                  tone: SabiTone.neutral,
                  message:
                      'Send this invoice to the agent. Your refund lands in your wallet as soon as they pay it.',
                ),
              ] else ...[
                const SabiNotice(
                  icon: Iconsax.info_circle,
                  tone: SabiTone.neutral,
                  message: 'No refund invoice is available for this order yet.',
                ),
                SizedBox(height: 20.h),
                SabiButton(
                  label: 'Close',
                  secondary: true,
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
