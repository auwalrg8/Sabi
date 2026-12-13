import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:sabi_wallet/core/constants/colors.dart';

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
          scale: _pressed ? 0.97 : 1,
          duration: const Duration(milliseconds: 110),
          curve: Curves.easeOut,
          child: AnimatedOpacity(
            opacity: _pressed ? 0.82 : 1,
            duration: const Duration(milliseconds: 110),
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
