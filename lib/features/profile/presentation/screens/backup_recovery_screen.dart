import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/services/secure_storage_service.dart';
import 'package:sabi_wallet/core/services/seed_phrase_security.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi_controls.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi_payment.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi_surfaces.dart';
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
  void _refresh() => setState(() => _status = _storage.getBackupStatus());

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
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            const SabiTopBar(title: 'Backup & recovery'),
            Expanded(
              child: FutureBuilder<String?>(
                future: _status,
                builder: (context, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done) {
                    return const Center(
                      child: CircularProgressIndicator(
                        color: AppColors.primary,
                      ),
                    );
                  }
                  // Only a verified recovery phrase counts as a backup.
                  final backedUp = snapshot.data == 'seed';
                  return ListView(
                    padding: EdgeInsets.fromLTRB(20.w, 12.h, 20.w, 24.h),
                    children: [
                      _StatusCard(backedUp: backedUp),
                      SizedBox(height: 20.h),
                      if (!backedUp) ...[
                        SabiButton(
                          label: 'Back up now',
                          icon: Iconsax.shield_tick,
                          onPressed: _startBackup,
                        ),
                        SizedBox(height: 24.h),
                      ],
                      Text('Recovery phrase', style: AppText.title),
                      SizedBox(height: 10.h),
                      SabiCard(
                        onTap: _viewPhrase,
                        child: Row(
                          children: [
                            const SabiToneIcon(
                              icon: Iconsax.key,
                              tone: SabiTone.purple,
                            ),
                            SizedBox(width: 14.w),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'View recovery phrase',
                                    style: AppText.title,
                                  ),
                                  SizedBox(height: 2.h),
                                  Text(
                                    'You\'ll need to unlock your phone first',
                                    style: AppText.caption,
                                  ),
                                ],
                              ),
                            ),
                            Icon(
                              Iconsax.arrow_right_3,
                              size: 18.sp,
                              color: AppColors.textTertiary,
                            ),
                          ],
                        ),
                      ),
                      SizedBox(height: 16.h),
                      const SabiNotice(
                        icon: Iconsax.info_circle,
                        tone: SabiTone.neutral,
                        message:
                            'Your recovery phrase is the only way to restore '
                            'your wallet on a new phone. Sabi can\'t recover '
                            'it for you.',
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

class _StatusCard extends StatelessWidget {
  const _StatusCard({required this.backedUp});

  final bool backedUp;

  @override
  Widget build(BuildContext context) {
    final tone = backedUp ? SabiTone.green : SabiTone.red;
    return SabiCard(
      borderColor: tone.color.withValues(alpha: 0.4),
      child: Row(
        children: [
          SabiToneIcon(
            icon: backedUp ? Iconsax.shield_tick : Iconsax.shield_cross,
            tone: tone,
            size: 48.w,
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
                      : 'If you lose this phone, you lose your money. Back '
                          'up your recovery phrase now.',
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
