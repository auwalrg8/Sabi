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
                    (e, _) => ListView(
                      padding: EdgeInsets.all(20.w),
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
                          onPressed: () => ref.invalidate(ecashServiceProvider),
                        ),
                      ],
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
    final profile = _service.mintProfile;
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
                Row(
                  children: [
                    Expanded(
                      child: Text('Ecash balance', style: AppText.caption),
                    ),
                    if (profile.isTestMint)
                      const SabiBadge(
                        key: Key('ecash-test-sats-chip'),
                        label: 'Test sats',
                        tone: SabiTone.yellow,
                      ),
                  ],
                ),
                SizedBox(height: 6.h),
                SabiAmountText(
                  key: const Key('ecash-balance'),
                  amount: _balance == null ? '…' : sabiGroup(_balance!),
                  suffix: profile.isTestMint ? ' test sats' : ' sats',
                  size: 32.sp,
                ),
                SizedBox(height: 10.h),
                Text(
                  _cap == null
                      ? 'Beta limit: about ${EcashLimits.betaCapNgnLabel}'
                      : 'Beta limit: ${sabiSats(_cap!)} '
                          '(about ${EcashLimits.betaCapNgnLabel})',
                  key: const Key('ecash-cap'),
                  style: AppText.caption,
                ),
                SizedBox(height: 2.h),
                Text(
                  profile.isTestMint
                      ? 'Mint: ${profile.host} (test mint)'
                      : 'Mint: ${profile.host}',
                  style: AppText.caption,
                ),
              ],
            ),
          ),
          if (_error != null) ...[
            SizedBox(height: 12.h),
            SabiNotice(tone: SabiTone.red, message: _error!),
          ],
          SizedBox(height: 20.h),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              SabiActionTile(
                key: const Key('ecash-action-mint'),
                icon: Iconsax.add,
                label: 'Add',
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
            for (final e in _history)
              Padding(
                padding: EdgeInsets.only(bottom: 8.h),
                child: EcashHistoryRow(
                  entry: e,
                  testMint: e.testMint ?? profile.isTestMint,
                ),
              ),
        ],
      ),
    );
  }
}

/// One activity row. Failed rows are red with a "Failed" chip and an
/// unsigned, struck-through amount; pending rows get a "Pending" chip. The
/// note wraps (up to three lines) and tapping opens the full details.
class EcashHistoryRow extends StatelessWidget {
  const EcashHistoryRow({
    super.key,
    required this.entry,
    required this.testMint,
  });

  final EcashHistoryEntry entry;

  /// Label for a test mint ("Free test sats", "Test withdraw").
  final bool testMint;

  String get title => switch (entry.type) {
    EcashTxType.mint => testMint ? 'Free test sats' : 'Added from Lightning',
    EcashTxType.receive => 'Received token',
    EcashTxType.send => 'Sent token',
    EcashTxType.melt => testMint ? 'Test withdraw' : 'Paid Lightning',
  };

  IconData get _icon => switch (entry.type) {
    EcashTxType.mint => Iconsax.add,
    EcashTxType.receive => Iconsax.arrow_down,
    EcashTxType.send => Iconsax.arrow_up_3,
    EcashTxType.melt => Iconsax.flash_1,
  };

  bool get _incoming =>
      entry.type == EcashTxType.mint || entry.type == EcashTxType.receive;

  SabiTone get _tone => switch (entry.status) {
    EcashTxStatus.failed => SabiTone.red,
    EcashTxStatus.pending => SabiTone.yellow,
    EcashTxStatus.completed => _incoming ? SabiTone.green : SabiTone.orange,
  };

  /// "+15 sats" / "−15 sats" when completed; no sign otherwise.
  String get amountLabel {
    final sats = sabiSats(entry.amountSats);
    if (entry.status != EcashTxStatus.completed) return sats;
    return '${_incoming ? '+' : '−'}$sats';
  }

  String get _statusLabel => switch (entry.status) {
    EcashTxStatus.completed => 'Completed',
    EcashTxStatus.pending => 'Pending',
    EcashTxStatus.failed => 'Failed',
  };

  String? get _note =>
      entry.note != null && entry.note!.trim().isNotEmpty ? entry.note : null;

  @override
  Widget build(BuildContext context) {
    final failed = entry.status == EcashTxStatus.failed;
    final pending = entry.status == EcashTxStatus.pending;
    final amountColor =
        failed
            ? AppColors.textMuted
            : pending
            ? AppColors.textSecondary
            : _incoming
            ? AppColors.accentGreen
            : AppColors.textPrimary;
    return SabiCard(
      key: Key('ecash-history-${entry.id}'),
      onTap: () => _showDetails(context),
      padding: EdgeInsets.symmetric(horizontal: 14.w, vertical: 12.h),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SabiToneIcon(
            icon: failed ? Iconsax.close_circle : _icon,
            tone: _tone,
          ),
          SizedBox(width: 12.w),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color:
                              failed
                                  ? AppColors.textSecondary
                                  : AppColors.textPrimary,
                          fontSize: 14.sp,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (failed || pending) ...[
                      SizedBox(width: 6.w),
                      SabiBadge(
                        label: _statusLabel,
                        tone: failed ? SabiTone.red : SabiTone.yellow,
                      ),
                    ],
                  ],
                ),
                SizedBox(height: 3.h),
                Text(
                  DateFormat('d MMM, HH:mm').format(entry.time),
                  style: AppText.caption,
                ),
                if (_note != null) ...[
                  SizedBox(height: 3.h),
                  Text(
                    _note!,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.caption.copyWith(
                      color: failed ? AppColors.accentRed : null,
                    ),
                  ),
                ],
              ],
            ),
          ),
          SizedBox(width: 10.w),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                amountLabel,
                key: Key('ecash-history-amount-${entry.id}'),
                style: TextStyle(
                  color: amountColor,
                  fontSize: 14.sp,
                  fontWeight: FontWeight.w700,
                  decoration: failed ? TextDecoration.lineThrough : null,
                  decorationColor: AppColors.textMuted,
                ),
              ),
              if (entry.feeSats > 0) ...[
                SizedBox(height: 3.h),
                Text('fee ${sabiSats(entry.feeSats)}', style: AppText.caption),
              ],
            ],
          ),
        ],
      ),
    );
  }

  void _showDetails(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.surface,
      isScrollControlled: true,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20.r)),
      ),
      builder:
          (ctx) => SafeArea(
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(20.w, 20.h, 20.w, 20.h),
              child: Column(
                key: const Key('ecash-history-details'),
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 17.sp,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  SizedBox(height: 12.h),
                  SabiDetailsCard(
                    rows: [
                      SabiDetail('Status', _statusLabel),
                      SabiDetail('Amount', sabiSats(entry.amountSats)),
                      if (entry.feeSats > 0)
                        SabiDetail('Fee', sabiSats(entry.feeSats)),
                      SabiDetail(
                        'Time',
                        DateFormat('d MMM yyyy, HH:mm').format(entry.time),
                      ),
                      if (testMint) const SabiDetail('Mint', 'Test mint'),
                    ],
                  ),
                  if (_note != null) ...[
                    SizedBox(height: 12.h),
                    SabiNotice(
                      tone:
                          entry.status == EcashTxStatus.failed
                              ? SabiTone.red
                              : SabiTone.neutral,
                      message: _note!,
                    ),
                  ],
                  SizedBox(height: 16.h),
                  SabiButton(
                    label: 'Close',
                    secondary: true,
                    onPressed: () => Navigator.of(ctx).pop(),
                  ),
                ],
              ),
            ),
          ),
    );
  }
}
