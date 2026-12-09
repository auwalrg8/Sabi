import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:intl/intl.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/features/cashu/application/ecash_service.dart';
import 'package:sabi_wallet/features/cashu/domain/ecash_history.dart';
import 'package:sabi_wallet/features/cashu/domain/ecash_limits.dart';
import 'package:sabi_wallet/features/cashu/presentation/providers/cashu_providers.dart';
import 'package:sabi_wallet/features/cashu/presentation/screens/ecash_flow_screens.dart';

/// Label required on every ecash beta screen.
const ecashBetaLabel =
    'Beta – test mint only, ecash is custodial to the mint. '
    'Test sats are not real money.';

/// "Ecash (beta)" home: balance, actions and activity. Only reachable when
/// `FeatureFlags.ecashBeta` is on.
class EcashBetaScreen extends ConsumerWidget {
  const EcashBetaScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final service = ref.watch(ecashServiceProvider);
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            SabiTopBar(
              title: 'Ecash (beta)',
              onBack: () => Navigator.of(context).maybePop(),
            ),
            Expanded(
              child: service.when(
                data: (s) => EcashHome(service: s),
                loading:
                    () => const Center(
                      child: CircularProgressIndicator(
                        color: AppColors.primary,
                      ),
                    ),
                error:
                    (e, _) => Padding(
                      padding: EdgeInsets.all(20.w),
                      child: Column(
                        children: [
                          const EcashBetaBanner(),
                          SizedBox(height: 16.h),
                          SabiNotice(
                            tone: SabiTone.red,
                            message:
                                'Could not open the ecash wallet. '
                                '${ecashErrorMessage(e)}',
                          ),
                          SizedBox(height: 16.h),
                          SabiButton(
                            label: 'Try again',
                            onPressed:
                                () => ref.invalidate(ecashServiceProvider),
                          ),
                        ],
                      ),
                    ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class EcashBetaBanner extends StatelessWidget {
  const EcashBetaBanner({super.key});

  @override
  Widget build(BuildContext context) => const SabiNotice(
    key: Key('ecash-beta-banner'),
    icon: Iconsax.warning_2,
    tone: SabiTone.yellow,
    message: ecashBetaLabel,
  );
}

class EcashHome extends StatefulWidget {
  const EcashHome({super.key, required this.service});

  final EcashService service;

  @override
  State<EcashHome> createState() => _EcashHomeState();
}

class _EcashHomeState extends State<EcashHome> {
  int? _balance;
  int? _cap;
  List<EcashHistoryEntry> _history = const [];
  String? _error;

  EcashService get _service => widget.service;

  @override
  void initState() {
    super.initState();
    _load(resume: true);
  }

  Future<void> _load({bool resume = false}) async {
    try {
      if (resume) await _service.resumePendingMints();
      final balance = await _service.balance();
      final history = await _service.history();
      int? cap;
      try {
        cap = await _service.capSats();
      } catch (_) {
        cap = null;
      }
      if (!mounted) return;
      setState(() {
        _balance = balance;
        _history = history;
        _cap = cap;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = ecashErrorMessage(e));
    }
  }

  Future<void> _open(Widget page) async {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => page));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      color: AppColors.primary,
      onRefresh: () => _load(resume: true),
      child: ListView(
        padding: EdgeInsets.fromLTRB(20.w, 8.h, 20.w, 32.h),
        children: [
          const EcashBetaBanner(),
          SizedBox(height: 16.h),
          SabiCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Ecash balance', style: AppText.caption),
                SizedBox(height: 6.h),
                SabiAmountText(
                  key: const Key('ecash-balance'),
                  amount: _balance == null ? '…' : sabiGroup(_balance!),
                  suffix: ' sats',
                  size: 32.sp,
                ),
                SizedBox(height: 8.h),
                Text(
                  _cap == null
                      ? 'Beta limit: about N${sabiGroup(EcashLimits.betaCapNgn)}'
                      : 'Beta limit: ${sabiSats(_cap!)} '
                          '(about N${sabiGroup(EcashLimits.betaCapNgn)})',
                  style: AppText.caption,
                ),
                Text('Mint: ${_service.mintUrl}', style: AppText.caption),
              ],
            ),
          ),
          if (_error != null) ...[
            SizedBox(height: 12.h),
            SabiNotice(tone: SabiTone.red, message: _error!),
          ],
          SizedBox(height: 20.h),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              SabiActionTile(
                key: const Key('ecash-action-mint'),
                icon: Iconsax.add,
                label: 'Add',
                primary: true,
                onTap: () => _open(EcashMintScreen(service: _service)),
              ),
              SabiActionTile(
                key: const Key('ecash-action-send'),
                icon: Iconsax.arrow_up_3,
                label: 'Send',
                onTap: () => _open(EcashSendScreen(service: _service)),
              ),
              SabiActionTile(
                key: const Key('ecash-action-receive'),
                icon: Iconsax.arrow_down,
                label: 'Receive',
                onTap: () => _open(EcashReceiveScreen(service: _service)),
              ),
              SabiActionTile(
                key: const Key('ecash-action-melt'),
                icon: Iconsax.flash_1,
                label: 'Withdraw',
                onTap: () => _open(EcashMeltScreen(service: _service)),
              ),
            ],
          ),
          SizedBox(height: 24.h),
          const SabiSectionHeader(title: 'Activity'),
          SizedBox(height: 8.h),
          if (_history.isEmpty)
            Padding(
              padding: EdgeInsets.symmetric(vertical: 24.h),
              child: Text(
                'No ecash activity yet.',
                textAlign: TextAlign.center,
                style: AppText.caption,
              ),
            )
          else
            for (final e in _history) _HistoryRow(entry: e),
        ],
      ),
    );
  }
}

class _HistoryRow extends StatelessWidget {
  const _HistoryRow({required this.entry});

  final EcashHistoryEntry entry;

  @override
  Widget build(BuildContext context) {
    final (icon, title, tone, incoming) = switch (entry.type) {
      EcashTxType.mint => (
        Iconsax.add,
        'Added from Lightning',
        SabiTone.green,
        true,
      ),
      EcashTxType.receive => (
        Iconsax.arrow_down,
        'Received token',
        SabiTone.green,
        true,
      ),
      EcashTxType.send => (
        Iconsax.arrow_up_3,
        'Sent token',
        SabiTone.orange,
        false,
      ),
      EcashTxType.melt => (
        Iconsax.flash_1,
        'Paid Lightning',
        SabiTone.purple,
        false,
      ),
    };
    final status = switch (entry.status) {
      EcashTxStatus.completed => '',
      EcashTxStatus.pending => ' · Pending',
      EcashTxStatus.failed => ' · Failed',
    };
    final note =
        entry.note != null && entry.note!.isNotEmpty ? ' · ${entry.note}' : '';
    return SabiActivityRow(
      icon: icon,
      tone: entry.status == EcashTxStatus.failed ? SabiTone.red : tone,
      title: title,
      meta: '${DateFormat('d MMM, HH:mm').format(entry.time)}$status$note',
      amount: '${incoming ? '+' : '-'}${sabiSats(entry.amountSats)}',
      amountColor:
          entry.status == EcashTxStatus.failed
              ? AppColors.textMuted
              : incoming
              ? AppColors.accentGreen
              : null,
      secondaryAmount:
          entry.feeSats > 0 ? 'fee ${sabiSats(entry.feeSats)}' : null,
    );
  }
}
