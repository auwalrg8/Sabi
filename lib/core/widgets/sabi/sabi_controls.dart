import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi_buttons.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi_surfaces.dart';

/// Full-width pill button: white [SabiPrimaryButton] by default,
/// [secondary] gives the dark [SabiSecondaryButton].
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
  Widget build(BuildContext context) =>
      secondary
          ? SabiSecondaryButton(
            label: label,
            onPressed: onPressed,
            icon: icon,
            loading: loading,
          )
          : SabiPrimaryButton(
            label: label,
            onPressed: onPressed,
            icon: icon,
            loading: loading,
          );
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
                color: primary ? AppColors.onPrimary : AppColors.textPrimary,
              ),
            ),
            SizedBox(height: 8.h),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: AppColors.textSecondary,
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
    this.leading,
    this.badge,
  });

  final IconData icon;

  /// Optional pill after the title (e.g. a transfer status).
  final Widget? badge;

  /// Replaces the tone icon, e.g. with a verified payee's logo.
  final Widget? leading;
  final String title;
  final String meta;
  final String amount;
  final SabiTone tone;
  final Color? amountColor;

  /// Optional smaller line under the amount (e.g. fiat value).
  final String? secondaryAmount;
  final VoidCallback? onTap;

  Widget _title() => Text(
    title,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: TextStyle(
      color: AppColors.textPrimary,
      fontSize: 14.sp,
      fontWeight: FontWeight.w600,
    ),
  );

  @override
  Widget build(BuildContext context) {
    return SabiCard(
      onTap: onTap,
      padding: EdgeInsets.symmetric(horizontal: 14.w, vertical: 12.h),
      child: Row(
        children: [
          leading ?? SabiToneIcon(icon: icon, tone: tone),
          SizedBox(width: 12.w),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (badge == null)
                  _title()
                else
                  LayoutBuilder(
                    builder:
                        (_, box) => Row(
                          children: [
                            Flexible(child: _title()),
                            SizedBox(width: 6.w),
                            // Never wider than 60% of the line; shrinks
                            // rather than overflowing on narrow screens.
                            ConstrainedBox(
                              constraints: BoxConstraints(
                                maxWidth: box.maxWidth * 0.6,
                              ),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: badge,
                              ),
                            ),
                          ],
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
                  color: amountColor ?? AppColors.textPrimary,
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

/// Floating dark bottom navigation bar: a rounded `surfaceCard` bar with a
/// bottom margin. The selected tab sits on a soft `surfaceElevated` pill
/// with a white icon and label; other tabs are grey.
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
    return SafeArea(
      top: false,
      minimum: EdgeInsets.only(bottom: 12.h),
      child: Padding(
        padding: EdgeInsets.fromLTRB(16.w, 6.h, 16.w, 0),
        child: Container(
          key: const ValueKey('sabi_tab_bar'),
          // Fixed (not screen-scaled) so short screens never clip the labels.
          height: 66,
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: AppColors.surfaceCard.withValues(alpha: 0.96),
            borderRadius: BorderRadius.circular(AppRadius.card + 4),
            boxShadow: const [
              BoxShadow(
                color: Color(0x66000000),
                blurRadius: 24,
                offset: Offset(0, 8),
                spreadRadius: -6,
              ),
            ],
          ),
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
    final color = selected ? AppColors.textPrimary : AppColors.textSecondary;
    return Semantics(
      selected: selected,
      button: true,
      label:
          item.badgeCount > 0
              ? '${item.label}, ${item.badgeCount} unread'
              : item.label,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
          margin: EdgeInsets.symmetric(horizontal: 2.w),
          decoration: BoxDecoration(
            color: selected ? AppColors.surfaceElevated : Colors.transparent,
            borderRadius: BorderRadius.circular(AppRadius.card),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Icon(
                    selected ? (item.activeIcon ?? item.icon) : item.icon,
                    color: color,
                    size: 21.sp,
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
              SizedBox(height: 3.h),
              Text(
                item.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: color,
                  fontSize: 11.sp,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
