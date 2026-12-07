import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';

import 'sabi_surfaces.dart';

/// A titled card of settings rows, separated by hairlines.
class SabiSettingsGroup extends StatelessWidget {
  const SabiSettingsGroup({super.key, this.title, required this.children});

  final String? title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (title != null)
          Padding(
            padding: EdgeInsets.only(left: 4.w, bottom: 8.h),
            child: Text(title!.toUpperCase(), style: AppText.overline),
          ),
        SabiCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              for (var i = 0; i < children.length; i++) ...[
                if (i > 0)
                  Divider(
                    height: 1,
                    thickness: 1,
                    indent: 64.w,
                    color: AppColors.line,
                  ),
                children[i],
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// One settings row: tinted icon, title (and subtitle), then a value, a
/// switch or a chevron.
class SabiSettingsRow extends StatelessWidget {
  const SabiSettingsRow({
    super.key,
    required this.icon,
    required this.title,
    this.tone = SabiTone.orange,
    this.subtitle,
    this.value,
    this.trailing,
    this.onTap,
    this.danger = false,
  });

  /// A row with a switch; tapping anywhere on the row flips it.
  factory SabiSettingsRow.toggle({
    Key? key,
    required IconData icon,
    required String title,
    required bool value,
    required ValueChanged<bool>? onChanged,
    SabiTone tone = SabiTone.orange,
    String? subtitle,
  }) {
    return SabiSettingsRow(
      key: key,
      icon: icon,
      title: title,
      tone: tone,
      subtitle: subtitle,
      trailing: SabiSwitch(value: value, onChanged: onChanged),
      onTap: onChanged == null ? null : () => onChanged(!value),
    );
  }

  final IconData icon;
  final String title;
  final SabiTone tone;
  final String? subtitle;

  /// Current choice shown before the chevron, e.g. "English".
  final String? value;

  /// Replaces the chevron (e.g. a switch).
  final Widget? trailing;
  final VoidCallback? onTap;

  /// Red title and icon, for destructive actions.
  final bool danger;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap:
          onTap == null
              ? null
              : () {
                HapticFeedback.selectionClick();
                onTap!();
              },
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: 14.w, vertical: 12.h),
        child: Row(
          children: [
            SabiToneIcon(
              icon: icon,
              tone: danger ? SabiTone.red : tone,
              size: 36.w,
            ),
            SizedBox(width: 14.w),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: AppText.title.copyWith(
                      color: danger ? AppColors.accentRed : null,
                    ),
                  ),
                  if (subtitle != null) ...[
                    SizedBox(height: 2.h),
                    Text(subtitle!, style: AppText.caption),
                  ],
                ],
              ),
            ),
            if (value != null) ...[
              SizedBox(width: 8.w),
              Text(value!, style: AppText.label),
            ],
            SizedBox(width: 6.w),
            trailing ??
                (onTap == null
                    ? const SizedBox.shrink()
                    : Icon(
                      Iconsax.arrow_right_3,
                      size: 16.sp,
                      color: AppColors.textMuted,
                    )),
          ],
        ),
      ),
    );
  }
}

/// Switch in Sabi colours: orange when on, grey when off.
class SabiSwitch extends StatelessWidget {
  const SabiSwitch({super.key, required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    return Switch(
      value: value,
      onChanged: onChanged,
      activeThumbColor: Colors.white,
      activeTrackColor: AppColors.primary,
      inactiveThumbColor: AppColors.textTertiary,
      inactiveTrackColor: AppColors.surfaceElevated,
      trackOutlineColor: WidgetStateProperty.resolveWith(
        (states) =>
            states.contains(WidgetState.selected)
                ? AppColors.primary
                : AppColors.lineStrong,
      ),
    );
  }
}

/// Bottom sheet listing options with a check on the selected one.
Future<T?> showSabiChoiceSheet<T>({
  required BuildContext context,
  required String title,
  String? subtitle,
  required List<(T value, String label, String? detail)> options,
  required T selected,
}) {
  return showModalBottomSheet<T>(
    context: context,
    builder:
        (ctx) => SafeArea(
          child: Padding(
            padding: EdgeInsets.fromLTRB(20.w, 24.h, 20.w, 12.h),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: AppText.h2),
                if (subtitle != null) ...[
                  SizedBox(height: 6.h),
                  Text(subtitle, style: AppText.body),
                ],
                SizedBox(height: 16.h),
                for (final (value, label, detail) in options)
                  Padding(
                    padding: EdgeInsets.only(bottom: 8.h),
                    child: SabiCard(
                      padding: EdgeInsets.symmetric(
                        horizontal: 16.w,
                        vertical: 14.h,
                      ),
                      borderColor:
                          value == selected
                              ? AppColors.primary.withValues(alpha: 0.6)
                              : null,
                      onTap: () => Navigator.pop(ctx, value),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(label, style: AppText.title),
                                if (detail != null) ...[
                                  SizedBox(height: 2.h),
                                  Text(detail, style: AppText.caption),
                                ],
                              ],
                            ),
                          ),
                          Icon(
                            value == selected
                                ? Icons.check_circle_rounded
                                : Icons.circle_outlined,
                            size: 22.sp,
                            color:
                                value == selected
                                    ? AppColors.primary
                                    : AppColors.textMuted,
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
  );
}
