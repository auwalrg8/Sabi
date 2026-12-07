import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/amount_keypad.dart';

import 'sabi_surfaces.dart';

/// Number of digits in the app PIN.
const sabiPinLength = 4;

/// Full-screen PIN entry: icon, title, dots, message line and number pad.
/// Used by the lock screen and the create/change PIN flow.
class SabiPinEntry extends StatelessWidget {
  const SabiPinEntry({
    super.key,
    required this.title,
    required this.subtitle,
    required this.entered,
    required this.onDigit,
    required this.onDelete,
    this.error,
    this.enabled = true,
    this.icon = Iconsax.lock_1,
    this.footer,
  });

  final String title;
  final String subtitle;

  /// How many digits have been typed so far.
  final int entered;
  final ValueChanged<String> onDigit;
  final VoidCallback onDelete;

  /// Shown in red under the dots.
  final String? error;

  /// False while the PIN is being checked or is locked out.
  final bool enabled;
  final IconData icon;

  /// Shown under the number pad, e.g. "Use fingerprint" or "Forgot PIN?".
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    // Scrolls on short screens; on taller ones the spacers share the room.
    return LayoutBuilder(
      builder:
          (context, constraints) => SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: constraints.maxHeight),
              child: IntrinsicHeight(child: _content()),
            ),
          ),
    );
  }

  Widget _content() {
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: 24.w),
      child: Column(
        children: [
          const Spacer(flex: 2),
          SabiToneIcon(icon: icon, size: 64.w),
          SizedBox(height: 22.h),
          Text(title, style: AppText.h1, textAlign: TextAlign.center),
          SizedBox(height: 8.h),
          Text(subtitle, style: AppText.body, textAlign: TextAlign.center),
          SizedBox(height: 32.h),
          SabiPinDots(entered: entered, error: error != null),
          SizedBox(height: 16.h),
          SizedBox(
            height: 40.h,
            child:
                error == null
                    ? null
                    : Text(
                      error!,
                      textAlign: TextAlign.center,
                      style: AppText.label.copyWith(color: AppColors.accentRed),
                    ),
          ),
          const Spacer(flex: 3),
          IgnorePointer(
            ignoring: !enabled,
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 200),
              opacity: enabled ? 1 : 0.35,
              child: AmountKeypad(
                showDecimal: false,
                onDigit: onDigit,
                onDelete: onDelete,
              ),
            ),
          ),
          SizedBox(height: 64.h, child: Center(child: footer)),
        ],
      ),
    );
  }
}

/// Row of PIN dots, filled up to [entered].
class SabiPinDots extends StatelessWidget {
  const SabiPinDots({super.key, required this.entered, this.error = false});

  final int entered;
  final bool error;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: '$entered of $sabiPinLength digits entered',
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          for (var i = 0; i < sabiPinLength; i++)
            AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              margin: EdgeInsets.symmetric(horizontal: 9.w),
              width: 16.w,
              height: 16.w,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: i < entered ? AppColors.primary : AppColors.surface,
                border: Border.all(
                  width: 1.5,
                  color:
                      i < entered
                          ? AppColors.primary
                          : error
                          ? AppColors.accentRed
                          : AppColors.lineStrong,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
