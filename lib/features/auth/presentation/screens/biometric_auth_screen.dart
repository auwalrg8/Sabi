import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:local_auth/local_auth.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/services/secure_storage_service.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi_pin_pad.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi_surfaces.dart';
import 'package:sabi_wallet/features/wallet/presentation/screens/home_screen.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';

/// App lock screen shown at start-up when a wallet exists. Goes straight to
/// Home when no PIN is set; otherwise asks for the PIN (or biometrics, if
/// the user turned them on in Settings).
class BiometricAuthScreen extends ConsumerStatefulWidget {
  const BiometricAuthScreen({super.key});

  @override
  ConsumerState<BiometricAuthScreen> createState() =>
      _BiometricAuthScreenState();
}

class _BiometricAuthScreenState extends ConsumerState<BiometricAuthScreen> {
  final LocalAuthentication _localAuth = LocalAuthentication();
  String _pin = '';
  String? _error;
  bool _loading = true;
  bool _checking = false;
  bool _biometricsOn = false;
  Duration? _lockedFor;
  Timer? _lockTimer;

  SecureStorageService get _storage => ref.read(secureStorageServiceProvider);

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    _lockTimer?.cancel();
    super.dispose();
  }

  Future<void> _init() async {
    if (!await _storage.hasPinCode()) {
      if (mounted) _openHome();
      return;
    }
    final locked = await _storage.pinLockRemaining();
    // Read the flag from storage: the settings provider loads it
    // asynchronously and may not have it yet this early.
    final enabled = await _storage.isBiometricEnabled();
    var available = false;
    if (enabled) {
      try {
        available =
            await _localAuth.canCheckBiometrics &&
            await _localAuth.isDeviceSupported();
      } catch (e) {
        LoggerService.warn('Biometric check error: $e');
      }
    }
    if (!mounted) return;
    setState(() {
      _loading = false;
      _biometricsOn = enabled && available;
    });
    if (locked != null) _startLock(locked);
    if (_biometricsOn) _useBiometrics();
  }

  Future<void> _useBiometrics() async {
    try {
      final ok = await _localAuth.authenticate(
        localizedReason: 'Unlock your Sabi wallet',
        options: const AuthenticationOptions(
          stickyAuth: true,
          biometricOnly: true,
        ),
      );
      if (ok && mounted) {
        await _storage.resetPinAttempts();
        if (mounted) _openHome();
      }
    } catch (e) {
      LoggerService.warn('Biometric auth error: $e');
    }
  }

  void _onDigit(String digit) {
    if (_checking || _lockedFor != null || _pin.length >= sabiPinLength) {
      return;
    }
    setState(() {
      _error = null;
      _pin += digit;
    });
    if (_pin.length == sabiPinLength) _submit();
  }

  void _onDelete() {
    if (_pin.isEmpty) return;
    setState(() => _pin = _pin.substring(0, _pin.length - 1));
  }

  Future<void> _submit() async {
    setState(() => _checking = true);
    final result = await _storage.attemptPin(_pin);
    if (!mounted) return;
    if (result.ok) {
      _openHome();
      return;
    }
    HapticFeedback.heavyImpact();
    setState(() {
      _checking = false;
      _pin = '';
      _error = result.message;
    });
    if (result.lockedFor != null) _startLock(result.lockedFor!);
  }

  void _startLock(Duration lockedFor) {
    _lockTimer?.cancel();
    final until = DateTime.now().add(lockedFor);
    void tick() {
      final left = until.difference(DateTime.now());
      if (left <= Duration.zero) {
        _lockTimer?.cancel();
        setState(() {
          _lockedFor = null;
          _error = null;
        });
      } else {
        setState(() {
          _lockedFor = left;
          _error = 'Too many wrong PINs. ${PinAttempt.waitText(left)}';
        });
      }
    }

    tick();
    _lockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) tick();
    });
  }

  void _openHome() {
    Navigator.of(
      context,
    ).pushReplacement(MaterialPageRoute(builder: (_) => const HomeScreen()));
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(
        backgroundColor: AppColors.background,
        body: Center(
          child: CircularProgressIndicator(color: AppColors.primary),
        ),
      );
    }

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: SabiPinEntry(
          title: 'Welcome back',
          subtitle: 'Enter your PIN to unlock your wallet',
          entered: _pin.length,
          error: _error,
          enabled: !_checking && _lockedFor == null,
          onDigit: _onDigit,
          onDelete: _onDelete,
          footer: Row(
            mainAxisAlignment:
                _biometricsOn
                    ? MainAxisAlignment.spaceBetween
                    : MainAxisAlignment.center,
            children: [
              if (_biometricsOn)
                TextButton.icon(
                  onPressed: _useBiometrics,
                  icon: Icon(
                    Iconsax.finger_scan,
                    color: AppColors.primary,
                    size: 20.sp,
                  ),
                  label: Text(
                    'Use biometrics',
                    style: AppText.label.copyWith(color: AppColors.primary),
                  ),
                ),
              TextButton(
                onPressed: () => showForgotPinSheet(context),
                child: Text(
                  'Forgot PIN?',
                  style: AppText.label.copyWith(color: AppColors.textSecondary),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Explains what to do when the app PIN is forgotten. The PIN is only stored
/// on this phone, so the way back in is the recovery phrase.
Future<void> showForgotPinSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder:
        (ctx) => SafeArea(
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(24.w, 28.h, 24.w, 16.h),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SabiToneIcon(icon: Iconsax.key, size: 52.w),
                SizedBox(height: 16.h),
                Text('Forgot your PIN?', style: AppText.h2),
                SizedBox(height: 8.h),
                Text(
                  'Your PIN only lives on this phone, so Sabi can\'t reset '
                  'it for you. Your money is safe as long as you have your '
                  'recovery phrase.',
                  style: AppText.body,
                ),
                SizedBox(height: 16.h),
                const _Step(
                  number: 1,
                  text:
                      'Find the recovery words you wrote down when you backed up.',
                ),
                const _Step(
                  number: 2,
                  text: 'Uninstall and reinstall Sabi, or clear its app data.',
                ),
                const _Step(
                  number: 3,
                  text:
                      'Tap "I already have a wallet", enter your words, '
                      'then create a new PIN.',
                ),
                SizedBox(height: 8.h),
                const SabiNotice(
                  icon: Iconsax.warning_2,
                  tone: SabiTone.red,
                  message:
                      'Without your recovery phrase, removing the app means '
                      'losing your money. Keep trying your PIN instead.',
                ),
                SizedBox(height: 16.h),
                SizedBox(
                  width: double.infinity,
                  child: TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: Text('Got it', style: AppText.label),
                  ),
                ),
              ],
            ),
          ),
        ),
  );
}

class _Step extends StatelessWidget {
  const _Step({required this.number, required this.text});

  final int number;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: 12.h),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 24.w,
            height: 24.w,
            alignment: Alignment.center,
            decoration: const BoxDecoration(
              color: AppColors.surfaceElevated,
              shape: BoxShape.circle,
            ),
            child: Text(
              '$number',
              style: AppText.caption.copyWith(
                color: AppColors.textPrimary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          SizedBox(width: 12.w),
          Expanded(child: Text(text, style: AppText.body)),
        ],
      ),
    );
  }
}
