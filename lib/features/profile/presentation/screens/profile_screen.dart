import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:image_picker/image_picker.dart';
import 'package:sabi_wallet/config/feature_flags.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/services/secure_storage_service.dart';
import 'package:sabi_wallet/core/services/seed_phrase_security.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi_settings.dart';
import 'package:sabi_wallet/features/cashu/presentation/screens/ecash_beta_screen.dart';
import 'package:sabi_wallet/features/nostr/presentation/widgets/nostr_edit_modal.dart';
import 'package:sabi_wallet/features/nostr/presentation/widgets/nostr_onboarding_screen.dart';
import 'package:sabi_wallet/features/nostr/services/nostr_service.dart';
import 'package:sabi_wallet/features/profile/presentation/screens/backup_recovery_screen.dart';
import 'package:sabi_wallet/features/profile/presentation/screens/settings_screen.dart';
import 'package:sabi_wallet/features/shorguard/presentation/screens/quantum_exposure_screen.dart';
import 'package:sabi_wallet/features/trade/presentation/providers/marketplace_providers.dart';
import 'package:sabi_wallet/features/wallet/presentation/widgets/edit_lightning_address_modal.dart';
import 'package:sabi_wallet/services/breez_spark_service.dart';
import 'package:sabi_wallet/services/nostr/nostr_service.dart' as nostr_v2;
import 'package:sabi_wallet/core/services/logger_service.dart';

/// Shortens a long key for display: first 12 and last 8 characters.
String shortKey(String key) =>
    key.length > 24
        ? '${key.substring(0, 12)}…${key.substring(key.length - 8)}'
        : key;

/// Profile tab: Lightning address, Nostr identity and links to Settings and
/// Backup & recovery.
class ProfileScreen extends ConsumerStatefulWidget {
  const ProfileScreen({super.key, this.showBackButton = true});

  /// False when shown as the Profile tab of the home shell.
  final bool showBackButton;

  @override
  ConsumerState<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends ConsumerState<ProfileScreen> {
  bool _isLoading = true;

  String? _nostrNpub;
  String? _nostrNsec;
  bool _showNsec = false;
  nostr_v2.NostrProfile? _nostrProfile;

  int _zapCount = 0;
  int _relaysConnected = 0;

  @override
  void initState() {
    super.initState();
    _loadProfile();
  }

  @override
  void dispose() {
    if (_showNsec) SeedPhraseSecurity.disableSecureScreen();
    super.dispose();
  }

  Future<void> _loadProfile() async {
    try {
      await NostrService.init();
      final npub = await NostrService.getNpub();
      final nsec = await NostrService.getNsec();
      if (!mounted) return;
      setState(() {
        _nostrNpub = npub;
        _nostrNsec = nsec;
      });

      final profileService = nostr_v2.NostrProfileService();
      // Force reinit to pick up any newly created/imported/removed keys, and
      // share it with Trade so Sell and chat never ask for an identity that
      // already exists.
      await syncNostrIdentity(ref);
      if (npub == null || !mounted) return;
      final relayPool = nostr_v2.RelayPoolManager();
      setState(() {
        _nostrProfile = profileService.currentProfile ?? _nostrProfile;
        _relaysConnected = relayPool.connectedCount;
      });
      // Fetch a fresh profile in the background.
      _refreshProfileFromNetwork(npub, profileService, relayPool);
    } catch (e) {
      LoggerService.warn('Error loading profile: $e');
    } finally {
      // Always end the loading state: a new identity with no published
      // profile used to leave the screen loading forever.
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _refreshProfileFromNetwork(
    String npub,
    nostr_v2.NostrProfileService profileService,
    nostr_v2.RelayPoolManager relayPool,
  ) async {
    try {
      final hexPubkey = nostr_v2.NostrProfileService.npubToHex(npub);
      if (hexPubkey == null) return;
      final freshProfile = await profileService.fetchProfile(hexPubkey);
      final zapCount = nostr_v2.ZapService().recentZapsReceived.length;
      if (!mounted) return;
      setState(() {
        if (freshProfile != null) _nostrProfile = freshProfile;
        _zapCount = zapCount;
        _relaysConnected = relayPool.connectedCount;
      });
    } catch (e) {
      LoggerService.warn('Background profile refresh failed: $e');
    }
  }

  void _toast(String message, {bool success = true}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: success ? AppColors.accentGreen : AppColors.accentRed,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
        content: Text(
          message,
          style: const TextStyle(color: AppColors.onPrimary),
        ),
      ),
    );
  }

  Future<void> _editNostrKeys() async {
    final result = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder:
          (context) => NostrEditModal(
            initialNpub: _nostrNpub,
            onSaved: () async => _loadProfile(),
          ),
    );
    if (result == true) await _loadProfile();
  }

  Future<void> _editProfile() async {
    if (_nostrNpub == null) return;
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _EditProfileSheet(profile: _nostrProfile),
    );
    if (saved == true) {
      await _loadProfile();
      if (mounted) _toast('Profile updated');
    }
  }

  Future<void> _showNostrOnboarding() async {
    final result = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => const NostrOnboardingScreen(),
        fullscreenDialog: true,
      ),
    );
    if (result == true) await _loadProfile();
  }

  Future<void> _editLightningAddress() async {
    final details = BreezSparkService.lightningAddressDetails;
    final result = await showEditLightningAddressModal(
      context: context,
      currentUsername: details?.username ?? '',
      hasExistingAddress: details != null,
    );
    if (result == true) {
      await _loadProfile();
      if (mounted) _toast('Lightning address saved');
    }
  }

  /// The private key gives full control of the Nostr identity, so showing
  /// it needs the same check as showing the recovery phrase.
  Future<void> _toggleNsec() async {
    if (_showNsec) {
      SeedPhraseSecurity.disableSecureScreen();
      setState(() => _showNsec = false);
      return;
    }
    final allowed = await SeedPhraseSecurity.authenticate(
      context,
      ref.read(secureStorageServiceProvider),
    );
    if (!allowed || !mounted) return;
    SeedPhraseSecurity.enableSecureScreen();
    setState(() => _showNsec = true);
  }

  void _copy(String text, String message) {
    Clipboard.setData(ClipboardData(text: text));
    HapticFeedback.lightImpact();
    _toast(message);
  }

  @override
  Widget build(BuildContext context) {
    final hasNostr = _nostrNpub != null && _nostrNpub!.isNotEmpty;
    final displayName =
        _nostrProfile?.displayName ??
        _nostrProfile?.name ??
        nostr_v2.NostrProfileService.cachedDisplayName;
    final picture =
        _nostrProfile?.picture ?? nostr_v2.NostrProfileService.cachedPicture;

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: RefreshIndicator(
          color: AppColors.primary,
          onRefresh: _loadProfile,
          child: ListView(
            padding: EdgeInsets.fromLTRB(20.w, 8.h, 20.w, 32.h),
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
                  if (hasNostr)
                    SabiHeaderButton(
                      icon: Iconsax.edit_2,
                      tooltip: 'Edit profile',
                      onTap: _editProfile,
                    ),
                ],
              ),
              SizedBox(height: 20.h),
              // Before Nostr is set up there's no name or photo to show.
              if (hasNostr || _isLoading) ...[
                _IdentityCard(
                  name: displayName,
                  username: _nostrProfile?.name,
                  bio: _nostrProfile?.about,
                  picture: picture,
                  loading: _isLoading,
                  stats:
                      hasNostr
                          ? [
                            ('Zaps', '$_zapCount'),
                            ('Relays', '$_relaysConnected'),
                          ]
                          : null,
                ),
                SizedBox(height: 16.h),
              ],
              _LightningAddressCard(
                address:
                    BreezSparkService.lightningAddressDetails?.address ??
                    _nostrProfile?.lud16,
                onCopy: (address) => _copy(address, 'Lightning address copied'),
                onEdit: _editLightningAddress,
              ),
              SizedBox(height: 16.h),
              if (_isLoading)
                const SizedBox.shrink()
              else if (!hasNostr)
                _NostrSetupCard(
                  onStart: _showNostrOnboarding,
                  onImport: _editNostrKeys,
                )
              else
                _NostrKeysCard(
                  npub: _nostrNpub!,
                  nsec: _nostrNsec,
                  showNsec: _showNsec,
                  connected: _relaysConnected > 0,
                  onToggleNsec: _toggleNsec,
                  onCopyNpub: () => _copy(_nostrNpub!, 'Public key copied'),
                  onCopyNsec:
                      () => _copy(
                        _nostrNsec!,
                        'Private key copied. Don\'t paste it anywhere you '
                        'don\'t trust.',
                      ),
                  onManage: _editNostrKeys,
                ),
              SizedBox(height: 24.h),
              const ProfileMenuSection(),
            ],
          ),
        ),
      ),
    );
  }
}

class _IdentityCard extends StatelessWidget {
  const _IdentityCard({
    required this.name,
    required this.username,
    required this.bio,
    required this.picture,
    required this.loading,
    required this.stats,
  });

  final String? name;
  final String? username;
  final String? bio;
  final String? picture;
  final bool loading;
  final List<(String, String)>? stats;

  @override
  Widget build(BuildContext context) {
    final shownName = (name == null || name!.trim().isEmpty) ? 'You' : name!;
    final size = 64.w;
    return SabiCard(
      padding: EdgeInsets.all(18.w),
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
                              (_, __, ___) => SabiInitialAvatar(
                                name: shownName,
                                size: size,
                              ),
                        ),
              ),
              SizedBox(width: 14.w),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      shownName,
                      style: AppText.h2,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (username != null && username!.isNotEmpty) ...[
                      SizedBox(height: 2.h),
                      Text('@$username', style: AppText.label),
                    ],
                  ],
                ),
              ),
              if (loading)
                SizedBox(
                  width: 18.w,
                  height: 18.w,
                  child: const CircularProgressIndicator(
                    strokeWidth: 2,
                    color: AppColors.primary,
                  ),
                ),
            ],
          ),
          if (bio != null && bio!.trim().isNotEmpty) ...[
            SizedBox(height: 14.h),
            Text(bio!, style: AppText.body),
          ],
          if (stats != null) ...[
            SizedBox(height: 14.h),
            Row(
              children: [
                for (final (label, value) in stats!) ...[
                  Text(value, style: AppText.title),
                  SizedBox(width: 4.w),
                  Text(label, style: AppText.caption),
                  SizedBox(width: 18.w),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _LightningAddressCard extends StatelessWidget {
  const _LightningAddressCard({
    required this.address,
    required this.onCopy,
    required this.onEdit,
  });

  final String? address;
  final ValueChanged<String> onCopy;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final has = address != null && address!.isNotEmpty;
    return SabiCard(
      padding: EdgeInsets.all(14.w),
      child: Row(
        children: [
          const SabiToneIcon(icon: Iconsax.flash_1),
          SizedBox(width: 12.w),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Lightning address', style: AppText.caption),
                SizedBox(height: 2.h),
                Text(
                  has ? address! : 'Not set up yet',
                  style:
                      has
                          ? AppText.title
                          : AppText.body.copyWith(
                            color: AppColors.textSecondary,
                          ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          if (has) ...[
            IconButton(
              tooltip: 'Copy',
              onPressed: () => onCopy(address!),
              icon: Icon(Iconsax.copy, size: 20.sp, color: AppColors.primary),
            ),
            IconButton(
              tooltip: 'Edit',
              onPressed: onEdit,
              icon: Icon(
                Iconsax.edit_2,
                size: 20.sp,
                color: AppColors.textSecondary,
              ),
            ),
          ] else
            // Without this there was no way to create an address here.
            TextButton(
              onPressed: onEdit,
              child: Text(
                'Set up',
                style: AppText.label.copyWith(
                  color: AppColors.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _NostrSetupCard extends StatelessWidget {
  const _NostrSetupCard({required this.onStart, required this.onImport});

  final VoidCallback onStart;
  final VoidCallback onImport;

  @override
  Widget build(BuildContext context) {
    return SabiCard(
      padding: EdgeInsets.all(18.w),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SabiToneIcon(
            icon: Iconsax.profile_2user,
            tone: SabiTone.purple,
          ),
          SizedBox(height: 14.h),
          Text('Set up your Nostr profile', style: AppText.title),
          SizedBox(height: 4.h),
          Text(
            'A social identity you own. Get zaps, share your profile and '
            'message other Bitcoiners.',
            style: AppText.body,
          ),
          SizedBox(height: 16.h),
          Row(
            children: [
              Expanded(
                child: SabiButton(label: 'Get started', onPressed: onStart),
              ),
              SizedBox(width: 10.w),
              Expanded(
                child: SabiButton(
                  label: 'Import keys',
                  secondary: true,
                  onPressed: onImport,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _NostrKeysCard extends StatelessWidget {
  const _NostrKeysCard({
    required this.npub,
    required this.nsec,
    required this.showNsec,
    required this.connected,
    required this.onToggleNsec,
    required this.onCopyNpub,
    required this.onCopyNsec,
    required this.onManage,
  });

  final String npub;
  final String? nsec;
  final bool showNsec;
  final bool connected;
  final VoidCallback onToggleNsec;
  final VoidCallback onCopyNpub;
  final VoidCallback onCopyNsec;
  final VoidCallback onManage;

  @override
  Widget build(BuildContext context) {
    final hasNsec = nsec != null && nsec!.isNotEmpty;
    return SabiCard(
      padding: EdgeInsets.all(16.w),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text('Nostr identity', style: AppText.title)),
              SabiBadge(
                label: connected ? 'Connected' : 'Connecting',
                tone: connected ? SabiTone.green : SabiTone.yellow,
              ),
            ],
          ),
          SizedBox(height: 14.h),
          _KeyRow(
            label: 'Public key',
            value: shortKey(npub),
            action: IconButton(
              tooltip: 'Copy public key',
              onPressed: onCopyNpub,
              icon: Icon(Iconsax.copy, size: 18.sp, color: AppColors.primary),
            ),
          ),
          if (hasNsec) ...[
            SizedBox(height: 10.h),
            _KeyRow(
              label: 'Private key',
              value: showNsec ? shortKey(nsec!) : '•••• •••• •••• ••••',
              danger: showNsec,
              action: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (showNsec)
                    IconButton(
                      tooltip: 'Copy private key',
                      onPressed: onCopyNsec,
                      icon: Icon(
                        Iconsax.copy,
                        size: 18.sp,
                        color: AppColors.accentRed,
                      ),
                    ),
                  IconButton(
                    tooltip: showNsec ? 'Hide private key' : 'Show private key',
                    onPressed: onToggleNsec,
                    icon: Icon(
                      showNsec ? Iconsax.eye_slash : Iconsax.eye,
                      size: 18.sp,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            if (showNsec) ...[
              SizedBox(height: 10.h),
              const SabiNotice(
                icon: Iconsax.danger,
                tone: SabiTone.red,
                message:
                    'Never share your private key. Anyone who has it can '
                    'post as you.',
              ),
            ],
          ],
          SizedBox(height: 14.h),
          SabiButton(
            label: 'Manage keys',
            icon: Iconsax.key,
            secondary: true,
            onPressed: onManage,
          ),
        ],
      ),
    );
  }
}

class _KeyRow extends StatelessWidget {
  const _KeyRow({
    required this.label,
    required this.value,
    required this.action,
    this.danger = false,
  });

  final String label;
  final String value;
  final Widget action;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.only(left: 14.w, right: 4.w, top: 8.h, bottom: 8.h),
      decoration: BoxDecoration(
        color:
            danger
                ? AppColors.accentRed.withValues(alpha: 0.08)
                : AppColors.surfaceSoft,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        border: Border.all(
          color:
              danger
                  ? AppColors.accentRed.withValues(alpha: 0.3)
                  : AppColors.line,
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: AppText.caption),
                SizedBox(height: 2.h),
                Text(
                  value,
                  style: AppText.title.copyWith(
                    fontSize: 13.sp,
                    letterSpacing: 0.3,
                  ),
                ),
              ],
            ),
          ),
          action,
        ],
      ),
    );
  }
}

/// Edits the Nostr profile (photo, name, username, bio) and publishes it.
class _EditProfileSheet extends StatefulWidget {
  const _EditProfileSheet({required this.profile});

  final nostr_v2.NostrProfile? profile;

  @override
  State<_EditProfileSheet> createState() => _EditProfileSheetState();
}

class _EditProfileSheetState extends State<_EditProfileSheet> {
  late final _name = TextEditingController(
    text: widget.profile?.displayName ?? widget.profile?.name ?? '',
  );
  late final _username = TextEditingController(
    text: widget.profile?.name ?? '',
  );
  late final _bio = TextEditingController(text: widget.profile?.about ?? '');
  late String? _pictureUrl = widget.profile?.picture;
  Uint8List? _newPicture;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _username.dispose();
    _bio.dispose();
    super.dispose();
  }

  Future<void> _pickPhoto() async {
    Uint8List bytes;
    try {
      final image = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 512,
        maxHeight: 512,
        imageQuality: 85,
        requestFullMetadata: false,
      );
      if (image == null) return; // cancelled
      bytes = await image.readAsBytes();
    } catch (e) {
      LoggerService.warn('Profile photo pick failed: ${e.runtimeType}');
      if (mounted) {
        setState(() => _error = 'Couldn\'t open that photo. Try another one.');
      }
      return;
    }
    if (bytes.isEmpty || !mounted) return;
    setState(() {
      _newPicture = bytes;
      _pictureUrl = null;
    });
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final service = nostr_v2.NostrProfileService();
      var picture = _pictureUrl;
      if (_newPicture != null) {
        final upload = await service.uploadMedia(
          _newPicture!,
          'profile_${DateTime.now().millisecondsSinceEpoch}.jpg',
        );
        if (upload.url == null) {
          // Don't publish the profile without the photo the user chose.
          if (mounted) {
            setState(
              () =>
                  _error =
                      'Photo upload failed: ${upload.error?.label ?? 'try again'}',
            );
          }
          return;
        }
        picture = upload.url;
      }
      final ok = await service.updateProfile(
        name: _username.text.trim(),
        displayName: _name.text.trim(),
        about: _bio.text.trim(),
        picture: picture,
      );
      if (!mounted) return;
      if (ok) {
        Navigator.pop(context, true);
        return;
      }
      setState(() => _error = 'We couldn\'t publish your profile. Try again.');
    } catch (e) {
      LoggerService.warn('Profile update failed: $e');
      if (mounted) {
        setState(
          () =>
              _error =
                  'We couldn\'t publish your profile. Check your connection '
                  'and try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = 88.w;
    final avatarName = _name.text.trim().isEmpty ? 'You' : _name.text;
    Widget avatar;
    if (_newPicture != null) {
      avatar = Image.memory(
        _newPicture!,
        width: size,
        height: size,
        fit: BoxFit.cover,
      );
    } else if (_pictureUrl != null) {
      avatar = Image.network(
        _pictureUrl!,
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder:
            (_, __, ___) => SabiInitialAvatar(name: avatarName, size: size),
      );
    } else {
      avatar = SabiInitialAvatar(name: avatarName, size: size);
    }

    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(20.w, 24.h, 20.w, 16.h),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Edit profile', style: AppText.h2),
              SizedBox(height: 20.h),
              Center(
                child: GestureDetector(
                  onTap: _pickPhoto,
                  child: Stack(
                    children: [
                      ClipOval(child: avatar),
                      Positioned(
                        right: 0,
                        bottom: 0,
                        child: Container(
                          padding: EdgeInsets.all(7.w),
                          decoration: BoxDecoration(
                            color: AppColors.primary,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: AppColors.surface,
                              width: 2,
                            ),
                          ),
                          child: Icon(
                            Iconsax.camera,
                            size: 14.sp,
                            color: AppColors.onPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              SizedBox(height: 20.h),
              Text('Display name', style: AppText.label),
              SizedBox(height: 8.h),
              SabiTextField(
                controller: _name,
                hint: 'Your name',
                onChanged: (_) => setState(() {}),
              ),
              SizedBox(height: 14.h),
              Text('Username', style: AppText.label),
              SizedBox(height: 8.h),
              SabiTextField(
                controller: _username,
                hint: 'username',
                prefix: Text('@', style: AppText.label),
              ),
              SizedBox(height: 14.h),
              Text('Bio', style: AppText.label),
              SizedBox(height: 8.h),
              SabiTextField(
                controller: _bio,
                hint: 'A line or two about you',
                maxLines: 3,
                minLines: 3,
              ),
              SizedBox(height: 14.h),
              SabiNotice(
                icon: Iconsax.global,
                tone: _error == null ? SabiTone.neutral : SabiTone.red,
                message:
                    _error ??
                    'Your profile is public on Nostr. Anyone can see it.',
              ),
              SizedBox(height: 20.h),
              SabiButton(label: 'Save', loading: _saving, onPressed: _save),
              SizedBox(height: 4.h),
              Center(
                child: TextButton(
                  onPressed: _saving ? null : () => Navigator.pop(context),
                  child: Text('Cancel', style: AppText.label),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Settings, Backup & Recovery, the quantum exposure check and (behind
/// [FeatureFlags.ecashBeta]) the Ecash beta wallet.
class ProfileMenuSection extends StatelessWidget {
  const ProfileMenuSection({super.key});

  void _open(BuildContext context, Widget screen) {
    Navigator.push(context, MaterialPageRoute(builder: (_) => screen));
  }

  @override
  Widget build(BuildContext context) {
    return SabiSettingsGroup(
      title: 'Wallet',
      children: [
        SabiSettingsRow(
          icon: Iconsax.setting_2,
          title: 'Settings',
          subtitle: 'PIN, biometrics, language, notifications',
          onTap: () => _open(context, const SettingsScreen()),
        ),
        SabiSettingsRow(
          icon: Iconsax.shield_tick,
          tone: SabiTone.green,
          title: 'Backup & recovery',
          subtitle: 'Your recovery phrase',
          onTap: () => _open(context, const BackupRecoveryScreen()),
        ),
        SabiSettingsRow(
          icon: Iconsax.security_safe,
          tone: SabiTone.purple,
          title: 'Quantum exposure check',
          subtitle: 'See which addresses reveal their public key. Offline',
          onTap: () => _open(context, const QuantumExposureScreen()),
        ),
        // Hidden behind a compile-time flag (off by default).
        if (FeatureFlags.ecashBeta)
          SabiSettingsRow(
            icon: Iconsax.coin_1,
            tone: SabiTone.purple,
            title: 'Ecash (beta)',
            subtitle: 'Cashu test wallet. Not real money',
            onTap: () => _open(context, const EcashBetaScreen()),
          ),
      ],
    );
  }
}
