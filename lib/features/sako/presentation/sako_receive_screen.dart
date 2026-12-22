import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/features/sako/application/sako_receive_controller.dart';
import 'package:sabi_wallet/features/sako/domain/sako_pending_claims.dart';
import 'package:sabi_wallet/features/sako/domain/sako_seen_tokens.dart';
import 'package:sako/sako.dart';
import 'package:sabi_wallet/features/sako/presentation/sako_providers.dart';
import 'package:sabi_wallet/features/sako/presentation/sako_widgets.dart';
import 'package:sabi_wallet/l10n/app_localizations.dart';

/// Receive by SMS (SABI_SAKO_BETA builds only): paste, see progress, then
/// claim with a tap or keep it for later. Links and shares land here too
/// through the same controller. Never shows token or frame text.
class SakoReceiveScreen extends ConsumerStatefulWidget {
  const SakoReceiveScreen({super.key});

  @override
  ConsumerState<SakoReceiveScreen> createState() => _SakoReceiveScreenState();
}

class _SakoReceiveScreenState extends ConsumerState<SakoReceiveScreen> {
  @override
  void initState() {
    super.initState();
    Future.microtask(
      () => ref.read(sakoReceiveControllerProvider.notifier).refresh(),
    );
  }

  String _statusText(AppLocalizations l, SakoPendingStatus s) => switch (s) {
    SakoPendingStatus.waiting => l.sakoStatusWaiting,
    SakoPendingStatus.needsMint => l.sakoStatusNeedsMint,
    SakoPendingStatus.blocked => l.sakoStatusBlocked,
    SakoPendingStatus.rejected => l.sakoStatusRejected,
  };

  String _dleqText(AppLocalizations l, SakoDleqResult? r) => switch (r?.state) {
    SakoDleqState.valid => l.sakoCheckedOffline,
    SakoDleqState.invalid => l.sakoCheckFailed,
    SakoDleqState.noDleqInToken => l.sakoDleqNoProof,
    SakoDleqState.mintKeysNotCached => l.sakoDleqNoKeys,
    SakoDleqState.unknownMint => l.sakoDleqUnknownMint,
    null => l.sakoNotChecked,
  };

  String _spendText(AppLocalizations l, SakoClaimCandidate c) => switch (c
      .spend) {
    SakoSpendState.unspent => l.sakoSpendUnspent,
    SakoSpendState.spent => l.sakoSpendSpent,
    SakoSpendState.pending => l.sakoSpendPending,
    _ => l.sakoSpendUnknown,
  };

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final state = ref.watch(sakoReceiveControllerProvider);
    final ctl = ref.read(sakoReceiveControllerProvider.notifier);
    final c = state.candidate;
    final busy =
        state.status == SakoClaimStatus.inspecting ||
        state.status == SakoClaimStatus.claiming;
    // A failure with nothing left to claim gets its own card with Dismiss;
    // the message is shown there instead of above.
    final failedCard =
        state.status == SakoClaimStatus.failed &&
        c == null &&
        state.message != null;
    Widget dismissButton(String key) => SabiSecondaryButton(
      key: Key(key),
      label: l.sakoDismiss,
      onPressed: busy ? null : ctl.dismiss,
    );
    return SakoPage(
      title: l.sakoReceiveTitle,
      children: [
        const SakoWarningCard(compact: true),
        SizedBox(height: 20.h),
        Text(
          l.sakoReceiveHint,
          style: TextStyle(color: AppColors.textSecondary, fontSize: 13.sp),
        ),
        SizedBox(height: 12.h),
        SabiPrimaryButton(
          key: const Key('sako-paste'),
          label: l.sakoPaste,
          icon: Iconsax.document_copy,
          loading: busy,
          onPressed: busy ? null : ctl.pasteFromClipboard,
        ),
        if (state.message != null && !failedCard) ...[
          SizedBox(height: 12.h),
          Text(
            state.message!,
            key: const Key('sako-message'),
            style: TextStyle(color: AppColors.textPrimary, fontSize: 13.sp),
          ),
        ],
        if (state.queued > 0) ...[
          SizedBox(height: 12.h),
          Text(
            l.sakoQueued(state.queued),
            key: const Key('sako-queued'),
            style: TextStyle(color: AppColors.textSecondary, fontSize: 13.sp),
          ),
        ],
        for (final p in state.pending) ...[
          SizedBox(height: 12.h),
          SabiCard(
            key: Key('sako-progress-${p.key}'),
            padding: EdgeInsets.all(16.w),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    l.sakoPartsProgress(
                      p.received.length,
                      p.total,
                      p.missing.join(', '),
                    ),
                    style: TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 14.sp,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () => ctl.discardPending(p.key),
                  child: Text(l.sakoDelete),
                ),
              ],
            ),
          ),
        ],
        if (state.status == SakoClaimStatus.claimed &&
            state.claimedSats != null) ...[
          SizedBox(height: 16.h),
          SabiCard(
            key: const Key('sako-claimed'),
            padding: EdgeInsets.all(16.w),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Iconsax.tick_circle,
                      color: AppColors.statusSuccess,
                      size: 20.w,
                    ),
                    SizedBox(width: 8.w),
                    Text(
                      l.sakoClaimedSats(state.claimedSats!),
                      style: TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 15.sp,
                      ),
                    ),
                  ],
                ),
                SizedBox(height: 12.h),
                dismissButton('sako-dismiss-claimed'),
              ],
            ),
          ),
        ],
        if (failedCard) ...[
          SizedBox(height: 16.h),
          SabiCard(
            key: const Key('sako-failed'),
            padding: EdgeInsets.all(16.w),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Iconsax.close_circle,
                      color: AppColors.statusDanger,
                      size: 20.w,
                    ),
                    SizedBox(width: 8.w),
                    Expanded(
                      child: Text(
                        state.message!,
                        key: const Key('sako-message'),
                        style: TextStyle(
                          color: AppColors.textPrimary,
                          fontSize: 13.sp,
                        ),
                      ),
                    ),
                  ],
                ),
                SizedBox(height: 12.h),
                dismissButton('sako-dismiss-failed'),
              ],
            ),
          ),
        ],
        if (c != null) ...[
          SizedBox(height: 16.h),
          SabiCard(
            key: const Key('sako-candidate'),
            padding: EdgeInsets.all(16.w),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (c.amountSats != null) SakoSats(c.amountSats!),
                SizedBox(height: 2.h),
                Text(
                  l.sakoWorth,
                  style: TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 12.sp,
                  ),
                ),
                SizedBox(height: 12.h),
                if (c.mintUrl != null)
                  Text(
                    '${l.sakoMint}: ${c.mintUrl}',
                    style: TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 13.sp,
                    ),
                  ),
                SizedBox(height: 6.h),
                Text(
                  _dleqText(l, c.dleq),
                  key: const Key('sako-offline-result'),
                  style: TextStyle(
                    color:
                        (c.dleq?.isValid ?? false)
                            ? AppColors.statusSuccess
                            : (c.dleq?.blocksClaim ?? false)
                            ? AppColors.statusDanger
                            : AppColors.textSecondary,
                    fontSize: 12.sp,
                  ),
                ),
                if (c.replay != SakoReplayState.fresh) ...[
                  SizedBox(height: 6.h),
                  Text(
                    c.replay == SakoReplayState.claimedBefore
                        ? l.sakoReplayClaimed
                        : l.sakoReplaySeen,
                    key: const Key('sako-replay'),
                    style: TextStyle(
                      color: AppColors.statusDanger,
                      fontSize: 12.sp,
                    ),
                  ),
                ],
                if (c.checkingSpend || c.spend != null) ...[
                  SizedBox(height: 6.h),
                  Text(
                    c.checkingSpend ? l.sakoSpendChecking : _spendText(l, c),
                    key: const Key('sako-spend-result'),
                    style: TextStyle(
                      color:
                          c.spend == SakoSpendState.spent
                              ? AppColors.statusDanger
                              : AppColors.textSecondary,
                      fontSize: 12.sp,
                    ),
                  ),
                ],
                if (!c.mintAllowed) ...[
                  SizedBox(height: 6.h),
                  Text(
                    l.sakoUnknownMint,
                    key: const Key('sako-unknown-mint'),
                    style: TextStyle(
                      color: AppColors.statusDanger,
                      fontSize: 12.sp,
                    ),
                  ),
                ],
                SizedBox(height: 16.h),
                if (c.mintAllowed && ctl.canCheckWithMint) ...[
                  SabiSecondaryButton(
                    key: const Key('sako-check-mint'),
                    label: l.sakoCheckWithMint,
                    onPressed:
                        (busy || c.checkingSpend) ? null : ctl.checkWithMint,
                  ),
                  SizedBox(height: 8.h),
                ],
                SabiPrimaryButton(
                  key: const Key('sako-claim'),
                  label: l.sakoClaim,
                  loading: state.status == SakoClaimStatus.claiming,
                  onPressed: busy ? null : ctl.claim,
                ),
                SizedBox(height: 8.h),
                SabiSecondaryButton(
                  key: const Key('sako-keep'),
                  label: l.sakoKeepForLater,
                  onPressed: busy ? null : ctl.keepForLater,
                ),
                SizedBox(height: 8.h),
                dismissButton('sako-dismiss'),
              ],
            ),
          ),
        ],
        if (state.pendingClaims.isNotEmpty) ...[
          SizedBox(height: 24.h),
          SabiSectionHeader(title: l.sakoWaitingTitle),
          SizedBox(height: 8.h),
          for (final v in state.pendingClaims)
            Padding(
              padding: EdgeInsets.only(bottom: 8.h),
              child: SabiCard(
                key: Key('sako-pending-${v.id}'),
                padding: EdgeInsets.all(16.w),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (v.amountSats != null) SakoSats(v.amountSats!, size: 20),
                    SizedBox(height: 4.h),
                    Text(
                      _statusText(l, v.status),
                      style: TextStyle(
                        color: AppColors.textSecondary,
                        fontSize: 12.sp,
                      ),
                    ),
                    SizedBox(height: 10.h),
                    Row(
                      children: [
                        Expanded(
                          child: SabiSecondaryButton(
                            label: l.sakoTryNow,
                            onPressed:
                                v.status == SakoPendingStatus.rejected
                                    ? null
                                    : () => ctl.retryPendingClaims(force: true),
                          ),
                        ),
                        SizedBox(width: 10.w),
                        Expanded(
                          child: SabiSecondaryButton(
                            key: Key('sako-delete-${v.id}'),
                            label: l.sakoDelete,
                            onPressed: () => ctl.discardPendingClaim(v.id),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
        ],
      ],
    );
  }
}
