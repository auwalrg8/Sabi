import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi_payment.dart';

/// Large amount being typed, with its conversion in a "tap to switch" chip.
///
/// [currency] is either the word `sats` (shown after the amount) or a fiat
/// symbol such as `₦` (shown before it, in orange).
class AmountDisplay extends StatelessWidget {
  final String amount;
  final String currency;
  final String? secondaryAmount;
  final String? secondaryCurrency;
  final VoidCallback? onToggleCurrency;

  const AmountDisplay({
    super.key,
    required this.amount,
    required this.currency,
    this.secondaryAmount,
    this.secondaryCurrency,
    this.onToggleCurrency,
  });

  bool get _isSats => currency.toLowerCase() == 'sats';

  @override
  Widget build(BuildContext context) {
    final secondary = _secondaryText();
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 150),
          transitionBuilder:
              (child, animation) => FadeTransition(
                opacity: animation,
                child: ScaleTransition(
                  scale: Tween<double>(begin: 0.94, end: 1).animate(animation),
                  child: child,
                ),
              ),
          child: FittedBox(
            key: ValueKey('$currency$amount'),
            fit: BoxFit.scaleDown,
            child: SabiAmountText(
              amount: _formatAmount(amount),
              prefix: _isSats ? null : currency,
              suffix: _isSats ? 'sats' : null,
              size: 52.sp,
              color:
                  amount == '0' ? AppColors.textMuted : AppColors.textPrimary,
            ),
          ),
        ),
        if (secondary != null) ...[
          SizedBox(height: 14.h),
          GestureDetector(
            onTap:
                onToggleCurrency == null
                    ? null
                    : () {
                      HapticFeedback.selectionClick();
                      onToggleCurrency!();
                    },
            child: Container(
              padding: EdgeInsets.symmetric(horizontal: 14.w, vertical: 8.h),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(AppRadius.pill),
                border: Border.all(color: AppColors.line),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(secondary, style: AppText.label),
                  if (onToggleCurrency != null) ...[
                    SizedBox(width: 8.w),
                    Icon(
                      Iconsax.arrow_swap,
                      color: AppColors.primary,
                      size: 15.sp,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }

  String? _secondaryText() {
    if (secondaryAmount == null || secondaryCurrency == null) return null;
    final value = _formatAmount(secondaryAmount!);
    // An empty secondary currency means the secondary amount is in sats.
    return secondaryCurrency!.isEmpty
        ? '≈ $value sats'
        : '≈ $secondaryCurrency$value';
  }

  String _formatAmount(String amount) {
    final parts = amount.split('.');
    final whole = parts[0].replaceAllMapped(
      RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'),
      (match) => '${match[1]},',
    );
    return parts.length > 1 ? '$whole.${parts[1]}' : whole;
  }
}
