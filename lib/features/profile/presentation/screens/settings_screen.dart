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
import 'package:sabi_wallet/core/widgets/sabi/sabi_payment.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi_pin_sheet.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi_settings.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi_surfaces.dart';
import 'package:sabi_wallet/features/profile/presentation/providers/settings_provider.dart';
import 'package:sabi_wallet/features/profile/presentation/screens/change_pin_screen.dart';
import 'package:sabi_wallet/features/settings/presentation/screens/notification_settings_screen.dart';
import 'package:sabi_wallet/features/trade/presentation/widgets/chat_settings_section.dart';
import 'package:sabi_wallet/l10n/app_localizations.dart';
import 'package:sabi_wallet/l10n/language_provider.dart';
import 'package:sabi_wallet/services/breez_spark_service.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';

/// A section of [SettingsScreen] other screens can open it at.
enum SettingsSection { messages }

/// Security (PIN, biometrics), app preferences and chat (Messages).
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key, this.initialSection});

  /// Scrolled into view and briefly highlighted when the screen opens
  /// (e.g. the gear in Trade > Messages opens [SettingsSection.messages]).
  final SettingsSection? initialSection;

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  bool _hasPinCode = false;
  bool _busy = false;
  final _messagesKey = GlobalKey();
  bool _highlightMessages = false;
  Timer? _highlightTimer;

  SecureStorageService get _storage => ref.read(secureStorageServiceProvider);

  @override
  void initState() {
    super.initState();
    _checkPinCode();
    if (widget.initialSection == SettingsSection.messages) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _showMessages());
    }
  }

  @override
  void dispose() {
    _highlightTimer?.cancel();
    super.dispose();
  }

  Future<void> _showMessages() async {
    final target = _messagesKey.currentContext;
    if (!mounted || target == null) return;
    setState(() => _highlightMessages = true);
    _highlightTimer = Timer(const Duration(milliseconds: 1600), () {
      if (mounted) setState(() => _highlightMessages = false);
    });
    await Scrollable.ensureVisible(
      target,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOut,
    );
  }

  Future<void> _checkPinCode() async {
    final hasPin = await _storage.hasPinCode();
    if (mounted) setState(() => _hasPinCode = hasPin);
  }

  void _toast(String message, {bool success = false}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: success ? AppColors.accentGreen : null,
        content: Text(
          message,
          style: success ? const TextStyle(color: AppColors.onPrimary) : null,
        ),
      ),
    );
  }

  Future<void> _openPinScreen() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ChangePinScreen(isCreate: !_hasPinCode),
      ),
    );
    _checkPinCode();
  }

  Future<void> _disablePin() async {
    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      builder:
          (ctx) => _ConfirmSheet(
            icon: Iconsax.unlock,
            title: 'Turn off your PIN?',
            body:
                'Anyone holding your unlocked phone could open Sabi and send '
                'money without a PIN. Biometric login will also be turned '
                'off.',
            confirmLabel: 'Turn off PIN',
          ),
    );
    if (confirmed != true || !mounted) return;
    // The PIN guards bigger payments, so only its owner may turn it off.
    final ok = await sabiConfirmPin(
      context,
      _storage,
      message: 'Enter your PIN to turn it off.',
    );
    if (!ok) return;
    await _storage.deletePinCode();
    await ref.read(settingsNotifierProvider.notifier).toggleBiometric(false);
    if (!mounted) return;
    setState(() => _hasPinCode = false);
    _toast('PIN turned off', success: true);
  }

  Future<void> _setBiometrics(bool value) async {
    final notifier = ref.read(settingsNotifierProvider.notifier);
    if (!value) {
      await notifier.toggleBiometric(false);
      return;
    }
    // Biometrics unlock the PIN lock screen, so a PIN must exist first.
    if (!_hasPinCode) {
      _toast('Create a PIN first, then turn on biometric login');
      return;
    }
    setState(() => _busy = true);
    try {
      final localAuth = LocalAuthentication();
      final available =
          await localAuth.canCheckBiometrics &&
          await localAuth.isDeviceSupported();
      if (!available) {
        _toast('This phone has no fingerprint or face unlock set up');
        return;
      }
      final ok = await localAuth.authenticate(
        localizedReason: 'Confirm to turn on biometric login',
        options: const AuthenticationOptions(
          biometricOnly: true,
          stickyAuth: true,
        ),
      );
      if (ok) await notifier.toggleBiometric(true);
    } on PlatformException catch (e) {
      LoggerService.warn('Biometric enable failed: $e');
      if (mounted) _toast('Couldn\'t turn on biometric login. Try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setStableBalance(bool value) async {
    if (value) {
      final confirmed = await showModalBottomSheet<bool>(
        context: context,
        builder:
            (ctx) => const _ConfirmSheet(
              icon: Iconsax.dollar_circle,
              title: 'Turn on Stable Balance?',
              body:
                  'Bitcoin you receive will be converted to USDB, a dollar '
                  'stablecoin, so its value doesn\'t move with the Bitcoin '
                  'price. Your balance will show in USDB.',
              confirmLabel: 'Turn on',
              danger: false,
            ),
      );
      if (confirmed != true) return;
    }
    final notifier = ref.read(settingsNotifierProvider.notifier);
    await notifier.toggleStableBalance(value);

    // Apply to the SDK now (it is re-applied on every start too). On
    // failure, revert the switch so it never shows a state the wallet is
    // not in.
    try {
      await BreezSparkService.setStableBalanceActive(value);
    } catch (e) {
      LoggerService.warn('Failed to notify Breez SDK about stable balance: $e');
      await notifier.toggleStableBalance(!value);
      await BreezSparkService.setStableBalanceActive(!value).catchError((_) {});
      if (mounted) {
        _toast(
          'Couldn\'t update Stable Balance. Check your connection and try '
          'again.',
        );
      }
    }
  }

  Future<void> _pickLanguage(String current) async {
    final picked = await showSabiChoiceSheet<String>(
      context: context,
      title: 'Language',
      selected: current,
      options: const [
        ('English', 'English', null),
        ('Hausa', 'Hausa', null),
        ('Yoruba', 'Yorùbá', null),
      ],
    );
    if (picked == null || picked == current) return;
    await ref.read(settingsNotifierProvider.notifier).setLanguage(picked);
    ref.read(languageProvider.notifier).setLanguage(picked);
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsNotifierProvider);
    final l10n = AppLocalizations.of(context)!;

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            SabiTopBar(title: l10n.settings),
            Expanded(
              // Not lazy: the Messages group must exist to scroll to it.
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(20.w, 12.h, 20.w, 32.h),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SabiSettingsGroup(
                      title: 'Security',
                      children: [
                        SabiSettingsRow(
                          icon: Iconsax.lock_1,
                          title: _hasPinCode ? 'Change PIN' : 'Create PIN',
                          subtitle:
                              _hasPinCode
                                  ? null
                                  : 'Protect your wallet and bigger payments',
                          onTap: _openPinScreen,
                        ),
                        SabiSettingsRow.toggle(
                          icon: Iconsax.finger_scan,
                          tone: SabiTone.green,
                          title: 'Biometric login',
                          subtitle:
                              _hasPinCode
                                  ? 'Unlock with fingerprint or face'
                                  : 'Create a PIN first',
                          value: settings.biometricEnabled && _hasPinCode,
                          onChanged:
                              _busy || !_hasPinCode ? null : _setBiometrics,
                        ),
                        if (_hasPinCode)
                          SabiSettingsRow(
                            icon: Iconsax.unlock,
                            title: 'Turn off PIN',
                            danger: true,
                            onTap: _disablePin,
                          ),
                      ],
                    ),
                    SizedBox(height: 24.h),
                    SabiSettingsGroup(
                      title: l10n.preferences,
                      children: [
                        SabiSettingsRow(
                          icon: Iconsax.language_square,
                          tone: SabiTone.purple,
                          title: 'Language',
                          value: settings.language,
                          onTap: () => _pickLanguage(settings.language),
                        ),
                        SabiSettingsRow(
                          icon: Iconsax.notification,
                          tone: SabiTone.yellow,
                          title: 'Notifications',
                          subtitle: 'Choose what Sabi alerts you about',
                          onTap:
                              () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder:
                                      (_) => const NotificationSettingsScreen(),
                                ),
                              ),
                        ),
                        SabiSettingsRow.toggle(
                          icon: Iconsax.dollar_circle,
                          tone: SabiTone.green,
                          title: 'Stable Balance (USDB)',
                          subtitle: 'Keep received money in dollars',
                          value: settings.stableBalanceEnabled,
                          onChanged: _setStableBalance,
                        ),
                      ],
                    ),
                    SizedBox(height: 24.h),
                    AnimatedContainer(
                      key: _messagesKey,
                      duration: const Duration(milliseconds: 300),
                      // Highlight drawn over the group so its layout does not
                      // move when it fades in and out.
                      foregroundDecoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14.r),
                        border: Border.all(
                          width: 1.5,
                          color: AppColors.primary.withValues(
                            alpha: _highlightMessages ? 0.9 : 0,
                          ),
                        ),
                        color: AppColors.primary.withValues(
                          alpha: _highlightMessages ? 0.08 : 0,
                        ),
                      ),
                      child: const ChatSettingsSection(),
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

/// Bottom sheet asking the user to confirm a setting change.
class _ConfirmSheet extends StatelessWidget {
  const _ConfirmSheet({
    required this.icon,
    required this.title,
    required this.body,
    required this.confirmLabel,
    this.danger = true,
  });

  final IconData icon;
  final String title;
  final String body;
  final String confirmLabel;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(24.w, 28.h, 24.w, 16.h),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SabiToneIcon(
              icon: icon,
              tone: danger ? SabiTone.red : SabiTone.orange,
              size: 52.w,
            ),
            SizedBox(height: 16.h),
            Text(title, style: AppText.h2),
            SizedBox(height: 8.h),
            Text(body, style: AppText.body),
            SizedBox(height: 24.h),
            SizedBox(
              width: double.infinity,
              height: 52.h,
              child: FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor:
                      danger ? AppColors.accentRed : AppColors.primary,
                  foregroundColor: danger ? Colors.white : AppColors.onPrimary,
                  shape: const StadiumBorder(),
                ),
                onPressed: () => Navigator.pop(context, true),
                child: Text(
                  confirmLabel,
                  style: AppText.title.copyWith(
                    color: danger ? Colors.white : AppColors.onPrimary,
                  ),
                ),
              ),
            ),
            SizedBox(height: 4.h),
            SizedBox(
              width: double.infinity,
              child: TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text('Cancel', style: AppText.label),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
