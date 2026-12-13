import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/features/profile/presentation/providers/settings_provider.dart';
import 'package:sabi_wallet/services/breez_spark_service.dart';

/// Turns Stable Balance (USDB) on or off: saves the setting and applies it
/// to the wallet. If the wallet refuses, the setting is put back so the
/// switch never shows a state the wallet is not in. Returns true on success.
Future<bool> applyStableBalance(WidgetRef ref, bool value) async {
  final notifier = ref.read(settingsNotifierProvider.notifier);
  await notifier.toggleStableBalance(value);
  try {
    await BreezSparkService.setStableBalanceActive(value);
    return true;
  } catch (e) {
    LoggerService.warn('Failed to notify Breez SDK about stable balance: $e');
    await notifier.toggleStableBalance(!value);
    await BreezSparkService.setStableBalanceActive(!value).catchError((_) {});
    return false;
  }
}

const _stableBalanceFailed =
    'Couldn\'t update Stable Balance. Check your connection and try again.';

/// Explains Stable Balance in a bottom sheet with a Turn on / Turn off
/// button, and applies the choice.
Future<void> showStableBalanceSheet(BuildContext context, WidgetRef ref) async {
  final enabled = ref.read(settingsNotifierProvider).stableBalanceEnabled;
  final change = await showSabiBottomSheet<bool>(
    context: context,
    scrollable: true,
    builder:
        (ctx) => Column(
          key: const ValueKey('stable_balance_sheet'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text('Stable Balance', style: AppText.h2)),
                SabiBadge(
                  label: enabled ? 'On' : 'Off',
                  tone: enabled ? SabiTone.green : SabiTone.neutral,
                ),
              ],
            ),
            SizedBox(height: 10.h),
            Text(
              'Bitcoin you receive is converted to USDB, a dollar '
              'stablecoin, so its value doesn\'t move with the Bitcoin '
              'price. Your balance shows in USDB.',
              style: AppText.body,
            ),
            SizedBox(height: 14.h),
            SabiCard(
              color: AppColors.surfaceElevated,
              radius: AppRadius.nested,
              padding: EdgeInsets.all(14.w),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Iconsax.info_circle,
                    size: 18.sp,
                    color: AppColors.textSecondary,
                  ),
                  SizedBox(width: 10.w),
                  Expanded(
                    child: Text(
                      'You can turn it off at any time. Money already '
                      'converted stays in USDB until you spend it.',
                      style: AppText.caption,
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(height: 22.h),
            enabled
                ? SabiSecondaryButton(
                  key: const ValueKey('stable_balance_toggle'),
                  label: 'Turn off',
                  onPressed: () => Navigator.pop(ctx, true),
                )
                : SabiPrimaryButton(
                  key: const ValueKey('stable_balance_toggle'),
                  label: 'Turn on',
                  onPressed: () => Navigator.pop(ctx, true),
                ),
          ],
        ),
  );
  if (change != true) return;
  final ok = await applyStableBalance(ref, !enabled);
  if (!ok && context.mounted) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text(_stableBalanceFailed)));
  }
}
