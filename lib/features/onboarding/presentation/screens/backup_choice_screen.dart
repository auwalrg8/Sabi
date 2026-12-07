import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi_controls.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi_surfaces.dart';

import '../providers/onboarding_provider.dart';
import '../providers/wallet_creation_helper.dart';
import '../widgets/onboarding_widgets.dart';
import 'seed_phrase_screen.dart';

/// Introduces the recovery phrase backup and makes the user
/// acknowledge the responsibilities that come with it before revealing it.
///
/// [isExistingWallet] is true when backing up a wallet that already exists
/// (from Home or Settings) rather than during first-time onboarding.
class BackupChoiceScreen extends ConsumerStatefulWidget {
  final bool isExistingWallet;

  const BackupChoiceScreen({super.key, this.isExistingWallet = false});

  @override
  ConsumerState<BackupChoiceScreen> createState() => _BackupChoiceScreenState();
}

class _BackupChoiceScreenState extends ConsumerState<BackupChoiceScreen> {
  static const _acknowledgements = [
    'If I lose my recovery phrase, I lose my money. Nobody can recover it '
        'for me.',
    'Sabi will never ask for my recovery phrase. Anyone who asks is trying '
        'to steal from me.',
    'I\'m somewhere private and nobody can see my screen.',
  ];

  final List<bool> _checked = List.filled(_acknowledgements.length, false);
  bool _isLoading = false;
  String? _error;

  bool get _allChecked => _checked.every((c) => c);

  Future<void> _onContinue() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });

    ref
        .read(onboardingNotifierProvider.notifier)
        .setBackupMethod(BackupMethod.seedPhrase);

    final ok = await WalletCreationHelper.createWalletWithBackupType(
      ref: ref,
      backupType: 'seed',
    );

    if (!mounted) return;
    setState(() => _isLoading = false);

    if (!ok) {
      setState(
        () => _error = 'We couldn\'t load your wallet. Please try again.',
      );
      return;
    }

    Navigator.push(
      context,
      MaterialPageRoute(
        builder:
            (_) => SeedPhraseScreen(isExistingWallet: widget.isExistingWallet),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return OnboardingScaffold(
      title: 'Back up wallet',
      bottom: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_error != null) ...[
            SabiNotice(
              message: _error!,
              icon: Iconsax.warning_2,
              tone: SabiTone.red,
            ),
            SizedBox(height: 12.h),
          ],
          SabiButton(
            label: 'Show my recovery phrase',
            icon: Iconsax.eye,
            loading: _isLoading,
            onPressed: _allChecked ? _onContinue : null,
          ),
        ],
      ),
      children: [
        const OnboardingIntro(
          icon: Iconsax.shield_tick,
          title: 'Your recovery phrase',
          body:
              'A list of 12 words (24 on older wallets) that can restore your '
              'wallet on any phone. If you lose or change your phone, it\'s '
              'the only way to get your money back.',
        ),
        SizedBox(height: 20.h),
        const OnboardingTips(
          title: 'How to keep it safe',
          tips: [
            'Write it on paper, in order',
            'Never take a screenshot or save it online',
            'Keep copies in more than one safe place',
          ],
        ),
        SizedBox(height: 24.h),
        Text('Before you continue', style: AppText.title),
        SizedBox(height: 12.h),
        for (var i = 0; i < _acknowledgements.length; i++)
          OnboardingCheckTile(
            text: _acknowledgements[i],
            checked: _checked[i],
            onChanged: (v) => setState(() => _checked[i] = v),
          ),
      ],
    );
  }
}
