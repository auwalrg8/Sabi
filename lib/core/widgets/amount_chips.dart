import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';

/// Selectable pills for quick amount selection.
class AmountChips extends StatelessWidget {
  final List<int> amounts;
  final int? selectedAmount;
  final ValueChanged<int?> onSelected;
  final String Function(int)? formatAmount;
  final String? currency;

  const AmountChips({
    super.key,
    required this.amounts,
    required this.selectedAmount,
    required this.onSelected,
    this.formatAmount,
    this.currency,
  });

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8.w,
      runSpacing: 8.h,
      alignment: WrapAlignment.center,
      children: [
        for (final amount in amounts)
          _AmountChip(
            label:
                formatAmount != null
                    ? formatAmount!(amount)
                    : '${currency ?? ''}${_short(amount)}',
            isSelected: selectedAmount == amount,
            onTap: () {
              HapticFeedback.selectionClick();
              onSelected(selectedAmount == amount ? null : amount);
            },
          ),
      ],
    );
  }

  static String _short(int number) {
    if (number >= 1000 && number % 1000 == 0) return '${number ~/ 1000}k';
    return number.toString();
  }
}

class _AmountChip extends StatelessWidget {
  final String label;
  final bool isSelected;
  final VoidCallback onTap;

  const _AmountChip({
    required this.label,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: isSelected,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          padding: EdgeInsets.symmetric(horizontal: 13.w, vertical: 9.h),
          decoration: BoxDecoration(
            color:
                isSelected
                    ? AppColors.primary.withValues(alpha: 0.14)
                    : AppColors.surface,
            borderRadius: BorderRadius.circular(AppRadius.pill),
            border: Border.all(
              color: isSelected ? AppColors.primary : AppColors.line,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: isSelected ? AppColors.primary : AppColors.textSecondary,
              fontSize: 13.sp,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}
