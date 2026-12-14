import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_motion.dart';

/// Crisp white stadium pill with near-black text: the one main action on a
/// screen (Continue, Send, Allow camera, ...).
class SabiPrimaryButton extends StatelessWidget {
  const SabiPrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.loading = false,
    this.expand = true,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool loading;

  /// Full width when true; otherwise sized to its label.
  final bool expand;

  @override
  Widget build(BuildContext context) => SabiPillButton(
    label: label,
    onPressed: onPressed,
    icon: icon,
    loading: loading,
    expand: expand,
    background: AppColors.ctaPrimaryBg,
    foreground: AppColors.ctaPrimaryFg,
  );
}

/// Dark `surfaceElevated` stadium pill with white text: secondary actions
/// next to a [SabiPrimaryButton] (Not now, Share, Copy, ...).
class SabiSecondaryButton extends StatelessWidget {
  const SabiSecondaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.loading = false,
    this.expand = true,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool loading;
  final bool expand;

  @override
  Widget build(BuildContext context) => SabiPillButton(
    label: label,
    onPressed: onPressed,
    icon: icon,
    loading: loading,
    expand: expand,
    background: AppColors.surfaceElevated,
    foreground: AppColors.textPrimary,
  );
}

/// Shared stadium button: scales down slightly and dims while pressed, and
/// shows a muted fill when disabled. Prefer [SabiPrimaryButton] /
/// [SabiSecondaryButton]; use this directly only for a custom colour pair.
class SabiPillButton extends StatefulWidget {
  const SabiPillButton({
    super.key,
    required this.label,
    required this.onPressed,
    required this.background,
    required this.foreground,
    this.icon,
    this.loading = false,
    this.expand = true,
  });

  final String label;
  final VoidCallback? onPressed;
  final Color background;
  final Color foreground;
  final IconData? icon;
  final bool loading;
  final bool expand;

  @override
  State<SabiPillButton> createState() => _SabiPillButtonState();
}

class _SabiPillButtonState extends State<SabiPillButton> {
  bool _pressed = false;

  bool get _enabled => widget.onPressed != null && !widget.loading;

  void _setPressed(bool value) {
    if (_pressed != value) setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    // Loading keeps the button's colours (it is busy, not disabled).
    final dim = widget.onPressed == null && !widget.loading;
    final bg = dim ? AppColors.surfaceElevated : widget.background;
    final fg = dim ? AppColors.textMuted : widget.foreground;

    final content =
        widget.loading
            ? SizedBox(
              width: 20.w,
              height: 20.w,
              child: CircularProgressIndicator(strokeWidth: 2.4, color: fg),
            )
            : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.icon != null) ...[
                  Icon(widget.icon, color: fg, size: 18.sp),
                  SizedBox(width: 8.w),
                ],
                Flexible(
                  child: Text(
                    widget.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: fg,
                      fontSize: 15.sp,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            );

    return Semantics(
      button: true,
      enabled: _enabled,
      label: widget.label,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: _enabled ? (_) => _setPressed(true) : null,
        onTapUp: _enabled ? (_) => _setPressed(false) : null,
        onTapCancel: _enabled ? () => _setPressed(false) : null,
        onTap:
            _enabled
                ? () {
                  HapticFeedback.lightImpact();
                  widget.onPressed!();
                }
                : null,
        child: AnimatedScale(
          scale: _pressed ? AppMotion.pressScale : 1,
          duration: AppMotion.of(context, AppMotion.press),
          curve: Curves.easeOut,
          child: AnimatedOpacity(
            opacity: _pressed ? AppMotion.pressOpacity : 1,
            duration: AppMotion.of(context, AppMotion.press),
            child: Container(
              width: widget.expand ? double.infinity : null,
              height: 54.h,
              padding: EdgeInsets.symmetric(horizontal: 22.w),
              decoration: ShapeDecoration(
                color: bg,
                shape: const StadiumBorder(),
              ),
              alignment: Alignment.center,
              child: content,
            ),
          ),
        ),
      ),
    );
  }
}

/// One stadium choice pill (filters, tabs, presets, categories): white with
/// near-black text when [selected], `surfaceElevated` with white text
/// otherwise. Optional leading [icon], unread [badge] and [trailing] widget.
class SabiFilterPill extends StatelessWidget {
  const SabiFilterPill({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
    this.badge = 0,
    this.trailing,
    this.semanticLabel,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;

  /// Count shown in a small dot after the label (hidden at 0).
  final int badge;
  final Widget? trailing;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final fg = selected ? AppColors.ctaPrimaryFg : AppColors.textPrimary;
    return Semantics(
      button: true,
      selected: selected,
      label:
          semanticLabel ?? (badge > 0 ? '$label, $badge unread' : label),
      excludeSemantics: trailing == null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          if (!selected) HapticFeedback.selectionClick();
          onTap();
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: EdgeInsets.fromLTRB(
            icon == null ? 16.w : 12.w,
            9.h,
            trailing == null ? 16.w : 8.w,
            9.h,
          ),
          decoration: ShapeDecoration(
            color: selected ? AppColors.ctaPrimaryBg : AppColors.surfaceElevated,
            shape: const StadiumBorder(),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 15.sp, color: fg),
                SizedBox(width: 6.w),
              ],
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: 200.w),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: fg,
                    fontSize: 13.sp,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (badge > 0) ...[
                SizedBox(width: 6.w),
                Container(
                  constraints: BoxConstraints(minWidth: 16.w),
                  padding: EdgeInsets.symmetric(horizontal: 4.w, vertical: 1),
                  decoration: ShapeDecoration(
                    color: AppColors.statusDanger,
                    shape: const StadiumBorder(),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    badge > 99 ? '99+' : '$badge',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 10.sp,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
              if (trailing != null) ...[SizedBox(width: 4.w), trailing!],
            ],
          ),
        ),
      ),
    );
  }
}

/// Horizontally scrolling row of pills with even gaps.
class SabiPillRow extends StatelessWidget {
  const SabiPillRow({super.key, required this.children, this.padding});

  final List<Widget> children;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: padding,
      clipBehavior: Clip.none,
      child: Row(
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) SizedBox(width: 8.w),
            children[i],
          ],
        ],
      ),
    );
  }
}

/// Tall stadium action (icon over a short label), as in the Home quick
/// actions row. [primary] gives the white fill; otherwise [background]
/// (defaults to `surfaceCard`). Use inside an [Expanded] for even widths.
class SabiActionPill extends StatefulWidget {
  const SabiActionPill({
    super.key,
    required this.label,
    required this.icon,
    required this.onTap,
    this.primary = false,
    this.background = AppColors.surfaceCard,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final bool primary;
  final Color background;

  @override
  State<SabiActionPill> createState() => _SabiActionPillState();
}

class _SabiActionPillState extends State<SabiActionPill> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final bg = widget.primary ? AppColors.ctaPrimaryBg : widget.background;
    final fg = widget.primary ? AppColors.ctaPrimaryFg : AppColors.textPrimary;
    final pressedBg = Color.lerp(widget.background, Colors.white, 0.05)!;
    return Semantics(
      button: true,
      label: widget.label,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        onTap: () {
          HapticFeedback.selectionClick();
          widget.onTap();
        },
        child: AnimatedScale(
          scale: _pressed ? 0.95 : 1,
          duration: const Duration(milliseconds: 110),
          child: Container(
            height: 64.h,
            decoration: ShapeDecoration(
              color: _pressed && !widget.primary ? pressedBg : bg,
              shape: const StadiumBorder(),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(widget.icon, color: fg, size: 20.sp),
                SizedBox(height: 4.h),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 6.w),
                    child: Text(
                      widget.label,
                      maxLines: 1,
                      style: TextStyle(
                        color: fg,
                        fontSize: 12.sp,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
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
