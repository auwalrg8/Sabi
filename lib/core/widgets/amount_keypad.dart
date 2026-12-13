import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';

/// Number pad for amount entry: plain digits, round touch feedback.
class AmountKeypad extends StatelessWidget {
  final VoidCallback onDelete;
  final ValueChanged<String> onDigit;
  final bool showDecimal;

  /// Fill of the digit keys. Defaults to [AppColors.surfaceCard] for the
  /// canvas; sheets (already surfaceCard) pass [AppColors.surfaceElevated].
  final Color? keyColor;

  const AmountKeypad({
    super.key,
    required this.onDelete,
    required this.onDigit,
    this.showDecimal = true,
    this.keyColor,
  });

  static const _delete = 'del';

  @override
  Widget build(BuildContext context) {
    final rows = [
      ['1', '2', '3'],
      ['4', '5', '6'],
      ['7', '8', '9'],
      [showDecimal ? '.' : '', '0', _delete],
    ];

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final row in rows)
          Row(
            children: [
              for (final key in row)
                Expanded(
                  child: _KeypadButton(
                    value: key,
                    color: keyColor ?? AppColors.surfaceCard,
                    onTap:
                        key.isEmpty
                            ? null
                            : key == _delete
                            ? onDelete
                            : () => onDigit(key),
                  ),
                ),
            ],
          ),
      ],
    );
  }
}

class _KeypadButton extends StatelessWidget {
  final String value;
  final VoidCallback? onTap;
  final Color color;

  const _KeypadButton({
    required this.value,
    required this.color,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final height = 58.h;
    if (value.isEmpty) return SizedBox(height: height);

    final isDelete = value == AmountKeypad._delete;
    final radius = BorderRadius.circular(AppRadius.nested);
    // Dark rounded key (surfaceCard) on the canvas; the delete key stays
    // flat so the digits read as the keypad.
    return Semantics(
      button: true,
      label: isDelete ? 'Delete' : value,
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Material(
          color: isDelete ? Colors.transparent : color,
          borderRadius: radius,
          child: InkWell(
            borderRadius: radius,
            onTap: () {
              HapticFeedback.lightImpact();
              onTap?.call();
            },
            splashFactory: InkRipple.splashFactory,
            highlightColor: AppColors.surfacePressed,
            splashColor: Colors.white.withValues(alpha: 0.06),
            child: SizedBox(
              height: height - 8,
              child: Center(
                child:
                    isDelete
                        ? Icon(
                          Iconsax.arrow_left_3,
                          color: AppColors.textSecondary,
                          size: 24.sp,
                        )
                        : Text(
                          value,
                          style: TextStyle(
                            color: AppColors.textPrimary,
                            fontSize: 26.sp,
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
