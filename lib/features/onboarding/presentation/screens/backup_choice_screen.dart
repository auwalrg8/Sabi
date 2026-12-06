import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import '../providers/onboarding_provider.dart';
import '../providers/wallet_creation_helper.dart';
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
    'If I lose my recovery phrase, I lose access to my funds. Nobody can recover it for me.',
    'Sabi will never ask for my recovery phrase. Anyone who asks is trying to steal my funds.',
    'I am in a private place and nobody can see my screen.',
  ];

  final List<bool> _checked = List.filled(_acknowledgements.length, false);
  bool _isLoading = false;
  String? _error;

  bool get _canContinue => _checked.every((c) => c) && !_isLoading;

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
        () => _error = 'Could not prepare your wallet. Please try again.',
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
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 31.w, vertical: 29.h),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  GestureDetector(
                    onTap: () => Navigator.pop(context),
                    child: Icon(
                      Icons.arrow_back,
                      color: AppColors.textPrimary,
                      size: 24.w,
                    ),
                  ),
                  SizedBox(width: 10.w),
                  Text(
                    'Back up your wallet',
                    style: TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 18.sp,
                      fontWeight: FontWeight.w500,
                      height: 1.78,
                    ),
                  ),
                ],
              ),
              SizedBox(height: 28.h),
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildIntroCard(),
                      SizedBox(height: 24.h),
                      Text(
                        'Before you continue',
                        style: TextStyle(
                          color: AppColors.textPrimary,
                          fontSize: 14.sp,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      SizedBox(height: 12.h),
                      for (var i = 0; i < _acknowledgements.length; i++)
                        _buildAcknowledgement(i),
                      if (_error != null)
                        Padding(
                          padding: EdgeInsets.only(top: 12.h),
                          child: Text(
                            _error!,
                            style: TextStyle(
                              color: AppColors.accentRed,
                              fontSize: 12.sp,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              SizedBox(height: 16.h),
              SizedBox(
                width: double.infinity,
                height: 52.h,
                child: ElevatedButton(
                  onPressed: _canContinue ? _onContinue : null,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    disabledBackgroundColor: AppColors.disabled,
                    foregroundColor: AppColors.surface,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16.r),
                    ),
                  ),
                  child:
                      _isLoading
                          ? SizedBox(
                            width: 22.w,
                            height: 22.w,
                            child: const CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppColors.surface,
                            ),
                          )
                          : Text(
                            'Show my recovery phrase',
                            style: TextStyle(
                              fontSize: 14.sp,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildIntroCard() {
    return Container(
      padding: EdgeInsets.all(22.w),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(20.r),
        border: Border.all(color: AppColors.primary),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 48.w,
            height: 48.w,
            decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: 0.2),
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.vpn_key_outlined,
              color: AppColors.primary,
              size: 24.sp,
            ),
          ),
          SizedBox(height: 14.h),
          Text(
            'Your recovery phrase',
            style: TextStyle(
              color: AppColors.textPrimary,
              fontSize: 17.sp,
              fontWeight: FontWeight.w700,
            ),
          ),
          SizedBox(height: 10.h),
          Text(
            'Your wallet is secured by a BIP39 recovery phrase (12 words for '
            'new wallets, 24 words for older ones). It is the only way to '
            'restore your wallet if you lose or change your phone.',
            style: TextStyle(
              color: AppColors.textTertiary,
              fontSize: 12.sp,
              height: 1.7,
            ),
          ),
          SizedBox(height: 14.h),
          _buildTip(Icons.edit_outlined, 'Write it on paper, in order'),
          _buildTip(
            Icons.no_photography_outlined,
            'Never take a screenshot or store it online',
          ),
          _buildTip(
            Icons.lock_outline,
            'Keep copies in more than one safe place',
          ),
        ],
      ),
    );
  }

  Widget _buildTip(IconData icon, String text) {
    return Padding(
      padding: EdgeInsets.only(top: 8.h),
      child: Row(
        children: [
          Icon(icon, color: AppColors.accentGreen, size: 16.sp),
          SizedBox(width: 8.w),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                color: AppColors.textSecondary,
                fontSize: 12.sp,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAcknowledgement(int index) {
    return InkWell(
      onTap: () => setState(() => _checked[index] = !_checked[index]),
      borderRadius: BorderRadius.circular(12.r),
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: 6.h),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Checkbox(
              value: _checked[index],
              activeColor: AppColors.primary,
              onChanged: (v) => setState(() => _checked[index] = v ?? false),
            ),
            SizedBox(width: 4.w),
            Expanded(
              child: Padding(
                padding: EdgeInsets.only(top: 12.h),
                child: Text(
                  _acknowledgements[index],
                  style: TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 12.sp,
                    height: 1.5,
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
