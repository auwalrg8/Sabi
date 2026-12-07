import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi_payment.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi_surfaces.dart';

/// Sabi logo: orange bitcoin tile with the "Sabi" wordmark beside or below.
class SabiBrandMark extends StatelessWidget {
  const SabiBrandMark({super.key, this.size, this.vertical = false});

  /// Height of the bitcoin tile.
  final double? size;
  final bool vertical;

  @override
  Widget build(BuildContext context) {
    final s = size ?? 56.w;
    final tile = Container(
      width: s,
      height: s,
      decoration: BoxDecoration(
        color: AppColors.primary,
        borderRadius: BorderRadius.circular(s * 0.3),
        boxShadow: [
          BoxShadow(
            color: AppColors.primary.withValues(alpha: 0.35),
            blurRadius: s * 0.6,
          ),
        ],
      ),
      child: Icon(
        Icons.currency_bitcoin_rounded,
        color: AppColors.onPrimary,
        size: s * 0.62,
      ),
    );
    final word = Text('Sabi', style: AppText.display(s * 0.62));
    return Semantics(
      label: 'Sabi',
      excludeSemantics: true,
      child:
          vertical
              ? Column(
                mainAxisSize: MainAxisSize.min,
                children: [tile, SizedBox(height: s * 0.3), word],
              )
              : Row(
                mainAxisSize: MainAxisSize.min,
                children: [tile, SizedBox(width: s * 0.25), word],
              ),
    );
  }
}

/// Flow screen for onboarding and backup: top bar, scrolling body and a
/// pinned bottom area for the main button.
class OnboardingScaffold extends StatelessWidget {
  const OnboardingScaffold({
    super.key,
    required this.title,
    required this.children,
    this.bottom,
    this.onBack,
  });

  final String title;
  final List<Widget> children;
  final Widget? bottom;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            SabiTopBar(title: title, onBack: onBack),
            Expanded(
              child: ListView(
                padding: EdgeInsets.fromLTRB(20.w, 12.h, 20.w, 24.h),
                children: children,
              ),
            ),
            if (bottom != null)
              Container(
                padding: EdgeInsets.fromLTRB(20.w, 12.h, 20.w, 16.h),
                decoration: const BoxDecoration(
                  color: AppColors.background,
                  border: Border(top: BorderSide(color: AppColors.line)),
                ),
                child: bottom,
              ),
          ],
        ),
      ),
    );
  }
}

/// Heading block at the top of an onboarding screen.
class OnboardingIntro extends StatelessWidget {
  const OnboardingIntro({
    super.key,
    required this.icon,
    required this.title,
    required this.body,
    this.tone = SabiTone.orange,
  });

  final IconData icon;
  final String title;
  final String body;
  final SabiTone tone;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SabiToneIcon(icon: icon, tone: tone, size: 52.w),
        SizedBox(height: 16.h),
        Text(title, style: AppText.h1),
        SizedBox(height: 8.h),
        Text(body, style: AppText.body),
      ],
    );
  }
}

/// Tappable row with a checkbox, for "I understand" acknowledgements.
class OnboardingCheckTile extends StatelessWidget {
  const OnboardingCheckTile({
    super.key,
    required this.text,
    required this.checked,
    required this.onChanged,
  });

  final String text;
  final bool checked;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: 10.h),
      child: Semantics(
        checked: checked,
        child: SabiCard(
          padding: EdgeInsets.all(14.w),
          borderColor:
              checked
                  ? AppColors.primary.withValues(alpha: 0.5)
                  : AppColors.line,
          onTap: () {
            HapticFeedback.selectionClick();
            onChanged(!checked);
          },
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                width: 22.w,
                height: 22.w,
                decoration: BoxDecoration(
                  color: checked ? AppColors.primary : Colors.transparent,
                  borderRadius: BorderRadius.circular(7.r),
                  border: Border.all(
                    color: checked ? AppColors.primary : AppColors.lineStrong,
                    width: 1.5,
                  ),
                ),
                child:
                    checked
                        ? Icon(
                          Icons.check_rounded,
                          size: 16.sp,
                          color: AppColors.onPrimary,
                        )
                        : null,
              ),
              SizedBox(width: 12.w),
              Expanded(
                child: Text(
                  text,
                  style: AppText.body.copyWith(color: AppColors.textPrimary),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Bulleted list of short tips inside a card.
class OnboardingTips extends StatelessWidget {
  const OnboardingTips({super.key, required this.title, required this.tips});

  final String title;
  final List<String> tips;

  @override
  Widget build(BuildContext context) {
    return SabiCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: AppText.title),
          SizedBox(height: 12.h),
          for (final tip in tips)
            Padding(
              padding: EdgeInsets.only(bottom: 10.h),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: EdgeInsets.only(top: 2.h),
                    child: Icon(
                      Iconsax.tick_circle,
                      size: 16.sp,
                      color: AppColors.accentGreen,
                    ),
                  ),
                  SizedBox(width: 10.w),
                  Expanded(child: Text(tip, style: AppText.body)),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Recovery words in two numbered columns, read top to bottom then across
/// (1-6 left, 7-12 right), the way they are written on paper.
class SeedWordGrid extends StatelessWidget {
  const SeedWordGrid({super.key, required this.words});

  final List<String> words;

  @override
  Widget build(BuildContext context) {
    final half = (words.length / 2).ceil();
    Widget column(int from, int to) => Expanded(
      child: Column(
        children: [
          for (var i = from; i < to; i++)
            Padding(
              padding: EdgeInsets.only(bottom: 8.h),
              child: _SeedWord(index: i + 1, word: words[i]),
            ),
        ],
      ),
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        column(0, half),
        SizedBox(width: 8.w),
        column(half, words.length),
      ],
    );
  }
}

class _SeedWord extends StatelessWidget {
  const _SeedWord({required this.index, required this.word});

  final int index;
  final String word;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 42.h,
      padding: EdgeInsets.symmetric(horizontal: 12.w),
      decoration: BoxDecoration(
        color: AppColors.surfaceSoft,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        border: Border.all(color: AppColors.line),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 22.w,
            child: Text(
              '$index',
              style: AppText.caption.copyWith(color: AppColors.textMuted),
            ),
          ),
          Expanded(
            child: Text(
              word,
              overflow: TextOverflow.ellipsis,
              style: AppText.title.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}
