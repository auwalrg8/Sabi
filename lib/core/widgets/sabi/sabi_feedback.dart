import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';

import 'sabi_buttons.dart';

/// Gently pulsing placeholder block on `surfaceCard` (a skeleton loader).
/// Holds still when the system asks to reduce motion.
class SabiSkeleton extends StatefulWidget {
  const SabiSkeleton({
    super.key,
    this.width,
    required this.height,
    this.radius = AppRadius.nested,
    this.color = AppColors.surfaceCard,
  });

  /// A round placeholder (avatars, icons).
  const SabiSkeleton.circle({super.key, required double size})
    : width = size,
      height = size,
      radius = AppRadius.pill,
      color = AppColors.surfaceCard;

  final double? width;
  final double height;
  final double radius;
  final Color color;

  @override
  State<SabiSkeleton> createState() => _SabiSkeletonState();
}

class _SabiSkeletonState extends State<SabiSkeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (AppMotion.reduced(context)) {
      _controller.stop();
    } else if (!_controller.isAnimating) {
      _controller.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: FadeTransition(
        opacity: Tween(begin: 1.0, end: 0.55).animate(
          CurvedAnimation(parent: _controller, curve: Curves.easeInOut),
        ),
        child: Container(
          width: widget.width,
          height: widget.height,
          decoration: BoxDecoration(
            color: widget.color,
            borderRadius: BorderRadius.circular(widget.radius),
          ),
        ),
      ),
    );
  }
}

/// Skeleton for an activity / transaction row: icon, two text lines and an
/// amount.
class SabiSkeletonRow extends StatelessWidget {
  const SabiSkeletonRow({super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.symmetric(vertical: 10.h),
      child: Row(
        children: [
          SabiSkeleton.circle(size: 40.w),
          SizedBox(width: 12.w),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SabiSkeleton(width: 140.w, height: 12.h, radius: 6),
                SizedBox(height: 8.h),
                SabiSkeleton(width: 90.w, height: 10.h, radius: 6),
              ],
            ),
          ),
          SabiSkeleton(width: 64.w, height: 12.h, radius: 6),
        ],
      ),
    );
  }
}

/// [count] skeleton rows, for lists that are loading.
class SabiSkeletonList extends StatelessWidget {
  const SabiSkeletonList({super.key, this.count = 4});

  final int count;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Loading',
      child: Column(
        key: const ValueKey('skeleton_list'),
        children: [for (var i = 0; i < count; i++) const SabiSkeletonRow()],
      ),
    );
  }
}

/// Friendly empty state: a simple icon in a dark circle, one line of text
/// and an optional white action pill.
class SabiEmptyState extends StatelessWidget {
  const SabiEmptyState({
    super.key,
    required this.icon,
    required this.message,
    this.title,
    this.actionLabel,
    this.onAction,
    this.padding,
  });

  final IconData icon;
  final String message;

  /// Optional bold line above [message].
  final String? title;
  final String? actionLabel;
  final VoidCallback? onAction;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: padding ?? EdgeInsets.symmetric(vertical: 28.h, horizontal: 16.w),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 56.w,
            height: 56.w,
            decoration: const BoxDecoration(
              color: AppColors.surfaceElevated,
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 24.sp, color: AppColors.textPrimary),
          ),
          SizedBox(height: 14.h),
          if (title != null) ...[
            Text(title!, textAlign: TextAlign.center, style: AppText.title),
            SizedBox(height: 6.h),
          ],
          Text(
            message,
            textAlign: TextAlign.center,
            style: AppText.body.copyWith(color: AppColors.textSecondary),
          ),
          if (actionLabel != null && onAction != null) ...[
            SizedBox(height: 16.h),
            SabiPrimaryButton(
              key: const ValueKey('empty_state_action'),
              label: actionLabel!,
              expand: false,
              onPressed: onAction,
            ),
          ],
        ],
      ),
    );
  }
}
