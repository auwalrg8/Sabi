import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:intl/intl.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/features/cashu/application/ecash_recovery.dart';
import 'package:sabi_wallet/features/cashu/application/ecash_service.dart';
import 'package:sabi_wallet/features/cashu/data/ecash_seed_store.dart';
import 'package:sabi_wallet/features/cashu/domain/ecash_history.dart';
import 'package:sabi_wallet/features/cashu/domain/ecash_limits.dart';
import 'package:sabi_wallet/features/cashu/presentation/providers/cashu_providers.dart';
import 'package:sabi_wallet/features/cashu/presentation/screens/ecash_flow_screens.dart';
import 'package:sabi_wallet/features/cashu/presentation/screens/ecash_mint_screens.dart';
import 'package:sabi_wallet/features/cashu/presentation/screens/ecash_recovery_screens.dart';
import 'package:sabi_wallet/features/sako/presentation/sako_debug_screen.dart';
import 'package:sabi_wallet/features/sako/presentation/sako_receive_screen.dart';
import 'package:sabi_wallet/features/sako/presentation/sako_send_screen.dart';
import 'package:sabi_wallet/features/sako/presentation/sako_sent_screen.dart';
import 'package:sabi_wallet/l10n/app_localizations.dart';
import 'package:sabi_wallet/features/sako/presentation/sako_providers.dart';
import 'package:sabi_wallet/features/profile/presentation/screens/backup_recovery_screen.dart';

/// Label required on every ecash screen.
const ecashBetaLabel =
    'Ecash is in beta and custodial to the mint: the mint holds the sats. '
    'Keep amounts small.';

/// One-time note shown the first time Ecash opens.
const ecashIntroCopy =
    'Mints hold the bitcoin behind your ecash. If a mint goes offline or '
    'shuts down, the ecash it issued can be lost. Keep small amounts and '
    'spread them across mints.';

/// Shows [ecashIntroCopy] in a bottom sheet once, then remembers it.
/// A storage error is treated as "seen", so the note never nags.
Future<void> showEcashIntroOnce(
  BuildContext context,
  EcashIntroStore store,
) async {
  try {
    if (await store.seen()) return;
  } catch (_) {
    return;
  }
  if (!context.mounted) return;
  await showSabiBottomSheet<void>(
    context: context,
    builder:
        (ctx) => Column(
          key: const Key('ecash-intro'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 52.w,
              height: 52.w,
              decoration: const BoxDecoration(
                color: AppColors.surfaceElevated,
                shape: BoxShape.circle,
              ),
              child: Icon(
                Iconsax.coin_1,
                size: 24.sp,
                color: AppColors.textPrimary,
              ),
            ),
            SizedBox(height: 16.h),
            Text('How ecash works', style: AppText.h2),
            SizedBox(height: 8.h),
            Text(ecashIntroCopy, style: AppText.body),
            SizedBox(height: 24.h),
            SabiPrimaryButton(
              key: const Key('ecash-intro-ok'),
              label: 'Got it',
              onPressed: () => Navigator.pop(ctx),
            ),
          ],
        ),
  );
  try {
    await store.markSeen();
  } catch (_) {}
}

/// Ecash home: balance, actions and activity.
class EcashBetaScreen extends ConsumerStatefulWidget {
  const EcashBetaScreen({super.key});

  @override
  ConsumerState<EcashBetaScreen> createState() => _EcashBetaScreenState();
}

class _EcashBetaScreenState extends ConsumerState<EcashBetaScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        showEcashIntroOnce(context, ref.read(ecashIntroStoreProvider));
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final service = ref.watch(ecashServiceProvider);
    final recovery = service.hasValue ? ref.watch(ecashRecoveryProvider) : null;
    void walletReplaced() {
      ref.invalidate(ecashServiceProvider);
      ref.invalidate(ecashRecoveryProvider);
      ref.invalidate(oneRecoveryPhraseStatusProvider);
    }

    final phrase = ref.watch(oneRecoveryPhraseStatusProvider).valueOrNull;
    Future<void> useOnePhrase() async {
      final ok = await showSabiConfirmSheet(
        context: context,
        icon: Iconsax.shield_tick,
        title: 'Use one recovery phrase',
        body:
            'Your ecash moves to keys from your main recovery phrase, so that '
            'phrase alone brings back your Bitcoin, your Ecash and your '
            'identity. The mint may take a small fee for the move.\n\n'
            'Your Lightning address changes to the new one. Payments to the '
            'old address keep arriving and moving over for 30 days.',
        confirmLabel: 'Move my Ecash',
        danger: false,
      );
      if (!ok || !context.mounted) return;
      try {
        final one = await ref.read(oneRecoveryPhraseProvider.future);
        await one.switchEcash();
        walletReplaced();
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Moving your Ecash to your recovery phrase. It can take a '
              'moment.',
            ),
          ),
        );
      } catch (e) {
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not switch: ${ecashErrorMessage(e)}')),
        );
      }
    }

    return Scaffold(
      backgroundColor: AppColors.bgCanvas,
      body: SafeArea(
        child: Column(
          children: [
            SabiTopBar(
              title: 'Ecash',
              onBack: () => Navigator.of(context).maybePop(),
              trailing: const SabiBadge(
                key: Key('ecash-beta-pill'),
                label: 'Beta',
              ),
            ),
            Expanded(
              child: service.when(
                data:
                    (s) => EcashHome(
                      // New key after a restore: start from scratch.
                      key: ObjectKey(s),
                      service: s,
                      recovery: recovery?.valueOrNull,
                      onWalletReplaced: walletReplaced,
                      fromMainPhrase: phrase?.ecashDerived ?? false,
                      onePhraseNotice:
                          phrase == null
                              ? null
                              : phrase.canSwitchEcash
                              ? EcashUseOnePhraseCard(onTap: useOnePhrase)
                              : phrase.legacyPending
                              ? const SabiNotice(
                                key: Key('ecash-moving-notice'),
                                tone: SabiTone.neutral,
                                message:
                                    'Your Ecash now uses your main recovery '
                                    'phrase. Anything left on your old Ecash '
                                    'words, or paid to your old Lightning '
                                    'address, moves over by itself.',
                              )
                              : null,
                    ),
                loading:
                    () => Padding(
                      padding: EdgeInsets.all(20.w),
                      child: const SabiSkeletonList(count: 4),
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
    icon: Iconsax.info_circle,
    tone: SabiTone.neutral,
    message: ecashBetaLabel,
  );
}

class EcashHome extends StatefulWidget {
  const EcashHome({
    super.key,
    required this.service,
    this.recovery,
    this.onWalletReplaced,
    this.onePhraseNotice,
    this.fromMainPhrase = false,
  });

  final EcashService service;

  /// Backup/restore of the recovery words; null while loading (the banner
  /// and the menu are hidden until then).
  final EcashRecovery? recovery;

  /// Called after a restore replaced the wallet on this device.
  final VoidCallback? onWalletReplaced;

  /// "Use one recovery phrase" card, or the notice while the move runs.
  final Widget? onePhraseNotice;

  /// The ecash key comes from the main recovery phrase: there are no
  /// separate ecash words to back up, and the menu says so.
  final bool fromMainPhrase;

  @override
  State<EcashHome> createState() => _EcashHomeState();
}

class _EcashHomeState extends State<EcashHome> {
  int? _balance;
  int? _total;

  /// Sats over all mints still being settled (an unfinished melt, or one
  /// interrupted when the app closed). Shown only when above zero.
  int _unsettled = 0;
  int? _cap;
  List<EcashHistoryEntry> _history = const [];
  String? _error;

  /// Null until known; the banner only shows once it is known to be false.
  bool? _backedUp;

  EcashService get _service => widget.service;

  /// Reloads when the service reports a change, also from background work
  /// (the move to the recovery phrase, a restore, a Lightning address
  /// claim), so the balance never waits for an app restart.
  StreamSubscription<void>? _changes;

  void _listen() {
    _changes?.cancel();
    _changes = _service.changes.listen((_) {
      if (mounted) _load();
    });
  }

  @override
  void initState() {
    super.initState();
    _listen();
    _load(resume: true);
  }

  @override
  void didUpdateWidget(EcashHome old) {
    super.didUpdateWidget(old);
    if (old.service != widget.service) {
      _listen();
      _load(resume: true);
    }
    if (old.recovery != widget.recovery) _loadBackup();
  }

  @override
  void dispose() {
    _changes?.cancel();
    super.dispose();
  }

  Future<void> _loadBackup() async {
    final recovery = widget.recovery;
    if (recovery == null) return;
    try {
      final at = await recovery.backedUpAt();
      if (mounted) setState(() => _backedUp = at != null);
    } catch (_) {
      // Unknown: keep the banner hidden rather than nag on a storage error.
    }
  }

  Future<void> _openBackup() async {
    final recovery = widget.recovery;
    if (recovery == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute<bool>(
        builder: (_) => EcashBackupScreen(recovery: recovery),
      ),
    );
    await _loadBackup();
  }

  Future<void> _openRestore() async {
    final recovery = widget.recovery;
    if (recovery == null) return;
    final replaced = await Navigator.of(context).push(
      MaterialPageRoute<bool>(
        builder:
            (_) => EcashRestoreScreen(
              recovery: recovery,
              service: _service,
              onBackUpFirst: _openBackup,
            ),
      ),
    );
    if (replaced == true) {
      widget.onWalletReplaced?.call();
    } else {
      await _load();
    }
  }

  Future<void> _openMenu() async {
    final choice = await showSabiBottomSheet<String>(
      context: context,
      padding: EdgeInsets.zero,
      builder:
          (ctx) => SafeArea(
            child: Padding(
              padding: EdgeInsets.fromLTRB(20.w, 4.h, 20.w, 12.h),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children:
                    widget.fromMainPhrase
                        ? [
                          Text('Ecash recovery', style: AppText.h2),
                          SizedBox(height: 8.h),
                          Text(
                            'Your Ecash comes from your main recovery '
                            'phrase, so there are no separate Ecash words to '
                            'write down. Back up that phrase and it brings '
                            'your Ecash back.',
                            style: AppText.body,
                          ),
                          SizedBox(height: 16.h),
                          _MenuOption(
                            key: const Key('ecash-menu-main-phrase'),
                            icon: Iconsax.shield_tick,
                            label: 'Back up recovery phrase',
                            onTap: () => Navigator.pop(ctx, 'main'),
                          ),
                          SizedBox(height: 10.h),
                          _MenuOption(
                            key: const Key('ecash-menu-restore'),
                            icon: Iconsax.refresh,
                            label: 'Restore old Ecash words',
                            onTap: () => Navigator.pop(ctx, 'restore'),
                          ),
                        ]
                        : [
                          Text('Ecash recovery words', style: AppText.h2),
                          SizedBox(height: 16.h),
                          _MenuOption(
                            key: const Key('ecash-menu-backup'),
                            icon: Iconsax.shield_tick,
                            label: 'Back up recovery words',
                            onTap: () => Navigator.pop(ctx, 'backup'),
                          ),
                          SizedBox(height: 10.h),
                          _MenuOption(
                            key: const Key('ecash-menu-restore'),
                            icon: Iconsax.refresh,
                            label: 'Restore from recovery words',
                            onTap: () => Navigator.pop(ctx, 'restore'),
                          ),
                        ],
              ),
            ),
          ),
    );
    if (!mounted) return;
    switch (choice) {
      case 'backup':
        await _openBackup();
      case 'main':
        await Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const BackupRecoveryScreen()),
        );
      case 'restore':
        await _openRestore();
    }
  }

  Future<void> _load({bool resume = false}) async {
    if (resume) unawaited(_recoverInBackground());
    try {
      if (resume) await _service.resumePendingMints();
      final balance = await _service.balance();
      final total = await _service.totalBalance();
      final unsettled = await _service.unsettledBalance();
      final history = await _service.history();
      int? cap;
      try {
        cap = await _service.capSats();
      } catch (_) {
        cap = null;
      }
      await _loadBackup();
      if (!mounted) return;
      setState(() {
        _balance = balance;
        _total = total;
        _unsettled = unsettled;
        _history = history;
        _cap = cap;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = ecashErrorMessage(e));
    }
  }

  /// Settle interrupted operations without holding up the screen; reload
  /// when something changed.
  Future<void> _recoverInBackground() async {
    final report = await _service.recoverIncomplete();
    if (!mounted) return;
    if (report.recovered + report.compensated > 0 || _unsettled > 0) {
      await _load();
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
    final manyMints = _service.mintList.mints.length > 1;
    return RefreshIndicator(
      color: AppColors.textPrimary,
      backgroundColor: AppColors.surfaceCard,
      onRefresh: () => _load(resume: true),
      child: ListView(
        padding: EdgeInsets.fromLTRB(20.w, 8.h, 20.w, 32.h),
        children: [
          const EcashBetaBanner(),
          if (widget.onePhraseNotice != null) ...[
            SizedBox(height: 12.h),
            widget.onePhraseNotice!,
          ],
          // Not while the move card shows: moving is the better fix than
          // writing down a second set of words.
          if (widget.recovery != null &&
              _backedUp == false &&
              widget.onePhraseNotice == null) ...[
            SizedBox(height: 12.h),
            EcashNotBackedUpBanner(onTap: _openBackup),
          ],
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
                        tone: SabiTone.neutral,
                      ),
                    if (widget.recovery != null) ...[
                      SizedBox(width: 8.w),
                      SabiHeaderButton(
                        key: const Key('ecash-menu'),
                        icon: Iconsax.more,
                        tooltip: 'Recovery words',
                        onTap: _openMenu,
                      ),
                    ],
                  ],
                ),
                SizedBox(height: 6.h),
                SabiAmountText(
                  key: const Key('ecash-balance'),
                  amount: _balance == null ? '…' : sabiGroup(_balance!),
                  suffix: profile.isTestMint ? ' test sats' : ' sats',
                  size: 32.sp,
                ),
                if (_unsettled > 0) ...[
                  SizedBox(height: 4.h),
                  Text(
                    '${sabiSats(_unsettled)} still being settled with the mint',
                    key: const Key('ecash-unsettled'),
                    style: AppText.caption,
                  ),
                ],
                if (manyMints && _total != null) ...[
                  SizedBox(height: 4.h),
                  Text(
                    'All mints: ${sabiSats(_total!)}',
                    key: const Key('ecash-total-balance'),
                    style: AppText.caption,
                  ),
                ],
                SizedBox(height: 10.h),
                Text(
                  _cap == null
                      ? 'Beta limit (all mints): about '
                          '${EcashLimits.betaCapNgnLabel}'
                      : 'Beta limit (all mints): ${sabiSats(_cap!)} '
                          '(about ${EcashLimits.betaCapNgnLabel})',
                  key: const Key('ecash-cap'),
                  style: AppText.caption,
                ),
                SizedBox(height: 8.h),
                InkWell(
                  key: const Key('ecash-mints'),
                  onTap: () async {
                    await showEcashMintPicker(context, _service);
                    await _load();
                  },
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          profile.isTestMint
                              ? 'Default mint: ${_service.mintList.active.name} (test)'
                              : 'Default mint: ${_service.mintList.active.name.isEmpty ? profile.host : _service.mintList.active.name}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.caption,
                        ),
                      ),
                      Text(
                        'Mints',
                        style: AppText.caption.copyWith(
                          color: AppColors.textPrimary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Icon(
                        Iconsax.arrow_right_3,
                        size: 14.sp,
                        color: AppColors.textPrimary,
                      ),
                    ],
                  ),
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
            children: [
              for (final (i, a)
                  in [
                    (
                      const Key('ecash-action-mint'),
                      Iconsax.add,
                      'Add',
                      () => _open(EcashMintScreen(service: _service)),
                    ),
                    (
                      const Key('ecash-action-send'),
                      Iconsax.arrow_up_3,
                      'Send',
                      () => _open(EcashSendScreen(service: _service)),
                    ),
                    (
                      const Key('ecash-action-receive'),
                      Iconsax.arrow_down,
                      'Receive',
                      () => _open(EcashReceiveScreen(service: _service)),
                    ),
                    (
                      const Key('ecash-action-melt'),
                      Iconsax.flash_1,
                      'Withdraw',
                      () => _open(EcashMeltScreen(service: _service)),
                    ),
                  ].indexed) ...[
                if (i > 0) SizedBox(width: 8.w),
                Expanded(
                  child: SabiActionPill(
                    key: a.$1,
                    icon: a.$2,
                    label: a.$3,
                    onTap: a.$4,
                    background: AppColors.surfaceElevated,
                  ),
                ),
              ],
            ],
          ),
          // Sako (ecash by SMS): only in SABI_SAKO_BETA builds.
          Consumer(
            builder: (context, ref, _) {
              if (!ref.watch(sakoEnabledProvider)) {
                return const SizedBox.shrink();
              }
              final l = AppLocalizations.of(context)!;
              return Padding(
                padding: EdgeInsets.only(top: 16.h),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: SabiSecondaryButton(
                            key: const Key('ecash-sako-send'),
                            label: l.sakoEntrySend,
                            icon: Iconsax.message,
                            onPressed: () => _open(const SakoSendScreen()),
                          ),
                        ),
                        SizedBox(width: 10.w),
                        Expanded(
                          child: SabiSecondaryButton(
                            key: const Key('ecash-sako-receive'),
                            label: l.sakoEntryReceive,
                            icon: Iconsax.document_download,
                            onPressed: () => _open(const SakoReceiveScreen()),
                          ),
                        ),
                      ],
                    ),
                    TextButton(
                      key: const Key('ecash-sako-sent'),
                      onPressed: () => _open(const SakoSentScreen()),
                      child: Text(l.sakoEntrySent),
                    ),
                    TextButton(
                      key: const Key('ecash-sako-debug'),
                      onPressed: () => _open(const SakoDebugScreen()),
                      child: const Text('Sako SMS (debug)'),
                    ),
                  ],
                ),
              );
            },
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
                  // Old rows without a flag were all on the test mint.
                  testMint: e.testMint ?? true,
                ),
              ),
        ],
      ),
    );
  }
}

class _MenuOption extends StatelessWidget {
  const _MenuOption({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => SabiCard(
    onTap: onTap,
    padding: EdgeInsets.symmetric(horizontal: 14.w, vertical: 12.h),
    child: Row(
      children: [
        SabiToneIcon(icon: icon, tone: SabiTone.purple),
        SizedBox(width: 12.w),
        Expanded(child: Text(label, style: AppText.title)),
      ],
    ),
  );
}

/// Offers wallets with separate (older) ecash words the move onto the main
/// recovery phrase.
class EcashUseOnePhraseCard extends StatelessWidget {
  const EcashUseOnePhraseCard({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => SabiCard(
    key: const Key('ecash-use-one-phrase'),
    onTap: onTap,
    padding: EdgeInsets.symmetric(horizontal: 14.w, vertical: 12.h),
    child: Row(
      children: [
        const SabiToneIcon(icon: Iconsax.shield_tick, tone: SabiTone.green),
        SizedBox(width: 12.w),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Use one recovery phrase', style: AppText.title),
              SizedBox(height: 2.h),
              Text(
                'Move your Ecash to your main recovery phrase, so you only '
                'need one backup.',
                style: AppText.caption,
              ),
            ],
          ),
        ),
        Icon(Iconsax.arrow_right_3, size: 18.sp, color: AppColors.textMuted),
      ],
    ),
  );
}

/// Shown on the Ecash screen while the recovery words are not backed up.
class EcashNotBackedUpBanner extends StatelessWidget {
  const EcashNotBackedUpBanner({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => SabiCard(
    key: const Key('ecash-not-backed-up'),
    onTap: onTap,
    padding: EdgeInsets.symmetric(horizontal: 14.w, vertical: 12.h),
    borderColor: AppColors.accentRed.withValues(alpha: 0.4),
    child: Row(
      children: [
        const SabiToneIcon(icon: Iconsax.shield_cross, tone: SabiTone.red),
        SizedBox(width: 12.w),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Ecash not backed up', style: AppText.title),
              SizedBox(height: 2.h),
              Text(
                'Back up your 12 ecash recovery words so you can get your '
                'ecash back if you lose this phone.',
                style: AppText.caption,
              ),
            ],
          ),
        ),
        Icon(Iconsax.arrow_right_3, size: 18.sp, color: AppColors.textMuted),
      ],
    ),
  );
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
    showSabiBottomSheet<void>(
      context: context,
      padding: EdgeInsets.zero,
      builder:
          (ctx) => SafeArea(
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(20.w, 4.h, 20.w, 20.h),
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
                      if (entry.mintUrl != null)
                        SabiDetail(
                          'Mint',
                          testMint
                              ? 'Test mint'
                              : entry.mintUrl!.replaceFirst(
                                RegExp(r'^https://'),
                                '',
                              ),
                        )
                      else if (testMint)
                        const SabiDetail('Mint', 'Test mint'),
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
