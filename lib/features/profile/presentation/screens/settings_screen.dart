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
import 'package:sabi_wallet/core/widgets/sabi/sabi_pin_sheet.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/features/profile/presentation/providers/settings_provider.dart';
import 'package:sabi_wallet/features/profile/presentation/screens/change_pin_screen.dart';
import 'package:sabi_wallet/features/settings/presentation/screens/notification_settings_screen.dart';
import 'package:sabi_wallet/features/trade/presentation/widgets/chat_settings_section.dart';
import 'package:sabi_wallet/l10n/app_localizations.dart';
import 'package:sabi_wallet/services/wallet_reset_service.dart';
import 'package:sabi_wallet/l10n/language_provider.dart';
import 'package:sabi_wallet/features/profile/presentation/widgets/stable_balance.dart';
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
        backgroundColor: success ? AppColors.statusSuccess : null,
        content: Text(
          message,
          style: success ? const TextStyle(color: AppColors.textPrimary) : null,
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
    final confirmed = await showSabiConfirmSheet(
      context: context,
      icon: Iconsax.unlock,
      title: 'Turn off your PIN?',
      body:
          'Anyone holding your unlocked phone could open Sabi and send '
          'money without a PIN. Biometric login will also be turned off.',
      confirmLabel: 'Turn off PIN',
    );
    if (!confirmed || !mounted) return;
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
      final confirmed = await showSabiConfirmSheet(
        context: context,
        icon: Iconsax.dollar_circle,
        title: 'Turn on Stable Balance?',
        body:
            'Bitcoin you receive will be converted to USDB, a dollar '
            'stablecoin, so its value doesn\'t move with the Bitcoin '
            'price. Your balance will show in USDB.',
        confirmLabel: 'Turn on',
        danger: false,
      );
      if (!confirmed) return;
    }
    final ok = await applyStableBalance(ref, value);
    if (!ok && mounted) {
      _toast(
        'Couldn\'t update Stable Balance. Check your connection and try '
        'again.',
      );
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

  /// "Reset wallet and delete my data": warns, makes the user type RESET,
  /// wipes the phone and closes the app (the next launch is onboarding).
  Future<void> _resetWallet() async {
    final l10n = AppLocalizations.of(context)!;
    final controller = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder:
          (ctx) => StatefulBuilder(
            builder:
                (ctx, setLocal) => AlertDialog(
                  key: const ValueKey('reset_wallet_dialog'),
                  backgroundColor: AppColors.surfaceCard,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppRadius.card),
                  ),
                  title: Text(l10n.resetWalletConfirmTitle, style: AppText.h2),
                  content: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(l10n.resetWalletConfirmBody, style: AppText.body),
                        SizedBox(height: 16.h),
                        TextField(
                          key: const ValueKey('reset_wallet_input'),
                          controller: controller,
                          autocorrect: false,
                          textCapitalization: TextCapitalization.characters,
                          onChanged: (_) => setLocal(() {}),
                          decoration: InputDecoration(
                            hintText: l10n.resetWalletTypePrompt,
                          ),
                        ),
                      ],
                    ),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: Text(l10n.cancel),
                    ),
                    TextButton(
                      key: const ValueKey('reset_wallet_confirm'),
                      onPressed:
                          controller.text.trim().toUpperCase() == 'RESET'
                              ? () => Navigator.pop(ctx, true)
                              : null,
                      child: Text(
                        l10n.resetWalletConfirmAction,
                        style: TextStyle(
                          color: AppColors.statusDanger,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
          ),
    );
    controller.dispose();
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    try {
      await WalletResetService().wipe();
    } catch (e) {
      LoggerService.warn('Wallet reset failed: ${e.runtimeType}');
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(l10n.resetWalletFailed)));
      return;
    }
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder:
          (ctx) => PopScope(
            canPop: false,
            child: AlertDialog(
              backgroundColor: AppColors.surfaceCard,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadius.card),
              ),
              title: Text(l10n.resetWalletDoneTitle, style: AppText.h2),
              content: Text(l10n.resetWalletDoneBody, style: AppText.body),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: Text(l10n.done),
                ),
              ],
            ),
          ),
    );
    // Close the app: the old wallet is still in memory, and the next launch
    // finds no wallet and starts onboarding.
    await SystemNavigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsNotifierProvider);
    final l10n = AppLocalizations.of(context)!;

    return Scaffold(
      backgroundColor: AppColors.bgCanvas,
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
                          title: 'Language',
                          value: settings.language,
                          onTap: () => _pickLanguage(settings.language),
                        ),
                        SabiSettingsRow(
                          icon: Iconsax.notification,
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
                          key: const ValueKey('setting_show_ecash'),
                          icon: Iconsax.coin_1,
                          title: 'Show Ecash',
                          subtitle: 'Cashu wallet on Home and Wallet',
                          value: settings.showEcash,
                          onChanged:
                              (v) => ref
                                  .read(settingsNotifierProvider.notifier)
                                  .setShowEcash(v),
                        ),
                        SabiSettingsRow.toggle(
                          icon: Iconsax.dollar_circle,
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
                        borderRadius: BorderRadius.circular(AppRadius.card.r),
                        color: AppColors.textPrimary.withValues(
                          alpha: _highlightMessages ? 0.06 : 0,
                        ),
                      ),
                      child: const ChatSettingsSection(),
                    ),
                    SizedBox(height: 24.h),
                    SabiSettingsGroup(
                      title: 'Your data',
                      children: [
                        SabiSettingsRow(
                          key: const ValueKey('setting_reset_wallet'),
                          icon: Iconsax.trash,
                          title: l10n.resetWalletTitle,
                          subtitle: l10n.resetWalletSubtitle,
                          danger: true,
                          onTap: _busy ? null : _resetWallet,
                        ),
                      ],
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
