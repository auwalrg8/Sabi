import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';

import 'sabi_buttons.dart';
import 'sabi_sheet.dart';
import 'sabi_surfaces.dart';

/// Grey uppercase label above a group of settings ("SECURITY").
class SabiSectionLabel extends StatelessWidget {
  const SabiSectionLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(left: 4.w, bottom: 8.h),
      child: Semantics(
        header: true,
        child: Text(
          text.toUpperCase(),
          style: AppText.overline.copyWith(color: AppColors.textSecondary),
        ),
      ),
    );
  }
}

/// A titled `surfaceCard` card of settings rows. Rows are separated by
/// spacing only, never by divider lines.
class SabiSettingsGroup extends StatelessWidget {
  const SabiSettingsGroup({super.key, this.title, required this.children});

  final String? title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (title != null) SabiSectionLabel(title!),
        SabiCard(
          color: AppColors.surfaceCard,
          padding: EdgeInsets.symmetric(vertical: 6.h),
          child: Column(children: children),
        ),
      ],
    );
  }
}

/// One settings row: monochrome icon in a dark circle, title (and
/// subtitle), then a value, a switch or a chevron. At least 56px tall.
class SabiSettingsRow extends StatelessWidget {
  const SabiSettingsRow({
    super.key,
    required this.icon,
    required this.title,
    this.tone = SabiTone.neutral,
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
    SabiTone tone = SabiTone.neutral,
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

  /// Kept for API compatibility. Icons are monochrome; only [danger] rows
  /// are coloured (red).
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
    final fg = danger ? AppColors.statusDanger : AppColors.textPrimary;
    return Semantics(
      button: onTap != null,
      child: InkWell(
        onTap:
            onTap == null
                ? null
                : () {
                  HapticFeedback.selectionClick();
                  onTap!();
                },
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: 14.w, vertical: 10.h),
            child: Row(
              children: [
                Container(
                  width: 38.w,
                  height: 38.w,
                  decoration: BoxDecoration(
                    color:
                        danger
                            ? AppColors.statusDanger.withValues(alpha: 0.14)
                            : AppColors.surfaceElevated,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(icon, size: 18.sp, color: fg),
                ),
                SizedBox(width: 14.w),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: AppText.title.copyWith(color: fg)),
                      if (subtitle != null) ...[
                        SizedBox(height: 2.h),
                        Text(
                          subtitle!,
                          style: AppText.caption.copyWith(
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (value != null) ...[
                  SizedBox(width: 8.w),
                  Text(
                    value!,
                    style: AppText.label.copyWith(
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
                SizedBox(width: 6.w),
                trailing ??
                    (onTap == null || danger
                        ? const SizedBox.shrink()
                        : Icon(
                          Iconsax.arrow_right_3,
                          size: 16.sp,
                          color: AppColors.textSecondary,
                        )),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Pill switch: white thumb, green track when on, dark track when off.
class SabiSwitch extends StatelessWidget {
  const SabiSwitch({super.key, required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    return Switch(
      value: value,
      onChanged:
          onChanged == null
              ? null
              : (v) {
                HapticFeedback.lightImpact();
                onChanged!(v);
              },
      activeThumbColor: Colors.white,
      activeTrackColor: AppColors.statusSuccess,
      inactiveThumbColor: Colors.white,
      inactiveTrackColor: AppColors.surfaceElevated,
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
      thumbIcon: const WidgetStatePropertyAll(null),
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
  return showSabiBottomSheet<T>(
    context: context,
    scrollable: true,
    builder:
        (ctx) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: AppText.h2),
            if (subtitle != null) ...[
              SizedBox(height: 6.h),
              Text(subtitle, style: AppText.body),
            ],
            SizedBox(height: 14.h),
            for (final (value, label, detail) in options)
              Padding(
                padding: EdgeInsets.only(bottom: 8.h),
                child: Semantics(
                  selected: value == selected,
                  button: true,
                  child: SabiCard(
                    key: ValueKey('choice_$label'),
                    color:
                        value == selected
                            ? AppColors.surfaceElevated
                            : AppColors.surfaceCard,
                    radius: AppRadius.nested,
                    padding: EdgeInsets.symmetric(
                      horizontal: 16.w,
                      vertical: 14.h,
                    ),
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
                        if (value == selected)
                          Icon(
                            Icons.check_rounded,
                            size: 22.sp,
                            color: AppColors.textPrimary,
                          ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
  );
}

/// Bottom sheet that asks the user to confirm a change. Resolves to true
/// only when the confirm button is tapped.
///
/// [danger] makes the confirm button red, for actions that lower the
/// wallet's protection or remove data; otherwise it is the white primary.
Future<bool> showSabiConfirmSheet({
  required BuildContext context,
  required IconData icon,
  required String title,
  required String body,
  required String confirmLabel,
  bool danger = true,
  String cancelLabel = 'Cancel',
}) async {
  final confirmed = await showSabiBottomSheet<bool>(
    context: context,
    scrollable: true,
    builder:
        (ctx) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 52.w,
              height: 52.w,
              decoration: BoxDecoration(
                color:
                    danger
                        ? AppColors.statusDanger.withValues(alpha: 0.14)
                        : AppColors.surfaceElevated,
                shape: BoxShape.circle,
              ),
              child: Icon(
                icon,
                size: 24.sp,
                color: danger ? AppColors.statusDanger : AppColors.textPrimary,
              ),
            ),
            SizedBox(height: 16.h),
            Text(title, style: AppText.h2),
            SizedBox(height: 8.h),
            Text(body, style: AppText.body),
            SizedBox(height: 24.h),
            if (danger)
              SizedBox(
                width: double.infinity,
                height: 54.h,
                child: FilledButton(
                  key: const ValueKey('confirm_sheet_confirm'),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.statusDanger,
                    foregroundColor: AppColors.textPrimary,
                    shape: const StadiumBorder(),
                  ),
                  onPressed: () {
                    HapticFeedback.lightImpact();
                    Navigator.pop(ctx, true);
                  },
                  child: Text(
                    confirmLabel,
                    style: AppText.title.copyWith(
                      color: AppColors.textPrimary,
                    ),
                  ),
                ),
              )
            else
              SabiPrimaryButton(
                key: const ValueKey('confirm_sheet_confirm'),
                label: confirmLabel,
                onPressed: () {
                  HapticFeedback.lightImpact();
                  Navigator.pop(ctx, true);
                },
              ),
            SizedBox(height: 10.h),
            SabiSecondaryButton(
              key: const ValueKey('confirm_sheet_cancel'),
              label: cancelLabel,
              onPressed: () => Navigator.pop(ctx, false),
            ),
          ],
        ),
  );
  return confirmed == true;
}
