import 'dart:async';

import 'package:sabi_wallet/features/cashu/data/ecash_bootstrap.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi_buttons.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi_surfaces.dart';
import 'package:sabi_wallet/features/wallet/presentation/screens/home_screen.dart';
import 'package:sabi_wallet/services/breez_spark_service.dart';
import 'package:sabi_wallet/services/firebase/fcm_token_registration_service.dart';
import 'package:sabi_wallet/services/firebase/webhook_bridge_services.dart';

import '../../domain/wallet_creation_error.dart';
import '../widgets/onboarding_widgets.dart';
import 'seed_recovery_screen.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';

/// Welcome screen: create a new wallet or restore one from a recovery phrase.
class EntryScreen extends ConsumerStatefulWidget {
  const EntryScreen({super.key});

  @override
  ConsumerState<EntryScreen> createState() => _EntryScreenState();
}

class _EntryScreenState extends ConsumerState<EntryScreen> {
  bool _isLoading = false;

  Future<void> _createNewWallet() async {
    setState(() => _isLoading = true);
    try {
      await BreezSparkService.initializeSparkSDK();
      // Nostr identity and Lightning address from the same recovery phrase.
      unawaited(ensureDerivedNostrIdentity());
      await BreezSparkService.setOnboardingComplete();
      BreezWebhookBridgeService().startListening();
      FCMTokenRegistrationService().registerToken();
      if (!mounted) return;
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const HomeScreen()),
        (_) => false,
      );
    } catch (e, st) {
      final failure = WalletCreationFailure.from(e);
      LoggerService.error(
        'EntryScreen: wallet creation failed: ${failure.detail}',
        stackTrace: st,
      );
      if (!mounted) return;
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppColors.statusDanger,
          duration: Duration(seconds: kDebugMode ? 20 : 4),
          content: Text(
            kDebugMode
                ? '${failure.userMessage}\n\nDebug: ${failure.detail}'
                : failure.userMessage,
          ),
        ),
      );
    }
  }

  void _restoreWallet() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const SeedRecoveryScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bgCanvas,
      body: SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(24.w, 24.h, 24.w, 16.h),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SabiBrandMark(height: 36.h),
              const Spacer(),
              Text('Your money,\nyour control.', style: AppText.display(36.sp)),
              SizedBox(height: 12.h),
              Text(
                'Send, receive and spend Bitcoin in seconds. Nobody can '
                'block your money or freeze your account.',
                style: AppText.body.copyWith(fontSize: 15.sp),
              ),
              SizedBox(height: 28.h),
              const _Point(
                icon: Iconsax.flash_1,
                tone: SabiTone.orange,
                title: 'Instant payments',
                body: 'Pay and get paid over Lightning in seconds.',
              ),
              const _Point(
                icon: Iconsax.receipt_2,
                tone: SabiTone.neutral,
                title: 'Pay your bills',
                body: 'Airtime, data, electricity and cable TV.',
              ),
              const _Point(
                icon: Iconsax.shield_tick,
                tone: SabiTone.neutral,
                title: 'Only you hold the keys',
                body: 'Your wallet lives on this phone, not with us.',
              ),
              const Spacer(),
              SabiPrimaryButton(
                key: const ValueKey('entry_get_started'),
                label: _isLoading ? 'Creating your wallet…' : 'Get started',
                loading: _isLoading,
                onPressed: _createNewWallet,
              ),
              SizedBox(height: 10.h),
              SabiSecondaryButton(
                key: const ValueKey('entry_restore'),
                label: 'I already have a wallet',
                onPressed: _isLoading ? null : _restoreWallet,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Point extends StatelessWidget {
  const _Point({
    required this.icon,
    required this.tone,
    required this.title,
    required this.body,
  });

  final IconData icon;
  final SabiTone tone;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: 14.h),
      child: Row(
        children: [
          SabiToneIcon(icon: icon, tone: tone, size: 40.w),
          SizedBox(width: 14.w),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: AppText.title),
                SizedBox(height: 2.h),
                Text(body, style: AppText.caption),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
