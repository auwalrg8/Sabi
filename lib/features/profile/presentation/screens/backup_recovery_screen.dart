import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/services/secure_storage_service.dart';
import 'package:sabi_wallet/core/services/seed_phrase_security.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/features/cashu/presentation/providers/cashu_providers.dart';
import 'package:sabi_wallet/features/onboarding/presentation/screens/backup_choice_screen.dart';
import 'package:sabi_wallet/features/onboarding/presentation/screens/seed_phrase_screen.dart';

/// Shows whether the wallet is backed up and lets the user back it up or
/// view the recovery phrase again.
class BackupRecoveryScreen extends ConsumerStatefulWidget {
  const BackupRecoveryScreen({super.key});

  @override
  ConsumerState<BackupRecoveryScreen> createState() =>
      _BackupRecoveryScreenState();
}

class _BackupRecoveryScreenState extends ConsumerState<BackupRecoveryScreen> {
  late Future<String?> _status;

  SecureStorageService get _storage => ref.read(secureStorageServiceProvider);

  @override
  void initState() {
    super.initState();
    _status = _storage.getBackupStatus();
  }

  /// Re-read the status after returning from the backup flow.
  void _refresh() => setState(() {
    _status = _storage.getBackupStatus();
  });

  Future<void> _startBackup() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => const BackupChoiceScreen(isExistingWallet: true),
      ),
    );
    if (mounted) _refresh();
  }

  Future<void> _viewPhrase() async {
    // Require the device lock (or app PIN) before showing the phrase.
    final allowed = await SeedPhraseSecurity.authenticate(context, _storage);
    if (!allowed || !mounted) return;
    // The phrase screen loads the seed from the wallet itself and shows an
    // error if it can't, so there's nothing to pre-check here.
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => const SeedPhraseScreen(isExistingWallet: true),
      ),
    );
    if (mounted) _refresh();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bgCanvas,
      body: SafeArea(
        child: Column(
          children: [
            const SabiTopBar(title: 'Backup & recovery'),
            Expanded(
              child: FutureBuilder<String?>(
                future: _status,
                builder: (context, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done) {
                    return Padding(
                      padding: EdgeInsets.fromLTRB(20.w, 12.h, 20.w, 0),
                      child: const SabiSkeletonList(count: 3),
                    );
                  }
                  // Only a verified recovery phrase counts as a backup.
                  final backedUp = snapshot.data == 'seed';
                  final phrase =
                      ref.watch(oneRecoveryPhraseStatusProvider).valueOrNull;
                  return ListView(
                    padding: EdgeInsets.fromLTRB(20.w, 12.h, 20.w, 24.h),
                    children: [
                      _StatusCard(backedUp: backedUp),
                      if (phrase != null && phrase.hasMainPhrase) ...[
                        SizedBox(height: 12.h),
                        _CoversCard(
                          ecash: phrase.ecashDerived,
                          nostrDerived: phrase.nostrDerived,
                          nostrImported: phrase.nostrImported,
                        ),
                      ],
                      SizedBox(height: 20.h),
                      const SabiSectionLabel('Why back up'),
                      SabiCard(
                        child: Column(
                          children: const [
                            _WhyRow(
                              icon: Iconsax.mobile,
                              text:
                                  'Lose or break this phone and the 12 words '
                                  'bring your wallet back on a new one.',
                            ),
                            _WhyRow(
                              icon: Iconsax.lock_1,
                              text:
                                  'Only you hold them. Sabi never sees them '
                                  'and can\'t recover them for you.',
                            ),
                            _WhyRow(
                              icon: Iconsax.edit_2,
                              text:
                                  'Write them on paper, in order, and keep it '
                                  'somewhere safe and offline.',
                              last: true,
                            ),
                          ],
                        ),
                      ),
                      SizedBox(height: 24.h),
                      if (!backedUp) ...[
                        SabiPrimaryButton(
                          key: const Key('backup_start'),
                          label: 'Back up now',
                          icon: Iconsax.shield_tick,
                          onPressed: _startBackup,
                        ),
                        SizedBox(height: 12.h),
                      ],
                      // The phrase sits behind the device lock or app PIN.
                      backedUp
                          ? SabiPrimaryButton(
                            key: const Key('backup_show_phrase'),
                            label: 'Show recovery phrase',
                            icon: Iconsax.eye,
                            onPressed: _viewPhrase,
                          )
                          : SabiSecondaryButton(
                            key: const Key('backup_show_phrase'),
                            label: 'Show recovery phrase',
                            icon: Iconsax.eye,
                            onPressed: _viewPhrase,
                          ),
                      SizedBox(height: 10.h),
                      Text(
                        'You\'ll unlock with your PIN or fingerprint first.',
                        textAlign: TextAlign.center,
                        style: AppText.caption,
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WhyRow extends StatelessWidget {
  const _WhyRow({required this.icon, required this.text, this.last = false});

  final IconData icon;
  final String text;
  final bool last;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: last ? 0 : 14.h),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20.sp, color: AppColors.textPrimary),
          SizedBox(width: 12.w),
          Expanded(child: Text(text, style: AppText.body)),
        ],
      ),
    );
  }
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({required this.backedUp});

  final bool backedUp;

  @override
  Widget build(BuildContext context) {
    final color = backedUp ? AppColors.statusSuccess : AppColors.statusDanger;
    return SabiCard(
      child: Row(
        children: [
          Container(
            width: 48.w,
            height: 48.w,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.14),
              shape: BoxShape.circle,
            ),
            child: Icon(
              backedUp ? Iconsax.shield_tick : Iconsax.shield_cross,
              color: color,
              size: 22.sp,
            ),
          ),
          SizedBox(width: 14.w),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  backedUp ? 'Wallet backed up' : 'Not backed up yet',
                  style: AppText.title,
                ),
                SizedBox(height: 4.h),
                Text(
                  backedUp
                      ? 'You wrote down your recovery phrase and checked it.'
                      : 'Take two minutes to write down your recovery '
                          'phrase. It keeps your money safe.',
                  style: AppText.caption,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// What the recovery phrase brings back on a new phone
/// (docs/ONE_RECOVERY_PHRASE.md).
class _CoversCard extends StatelessWidget {
  const _CoversCard({
    required this.ecash,
    required this.nostrDerived,
    required this.nostrImported,
  });

  final bool ecash;
  final bool nostrDerived;
  final bool nostrImported;

  @override
  Widget build(BuildContext context) {
    final covered = [
      'your Bitcoin',
      if (ecash) 'your Ecash',
      if (nostrDerived) 'your Nostr identity and Lightning address',
    ];
    final list =
        covered.length == 1
            ? covered.first
            : '${covered.sublist(0, covered.length - 1).join(', ')} and '
                '${covered.last}';
    return SabiCard(
      key: const Key('backup_covers'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('This phrase brings back $list.', style: AppText.body),
          if (!ecash) ...[
            SizedBox(height: 8.h),
            Text(
              'Your Ecash still has its own recovery words. In Ecash, choose '
              '"Use one recovery phrase" to move it here.',
              style: AppText.caption,
            ),
          ],
          if (nostrImported) ...[
            SizedBox(height: 8.h),
            Text(
              'Your Nostr identity was imported, so this phrase does not '
              'bring it back. Keep its private key (nsec) safe as well.',
              style: AppText.caption,
            ),
          ],
        ],
      ),
    );
  }
}
