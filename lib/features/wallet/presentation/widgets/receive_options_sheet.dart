import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/features/cashu/presentation/screens/ecash_beta_screen.dart';
import 'package:sabi_wallet/features/crosschain/presentation/screens/receive_usdt_screen.dart';
import 'package:sabi_wallet/features/wallet/presentation/providers/wallet_rails_provider.dart';
import 'package:sabi_wallet/features/wallet/presentation/screens/receive_screen.dart';
import 'package:sabi_wallet/l10n/app_localizations.dart';

/// The ways to receive, in the order the Receive sheet lists them.
enum ReceiveOption { lightning, onchain, usdt, ecash, lightningAddress }

/// "How do you want to receive?" sheet opened by Receive on Home. Each
/// option opens the matching receive view; Cashu ecash is listed but
/// disabled while ecash is not available.
Future<void> showReceiveOptionsSheet(BuildContext context) {
  return showSabiBottomSheet<void>(
    context: context,
    builder:
        (sheetContext) => ReceiveOptionsSheet(
          onSelected: (option) {
            Navigator.of(sheetContext).pop();
            final screen = switch (option) {
              ReceiveOption.lightning => const ReceiveScreen(),
              ReceiveOption.onchain => const ReceiveScreen(
                initialEntry: ReceiveEntry.bitcoin,
              ),
              ReceiveOption.usdt => const ReceiveUsdtScreen(),
              ReceiveOption.lightningAddress => const ReceiveScreen(
                initialEntry: ReceiveEntry.lightningAddress,
              ),
              ReceiveOption.ecash => const EcashBetaScreen(),
            };
            Navigator.of(
              context,
            ).push(MaterialPageRoute(builder: (_) => screen));
          },
        ),
  );
}

/// Content of the Receive sheet (separate so it can be tested on its own).
class ReceiveOptionsSheet extends ConsumerWidget {
  const ReceiveOptionsSheet({super.key, required this.onSelected});

  final ValueChanged<ReceiveOption> onSelected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ecash = ref.watch(ecashAvailableProvider);
    final l10n = AppLocalizations.of(context)!;
    final options = [
      (
        ReceiveOption.lightning,
        Iconsax.flash_1,
        'Lightning',
        'Instant. Request an exact amount',
        true,
      ),
      (
        ReceiveOption.onchain,
        Icons.currency_bitcoin_rounded,
        'On-chain Bitcoin',
        'Your Bitcoin address for larger deposits',
        true,
      ),
      (
        ReceiveOption.usdt,
        Iconsax.dollar_circle,
        l10n.receiveUsdtOptionTitle,
        l10n.receiveUsdtOptionSubtitle,
        true,
      ),
      (
        ReceiveOption.ecash,
        Iconsax.coin_1,
        'Cashu Ecash',
        'Receive an ecash token · Beta',
        ecash,
      ),
      (
        ReceiveOption.lightningAddress,
        Iconsax.sms,
        'Your Lightning Address',
        'One reusable address for any amount',
        true,
      ),
    ];

    return Column(
      key: const ValueKey('receive_options_sheet'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Receive', style: AppText.h2),
        SizedBox(height: 4.h),
        Text('How do you want to get paid?', style: AppText.body),
        SizedBox(height: 16.h),
        // Ecash is left out when the user hid it in Settings.
        for (final (option, icon, title, subtitle, enabled) in options)
          if (enabled)
            Padding(
              padding: EdgeInsets.only(bottom: 8.h),
              child: _OptionRow(
                key: ValueKey('receive_option_${option.name}'),
                icon: icon,
                // Orange only for the Bitcoin / Lightning icons.
                iconColor:
                    option == ReceiveOption.lightning ||
                            option == ReceiveOption.onchain
                        ? AppColors.accentOrange
                        : AppColors.textPrimary,
                title: title,
                subtitle: subtitle,
                onTap: enabled ? () => onSelected(option) : null,
              ),
            ),
      ],
    );
  }
}

class _OptionRow extends StatelessWidget {
  const _OptionRow({
    super.key,
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return Opacity(
      opacity: enabled ? 1 : 0.5,
      child: SabiCard(
        color: AppColors.surfaceElevated,
        radius: AppRadius.nested,
        padding: EdgeInsets.symmetric(horizontal: 14.w, vertical: 14.h),
        onTap:
            enabled
                ? () {
                  HapticFeedback.selectionClick();
                  onTap!();
                }
                : null,
        child: Row(
          children: [
            Container(
              width: 40.w,
              height: 40.w,
              decoration: const BoxDecoration(
                color: AppColors.surfaceCard,
                shape: BoxShape.circle,
              ),
              child: Icon(icon, color: iconColor, size: 20.sp),
            ),
            SizedBox(width: 12.w),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: AppText.title),
                  SizedBox(height: 2.h),
                  Text(subtitle, style: AppText.caption),
                ],
              ),
            ),
            if (enabled)
              Icon(
                Iconsax.arrow_right_3,
                size: 16.sp,
                color: AppColors.textSecondary,
              ),
          ],
        ),
      ),
    );
  }
}
