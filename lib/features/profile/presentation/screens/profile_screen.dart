import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/config/app_info.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/features/send/presentation/payee_verification_widgets.dart';
import 'package:sabi_wallet/features/cashu/presentation/screens/ecash_beta_screen.dart';
import 'package:sabi_wallet/features/nostr/services/nostr_service.dart';
import 'package:sabi_wallet/features/profile/presentation/providers/settings_provider.dart';
import 'package:sabi_wallet/features/profile/presentation/screens/backup_recovery_screen.dart';
import 'package:sabi_wallet/features/profile/presentation/screens/change_pin_screen.dart';
import 'package:sabi_wallet/features/profile/presentation/screens/nostr_identity_screen.dart';
import 'package:sabi_wallet/features/profile/presentation/screens/settings_screen.dart';
import 'package:sabi_wallet/features/profile/presentation/widgets/security_status_card.dart';
import 'package:sabi_wallet/features/profile/presentation/widgets/stable_balance.dart';
import 'package:sabi_wallet/features/settings/presentation/screens/notification_settings_screen.dart';
import 'package:sabi_wallet/features/shorguard/presentation/screens/quantum_exposure_screen.dart';
import 'package:sabi_wallet/features/wallet/presentation/widgets/edit_lightning_address_modal.dart';
import 'package:sabi_wallet/l10n/language_provider.dart';
import 'package:sabi_wallet/services/breez_spark_service.dart';
import 'package:sabi_wallet/services/nostr/nostr_service.dart' as nostr_v2;
import 'package:sabi_wallet/services/rate_service.dart';
import 'package:url_launcher/url_launcher.dart';

/// Shortens a long key for display: first 12 and last 8 characters.
String shortKey(String key) =>
    key.length > 24
        ? '${key.substring(0, 12)}…${key.substring(key.length - 8)}'
        : key;

void _copy(BuildContext context, String text, String message) {
  Clipboard.setData(ClipboardData(text: text));
  HapticFeedback.lightImpact();
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 2),
      content: Text(message),
    ),
  );
}

Future<void> _push(BuildContext context, Widget screen) =>
    Navigator.push(context, MaterialPageRoute(builder: (_) => screen));

/// Opens the claim / edit Lightning address sheet.
Future<bool> _editLightningAddress(BuildContext context) async {
  final details = BreezSparkService.lightningAddressDetails;
  final result = await showEditLightningAddressModal(
    context: context,
    currentUsername: details?.username ?? '',
    hasExistingAddress: details != null,
  );
  return result == true;
}

/// Profile tab: who you are (identity card), how safe the wallet is
/// (Wallet security) and grouped links to every wallet setting.
class ProfileScreen extends ConsumerStatefulWidget {
  const ProfileScreen({super.key, this.showBackButton = true});

  /// False when shown as the Profile tab of the home shell.
  final bool showBackButton;

  @override
  ConsumerState<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends ConsumerState<ProfileScreen> {
  bool _loading = true;
  String? _npub;
  nostr_v2.NostrProfile? _profile;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      await NostrService.init();
      final npub = await NostrService.getNpub();
      if (!mounted) return;
      setState(() {
        _npub = npub;
        _profile = nostr_v2.NostrProfileService().currentProfile ?? _profile;
      });
    } catch (e) {
      LoggerService.warn('Error loading profile: $e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _refresh() async {
    ref.invalidate(walletSecurityProvider);
    await _load();
  }

  Future<void> _openIdentity() async {
    await _push(context, const NostrIdentityScreen());
    if (mounted) await _load();
  }

  Future<void> _claimAddress() async {
    final saved = await _editLightningAddress(context);
    if (saved && mounted) setState(() {});
  }

  Future<void> _openStep(SecurityStep step) async {
    final screen = switch (step) {
      SecurityStep.backup => const BackupRecoveryScreen(),
      SecurityStep.pin => const ChangePinScreen(isCreate: true),
      SecurityStep.biometrics => const SettingsScreen(),
      SecurityStep.quantum => const QuantumExposureScreen(),
    };
    await _push(context, screen);
    if (mounted) ref.invalidate(walletSecurityProvider);
  }

  @override
  Widget build(BuildContext context) {
    final security = ref.watch(walletSecurityProvider);
    final name =
        _profile?.displayName ??
        _profile?.name ??
        nostr_v2.NostrProfileService.cachedDisplayName;
    final picture =
        _profile?.picture ?? nostr_v2.NostrProfileService.cachedPicture;
    final address =
        BreezSparkService.lightningAddressDetails?.address ?? _profile?.lud16;

    return Scaffold(
      backgroundColor: AppColors.bgCanvas,
      body: SafeArea(
        child: RefreshIndicator(
          color: AppColors.textPrimary,
          backgroundColor: AppColors.surfaceCard,
          onRefresh: _refresh,
          child: ListView(
            padding: EdgeInsets.fromLTRB(20.w, 8.h, 20.w, 120.h),
            children: [
              Row(
                children: [
                  if (widget.showBackButton) ...[
                    SabiHeaderButton(
                      icon: Iconsax.arrow_left,
                      tooltip: 'Back',
                      onTap: () => Navigator.pop(context),
                    ),
                    SizedBox(width: 12.w),
                  ],
                  Expanded(child: Text('Profile', style: AppText.h1)),
                ],
              ),
              SizedBox(height: 20.h),
              ProfileIdentityCard(
                name: name,
                picture: picture,
                lightningAddress: address,
                npub: _npub,
                loading: _loading,
                onOpen: _openIdentity,
                onClaimAddress: _claimAddress,
              ),
              SizedBox(height: 16.h),
              switch (security) {
                AsyncData(:final value) => SecurityStatusCard(
                  status: value,
                  onOpen: _openStep,
                ),
                AsyncError() => const SizedBox.shrink(),
                _ => SabiSkeleton(height: 180.h, radius: AppRadius.card),
              },
              SizedBox(height: 24.h),
              ProfileMenuSection(onChanged: () => setState(() {})),
            ],
          ),
        ),
      ),
    );
  }
}

/// Top card: avatar, name, Lightning address and Nostr public key, each
/// with copy. Tapping the card opens the Nostr identity screen.
class ProfileIdentityCard extends StatelessWidget {
  const ProfileIdentityCard({
    super.key,
    required this.name,
    required this.picture,
    required this.lightningAddress,
    required this.npub,
    required this.onOpen,
    required this.onClaimAddress,
    this.loading = false,
  });

  final String? name;
  final String? picture;
  final String? lightningAddress;
  final String? npub;
  final bool loading;
  final VoidCallback onOpen;
  final VoidCallback onClaimAddress;

  @override
  Widget build(BuildContext context) {
    final shownName = (name == null || name!.trim().isEmpty) ? 'You' : name!;
    final hasAddress = lightningAddress != null && lightningAddress!.isNotEmpty;
    final hasNpub = npub != null && npub!.isNotEmpty;
    final size = 60.w;
    return SabiCard(
      key: const ValueKey('profile_identity_card'),
      padding: EdgeInsets.all(18.w),
      onTap: onOpen,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              ClipOval(
                child:
                    picture == null
                        ? SabiInitialAvatar(name: shownName, size: size)
                        : Image.network(
                          picture!,
                          width: size,
                          height: size,
                          fit: BoxFit.cover,
                          errorBuilder:
                              (_, __, ___) =>
                                  SabiInitialAvatar(name: shownName, size: size),
                        ),
              ),
              SizedBox(width: 14.w),
              Expanded(
                child:
                    loading && name == null
                        ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SabiSkeleton(width: 140.w, height: 18.h),
                            SizedBox(height: 8.h),
                            SabiSkeleton(width: 90.w, height: 12.h),
                          ],
                        )
                        : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              shownName,
                              style: AppText.h2,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            SizedBox(height: 2.h),
                            Text(
                              hasNpub ? 'View profile' : 'Set up your profile',
                              style: AppText.caption,
                            ),
                          ],
                        ),
              ),
              Icon(
                Iconsax.arrow_right_3,
                size: 18.sp,
                color: AppColors.textSecondary,
              ),
            ],
          ),
          SizedBox(height: 16.h),
          if (hasAddress)
            _CopyLine(
              key: const ValueKey('identity_lightning_address'),
              icon: Iconsax.flash_1,
              iconColor: AppColors.accentOrange,
              value: lightningAddress!,
              copyLabel: 'Copy Lightning address',
              onCopy:
                  () => _copy(
                    context,
                    lightningAddress!,
                    'Lightning address copied',
                  ),
            )
          else
            SabiPillButton(
              key: const ValueKey('claim_lightning_address'),
              label: 'Claim your Lightning address',
              icon: Iconsax.flash_1,
              expand: false,
              background: AppColors.surfaceElevated,
              foreground: AppColors.textPrimary,
              onPressed: onClaimAddress,
            ),
          if (hasNpub) ...[
            SizedBox(height: 8.h),
            _CopyLine(
              key: const ValueKey('identity_npub'),
              icon: Iconsax.key,
              value: shortKey(npub!),
              copyLabel: 'Copy Nostr public key',
              onCopy: () => _copy(context, npub!, 'Public key copied'),
            ),
          ],
        ],
      ),
    );
  }
}

/// A value on an elevated pill with a copy button.
class _CopyLine extends StatelessWidget {
  const _CopyLine({
    super.key,
    required this.icon,
    required this.value,
    required this.copyLabel,
    required this.onCopy,
    this.iconColor = AppColors.textSecondary,
  });

  final IconData icon;
  final Color iconColor;
  final String value;
  final String copyLabel;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.only(left: 14.w),
      decoration: BoxDecoration(
        color: AppColors.surfaceElevated,
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      child: Row(
        children: [
          Icon(icon, size: 16.sp, color: iconColor),
          SizedBox(width: 8.w),
          Expanded(
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.label.copyWith(color: AppColors.textPrimary),
            ),
          ),
          IconButton(
            tooltip: copyLabel,
            onPressed: onCopy,
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            icon: Icon(Iconsax.copy, size: 18.sp, color: AppColors.textPrimary),
          ),
        ],
      ),
    );
  }
}

/// The grouped rows of the Profile tab: Wallet, Security, Preferences,
/// Messages and Support. Each row opens its screen or a short sheet.
class ProfileMenuSection extends ConsumerWidget {
  const ProfileMenuSection({super.key, this.onChanged});

  /// Called after a row changes something the Profile header shows (the
  /// Lightning address).
  final VoidCallback? onChanged;

  Future<void> _ecash(BuildContext context) =>
      _push(context, const EcashBetaScreen());

  Future<void> _pickCurrency(BuildContext context, WidgetRef ref) async {
    final current = ref.read(settingsNotifierProvider).currency;
    final picked = await showSabiChoiceSheet<String>(
      context: context,
      title: 'Currency display',
      subtitle: 'Your balance and amounts are shown in this currency.',
      selected: current,
      options: [
        for (final c in FiatCurrency.values) (c.code, c.name, c.symbol),
      ],
    );
    if (picked == null || picked == current) return;
    await ref.read(settingsNotifierProvider.notifier).setCurrency(picked);
  }

  Future<void> _pickLanguage(BuildContext context, WidgetRef ref) async {
    final current = ref.read(settingsNotifierProvider).language;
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

  Future<void> _relays(BuildContext context) {
    final relays = nostr_v2.RelayPoolManager().connectedRelays;
    return showSabiBottomSheet<void>(
      context: context,
      scrollable: true,
      builder:
          (ctx) => Column(
            key: const ValueKey('relays_sheet'),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Relays', style: AppText.h2),
              SizedBox(height: 6.h),
              Text(
                'Sabi talks to Nostr through these relays for your '
                'profile, listings and messages.',
                style: AppText.body,
              ),
              SizedBox(height: 14.h),
              if (relays.isEmpty)
                Text('Connecting to relays…', style: AppText.caption)
              else
                for (final relay in relays)
                  Padding(
                    padding: EdgeInsets.only(bottom: 8.h),
                    child: SabiCard(
                      color: AppColors.surfaceElevated,
                      radius: AppRadius.nested,
                      padding: EdgeInsets.symmetric(
                        horizontal: 14.w,
                        vertical: 12.h,
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 8.w,
                            height: 8.w,
                            decoration: const BoxDecoration(
                              color: AppColors.statusSuccess,
                              shape: BoxShape.circle,
                            ),
                          ),
                          SizedBox(width: 10.w),
                          Expanded(
                            child: Text(
                              relay.url.replaceFirst('wss://', ''),
                              style: AppText.label.copyWith(
                                color: AppColors.textPrimary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
            ],
          ),
    );
  }

  Future<void> _open(BuildContext context, String url) async {
    final ok = await launchUrl(
      Uri.parse(url),
      mode: LaunchMode.externalApplication,
    ).catchError((_) => false);
    if (!ok && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Couldn\'t open $url')),
      );
    }
  }

  Future<void> _help(BuildContext context) => _infoSheet(
    context,
    key: 'help_sheet',
    icon: Iconsax.message_question,
    title: 'Help',
    body:
        'Payments not showing? Pull down on Home to refresh. Lost your '
        'phone? Restore with your 12-word recovery phrase on a new one. '
        'For anything else, tell us on GitHub and we\'ll help.',
    actionLabel: 'Report a problem',
    onAction: () => _open(context, AppInfo.issuesUrl),
  );

  Future<void> _about(BuildContext context) => _infoSheet(
    context,
    key: 'about_sheet',
    icon: Iconsax.info_circle,
    title: 'About Sabi',
    body:
        'Sabi is a Bitcoin wallet for everyday payments: Lightning, '
        'on-chain, stable dollars, bills and a Nostr marketplace. Your keys '
        'stay on your phone.\n\nVersion ${AppInfo.version} '
        '(${AppInfo.build})',
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsNotifierProvider);
    final address = BreezSparkService.lightningAddressDetails?.address;
    final relays = nostr_v2.RelayPoolManager().connectedCount;
    final gap = SizedBox(height: 20.h);

    return Column(
      key: const ValueKey('profile_menu'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SabiSettingsGroup(
          title: 'Ecash and Stable Balance',
          children: [
            SabiSettingsRow(
              key: const ValueKey('profile_row_ecash'),
              icon: Iconsax.coin_1,
              title: 'Ecash',
              subtitle: 'Cashu mints',
              value: 'Beta',
              onTap: () => _ecash(context),
            ),
            SabiSettingsRow(
              key: const ValueKey('profile_row_stable'),
              icon: Iconsax.dollar_circle,
              title: 'Stable Balance',
              subtitle: 'USDB',
              value: settings.stableBalanceEnabled ? 'On' : 'Off',
              onTap: () => showStableBalanceSheet(context, ref),
            ),
            SabiSettingsRow(
              key: const ValueKey('profile_row_lightning'),
              icon: Iconsax.flash_1,
              title: 'Lightning address',
              subtitle: address ?? 'Claim your address',
              onTap: () async {
                final saved = await _editLightningAddress(context);
                if (saved) onChanged?.call();
              },
            ),
          ],
        ),
        gap,
        SabiSettingsGroup(
          title: 'Security',
          children: [
            SabiSettingsRow(
              key: const ValueKey('profile_row_backup'),
              icon: Iconsax.shield_tick,
              title: 'Backup & recovery',
              subtitle: 'Your recovery phrase',
              onTap: () => _push(context, const BackupRecoveryScreen()),
            ),
            SabiSettingsRow(
              key: const ValueKey('profile_row_pin'),
              icon: Iconsax.lock_1,
              title: 'PIN & biometrics',
              onTap: () => _push(context, const SettingsScreen()),
            ),
            SabiSettingsRow(
              key: const ValueKey('profile_row_quantum'),
              icon: Iconsax.security_safe,
              title: 'Quantum exposure check',
              subtitle:
                  'See if your Bitcoin is safe from future quantum computers',
              onTap: () => _push(context, const QuantumExposureScreen()),
            ),
          ],
        ),
        gap,
        SabiSettingsGroup(
          title: 'Preferences',
          children: [
            SabiSettingsRow(
              key: const ValueKey('profile_row_language'),
              icon: Iconsax.language_square,
              title: 'Language',
              value: settings.language,
              onTap: () => _pickLanguage(context, ref),
            ),
            SabiSettingsRow(
              key: const ValueKey('profile_row_notifications'),
              icon: Iconsax.notification,
              title: 'Notifications',
              onTap:
                  () => _push(context, const NotificationSettingsScreen()),
            ),
            SabiSettingsRow(
              key: const ValueKey('profile_row_currency'),
              icon: Iconsax.money,
              title: 'Currency display',
              value: settings.currency,
              onTap: () => _pickCurrency(context, ref),
            ),
            SabiSettingsRow(
              key: const ValueKey('profile_row_payee_verification'),
              icon: Iconsax.verify,
              title: "Verify who you're paying",
              subtitle: 'Checks payees with Branta, a third-party service',
              onTap:
                  () => ref
                      .read(settingsNotifierProvider.notifier)
                      .setPayeeVerification(!settings.payeeVerificationEnabled),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    key: const ValueKey('payee_verification_what_is_this'),
                    tooltip: 'What is this?',
                    icon: Icon(
                      Iconsax.info_circle,
                      size: 18.sp,
                      color: AppColors.textSecondary,
                    ),
                    onPressed: () => showPayeeVerificationInfoSheet(context),
                  ),
                  SabiSwitch(
                    value: settings.payeeVerificationEnabled,
                    onChanged:
                        (on) => ref
                            .read(settingsNotifierProvider.notifier)
                            .setPayeeVerification(on),
                  ),
                ],
              ),
            ),
          ],
        ),
        gap,
        SabiSettingsGroup(
          title: 'Messages',
          children: [
            SabiSettingsRow(
              key: const ValueKey('profile_row_nostr'),
              icon: Iconsax.profile_circle,
              title: 'Nostr identity',
              subtitle: 'Your public profile for zaps and chat',
              onTap: () => _push(context, const NostrIdentityScreen()),
            ),
            SabiSettingsRow(
              key: const ValueKey('profile_row_relays'),
              icon: Iconsax.global,
              title: 'Relays',
              value: '$relays connected',
              onTap: () => _relays(context),
            ),
            SabiSettingsRow(
              key: const ValueKey('profile_row_dm'),
              icon: Iconsax.message,
              title: 'DM settings',
              subtitle: 'Who can message you',
              onTap:
                  () => _push(
                    context,
                    const SettingsScreen(
                      initialSection: SettingsSection.messages,
                    ),
                  ),
            ),
          ],
        ),
        gap,
        SabiSettingsGroup(
          title: 'Support',
          children: [
            SabiSettingsRow(
              key: const ValueKey('profile_row_help'),
              icon: Iconsax.message_question,
              title: 'Help',
              onTap: () => _help(context),
            ),
            SabiSettingsRow(
              key: const ValueKey('profile_row_about'),
              icon: Iconsax.info_circle,
              title: 'About Sabi',
              value: 'v${AppInfo.version}',
              onTap: () => _about(context),
            ),
            SabiSettingsRow(
              key: const ValueKey('profile_row_github'),
              icon: Iconsax.code,
              title: 'Open source',
              subtitle: 'View the code on GitHub',
              trailing: Icon(
                Iconsax.export_3,
                size: 18.sp,
                color: AppColors.textSecondary,
              ),
              onTap: () => _open(context, AppInfo.repoUrl),
            ),
          ],
        ),
      ],
    );
  }
}

/// A short explanation in a bottom sheet with an optional action pill.
Future<void> _infoSheet(
  BuildContext context, {
  required String key,
  required IconData icon,
  required String title,
  required String body,
  String? actionLabel,
  VoidCallback? onAction,
}) {
  return showSabiBottomSheet<void>(
    context: context,
    scrollable: true,
    builder:
        (ctx) => Column(
          key: ValueKey(key),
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
              child: Icon(icon, size: 24.sp, color: AppColors.textPrimary),
            ),
            SizedBox(height: 16.h),
            Text(title, style: AppText.h2),
            SizedBox(height: 8.h),
            Text(body, style: AppText.body),
            SizedBox(height: 24.h),
            if (actionLabel != null && onAction != null) ...[
              SabiPrimaryButton(
                label: actionLabel,
                onPressed: () {
                  Navigator.pop(ctx);
                  onAction();
                },
              ),
              SizedBox(height: 10.h),
            ],
            SabiSecondaryButton(
              label: 'Close',
              onPressed: () => Navigator.pop(ctx),
            ),
          ],
        ),
  );
}
