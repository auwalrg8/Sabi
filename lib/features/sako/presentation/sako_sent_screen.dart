import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/features/sako/domain/sako_sent_tokens.dart';
import 'package:sabi_wallet/features/sako/presentation/sako_providers.dart';
import 'package:sabi_wallet/features/sako/presentation/sako_widgets.dart';
import 'package:sabi_wallet/l10n/app_localizations.dart';
import 'package:sako/sako.dart';

/// Sent by SMS: for each token this phone sent, whether the mint says it was
/// claimed, and a way to take back the ones that were not (SABI_SAKO_BETA
/// builds only). Be plain about the race: whoever redeems first wins.
/// Never shows token text.
class SakoSentScreen extends ConsumerStatefulWidget {
  /// Creates the screen.
  const SakoSentScreen({super.key});

  @override
  ConsumerState<SakoSentScreen> createState() => _SakoSentScreenState();
}

class _SakoSentScreenState extends ConsumerState<SakoSentScreen> {
  @override
  void initState() {
    super.initState();
    Future.microtask(() async {
      final ctl = ref.read(sakoSentControllerProvider.notifier);
      await ctl.load();
      await ctl.check();
    });
  }

  String _statusText(AppLocalizations l, SakoSentView v) {
    switch (v.status) {
      case SakoSentStatus.claimed:
        return l.sakoSentClaimed;
      case SakoSentStatus.reclaimed:
        return l.sakoSentReclaimed(v.reclaimedSats ?? v.amountSats);
      case SakoSentStatus.sent:
        return switch (v.lastState) {
          null => l.sakoSentNotChecked,
          SakoSpendState.unspent => l.sakoSentNotClaimed,
          SakoSpendState.pending => l.sakoSentPending,
          SakoSpendState.unknown => l.sakoSentUnknown,
          SakoSpendState.spent => l.sakoSentClaimed,
        };
    }
  }

  static bool _tooLate(SakoSentView v) =>
      v.status == SakoSentStatus.claimed ||
      (v.status == SakoSentStatus.sent && v.lastState == SakoSpendState.spent);

  Future<void> _reclaim(SakoSentView v) async {
    final l = AppLocalizations.of(context)!;
    final ok = await showSabiBottomSheet<bool>(
      context: context,
      builder:
          (c) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                l.sakoReclaimConfirmTitle,
                style: TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 18.sp,
                  fontWeight: FontWeight.w600,
                ),
              ),
              SizedBox(height: 8.h),
              Text(
                l.sakoReclaimConfirmBody,
                style: TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 13.sp,
                ),
              ),
              SizedBox(height: 20.h),
              SabiPrimaryButton(
                key: const Key('sako-reclaim-yes'),
                label: l.sakoReclaim,
                onPressed: () => Navigator.of(c).pop(true),
              ),
              SizedBox(height: 8.h),
              SabiSecondaryButton(
                key: const Key('sako-reclaim-no'),
                label: l.sakoCancel,
                onPressed: () => Navigator.of(c).pop(false),
              ),
            ],
          ),
    );
    if (ok != true) return;
    await ref.read(sakoSentControllerProvider.notifier).reclaim(v.id);
  }

  String? _reclaimText(AppLocalizations l, SakoReclaimResult? r) {
    if (r == null) return null;
    return switch (r.outcome) {
      SakoReclaimOutcome.reclaimed => l.sakoReclaimDone(r.sats ?? 0),
      SakoReclaimOutcome.alreadyClaimed => l.sakoReclaimTooLate,
      SakoReclaimOutcome.failed => l.sakoReclaimFailed,
      SakoReclaimOutcome.notApplicable => null,
    };
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final state = ref.watch(sakoSentControllerProvider);
    final ctl = ref.read(sakoSentControllerProvider.notifier);
    final result = _reclaimText(l, state.lastReclaim);
    return SakoPage(
      title: l.sakoSentTitle,
      children: [
        Text(
          l.sakoSentRaceNote,
          key: const Key('sako-sent-race'),
          style: TextStyle(color: AppColors.textSecondary, fontSize: 13.sp),
        ),
        SizedBox(height: 12.h),
        if (state.canCheck)
          SabiSecondaryButton(
            key: const Key('sako-sent-check'),
            label: l.sakoSentCheckNow,
            icon: Iconsax.refresh,
            loading: state.busy,
            onPressed: state.busy ? null : ctl.check,
          ),
        if (result != null) ...[
          SizedBox(height: 12.h),
          Text(
            result,
            key: const Key('sako-reclaim-result'),
            style: TextStyle(color: AppColors.textPrimary, fontSize: 13.sp),
          ),
        ],
        SizedBox(height: 16.h),
        if (state.items.isEmpty)
          Text(
            l.sakoSentEmpty,
            key: const Key('sako-sent-empty'),
            style: TextStyle(color: AppColors.textSecondary, fontSize: 13.sp),
          ),
        for (final v in state.items)
          Padding(
            padding: EdgeInsets.only(bottom: 8.h),
            child: SabiCard(
              key: Key('sako-sent-${v.id}'),
              padding: EdgeInsets.all(16.w),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SakoSats(v.amountSats, size: 20),
                  SizedBox(height: 4.h),
                  Text(
                    _statusText(l, v),
                    key: Key('sako-sent-status-${v.id}'),
                    style: TextStyle(
                      color:
                          v.status == SakoSentStatus.sent
                              ? AppColors.textSecondary
                              : AppColors.textPrimary,
                      fontSize: 12.sp,
                    ),
                  ),
                  // The mint says it is spent: say plainly that it cannot be
                  // taken back, so the outcome is visible online too (not only
                  // after a failed "Take it back").
                  if (_tooLate(v)) ...[
                    SizedBox(height: 4.h),
                    Text(
                      l.sakoSentTooLate,
                      key: Key('sako-sent-too-late-${v.id}'),
                      style: TextStyle(
                        color: AppColors.statusDanger,
                        fontSize: 12.sp,
                      ),
                    ),
                  ],
                  SizedBox(height: 10.h),
                  Row(
                    children: [
                      // Shown for every token still waiting (not checked,
                      // unspent, unknown or pending), online or offline.
                      // Disabled, never hidden, while the mint is asked.
                      if (v.canReclaim)
                        Expanded(
                          child: SabiSecondaryButton(
                            key: Key('sako-reclaim-${v.id}'),
                            label: l.sakoReclaim,
                            onPressed: state.busy ? null : () => _reclaim(v),
                          ),
                        ),
                      if (v.canReclaim) SizedBox(width: 10.w),
                      Expanded(
                        child: SabiSecondaryButton(
                          key: Key('sako-sent-remove-${v.id}'),
                          label: l.sakoDelete,
                          onPressed: () => ctl.remove(v.id),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
