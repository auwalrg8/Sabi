import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/l10n/app_localizations.dart';
import 'package:sabi_wallet/services/breez_spark_service.dart';

import '../providers/balance_provider.dart';
import '../screens/recover_funds_screen.dart';

/// Home-screen notices driven by the wallet health the SDK reports:
/// - the latest sync failed, so the balance may be out of date (SDK 0.28);
/// - funds left the balance and can be recovered on-chain (SDK 0.27).
/// Shows nothing while the wallet is healthy.
class WalletHealthBanner extends ConsumerWidget {
  const WalletHealthBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(walletSyncStatusProvider).valueOrNull;
    if (status == null ||
        (!status.hasSyncError && !status.hasRecoverableFunds)) {
      return const SizedBox.shrink();
    }
    return Column(
      children: [
        if (status.hasSyncError) ...[
          SizedBox(height: 8.h),
          _SyncErrorBanner(status: status),
        ],
        if (status.hasRecoverableFunds) ...[
          SizedBox(height: 8.h),
          _RecoverableFundsBanner(sats: status.recoverableFundsSats),
        ],
      ],
    );
  }
}

class _SyncErrorBanner extends StatelessWidget {
  final WalletSyncStatus status;

  const _SyncErrorBanner({required this.status});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final syncedAt = status.lastSyncedAt;
    final lastUpdated =
        syncedAt == null
            ? null
            : l10n.walletLastUpdated(
              MaterialLocalizations.of(
                context,
              ).formatTimeOfDay(TimeOfDay.fromDateTime(syncedAt)),
            );

    return _BannerShell(
      color: AppColors.accentYellow,
      icon: status.isOffline ? Icons.cloud_off_rounded : Icons.sync_problem,
      title: status.isOffline ? l10n.walletOfflineTitle : l10n.walletSyncErrorTitle,
      body: [
        l10n.walletBalanceMayBeStale,
        if (lastUpdated != null) lastUpdated,
      ].join('\n'),
    );
  }
}

class _RecoverableFundsBanner extends StatelessWidget {
  final int sats;

  const _RecoverableFundsBanner({required this.sats});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return _BannerShell(
      color: AppColors.primary,
      icon: Icons.savings_outlined,
      title: l10n.recoverableFundsTitle,
      body: l10n.recoverableFundsBody(sats.toString()),
      action: TextButton(
        onPressed:
            () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const RecoverFundsScreen()),
            ),
        child: Text(
          l10n.recoverFundsAction,
          style: TextStyle(
            color: AppColors.primary,
            fontWeight: FontWeight.w700,
            fontSize: 13.sp,
          ),
        ),
      ),
    );
  }
}

class _BannerShell extends StatelessWidget {
  final Color color;
  final IconData icon;
  final String title;
  final String body;
  final Widget? action;

  const _BannerShell({
    required this.color,
    required this.icon,
    required this.title,
    required this.body,
    this.action,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: EdgeInsets.symmetric(horizontal: 14.w, vertical: 12.h),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12.r),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 22.sp),
          SizedBox(width: 10.w),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 13.sp,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                SizedBox(height: 2.h),
                Text(
                  body,
                  style: TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 12.sp,
                  ),
                ),
              ],
            ),
          ),
          if (action != null) action!,
        ],
      ),
    );
  }
}
