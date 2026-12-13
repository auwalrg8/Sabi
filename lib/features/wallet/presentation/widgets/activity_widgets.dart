import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/utils/date_utils.dart' as date_utils;
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/features/wallet/domain/wallet_rails.dart';
import 'package:sabi_wallet/features/wallet/presentation/providers/wallet_rails_provider.dart';
import 'package:sabi_wallet/features/wallet/presentation/screens/payment_detail_screen.dart';
import 'package:sabi_wallet/l10n/app_localizations.dart';
import 'package:sabi_wallet/services/breez_spark_service.dart';

/// Stadium filter pills: All / Received / Sent / Bills. The selected one is
/// white with dark text; the others are dark pills.
class ActivityFilterPills extends StatelessWidget {
  const ActivityFilterPills({
    super.key,
    required this.selected,
    required this.onChanged,
  });

  final ActivityFilter selected;
  final ValueChanged<ActivityFilter> onChanged;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final f in ActivityFilter.values) ...[
            SabiFilterPill(
              key: ValueKey('activity_filter_${f.name}'),
              label: f.label,
              selected: f == selected,
              onTap: () => onChanged(f),
            ),
            if (f != ActivityFilter.values.last) SizedBox(width: 8.w),
          ],
        ],
      ),
    );
  }
}

/// One stadium filter / preset pill.
class SabiFilterPill extends StatelessWidget {
  const SabiFilterPill({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: EdgeInsets.symmetric(horizontal: 16.w, vertical: 9.h),
          decoration: ShapeDecoration(
            color: selected ? AppColors.ctaPrimaryBg : AppColors.surfaceElevated,
            shape: const StadiumBorder(),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: selected ? AppColors.ctaPrimaryFg : AppColors.textPrimary,
              fontSize: 13.sp,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}

/// Divider-free activity rows: green amounts in, white amounts out. Shows
/// [emptyText] when nothing matches [filter].
class ActivityRows extends ConsumerWidget {
  const ActivityRows({
    super.key,
    required this.payments,
    this.filter = ActivityFilter.all,
    this.limit,
    this.emptyText,
  });

  final List<PaymentRecord> payments;
  final ActivityFilter filter;

  /// Show at most this many rows.
  final int? limit;
  final String? emptyText;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final billIds =
        filter == ActivityFilter.bills
            ? billPaymentIds(payments, ref.watch(billOrdersProvider))
            : const <String>{};
    var shown = filterActivity(payments, filter, billIds: billIds);
    if (limit != null) shown = shown.take(limit!).toList();

    if (shown.isEmpty) {
      return SabiCard(
        key: const ValueKey('activity_empty'),
        padding: EdgeInsets.symmetric(horizontal: 20.w, vertical: 28.h),
        child: Center(
          child: Text(
            filter == ActivityFilter.all
                ? (emptyText ?? l10n.noTransactions)
                : 'No ${filter.label.toLowerCase()} payments yet',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.textSecondary, fontSize: 14.sp),
          ),
        ),
      );
    }

    return Column(
      children: [
        for (final p in shown)
          Padding(
            padding: EdgeInsets.only(bottom: 8.h),
            child: ActivityRow(payment: p),
          ),
      ],
    );
  }
}

/// One payment row: arrow icon, title + time, signed amount in sats.
class ActivityRow extends StatelessWidget {
  const ActivityRow({super.key, required this.payment});

  final PaymentRecord payment;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final inbound = payment.isIncoming;
    final title =
        payment.description.isNotEmpty
            ? payment.description
            : (inbound ? l10n.receivedPayment : l10n.sentPayment);
    return SabiActivityRow(
      icon: inbound ? Iconsax.arrow_down : Iconsax.arrow_up_3,
      tone: inbound ? SabiTone.green : SabiTone.neutral,
      title: title,
      meta: date_utils.formatTransactionTime(payment.paymentTime),
      amount: '${inbound ? '+' : '−'}${sabiGroup(payment.amountSats)} sats',
      amountColor: inbound ? AppColors.statusSuccess : AppColors.textPrimary,
      onTap:
          () => Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => PaymentDetailScreen(payment: payment),
            ),
          ),
    );
  }
}

/// Send / Receive / Scan / Bills under the Home balance. Send is the white
/// pill that anchors the eye; the others are dark.
class HomeQuickActions extends StatelessWidget {
  const HomeQuickActions({
    super.key,
    required this.onSend,
    required this.onReceive,
    required this.onScan,
    required this.onBills,
  });

  final VoidCallback onSend;
  final VoidCallback onReceive;
  final VoidCallback onScan;
  final VoidCallback onBills;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final actions = [
      (l10n.send, Iconsax.arrow_up_3, onSend, true),
      (l10n.receive, Iconsax.arrow_down, onReceive, false),
      (l10n.scan, Iconsax.scan_barcode, onScan, false),
      ('Bills', Iconsax.receipt_item, onBills, false),
    ];
    return Row(
      children: [
        for (var i = 0; i < actions.length; i++) ...[
          if (i > 0) SizedBox(width: 8.w),
          Expanded(
            child: _QuickActionPill(
              key: ValueKey('quick_action_$i'),
              label: actions[i].$1,
              icon: actions[i].$2,
              onTap: actions[i].$3,
              primary: actions[i].$4,
            ),
          ),
        ],
      ],
    );
  }
}

class _QuickActionPill extends StatefulWidget {
  const _QuickActionPill({
    super.key,
    required this.label,
    required this.icon,
    required this.onTap,
    required this.primary,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final bool primary;

  @override
  State<_QuickActionPill> createState() => _QuickActionPillState();
}

class _QuickActionPillState extends State<_QuickActionPill> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final bg = widget.primary ? AppColors.ctaPrimaryBg : AppColors.surfaceCard;
    final fg = widget.primary ? AppColors.ctaPrimaryFg : AppColors.textPrimary;
    return Semantics(
      button: true,
      label: widget.label,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        onTap: () {
          HapticFeedback.selectionClick();
          widget.onTap();
        },
        child: AnimatedScale(
          scale: _pressed ? 0.95 : 1,
          duration: const Duration(milliseconds: 110),
          child: Container(
            height: 64.h,
            decoration: ShapeDecoration(
              color: _pressed && !widget.primary ? AppColors.surfacePressed : bg,
              shape: const StadiumBorder(),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(widget.icon, color: fg, size: 20.sp),
                SizedBox(height: 4.h),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 6.w),
                    child: Text(
                      widget.label,
                      maxLines: 1,
                      style: TextStyle(
                        color: fg,
                        fontSize: 12.sp,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
