import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'sabi_surfaces.dart';

/// Groups digits with commas: `sabiGroup(1234567.5, decimals: 2)` gives
/// "1,234,567.50".
String sabiGroup(num value, {int decimals = 0}) {
  final fixed = value.toStringAsFixed(decimals);
  final negative = fixed.startsWith('-');
  final parts = (negative ? fixed.substring(1) : fixed).split('.');
  final whole = parts[0].replaceAllMapped(
    RegExp(r'(\d)(?=(\d{3})+$)'),
    (m) => '${m[1]},',
  );
  final fraction = parts.length > 1 ? '.${parts[1]}' : '';
  return '${negative ? '-' : ''}$whole$fraction';
}

/// Short amount for chips: 5000 -> "5k", 2500 -> "2,500".
String sabiCompact(int value) =>
    value >= 1000 && value % 1000 == 0 ? '${value ~/ 1000}k' : sabiGroup(value);

/// "1 sat", "2,500 sats".
String sabiSats(int sats) => sats == 1 ? '1 sat' : '${sabiGroup(sats)} sats';

/// Copies [text] and confirms with a short snackbar.
void sabiCopy(BuildContext context, String text, String label) {
  Clipboard.setData(ClipboardData(text: text));
  HapticFeedback.lightImpact();
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text('$label copied'),
        duration: const Duration(seconds: 2),
      ),
    );
}

/// Top bar for flow screens: back button, centred title, optional action.
class SabiTopBar extends StatelessWidget {
  const SabiTopBar({
    super.key,
    required this.title,
    this.onBack,
    this.trailing,
    this.leadingIcon = Iconsax.arrow_left,
  });

  final String title;
  final VoidCallback? onBack;
  final Widget? trailing;
  final IconData leadingIcon;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(20.w, 8.h, 20.w, 8.h),
      child: Row(
        children: [
          SabiHeaderButton(
            icon: leadingIcon,
            tooltip: 'Back',
            onTap: () {
              HapticFeedback.lightImpact();
              (onBack ?? () => Navigator.maybePop(context))();
            },
          ),
          Expanded(
            child: Text(
              title,
              textAlign: TextAlign.center,
              overflow: TextOverflow.ellipsis,
              style: AppText.h2.copyWith(fontSize: 18.sp),
            ),
          ),
          trailing ?? SizedBox(width: 42.w),
        ],
      ),
    );
  }
}

/// Text input on a soft surface with a hairline border.
class SabiTextField extends StatelessWidget {
  const SabiTextField({
    super.key,
    this.controller,
    this.hint,
    this.icon,
    this.suffix,
    this.suffixText,
    this.keyboardType,
    this.onChanged,
    this.onSubmitted,
    this.maxLines = 1,
    this.minLines,
    this.large = false,
    this.inputFormatters,
    this.prefix,
    this.error = false,
    this.private = false,
    this.focusNode,
    this.textInputAction,
  });

  final TextEditingController? controller;
  final String? hint;
  final IconData? icon;
  final Widget? suffix;
  final String? suffixText;
  final TextInputType? keyboardType;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final int maxLines;
  final int? minLines;
  final bool large;
  final List<TextInputFormatter>? inputFormatters;

  /// Widget shown before the text, after [icon] (e.g. a country code).
  final Widget? prefix;

  /// Draws the border in the error colour.
  final bool error;

  /// For secrets such as recovery words: no autocorrect, no keyboard
  /// suggestions, so the keyboard does not learn or sync what is typed.
  final bool private;
  final FocusNode? focusNode;
  final TextInputAction? textInputAction;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surfaceSoft,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(
          color:
              error
                  ? AppColors.accentRed.withValues(alpha: 0.7)
                  : AppColors.lineStrong,
        ),
      ),
      child: Row(
        children: [
          if (icon != null)
            Padding(
              padding: EdgeInsets.only(left: 14.w),
              child: Icon(icon, color: AppColors.textTertiary, size: 20.sp),
            ),
          if (prefix != null)
            Padding(padding: EdgeInsets.only(left: 14.w), child: prefix),
          Expanded(
            child: TextField(
              controller: controller,
              focusNode: focusNode,
              keyboardType:
                  keyboardType ??
                  (private ? TextInputType.visiblePassword : null),
              textInputAction: textInputAction,
              autocorrect: !private,
              enableSuggestions: !private,
              enableIMEPersonalizedLearning: !private,
              onChanged: onChanged,
              onSubmitted: onSubmitted,
              maxLines: maxLines,
              minLines: minLines,
              inputFormatters: inputFormatters,
              cursorColor: AppColors.textPrimary,
              style: TextStyle(
                color: AppColors.textPrimary,
                fontSize: large ? 18.sp : 15.sp,
                fontWeight: large ? FontWeight.w600 : FontWeight.w500,
              ),
              decoration: InputDecoration(
                isDense: true,
                filled: false,
                hintText: hint,
                hintStyle: TextStyle(
                  color: AppColors.textTertiary,
                  fontSize: 14.sp,
                  fontWeight: FontWeight.w400,
                ),
                suffixText: suffixText,
                suffixStyle: AppText.label,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                contentPadding: EdgeInsets.symmetric(
                  horizontal: 14.w,
                  vertical: 16.h,
                ),
              ),
            ),
          ),
          if (suffix != null)
            Padding(padding: EdgeInsets.only(right: 6.w), child: suffix),
        ],
      ),
    );
  }
}

/// Small square icon button that sits inside a [SabiTextField].
class SabiFieldButton extends StatelessWidget {
  const SabiFieldButton({
    super.key,
    required this.icon,
    required this.onTap,
    required this.tooltip,
  });

  final IconData icon;
  final VoidCallback onTap;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: AppColors.primary.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(12.r),
        child: InkWell(
          borderRadius: BorderRadius.circular(12.r),
          onTap: () {
            HapticFeedback.lightImpact();
            onTap();
          },
          child: SizedBox(
            width: 40.w,
            height: 40.w,
            child: Icon(icon, color: AppColors.primary, size: 20.sp),
          ),
        ),
      ),
    );
  }
}

/// Pill-shaped segmented control (Lightning / Bitcoin, sats / USDB).
class SabiSegmented extends StatelessWidget {
  const SabiSegmented({
    super.key,
    required this.labels,
    required this.index,
    required this.onChanged,
    this.icons,
  });

  final List<String> labels;
  final List<IconData>? icons;
  final int index;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.all(4.w),
      decoration: BoxDecoration(
        color: AppColors.surfaceSoft,
        borderRadius: BorderRadius.circular(AppRadius.pill),
        border: Border.all(color: AppColors.line),
      ),
      child: Row(
        children: [
          for (var i = 0; i < labels.length; i++)
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  if (i == index) return;
                  HapticFeedback.selectionClick();
                  onChanged(i);
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOut,
                  padding: EdgeInsets.symmetric(vertical: 10.h),
                  decoration: BoxDecoration(
                    color: i == index ? AppColors.textPrimary : Colors.transparent,
                    borderRadius: BorderRadius.circular(AppRadius.pill),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (icons != null) ...[
                        Icon(
                          icons![i],
                          size: 16.sp,
                          color:
                              i == index
                                  ? AppColors.bgCanvas
                                  : AppColors.textSecondary,
                        ),
                        SizedBox(width: 6.w),
                      ],
                      Text(
                        labels[i],
                        style: TextStyle(
                          fontSize: 14.sp,
                          fontWeight: FontWeight.w700,
                          color:
                              i == index
                                  ? AppColors.bgCanvas
                                  : AppColors.textSecondary,
                        ),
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
}

/// Avatar with the first letter of a name, tinted orange.
class SabiInitialAvatar extends StatelessWidget {
  const SabiInitialAvatar({super.key, required this.name, this.size});

  final String name;
  final double? size;

  @override
  Widget build(BuildContext context) {
    final s = size ?? 44.w;
    final trimmed = name.trim();
    final letter = trimmed.isEmpty ? '?' : trimmed[0].toUpperCase();
    return Container(
      width: s,
      height: s,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            AppColors.primary.withValues(alpha: 0.32),
            AppColors.primary.withValues(alpha: 0.12),
          ],
        ),
      ),
      child: Text(
        letter,
        style: TextStyle(
          color: AppColors.primary,
          fontSize: s * 0.4,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}

/// Glowing card that frames the main amount on confirm screens.
class SabiAmountHero extends StatelessWidget {
  const SabiAmountHero({
    super.key,
    required this.label,
    required this.amount,
    this.secondary,
    this.prefix,
    this.suffix,
  });

  final String label;
  final String amount;

  /// Small orange text before the amount, e.g. "₦".
  final String? prefix;

  /// Small text after the amount, e.g. "sats".
  final String? suffix;
  final String? secondary;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: EdgeInsets.symmetric(horizontal: 20.w, vertical: 26.h),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.xl),
        border: Border.all(color: AppColors.primary.withValues(alpha: 0.22)),
        color: AppColors.surface,
        gradient: const RadialGradient(
          center: Alignment(1.0, -1.0),
          radius: 1.5,
          colors: [Color(0x4DF7931A), Color(0x00F7931A)],
          stops: [0, 0.65],
        ),
      ),
      child: Column(
        children: [
          Text(label, style: AppText.label),
          SizedBox(height: 10.h),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: SabiAmountText(
              amount: amount,
              prefix: prefix,
              suffix: suffix,
              size: 40.sp,
            ),
          ),
          if (secondary != null) ...[
            SizedBox(height: 8.h),
            Text(secondary!, style: AppText.label),
          ],
        ],
      ),
    );
  }
}

/// Amount in the display face, with a small orange currency prefix or a
/// muted unit suffix ("₦25,000" or "12,500 sats").
class SabiAmountText extends StatelessWidget {
  const SabiAmountText({
    super.key,
    required this.amount,
    required this.size,
    this.prefix,
    this.suffix,
    this.color = AppColors.textPrimary,
  });

  final String amount;
  final double size;
  final String? prefix;
  final String? suffix;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Text.rich(
      TextSpan(
        children: [
          if (prefix != null)
            TextSpan(
              text: prefix,
              style: AppText.display(size * 0.62, color: AppColors.primary),
            ),
          TextSpan(text: amount, style: AppText.display(size, color: color)),
          if (suffix != null)
            TextSpan(
              text: ' $suffix',
              style: AppText.display(
                size * 0.42,
                color: AppColors.textSecondary,
              ).copyWith(fontWeight: FontWeight.w700, letterSpacing: 0),
            ),
        ],
      ),
      maxLines: 1,
    );
  }
}

/// One line of a [SabiDetailsCard].
class SabiDetail {
  const SabiDetail(
    this.label,
    this.value, {
    this.valueColor,
    this.copyable = false,
    this.copyValue,
    this.mono = false,
  });

  final String label;
  final String value;
  final Color? valueColor;
  final bool copyable;

  /// What to copy when it differs from the shown value (e.g. a shortened
  /// invoice).
  final String? copyValue;
  final bool mono;
}

/// Key/value list in a card: muted label left, value right.
class SabiDetailsCard extends StatelessWidget {
  const SabiDetailsCard({super.key, required this.rows, this.title});

  final List<SabiDetail> rows;
  final String? title;

  @override
  Widget build(BuildContext context) {
    return SabiCard(
      padding: EdgeInsets.symmetric(horizontal: 18.w, vertical: 6.h),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title != null)
            Padding(
              padding: EdgeInsets.only(top: 12.h, bottom: 4.h),
              child: Text(
                title!.toUpperCase(),
                style: AppText.overline.copyWith(color: AppColors.textTertiary),
              ),
            ),
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) SizedBox(height: 2.h),
            _DetailLine(row: rows[i]),
          ],
        ],
      ),
    );
  }
}

class _DetailLine extends StatelessWidget {
  const _DetailLine({required this.row});

  final SabiDetail row;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.symmetric(vertical: 13.h),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Text(row.label, style: AppText.label),
          SizedBox(width: 16.w),
          Expanded(
            child: Text(
              row.value,
              textAlign: TextAlign.right,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: row.valueColor ?? AppColors.textPrimary,
                fontSize: row.mono ? 13.sp : 14.sp,
                fontWeight: FontWeight.w600,
                fontFamily: row.mono ? 'monospace' : null,
              ),
            ),
          ),
          if (row.copyable) ...[
            SizedBox(width: 8.w),
            InkResponse(
              radius: 18.r,
              onTap:
                  () =>
                      sabiCopy(context, row.copyValue ?? row.value, row.label),
              child: Icon(Iconsax.copy, color: AppColors.primary, size: 16.sp),
            ),
          ],
        ],
      ),
    );
  }
}

/// Result badge at the top of success screens ("Payment sent",
/// "Payment received", bill paid): the badge pops in, its icon fades in,
/// then two soft rings pulse out and it rests. Static with reduce motion
/// or when [animate] is false.
class SabiResultBadge extends StatefulWidget {
  const SabiResultBadge({
    super.key,
    required this.icon,
    this.tone = SabiTone.green,
    this.animate = true,
  });

  final IconData icon;
  final SabiTone tone;
  final bool animate;

  /// Whole animation: pop-in then two ring pulses.
  static const Duration duration = Duration(milliseconds: 1400);

  @override
  State<SabiResultBadge> createState() => _SabiResultBadgeState();
}

class _SabiResultBadgeState extends State<SabiResultBadge>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: SabiResultBadge.duration,
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (widget.animate && !AppMotion.reduced(context)) {
      _controller.forward();
    } else {
      _controller.value = 1;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.tone.color;
    final box = 168.w;
    final core = 76.w;
    return Semantics(
      image: true,
      label: 'Success',
      child: SizedBox(
        width: box,
        height: box,
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            final t = _controller.value;
            // 0 - 0.35: pop in. 0.35 - 1: two ring pulses.
            final pop = Curves.easeOutBack.transform((t / 0.35).clamp(0, 1));
            final iconIn = ((t - 0.15) / 0.25).clamp(0.0, 1.0);
            final rings = ((t - 0.35) / 0.65).clamp(0.0, 1.0);
            return Stack(
              alignment: Alignment.center,
              children: [
                if (rings > 0 && rings < 1)
                  for (var i = 0; i < 2; i++)
                    _ring(color, core, box, ((rings * 2 - i * 0.5) % 1.0)),
                Transform.scale(
                  scale: 0.6 + 0.4 * pop,
                  child: Container(
                    key: const ValueKey('result_badge_core'),
                    width: core,
                    height: core,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: color,
                      boxShadow: [
                        BoxShadow(
                          color: color.withValues(alpha: 0.35),
                          blurRadius: 24,
                          spreadRadius: 1,
                        ),
                      ],
                    ),
                    child: Opacity(
                      opacity: iconIn,
                      child: Icon(
                        widget.icon,
                        size: core * 0.46,
                        color:
                            widget.tone == SabiTone.orange
                                ? AppColors.onPrimary
                                : AppColors.background,
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _ring(Color color, double core, double box, double progress) {
    final size = core + (box - core) * progress;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: color.withValues(alpha: 0.35 * (1 - progress)),
          width: 1.5,
        ),
        color: color.withValues(alpha: 0.06 * (1 - progress)),
      ),
    );
  }
}

/// White QR tile inside a glowing frame, with an optional caption chip.
class SabiQrCard extends StatelessWidget {
  const SabiQrCard({
    super.key,
    this.data,
    this.placeholder,
    this.caption,
    this.onTap,
    this.size,
  });

  /// Data to encode. When null, [placeholder] is shown instead.
  final String? data;
  final Widget? placeholder;
  final String? caption;
  final VoidCallback? onTap;
  final double? size;

  @override
  Widget build(BuildContext context) {
    final qrSize = size ?? 210.w;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: EdgeInsets.all(14.w),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(AppRadius.xl + 4.r),
          border: Border.all(color: AppColors.primary.withValues(alpha: 0.22)),
          boxShadow: [
            BoxShadow(
              color: AppColors.primary.withValues(alpha: 0.10),
              blurRadius: 40,
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: EdgeInsets.all(10.w),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(AppRadius.lg),
              ),
              child: SizedBox(
                width: qrSize,
                height: qrSize,
                child:
                    data == null
                        ? (placeholder ?? const SizedBox.shrink())
                        : QrImageView(
                          data: data!,
                          version: QrVersions.auto,
                          size: qrSize,
                          padding: EdgeInsets.zero,
                          backgroundColor: Colors.white,
                          errorCorrectionLevel: QrErrorCorrectLevel.M,
                          eyeStyle: const QrEyeStyle(
                            eyeShape: QrEyeShape.square,
                            color: AppColors.bgCanvas,
                          ),
                          dataModuleStyle: const QrDataModuleStyle(
                            dataModuleShape: QrDataModuleShape.square,
                            color: AppColors.bgCanvas,
                          ),
                          errorStateBuilder:
                              (context, error) => Center(
                                child: Text(
                                  'Could not draw QR code',
                                  style: TextStyle(
                                    color: Colors.black54,
                                    fontSize: 12.sp,
                                  ),
                                ),
                              ),
                        ),
              ),
            ),
            if (caption != null) ...[
              SizedBox(height: 12.h),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Iconsax.copy, size: 14.sp, color: AppColors.primary),
                  SizedBox(width: 6.w),
                  Text(
                    caption!,
                    style: TextStyle(
                      color: AppColors.primary,
                      fontSize: 12.sp,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
              SizedBox(height: 2.h),
            ],
          ],
        ),
      ),
    );
  }
}

/// Placeholder content for a [SabiQrCard] (loading, error, empty).
class SabiQrPlaceholder extends StatelessWidget {
  const SabiQrPlaceholder({
    super.key,
    required this.message,
    this.icon = Iconsax.scan_barcode,
    this.loading = false,
    this.action,
  });

  final String message;
  final IconData icon;
  final bool loading;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (loading)
            SizedBox(
              width: 28.w,
              height: 28.w,
              child: const CircularProgressIndicator(
                strokeWidth: 2.4,
                color: AppColors.primary,
              ),
            )
          else
            Icon(icon, size: 40.sp, color: Colors.black26),
          SizedBox(height: 14.h),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: 16.w),
            child: Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.black54, fontSize: 13.sp),
            ),
          ),
          if (action != null) ...[SizedBox(height: 8.h), action!],
        ],
      ),
    );
  }
}
