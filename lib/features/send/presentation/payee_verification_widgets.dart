import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/features/send/data/verified_payee_store.dart';
import 'package:sabi_wallet/features/send/services/branta_verification_service.dart';
import 'package:url_launcher/url_launcher.dart';

/// Payee logo: the Branta-hosted image, or the name's initial when there is
/// no logo or it fails to load.
class PayeeLogo extends StatelessWidget {
  const PayeeLogo({
    super.key,
    required this.name,
    this.url,
    this.size,
    this.square = false,
  });

  final String name;
  final String? url;
  final double? size;

  /// A rounded square instead of a circle.
  final bool square;

  @override
  Widget build(BuildContext context) {
    final s = size ?? 40.w;
    final radius = BorderRadius.circular(s * 0.28);
    final Widget placeholder =
        square
            ? Container(
              width: s,
              height: s,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: AppColors.surfaceElevated,
                borderRadius: radius,
              ),
              child: Text(
                name.trim().isEmpty ? '?' : name.trim()[0].toUpperCase(),
                style: TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: s * 0.42,
                  fontWeight: FontWeight.w700,
                ),
              ),
            )
            : SabiInitialAvatar(name: name, size: s);
    final src = url;
    if (src == null || src.isEmpty) return placeholder;
    final image = Image.network(
      src,
      width: s,
      height: s,
      fit: BoxFit.cover,
      errorBuilder: (_, __, ___) => placeholder,
      loadingBuilder:
          (_, child, progress) => progress == null ? child : placeholder,
    );
    if (square) return ClipRRect(borderRadius: radius, child: image);
    return ClipOval(child: image);
  }
}

/// Grey placeholder row while the payee check runs.
class PayeeCheckSkeleton extends StatelessWidget {
  const PayeeCheckSkeleton({super.key, this.radius});

  final double? radius;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      key: const ValueKey('payee_check_loading'),
      label: 'Checking who you are paying',
      child: SabiCard(
        radius: radius,
        padding: EdgeInsets.all(16.w),
        child: Row(
          children: [
            SabiSkeleton.circle(size: 40.w),
            SizedBox(width: 12.w),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SabiSkeleton(width: 140.w, height: 14.h),
                  SizedBox(height: 8.h),
                  SabiSkeleton(width: 96.w, height: 10.h),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Green card for a Branta match: logo, name, "Verified by Branta" and a
/// "View details" link. Branta does not verify the amount; the confirm
/// screen shows Sabi's own amount next to this card.
class PayeeVerifiedCard extends StatelessWidget {
  const PayeeVerifiedCard({
    super.key,
    required this.verification,
    this.onViewDetails,
  });

  final PayeeVerification verification;

  /// Defaults to opening [PayeeVerification.verifyUrl] in the browser.
  final VoidCallback? onViewDetails;

  @override
  Widget build(BuildContext context) {
    final name = verification.name ?? 'Verified payee';
    final parent = verification.parentName;
    final url = verification.verifyUrl;
    final viewDetails =
        onViewDetails ??
        (url == null
            ? null
            : () => launchUrl(
              Uri.parse(url),
              mode: LaunchMode.externalApplication,
            ));
    return SabiCard(
      key: const ValueKey('payee_verified_card'),
      color: AppColors.statusSuccess.withValues(alpha: 0.08),
      borderColor: AppColors.statusSuccess.withValues(alpha: 0.35),
      padding: EdgeInsets.all(16.w),
      child: Row(
        children: [
          PayeeLogo(
            name: name,
            url: verification.logoFor(Theme.of(context).brightness),
          ),
          SizedBox(width: 12.w),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.title,
                ),
                SizedBox(height: 4.h),
                Row(
                  children: [
                    Icon(
                      Iconsax.verify5,
                      size: 14.sp,
                      color: AppColors.statusSuccess,
                    ),
                    SizedBox(width: 4.w),
                    Flexible(
                      child: Text(
                        'Verified by Branta',
                        style: AppText.caption.copyWith(
                          color: AppColors.statusSuccess,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                if (parent != null) ...[
                  SizedBox(height: 6.h),
                  Container(
                    padding: EdgeInsets.symmetric(
                      horizontal: 8.w,
                      vertical: 3.h,
                    ),
                    decoration: ShapeDecoration(
                      color: AppColors.surfaceElevated,
                      shape: const StadiumBorder(),
                    ),
                    child: Text(
                      'via $parent',
                      style: AppText.caption.copyWith(
                        color: AppColors.textSecondary,
                        fontSize: 11.sp,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (viewDetails != null)
            TextButton(
              onPressed: viewDetails,
              style: TextButton.styleFrom(
                foregroundColor: AppColors.textPrimary,
                padding: EdgeInsets.symmetric(horizontal: 8.w),
              ),
              child: Text(
                'View details',
                style: TextStyle(fontSize: 13.sp, fontWeight: FontWeight.w600),
              ),
            ),
        ],
      ),
    );
  }
}

/// Small grey note when Branta could not answer. Never blocks the send.
class PayeeIncompleteNote extends StatelessWidget {
  const PayeeIncompleteNote({super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      key: const ValueKey('payee_incomplete_note'),
      padding: EdgeInsets.symmetric(horizontal: 4.w),
      child: Row(
        children: [
          Icon(Iconsax.info_circle, size: 14.sp, color: AppColors.textMuted),
          SizedBox(width: 6.w),
          Expanded(
            child: Text(
              "Couldn't verify this payee right now",
              style: AppText.caption.copyWith(color: AppColors.textSecondary),
            ),
          ),
        ],
      ),
    );
  }
}

void _openVerifyUrl(String? url) {
  if (url == null) return;
  launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
}

/// Payee card on the To step, under the recipient field: name in white with
/// a small green check, "Verified by Branta" in grey underlined below it
/// (opens the verify URL), and the logo in a rounded square on the right.
class PayeeToCard extends StatelessWidget {
  const PayeeToCard({super.key, required this.verification});

  final PayeeVerification verification;

  @override
  Widget build(BuildContext context) {
    final name = verification.name ?? 'Verified payee';
    final url = verification.verifyUrl;
    return Container(
      key: const ValueKey('payee_to_card'),
      padding: EdgeInsets.all(16.w),
      decoration: BoxDecoration(
        color: AppColors.surfaceCard,
        borderRadius: BorderRadius.circular(AppRadius.nested),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.title.copyWith(
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                    SizedBox(width: 6.w),
                    Icon(
                      Iconsax.verify5,
                      size: 16.sp,
                      color: AppColors.statusSuccess,
                    ),
                  ],
                ),
                SizedBox(height: 4.h),
                GestureDetector(
                  key: const ValueKey('payee_to_card_verified_link'),
                  onTap: url == null ? null : () => _openVerifyUrl(url),
                  child: Text(
                    'Verified by Branta',
                    style: AppText.caption.copyWith(
                      color: AppColors.textSecondary,
                      decoration: TextDecoration.underline,
                      decorationColor: AppColors.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ),
          SizedBox(width: 12.w),
          PayeeLogo(
            name: name,
            url: verification.logoFor(Theme.of(context).brightness),
            size: 44.w,
            square: true,
          ),
        ],
      ),
    );
  }
}

/// One-line payee for the Amount step: logo, name, a green check and a
/// small "Verified by Branta".
class PayeeCompactLine extends StatelessWidget {
  const PayeeCompactLine({super.key, required this.verification});

  final PayeeVerification verification;

  @override
  Widget build(BuildContext context) {
    final name = verification.name ?? 'Verified payee';
    return Row(
      key: const ValueKey('payee_amount_line'),
      mainAxisSize: MainAxisSize.min,
      children: [
        PayeeLogo(
          name: name,
          url: verification.logoFor(Theme.of(context).brightness),
          size: 22.w,
          square: true,
        ),
        SizedBox(width: 8.w),
        Flexible(
          child: Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppText.label.copyWith(
              color: AppColors.textPrimary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        SizedBox(width: 4.w),
        Icon(Iconsax.verify5, size: 14.sp, color: AppColors.statusSuccess),
        SizedBox(width: 6.w),
        Text(
          'Verified by Branta',
          style: AppText.caption.copyWith(color: AppColors.textSecondary),
        ),
      ],
    );
  }
}

/// What the To step shows under the recipient field.
class PayeeToStepSlot extends StatelessWidget {
  const PayeeToStepSlot({
    super.key,
    required this.loading,
    required this.verification,
  });

  final bool loading;
  final PayeeVerification? verification;

  @override
  Widget build(BuildContext context) {
    if (loading) return const PayeeCheckSkeleton(radius: AppRadius.nested);
    final v = verification;
    if (v == null) return const SizedBox.shrink();
    return switch (v.status) {
      PayeeStatus.match => PayeeToCard(verification: v),
      PayeeStatus.incomplete => const PayeeIncompleteNote(),
      PayeeStatus.unknown || PayeeStatus.tampered => const SizedBox.shrink(),
    };
  }
}

/// What the confirm screen shows for a payee check. Unknown and tampered
/// show nothing here (tampered is a bottom sheet).
class PayeeVerificationSlot extends StatelessWidget {
  const PayeeVerificationSlot({
    super.key,
    required this.loading,
    required this.verification,
  });

  final bool loading;
  final PayeeVerification? verification;

  @override
  Widget build(BuildContext context) {
    if (loading) return const PayeeCheckSkeleton();
    final v = verification;
    if (v == null) return const SizedBox.shrink();
    return switch (v.status) {
      PayeeStatus.match => PayeeVerifiedCard(verification: v),
      PayeeStatus.incomplete => const PayeeIncompleteNote(),
      PayeeStatus.unknown || PayeeStatus.tampered => const SizedBox.shrink(),
    };
  }
}

/// Red warning for a tampered destination. Returns true only when the user
/// chose "Send anyway" and confirmed it a second time.
Future<bool> showPayeeTamperedSheet(BuildContext context) async {
  final sendAnyway = await showSabiBottomSheet<bool>(
    context: context,
    isDismissible: false,
    enableDrag: false,
    builder:
        (sheetContext) => _TamperedSheetBody(
          title: 'This destination was changed',
          message: 'Do not send unless you trust it.',
          primaryLabel: 'Cancel',
          secondaryLabel: 'Send anyway',
          secondaryKey: const ValueKey('payee_tampered_send_anyway'),
          onPrimary: () => Navigator.pop(sheetContext, false),
          onSecondary: () => Navigator.pop(sheetContext, true),
        ),
  );
  if (sendAnyway != true || !context.mounted) return false;

  final confirmed = await showSabiBottomSheet<bool>(
    context: context,
    isDismissible: false,
    enableDrag: false,
    builder:
        (sheetContext) => _TamperedSheetBody(
          title: 'Send anyway?',
          message:
              'Branta found that this destination does not match what the '
              'payee published. A payment cannot be reversed.',
          primaryLabel: 'Go back',
          secondaryLabel: 'Yes, send anyway',
          secondaryKey: const ValueKey('payee_tampered_confirm'),
          onPrimary: () => Navigator.pop(sheetContext, false),
          onSecondary: () => Navigator.pop(sheetContext, true),
        ),
  );
  return confirmed == true;
}

class _TamperedSheetBody extends StatelessWidget {
  const _TamperedSheetBody({
    required this.title,
    required this.message,
    required this.primaryLabel,
    required this.secondaryLabel,
    required this.secondaryKey,
    required this.onPrimary,
    required this.onSecondary,
  });

  final String title;
  final String message;
  final String primaryLabel;
  final String secondaryLabel;
  final Key secondaryKey;
  final VoidCallback onPrimary;
  final VoidCallback onSecondary;

  @override
  Widget build(BuildContext context) {
    return Column(
      key: const ValueKey('payee_tampered_sheet'),
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(height: 12.h),
        SabiToneIcon(icon: Iconsax.danger, tone: SabiTone.red, size: 56.w),
        SizedBox(height: 16.h),
        Text(
          title,
          textAlign: TextAlign.center,
          style: AppText.h2.copyWith(color: AppColors.accentRed),
        ),
        SizedBox(height: 8.h),
        Text(message, textAlign: TextAlign.center, style: AppText.body),
        SizedBox(height: 24.h),
        SabiPrimaryButton(label: primaryLabel, onPressed: onPrimary),
        SizedBox(height: 4.h),
        TextButton(
          key: secondaryKey,
          onPressed: onSecondary,
          style: TextButton.styleFrom(foregroundColor: AppColors.accentRed),
          child: Text(
            secondaryLabel,
            style: TextStyle(fontSize: 14.sp, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }
}

/// "What is this?" for the Verify who you're paying setting.
Future<void> showPayeeVerificationInfoSheet(BuildContext context) {
  return showSabiBottomSheet<void>(
    context: context,
    builder:
        (sheetContext) => Column(
          key: const ValueKey('payee_verification_info'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(height: 8.h),
            Text("Verify who you're paying", style: AppText.h2),
            SizedBox(height: 12.h),
            Text(
              'When you scan or paste a Bitcoin address or Lightning '
              'invoice, Sabi asks Branta whether a registered business '
              'published it, and shows their name and logo if it did.',
              style: AppText.body,
            ),
            SizedBox(height: 12.h),
            _InfoLine(
              icon: Iconsax.global,
              text: 'Branta is a third-party service, not part of Sabi.',
            ),
            _InfoLine(
              icon: Iconsax.eye,
              text:
                  'Each check shares your IP address and a lookup key made '
                  'from the destination with Branta.',
            ),
            _InfoLine(
              icon: Iconsax.tick_circle,
              text:
                  'Nothing is blocked if Branta is unavailable. You can '
                  'still send.',
            ),
            SizedBox(height: 16.h),
            SabiPrimaryButton(
              label: 'Got it',
              onPressed: () => Navigator.pop(sheetContext),
            ),
          ],
        ),
  );
}

class _InfoLine extends StatelessWidget {
  const _InfoLine({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: 10.h),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16.sp, color: AppColors.textSecondary),
          SizedBox(width: 10.w),
          Expanded(
            child: Text(
              text,
              style: AppText.label.copyWith(color: AppColors.textSecondary),
            ),
          ),
        ],
      ),
    );
  }
}

/// One-time suggestion on the first Send.
class PayeeVerificationSuggestion extends StatelessWidget {
  const PayeeVerificationSuggestion({
    super.key,
    required this.onTurnOn,
    required this.onNotNow,
  });

  final VoidCallback onTurnOn;
  final VoidCallback onNotNow;

  @override
  Widget build(BuildContext context) {
    return SabiCard(
      key: const ValueKey('payee_verification_suggestion'),
      padding: EdgeInsets.all(16.w),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const SabiToneIcon(icon: Iconsax.verify, tone: SabiTone.green),
              SizedBox(width: 12.w),
              Expanded(
                child: Text("Verify who you're paying?", style: AppText.title),
              ),
            ],
          ),
          SizedBox(height: 8.h),
          Text(
            'Sabi can check addresses and invoices with Branta and show the '
            'business behind them. It uses a third-party service.',
            style: AppText.caption.copyWith(color: AppColors.textSecondary),
          ),
          SizedBox(height: 4.h),
          GestureDetector(
            onTap: () => showPayeeVerificationInfoSheet(context),
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: 4.h),
              child: Text(
                'What is this?',
                style: AppText.caption.copyWith(
                  color: AppColors.textPrimary,
                  fontWeight: FontWeight.w600,
                  decoration: TextDecoration.underline,
                ),
              ),
            ),
          ),
          SizedBox(height: 12.h),
          Row(
            children: [
              Expanded(
                child: SabiPrimaryButton(label: 'Turn on', onPressed: onTurnOn),
              ),
              SizedBox(width: 8.w),
              Expanded(
                child: SabiSecondaryButton(
                  label: 'Not now',
                  onPressed: onNotNow,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A saved verified payee's logo with a small green check, for Activity.
class VerifiedPayeeAvatar extends StatelessWidget {
  const VerifiedPayeeAvatar({super.key, required this.payee, this.size});

  final VerifiedPayee payee;
  final double? size;

  @override
  Widget build(BuildContext context) {
    final s = size ?? 40.w;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final url =
        dark
            ? (payee.logoUrl ?? payee.logoLightUrl)
            : (payee.logoLightUrl ?? payee.logoUrl);
    return SizedBox(
      width: s,
      height: s,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          PayeeLogo(name: payee.name, url: url, size: s),
          Positioned(
            right: -2,
            bottom: -2,
            child: Container(
              decoration: const BoxDecoration(
                color: AppColors.bgCanvas,
                shape: BoxShape.circle,
              ),
              padding: const EdgeInsets.all(1.5),
              child: Icon(
                Iconsax.verify5,
                size: s * 0.36,
                color: AppColors.statusSuccess,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// "Paid to" block on the transaction detail for a verified payee.
class VerifiedPayeeDetail extends StatelessWidget {
  const VerifiedPayeeDetail({super.key, required this.payee});

  final VerifiedPayee payee;

  @override
  Widget build(BuildContext context) {
    return SabiCard(
      key: const ValueKey('verified_payee_detail'),
      padding: EdgeInsets.all(16.w),
      child: Row(
        children: [
          VerifiedPayeeAvatar(payee: payee),
          SizedBox(width: 12.w),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Paid to', style: AppText.caption),
                SizedBox(height: 2.h),
                Text(
                  payee.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.title,
                ),
                SizedBox(height: 2.h),
                Text(
                  'Verified by Branta when you sent',
                  style: AppText.caption.copyWith(
                    color: AppColors.statusSuccess,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
