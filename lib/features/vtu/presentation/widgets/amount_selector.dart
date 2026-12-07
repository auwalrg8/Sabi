import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';

import 'bill_widgets.dart';

/// Grid of preset Naira amounts.
class AmountSelector extends StatelessWidget {
  final List<double> amounts;
  final double? selectedAmount;
  final ValueChanged<double> onAmountSelected;

  /// Kept for API compatibility; selection always uses the app accent.
  final Color accentColor;

  const AmountSelector({
    super.key,
    required this.amounts,
    this.selectedAmount,
    required this.onAmountSelected,
    this.accentColor = AppColors.primary,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const BillLabel('Amount'),
        BillTileGrid(
          children: [
            for (final amount in amounts)
              _AmountButton(
                amount: amount,
                isSelected: selectedAmount == amount,
                onTap: () => onAmountSelected(amount),
              ),
          ],
        ),
      ],
    );
  }
}

class _AmountButton extends StatelessWidget {
  final double amount;
  final bool isSelected;
  final VoidCallback onTap;

  const _AmountButton({
    required this.amount,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: isSelected,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () {
            HapticFeedback.selectionClick();
            onTap();
          },
          borderRadius: BorderRadius.circular(AppRadius.sm),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            height: 46.h,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color:
                  isSelected
                      ? AppColors.primary.withValues(alpha: 0.13)
                      : AppColors.surface,
              borderRadius: BorderRadius.circular(AppRadius.sm),
              border: Border.all(
                color:
                    isSelected
                        ? AppColors.primary.withValues(alpha: 0.7)
                        : AppColors.line,
              ),
            ),
            child: FittedBox(
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: 6.w),
                child: Text(
                  '₦${sabiCompact(amount.round())}',
                  style: TextStyle(
                    color:
                        isSelected ? AppColors.primary : AppColors.textPrimary,
                    fontSize: 14.sp,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Free-form Naira amount field.
class CustomAmountInput extends StatelessWidget {
  final TextEditingController controller;
  final String? errorText;
  final ValueChanged<String>? onChanged;
  final double? minAmount;
  final double? maxAmount;

  const CustomAmountInput({
    super.key,
    required this.controller,
    this.errorText,
    this.onChanged,
    this.minAmount,
    this.maxAmount,
  });

  @override
  Widget build(BuildContext context) {
    final range = [
      if (minAmount != null) 'Min ${billNaira(minAmount!)}',
      if (maxAmount != null) 'max ${billNaira(maxAmount!)}',
    ].join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const BillLabel('Or enter an amount'),
        SabiTextField(
          controller: controller,
          hint: '0',
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          onChanged: onChanged,
          error: errorText != null,
          prefix: Text(
            '₦',
            style: TextStyle(
              color: AppColors.textSecondary,
              fontSize: 16.sp,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        if (errorText != null)
          BillFieldError(errorText!)
        else if (range.isNotEmpty)
          BillFieldHint(range),
      ],
    );
  }
}
