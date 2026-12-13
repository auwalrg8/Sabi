import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/amount_keypad.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';

import 'bill_widgets.dart';

/// Preset Naira amounts as a wrap of stadium pills (white when selected).
class AmountSelector extends StatelessWidget {
  final List<double> amounts;
  final double? selectedAmount;
  final ValueChanged<double> onAmountSelected;

  /// Kept for API compatibility; selection is always the white pill.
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
        Wrap(
          key: const ValueKey('bill_amount_presets'),
          spacing: 8.w,
          runSpacing: 8.h,
          children: [
            for (final amount in amounts)
              SabiFilterPill(
                key: ValueKey('amount_preset_${amount.round()}'),
                label: '₦${sabiCompact(amount.round())}',
                selected: selectedAmount == amount,
                onTap: () => onAmountSelected(amount),
              ),
          ],
        ),
      ],
    );
  }
}

/// Custom Naira amount: a field that opens the dark Sabi keypad in a bottom
/// sheet (no system keyboard). [controller] holds the digits and
/// [onChanged] fires with them, like a text field.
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

  String get _range => [
    if (minAmount != null) 'Min ${billNaira(minAmount!)}',
    if (maxAmount != null) 'max ${billNaira(maxAmount!)}',
  ].join(' · ');

  Future<void> _openKeypad(BuildContext context) async {
    FocusScope.of(context).unfocus();
    final value = await showSabiBottomSheet<String>(
      context: context,
      builder:
          (_) => BillAmountKeypadSheet(
            initial: controller.text,
            range: _range,
            maxDigits: maxAmount?.round().toString().length ?? 7,
          ),
    );
    if (value == null) return;
    controller.text = value;
    onChanged?.call(value);
  }

  @override
  Widget build(BuildContext context) {
    final range = _range;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const BillLabel('Or enter an amount'),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: controller,
          builder: (context, value, _) {
            final empty = value.text.isEmpty;
            final amount = int.tryParse(value.text);
            return Semantics(
              button: true,
              label:
                  empty
                      ? 'Enter a custom amount'
                      : 'Custom amount ${billNaira((amount ?? 0).toDouble())}',
              excludeSemantics: true,
              child: Material(
                key: const ValueKey('custom_amount_field'),
                color: AppColors.surfaceElevated,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadius.nested),
                  side:
                      errorText != null
                          ? BorderSide(
                            color: AppColors.statusDanger.withValues(
                              alpha: 0.7,
                            ),
                          )
                          : BorderSide.none,
                ),
                child: InkWell(
                  borderRadius: BorderRadius.circular(AppRadius.nested),
                  onTap: () => _openKeypad(context),
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: 16.w,
                      vertical: 16.h,
                    ),
                    child: Row(
                      children: [
                        Text(
                          '₦',
                          style: TextStyle(
                            color: AppColors.textSecondary,
                            fontSize: 16.sp,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        SizedBox(width: 8.w),
                        Expanded(
                          child: Text(
                            empty ? '0' : sabiGroup(amount ?? 0),
                            style: TextStyle(
                              color:
                                  empty
                                      ? AppColors.textMuted
                                      : AppColors.textPrimary,
                              fontSize: 16.sp,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        Icon(
                          Iconsax.keyboard,
                          size: 18.sp,
                          color: AppColors.textSecondary,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
        if (errorText != null)
          BillFieldError(errorText!)
        else if (range.isNotEmpty)
          BillFieldHint(range),
      ],
    );
  }
}

/// Bottom sheet with a big Naira amount and the dark [AmountKeypad]. Pops
/// with the digits on Done.
class BillAmountKeypadSheet extends StatefulWidget {
  const BillAmountKeypadSheet({
    super.key,
    this.initial = '',
    this.range = '',
    this.maxDigits = 7,
  });

  final String initial;
  final String range;
  final int maxDigits;

  @override
  State<BillAmountKeypadSheet> createState() => _BillAmountKeypadSheetState();
}

class _BillAmountKeypadSheetState extends State<BillAmountKeypadSheet> {
  late String _digits = widget.initial.replaceAll(RegExp(r'\D'), '');

  void _digit(String d) {
    if (d == '.' || _digits.length >= widget.maxDigits) return;
    if (_digits.isEmpty && d == '0') return;
    HapticFeedback.selectionClick();
    setState(() => _digits += d);
  }

  void _delete() {
    if (_digits.isEmpty) return;
    setState(() => _digits = _digits.substring(0, _digits.length - 1));
  }

  @override
  Widget build(BuildContext context) {
    final amount = int.tryParse(_digits) ?? 0;
    return Column(
      key: const ValueKey('bill_keypad_sheet'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Enter amount', style: AppText.h2),
        SizedBox(height: 16.h),
        Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text.rich(
              key: const ValueKey('bill_keypad_amount'),
              TextSpan(
                children: [
                  TextSpan(
                    text: '₦',
                    style: AppText.display(26.sp, color: AppColors.textSecondary),
                  ),
                  TextSpan(
                    text: sabiGroup(amount),
                    style: AppText.display(
                      40.sp,
                      color:
                          _digits.isEmpty
                              ? AppColors.textMuted
                              : AppColors.textPrimary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (widget.range.isNotEmpty) ...[
          SizedBox(height: 6.h),
          Text(
            widget.range,
            textAlign: TextAlign.center,
            style: AppText.caption,
          ),
        ],
        SizedBox(height: 12.h),
        AmountKeypad(onDigit: _digit, onDelete: _delete, showDecimal: false),
        SizedBox(height: 12.h),
        SabiPrimaryButton(
          key: const ValueKey('bill_keypad_done'),
          label: 'Done',
          onPressed: () => Navigator.of(context).pop(_digits),
        ),
      ],
    );
  }
}
