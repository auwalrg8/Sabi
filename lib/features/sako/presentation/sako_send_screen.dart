import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/features/sako/application/sako_send_controller.dart';
import 'package:sabi_wallet/features/sako/domain/sako_send_flow.dart';
import 'package:sabi_wallet/features/sako/presentation/sako_providers.dart';
import 'package:sabi_wallet/features/sako/presentation/sako_sent_screen.dart';
import 'package:sabi_wallet/features/sako/presentation/sako_widgets.dart';
import 'package:sabi_wallet/l10n/app_localizations.dart';
import 'package:sako/sako.dart';

/// Send by SMS (SABI_SAKO_BETA builds only). The strong plain-token warning
/// is always on screen, and a bottom sheet must be accepted before any
/// token is made. Never shows token or frame text.
class SakoSendScreen extends ConsumerStatefulWidget {
  const SakoSendScreen({super.key});

  @override
  ConsumerState<SakoSendScreen> createState() => _SakoSendScreenState();
}

class _SakoSendScreenState extends ConsumerState<SakoSendScreen> {
  final _amount = TextEditingController();
  final _phone = TextEditingController();
  int _mode = 0; // 0 single, 1 parts
  bool _offlineCheck = false;

  @override
  void dispose() {
    _amount.dispose();
    _phone.dispose();
    super.dispose();
  }

  Future<void> _prepare() async {
    final l = AppLocalizations.of(context)!;
    final sats = int.tryParse(_amount.text.trim());
    final ctl = ref.read(sakoSendControllerProvider.notifier);
    final ok = await showSabiBottomSheet<bool>(
      context: context,
      builder:
          (c) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                l.sakoUnderstandTitle,
                key: const Key('sako-understand-title'),
                style: TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 18.sp,
                  fontWeight: FontWeight.w600,
                ),
              ),
              SizedBox(height: 10.h),
              Text(
                l.sakoUnderstandBody,
                style: TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 14.sp,
                  height: 1.4,
                ),
              ),
              SizedBox(height: 20.h),
              SabiPrimaryButton(
                key: const Key('sako-understand-confirm'),
                label: l.sakoUnderstandConfirm,
                onPressed: () => Navigator.of(c).pop(true),
              ),
              SizedBox(height: 8.h),
              SabiSecondaryButton(
                label: l.sakoCancel,
                onPressed: () => Navigator.of(c).pop(false),
              ),
            ],
          ),
    );
    if (ok != true || !mounted) return;
    await ctl.createAndPrepare(
      sats ?? 0,
      recipient: _phone.text,
      mode: _mode == 0 ? SakoMode.single : SakoMode.parts,
      includeDleq: _offlineCheck,
    );
  }

  Future<void> _open() async {
    final ctl = ref.read(sakoSendControllerProvider.notifier);
    await ctl.openCurrentPart();
    if (!mounted) return;
    if (ref.read(sakoSendControllerProvider).flow?.phase !=
        SakoSendPhase.awaitingConfirmation) {
      return;
    }
    await _confirm();
  }

  Future<void> _confirm() async {
    final l = AppLocalizations.of(context)!;
    final ctl = ref.read(sakoSendControllerProvider.notifier);
    final sent = await showSabiBottomSheet<bool>(
      context: context,
      isDismissible: false,
      builder:
          (c) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                l.sakoDidYouSend,
                style: TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 18.sp,
                  fontWeight: FontWeight.w600,
                ),
              ),
              SizedBox(height: 20.h),
              SabiPrimaryButton(
                key: const Key('sako-yes-sent'),
                label: l.sakoYesSent,
                onPressed: () => Navigator.of(c).pop(true),
              ),
              SizedBox(height: 8.h),
              SabiSecondaryButton(
                key: const Key('sako-not-sent'),
                label: l.sakoNotSent,
                onPressed: () => Navigator.of(c).pop(false),
              ),
            ],
          ),
    );
    if (sent == true) {
      ctl.confirmSent();
    } else if (sent == false) {
      ctl.notSent();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final state = ref.watch(sakoSendControllerProvider);
    final limit = ref.watch(sakoSendLimitProvider).valueOrNull;
    final flow = state.flow;
    return SakoPage(
      title: l.sakoSendTitle,
      children: [
        const SakoWarningCard(),
        SizedBox(height: 20.h),
        if (flow == null)
          ..._form(l, state, limit)
        else
          ..._transfer(l, state, flow),
      ],
    );
  }

  List<Widget> _form(AppLocalizations l, SakoSendState state, int? limit) => [
    SabiTextField(
      key: const Key('sako-amount'),
      controller: _amount,
      hint: l.sakoAmountLabel,
      suffixText: 'sats',
      keyboardType: TextInputType.number,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      large: true,
    ),
    if (limit != null) ...[
      SizedBox(height: 6.h),
      Text(
        l.sakoLimitNote(limit),
        style: TextStyle(color: AppColors.textSecondary, fontSize: 12.sp),
      ),
    ],
    SizedBox(height: 12.h),
    SabiTextField(
      key: const Key('sako-phone'),
      controller: _phone,
      hint: '${l.sakoPhoneLabel}  ${l.sakoPhoneHint}',
      icon: Iconsax.call,
      keyboardType: TextInputType.phone,
    ),
    SizedBox(height: 16.h),
    SabiSegmented(
      labels: [l.sakoModeSingle, l.sakoModeParts],
      index: _mode,
      onChanged: (i) => setState(() => _mode = i),
    ),
    SizedBox(height: 8.h),
    Text(
      _mode == 0 ? l.sakoModeSingleHint : l.sakoModePartsHint,
      key: const Key('sako-mode-hint'),
      style: TextStyle(color: AppColors.textSecondary, fontSize: 12.sp),
    ),
    SizedBox(height: 12.h),
    SabiCard(
      padding: EdgeInsets.symmetric(horizontal: 16.w, vertical: 12.h),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l.sakoOfflineCheckTitle,
                  style: TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 14.sp,
                  ),
                ),
                SizedBox(height: 2.h),
                Text(
                  l.sakoOfflineCheckHint,
                  style: TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 12.sp,
                  ),
                ),
              ],
            ),
          ),
          Switch(
            key: const Key('sako-offline-check'),
            value: _offlineCheck,
            onChanged: (v) => setState(() => _offlineCheck = v),
          ),
        ],
      ),
    ),
    if (state.error != null) ...[
      SizedBox(height: 12.h),
      Text(
        state.error!,
        key: const Key('sako-send-error'),
        style: TextStyle(color: AppColors.statusDanger, fontSize: 13.sp),
      ),
    ],
    SizedBox(height: 20.h),
    SabiPrimaryButton(
      key: const Key('sako-prepare'),
      label: l.sakoPrepare,
      loading: state.busy,
      onPressed: state.busy ? null : _prepare,
    ),
  ];

  List<Widget> _transfer(
    AppLocalizations l,
    SakoSendState state,
    SakoSendFlow flow,
  ) {
    final ctl = ref.read(sakoSendControllerProvider.notifier);
    final isOne = flow.total == 1;
    return [
      SabiCard(
        padding: EdgeInsets.all(16.w),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (state.amountSats != null) SakoSats(state.amountSats!),
            SizedBox(height: 6.h),
            Text(
              // One long text is still billed per SMS segment: say so with the
              // real count. Parts say how many texts there are.
              state.mode == SakoMode.single
                  ? l.sakoSegmentsOne(state.segmentCount)
                  : l.sakoSegments(state.segmentCount),
              key: const Key('sako-segments'),
              style: TextStyle(color: AppColors.textSecondary, fontSize: 13.sp),
            ),
            SizedBox(height: 12.h),
            for (var i = 0; i < flow.total; i++)
              Padding(
                padding: EdgeInsets.symmetric(vertical: 4.h),
                child: Row(
                  children: [
                    Icon(
                      switch (flow.statuses[i]) {
                        SakoPartStatus.sent => Iconsax.tick_circle,
                        SakoPartStatus.opened => Iconsax.timer_1,
                        SakoPartStatus.notSent => Iconsax.message,
                      },
                      size: 18.w,
                      color:
                          flow.statuses[i] == SakoPartStatus.sent
                              ? AppColors.statusSuccess
                              : AppColors.textSecondary,
                    ),
                    SizedBox(width: 10.w),
                    Expanded(
                      child: Text(
                        isOne
                            ? l.sakoSendOne
                            : l.sakoSendPart(i + 1, flow.total),
                        style: TextStyle(
                          color: AppColors.textPrimary,
                          fontSize: 14.sp,
                        ),
                      ),
                    ),
                    Text(
                      switch (flow.statuses[i]) {
                        SakoPartStatus.sent => l.sakoPartSent,
                        SakoPartStatus.opened => l.sakoPartOpened,
                        SakoPartStatus.notSent => l.sakoPartWaiting,
                      },
                      style: TextStyle(
                        color: AppColors.textSecondary,
                        fontSize: 12.sp,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
      SizedBox(height: 16.h),
      if (flow.phase == SakoSendPhase.ready)
        SabiPrimaryButton(
          key: const Key('sako-open-sms'),
          label:
              isOne
                  ? l.sakoSendOne
                  : l.sakoSendPart(flow.partNumber, flow.total),
          icon: Iconsax.message,
          onPressed: _open,
        )
      else if (flow.phase == SakoSendPhase.awaitingConfirmation)
        SabiPrimaryButton(
          key: const Key('sako-confirm'),
          label: l.sakoDidYouSend,
          onPressed: _confirm,
        )
      else
        Text(
          flow.phase == SakoSendPhase.finished ? l.sakoAllSent : l.sakoStopped,
          key: const Key('sako-send-end'),
          style: TextStyle(color: AppColors.textPrimary, fontSize: 14.sp),
        ),
      if (!flow.isDone) ...[
        SizedBox(height: 12.h),
        Row(
          children: [
            Expanded(
              child: SabiSecondaryButton(
                key: const Key('sako-copy-all'),
                label: l.sakoCopyAll,
                onPressed: ctl.copyAll,
              ),
            ),
            SizedBox(width: 10.w),
            Expanded(
              child: SabiSecondaryButton(
                key: const Key('sako-share-all'),
                label: l.sakoShareAll,
                onPressed: ctl.shareAll,
              ),
            ),
          ],
        ),
        SizedBox(height: 8.h),
        SabiSecondaryButton(
          key: const Key('sako-cancel'),
          label: l.sakoCancel,
          onPressed: ctl.cancel,
        ),
      ] else ...[
        SizedBox(height: 12.h),
        SabiSecondaryButton(
          key: const Key('sako-open-sent'),
          label: l.sakoSentOpen,
          onPressed:
              () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const SakoSentScreen()),
              ),
        ),
        SizedBox(height: 8.h),
        SabiPrimaryButton(
          key: const Key('sako-done'),
          label: l.sakoDone,
          onPressed: () {
            ctl.reset();
            Navigator.of(context).maybePop();
          },
        ),
      ],
    ];
  }
}
