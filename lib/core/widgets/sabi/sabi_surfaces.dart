import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';

/// Accent colour families used for icons, chips and highlights.
enum SabiTone { orange, green, purple, red, yellow, neutral }

extension SabiToneColors on SabiTone {
  Color get color => switch (this) {
    SabiTone.orange => AppColors.primary,
    SabiTone.green => AppColors.accentGreen,
    SabiTone.purple => AppColors.accentPurple,
    SabiTone.red => AppColors.accentRed,
    SabiTone.yellow => AppColors.accentYellow,
    SabiTone.neutral => AppColors.textSecondary,
  };

  /// Tinted background behind an icon of this tone.
  Color get soft => switch (this) {
    SabiTone.neutral => AppColors.surfaceElevated,
    _ => color.withValues(alpha: 0.13),
  };
}

/// Standard card: `surfaceCard` fill and 24px corners, no border (the
/// contrast with the canvas separates it). Pass [borderColor] only where a
/// card sits on a surface of the same colour.
class SabiCard extends StatelessWidget {
  const SabiCard({
    super.key,
    required this.child,
    this.padding,
    this.onTap,
    this.color,
    this.borderColor,
    this.radius,
  });

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final VoidCallback? onTap;
  final Color? color;
  final Color? borderColor;
  final double? radius;

  @override
  Widget build(BuildContext context) {
    final r = BorderRadius.circular(radius ?? AppRadius.card);
    final card = Ink(
      decoration: BoxDecoration(
        color: color ?? AppColors.surfaceCard,
        borderRadius: r,
        border: borderColor == null ? null : Border.all(color: borderColor!),
      ),
      child: Padding(padding: padding ?? EdgeInsets.all(16.w), child: child),
    );
    return Material(
      type: MaterialType.transparency,
      child:
          onTap == null
              ? card
              : InkWell(
                borderRadius: r,
                onTap: onTap,
                highlightColor: AppColors.surfacePressed,
                child: card,
              ),
    );
  }
}

/// Rounded-square icon in a tinted tile, e.g. inside activity rows.
class SabiToneIcon extends StatelessWidget {
  const SabiToneIcon({
    super.key,
    required this.icon,
    this.tone = SabiTone.orange,
    this.size,
  });

  final IconData icon;
  final SabiTone tone;
  final double? size;

  @override
  Widget build(BuildContext context) {
    final s = size ?? 42.w;
    return Container(
      width: s,
      height: s,
      decoration: BoxDecoration(
        color: tone.soft,
        borderRadius: BorderRadius.circular(s * 0.32),
      ),
      child: Icon(icon, color: tone.color, size: s * 0.48),
    );
  }
}

/// Small square icon button used in headers (scan, notifications).
class SabiHeaderButton extends StatelessWidget {
  const SabiHeaderButton({
    super.key,
    required this.icon,
    required this.onTap,
    this.badgeCount = 0,
    this.tooltip,
  });

  final IconData icon;
  final VoidCallback onTap;
  final int badgeCount;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final button = SizedBox(
      width: 42.w,
      height: 42.w,
      child: Material(
        color: AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14.r),
          side: const BorderSide(color: AppColors.line),
        ),
        child: InkWell(
          customBorder: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14.r),
          ),
          onTap: onTap,
          child: Icon(icon, color: const Color(0xFFD6D6E4), size: 20.sp),
        ),
      ),
    );

    final withBadge = Semantics(
      button: true,
      label: tooltip,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          button,
          if (badgeCount > 0)
            Positioned(
              right: -4,
              top: -4,
              child: SabiCountBadge(count: badgeCount),
            ),
        ],
      ),
    );
    return tooltip == null
        ? withBadge
        : Tooltip(message: tooltip!, child: withBadge);
  }
}

/// Small orange count pill (unread counts on header buttons, tabs and
/// conversations). Shows "99+" above 99.
class SabiCountBadge extends StatelessWidget {
  const SabiCountBadge({super.key, required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: BoxConstraints(minWidth: 18.w, minHeight: 18.w),
      padding: EdgeInsets.symmetric(horizontal: 4.w),
      decoration: BoxDecoration(
        color: AppColors.primary,
        borderRadius: BorderRadius.circular(10.r),
        border: Border.all(color: AppColors.background, width: 2),
      ),
      alignment: Alignment.center,
      child: Text(
        count > 99 ? '99+' : '$count',
        style: TextStyle(
          color: AppColors.onPrimary,
          fontSize: 9.sp,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

/// "Recent activity ........ See all"
class SabiSectionHeader extends StatelessWidget {
  const SabiSectionHeader({
    super.key,
    required this.title,
    this.actionLabel,
    this.onAction,
  });

  final String title;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: TextStyle(
              color: AppColors.textPrimary,
              fontSize: 16.sp,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        if (actionLabel != null)
          GestureDetector(
            onTap: onAction,
            behavior: HitTestBehavior.opaque,
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: 4.h, horizontal: 2.w),
              child: Text(
                actionLabel!,
                style: TextStyle(
                  color: AppColors.primary,
                  fontSize: 13.sp,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Small rounded label, e.g. "Coming soon" or "Beta".
class SabiBadge extends StatelessWidget {
  const SabiBadge({super.key, required this.label, this.tone = SabiTone.neutral});

  final String label;
  final SabiTone tone;

  @override
  Widget build(BuildContext context) {
    final isNeutral = tone == SabiTone.neutral;
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 10.w, vertical: 4.h),
      decoration: BoxDecoration(
        color: isNeutral ? Colors.white.withValues(alpha: 0.06) : tone.soft,
        borderRadius: BorderRadius.circular(AppRadius.pill),
        border: Border.all(
          color:
              isNeutral
                  ? AppColors.lineStrong
                  : tone.color.withValues(alpha: 0.35),
        ),
      ),
      child: Text(
        label.toUpperCase(),
        style: TextStyle(
          fontSize: 10.sp,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.8,
          color: isNeutral ? AppColors.textSecondary : tone.color,
        ),
      ),
    );
  }
}

/// Tinted callout box (warnings, tips, status).
class SabiNotice extends StatelessWidget {
  const SabiNotice({
    super.key,
    required this.message,
    this.icon,
    this.tone = SabiTone.orange,
  });

  final String message;
  final IconData? icon;
  final SabiTone tone;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: EdgeInsets.symmetric(horizontal: 14.w, vertical: 12.h),
      decoration: BoxDecoration(
        color: tone.color.withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: tone.color.withValues(alpha: 0.3)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (icon != null) ...[
            Icon(icon, color: tone.color, size: 18.sp),
            SizedBox(width: 10.w),
          ],
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                color: AppColors.textPrimary.withValues(alpha: 0.9),
                fontSize: 13.sp,
                height: 1.45,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
