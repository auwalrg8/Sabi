import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/l10n/app_localizations.dart';

/// Shared page frame for the Sako screens: top bar, test-mode banner, body.
class SakoPage extends StatelessWidget {
  const SakoPage({super.key, required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    return Scaffold(
      backgroundColor: AppColors.bgCanvas,
      body: SafeArea(
        child: Column(
          children: [
            SabiTopBar(
              title: title,
              onBack: () => Navigator.of(context).maybePop(),
            ),
            Expanded(
              child: ListView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: EdgeInsets.fromLTRB(20.w, 8.h, 20.w, 32.h),
                children: [
                  Text(
                    l.sakoBetaBanner,
                    key: const Key('sako-beta-banner'),
                    style: TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 13.sp,
                    ),
                  ),
                  SizedBox(height: 16.h),
                  ...children,
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The plain-token warning: always visible on Send, summarised on Receive.
/// White text on a card; the only red is the small icon.
class SakoWarningCard extends StatelessWidget {
  const SakoWarningCard({super.key, this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final lines =
        compact
            ? [l.sakoReceiveWarn]
            : [
              l.sakoWarnPlain,
              l.sakoWarnCarrier,
              l.sakoWarnNoUndo,
              l.sakoWarnMint,
            ];
    return SabiCard(
      key: const Key('sako-warning'),
      padding: EdgeInsets.all(16.w),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Iconsax.warning_2,
                color: AppColors.statusDanger,
                size: 20.w,
              ),
              SizedBox(width: 10.w),
              Expanded(
                child: Text(
                  l.sakoWarnTitle,
                  style: TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 15.sp,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          SizedBox(height: 10.h),
          for (final line in lines)
            Padding(
              padding: EdgeInsets.only(bottom: 6.h),
              child: Text(
                line,
                style: TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 13.sp,
                  height: 1.35,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Amount in sats with the orange accent (the one place orange is used).
class SakoSats extends StatelessWidget {
  const SakoSats(this.sats, {super.key, this.size = 28});

  final int sats;
  final double size;

  @override
  Widget build(BuildContext context) => Text.rich(
    TextSpan(
      children: [
        TextSpan(
          text: _group(sats),
          style: TextStyle(
            color: AppColors.accentOrange,
            fontSize: size.sp,
            fontWeight: FontWeight.w700,
          ),
        ),
        TextSpan(
          text: ' sats',
          style: TextStyle(color: AppColors.textSecondary, fontSize: 13.sp),
        ),
      ],
    ),
  );

  static String _group(int v) => v.toString().replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (_) => ',',
  );
}
