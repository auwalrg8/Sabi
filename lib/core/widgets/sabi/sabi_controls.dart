import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi_surfaces.dart';

/// Full-width pill button. Orange by default; [secondary] gives a dark one.
class SabiButton extends StatelessWidget {
  const SabiButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.secondary = false,
    this.loading = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool secondary;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null && !loading;
    final bg =
        !enabled
            ? AppColors.surfaceElevated
            : secondary
            ? AppColors.surface
            : AppColors.primary;
    final fg =
        !enabled
            ? AppColors.textMuted
            : secondary
            ? AppColors.textPrimary
            : AppColors.onPrimary;

    return SizedBox(
      width: double.infinity,
      height: 54.h,
      child: Material(
        color: bg,
        shape: StadiumBorder(
          side:
              secondary && enabled
                  ? const BorderSide(color: AppColors.lineStrong)
                  : BorderSide.none,
        ),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: enabled ? onPressed : null,
          child: Center(
            child:
                loading
                    ? SizedBox(
                      width: 20.w,
                      height: 20.w,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.4,
                        color: fg,
                      ),
                    )
                    : Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (icon != null) ...[
                          Icon(icon, color: fg, size: 18.sp),
                          SizedBox(width: 8.w),
                        ],
                        Text(
                          label,
                          style: TextStyle(
                            color: fg,
                            fontSize: 15.sp,
                            fontWeight: FontWeight.w700,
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

/// Square icon button with a label underneath (Send, Receive, Scan, ...).
class SabiActionTile extends StatelessWidget {
  const SabiActionTile({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.primary = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  /// Orange filled tile for the main action.
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final size = 58.w;
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: size,
              height: size,
              decoration: BoxDecoration(
                color: primary ? AppColors.primary : AppColors.surface,
                borderRadius: BorderRadius.circular(20.r),
                border: Border.all(
                  color: primary ? Colors.transparent : AppColors.line,
                ),
                boxShadow:
                    primary
                        ? [
                          BoxShadow(
                            color: AppColors.primary.withValues(alpha: 0.35),
                            blurRadius: 20,
                            offset: const Offset(0, 8),
                            spreadRadius: -6,
                          ),
                        ]
                        : null,
              ),
              child: Icon(
                icon,
                size: 24.sp,
                color: primary ? AppColors.onPrimary : const Color(0xFFD6D6E4),
              ),
            ),
            SizedBox(height: 8.h),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: const Color(0xFFC9C9DA),
                fontSize: 12.sp,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One row in an activity list: tone icon, title + meta, amount on the right.
class SabiActivityRow extends StatelessWidget {
  const SabiActivityRow({
    super.key,
    required this.icon,
    required this.title,
    required this.meta,
    required this.amount,
    this.tone = SabiTone.orange,
    this.amountColor,
    this.secondaryAmount,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final String meta;
  final String amount;
  final SabiTone tone;
  final Color? amountColor;

  /// Optional smaller line under the amount (e.g. fiat value).
  final String? secondaryAmount;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return SabiCard(
      onTap: onTap,
      padding: EdgeInsets.symmetric(horizontal: 14.w, vertical: 12.h),
      child: Row(
        children: [
          SabiToneIcon(icon: icon, tone: tone),
          SizedBox(width: 12.w),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 14.sp,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                SizedBox(height: 3.h),
                Text(
                  meta,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.caption,
                ),
              ],
            ),
          ),
          SizedBox(width: 10.w),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                amount,
                style: TextStyle(
                  color: amountColor ?? const Color(0xFFE6E6F0),
                  fontSize: 14.sp,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (secondaryAmount != null) ...[
                SizedBox(height: 3.h),
                Text(secondaryAmount!, style: AppText.caption),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

/// Item for [SabiTabBar].
class SabiTabItem {
  const SabiTabItem({
    required this.icon,
    required this.label,
    this.activeIcon,
    this.badgeCount = 0,
  });

  final IconData icon;
  final IconData? activeIcon;
  final String label;

  /// Unread count shown as a [SabiCountBadge] on the icon (hidden at 0).
  final int badgeCount;
}

/// Bottom navigation bar in the website mockup style: outline icons,
/// orange when selected, hairline on top.
class SabiTabBar extends StatelessWidget {
  const SabiTabBar({
    super.key,
    required this.items,
    required this.currentIndex,
    required this.onTap,
  });

  final List<SabiTabItem> items;
  final int currentIndex;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: Color(0xF20B0B16), // background, 95%
        border: Border(top: BorderSide(color: AppColors.line)),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 64.h,
          child: Row(
            children: [
              for (var i = 0; i < items.length; i++)
                Expanded(
                  child: _TabButton(
                    item: items[i],
                    selected: i == currentIndex,
                    onTap: () {
                      if (i != currentIndex) HapticFeedback.selectionClick();
                      onTap(i);
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TabButton extends StatelessWidget {
  const _TabButton({
    required this.item,
    required this.selected,
    required this.onTap,
  });

  final SabiTabItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = selected ? AppColors.primary : AppColors.textMuted;
    return Semantics(
      selected: selected,
      button: true,
      label:
          item.badgeCount > 0
              ? '${item.label}, ${item.badgeCount} unread'
              : item.label,
      excludeSemantics: true,
      child: InkResponse(
        onTap: onTap,
        radius: 36.r,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              padding: EdgeInsets.symmetric(horizontal: 16.w, vertical: 4.h),
              decoration: BoxDecoration(
                color:
                    selected
                        ? AppColors.primary.withValues(alpha: 0.12)
                        : Colors.transparent,
                borderRadius: BorderRadius.circular(AppRadius.pill),
              ),
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Icon(
                    selected ? (item.activeIcon ?? item.icon) : item.icon,
                    color: color,
                    size: 22.sp,
                  ),
                  if (item.badgeCount > 0)
                    Positioned(
                      right: -10.w,
                      top: -6.h,
                      child: SabiCountBadge(
                        key: ValueKey('tab_badge_${item.label}'),
                        count: item.badgeCount,
                      ),
                    ),
                ],
              ),
            ),
            SizedBox(height: 4.h),
            Text(
              item.label,
              style: TextStyle(
                color: color,
                fontSize: 11.sp,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
