import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/amount_keypad.dart';


/// Number of digits in the app PIN.
const sabiPinLength = 4;

/// Full-screen PIN entry: icon, title, dots, message line and the dark
/// number pad (each key gives a light haptic). The dots shake briefly when
/// a new [error] appears (a wrong PIN), unless motion is reduced. Used by
/// the lock screen and the create/change PIN flow.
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
          Container(
            width: 64.w,
            height: 64.w,
            decoration: const BoxDecoration(
              color: AppColors.surfaceCard,
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 28.sp, color: AppColors.textPrimary),
          ),
          SizedBox(height: 22.h),
          Text(title, style: AppText.h1, textAlign: TextAlign.center),
          SizedBox(height: 8.h),
          Text(subtitle, style: AppText.body, textAlign: TextAlign.center),
          SizedBox(height: 32.h),
          SabiShake(
            trigger: error,
            child: SabiPinDots(entered: entered, error: error != null),
          ),
          SizedBox(height: 16.h),
          SizedBox(
            height: 40.h,
            child:
                error == null
                    ? null
                    : Text(
                      error!,
                      textAlign: TextAlign.center,
                      style: AppText.label.copyWith(
                        color: AppColors.statusDanger,
                      ),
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

/// Shakes [child] sideways once whenever [trigger] changes to a new
/// non-null value (e.g. a wrong-PIN message), with a medium haptic. No
/// movement when the system asks to reduce motion.
class SabiShake extends StatefulWidget {
  const SabiShake({super.key, required this.trigger, required this.child});

  final Object? trigger;
  final Widget child;

  static const Duration duration = Duration(milliseconds: 420);

  @override
  State<SabiShake> createState() => _SabiShakeState();
}

class _SabiShakeState extends State<SabiShake>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: SabiShake.duration,
  );

  @override
  void didUpdateWidget(SabiShake old) {
    super.didUpdateWidget(old);
    if (widget.trigger != null && widget.trigger != old.trigger) {
      HapticFeedback.mediumImpact();
      if (!AppMotion.reduced(context)) _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, child) {
        final t = _controller.value;
        // Three decaying swings.
        final dx = math.sin(t * math.pi * 6) * 10 * (1 - t);
        return Transform.translate(
          key: const ValueKey('pin_shake'),
          offset: Offset(dx, 0),
          child: child,
        );
      },
    );
  }
}

/// Row of large PIN dots: white when filled, dark when empty, red outline
/// after a wrong PIN.
class SabiPinDots extends StatelessWidget {
  const SabiPinDots({super.key, required this.entered, this.error = false});

  final int entered;
  final bool error;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: '$entered of $sabiPinLength digits entered',
      child: Row(
        key: const ValueKey('pin_dots'),
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          for (var i = 0; i < sabiPinLength; i++)
            AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              margin: EdgeInsets.symmetric(horizontal: 10.w),
              width: 18.w,
              height: 18.w,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color:
                    i < entered
                        ? AppColors.textPrimary
                        : AppColors.surfaceElevated,
                border: Border.all(
                  width: 1.5,
                  color:
                      error && i >= entered
                          ? AppColors.statusDanger
                          : Colors.transparent,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
