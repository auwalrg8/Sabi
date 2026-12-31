import 'dart:async';

import 'package:sabi_wallet/features/cashu/data/ecash_bootstrap.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/services/seed_phrase_security.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/features/nostr/services/nostr_service.dart';

import 'what_is_nostr_modal.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';

enum _Step { intro, import, created }

/// Sets up a Nostr identity: create new keys or import an existing private
/// key. Pops `true` once an identity is saved.
class NostrOnboardingScreen extends StatefulWidget {
  final VoidCallback? onComplete;
  final bool canSkip;

  const NostrOnboardingScreen({
    super.key,
    this.onComplete,
    this.canSkip = true,
  });

  @override
  State<NostrOnboardingScreen> createState() => _NostrOnboardingScreenState();
}

class _NostrOnboardingScreenState extends State<NostrOnboardingScreen> {
  _Step _step = _Step.intro;
  bool _busy = false;
  String? _error;
  final _nsecController = TextEditingController();

  String? _npub;
  String? _nsec;
  bool _showNsec = false;
  bool _savedConfirmed = false;

  @override
  void initState() {
    super.initState();
    // Private keys are typed or shown on this screen.
    SeedPhraseSecurity.enableSecureScreen();
  }

  @override
  void dispose() {
    SeedPhraseSecurity.disableSecureScreen();
    _nsecController.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // The identity from the recovery phrase (same key as the Lightning
      // address); a random one only when there is no phrase on this phone.
      final derived = await ensureDerivedNostrIdentity();
      final keys =
          derived
              ? {
                'npub': await NostrService.getNpub(),
                'nsec': await NostrService.getNsec(),
              }
              : await NostrService.generateKeys();
      await NostrOnboardingManager.markSetupComplete();
      await NostrOnboardingManager.markIntroSeen();
      if (!mounted) return;
      setState(() {
        _npub = keys['npub'];
        _nsec = keys['nsec'];
        _step = _Step.created;
      });
    } catch (e) {
      LoggerService.warn('Nostr key creation failed: $e');
      if (mounted) {
        setState(
          () => _error = 'We couldn\'t create your identity. Try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _import() async {
    final nsec = _nsecController.text.trim();
    if (nsec.isEmpty) {
      setState(() => _error = 'Paste your private key (it starts with nsec1)');
      return;
    }
    if (!nsec.startsWith('nsec1')) {
      setState(
        () =>
            _error =
                'That isn\'t a private key. It should start with "nsec1". '
                'Never paste it anywhere else.',
      );
      return;
    }
    final npub = NostrService.getPublicKeyFromNsec(nsec);
    if (npub == null) {
      setState(
        () => _error = 'That private key isn\'t valid. Check it and try again.',
      );
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await NostrService.importKeys(nsec: nsec, npub: npub);
      await NostrOnboardingManager.markSetupComplete();
      await NostrOnboardingManager.markIntroSeen();
      if (!mounted) return;
      _finish('Nostr identity imported');
    } catch (e) {
      LoggerService.warn('Nostr key import failed: $e');
      if (mounted) {
        setState(() => _error = 'We couldn\'t import your key. Try again.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _finish(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: AppColors.accentGreen,
        content: Text(
          message,
          style: const TextStyle(color: AppColors.onPrimary),
        ),
      ),
    );
    widget.onComplete?.call();
    Navigator.pop(context, true);
  }

  void _copy(String text, String message) {
    Clipboard.setData(ClipboardData(text: text));
    HapticFeedback.lightImpact();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
    );
  }

  Future<void> _pasteKey() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim();
    if (text == null || text.isEmpty || !mounted) return;
    setState(() {
      _nsecController.text = text;
      _error = null;
    });
  }

  void _back() {
    if (_step == _Step.import) {
      setState(() {
        _step = _Step.intro;
        _error = null;
      });
    } else {
      Navigator.pop(context, _step == _Step.created);
    }
  }

  @override
  Widget build(BuildContext context) {
    final (title, children, bottom) = switch (_step) {
      _Step.intro => ('Nostr profile', _intro(), _introButtons()),
      _Step.import => ('Import keys', _importForm(), _importButton()),
      _Step.created => ('Save your key', _created(), _createdButton()),
    };
    return PopScope(
      // From "created" the identity already exists: return true either way.
      canPop: _step == _Step.intro,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        backgroundColor: AppColors.bgCanvas,
        body: SafeArea(
          child: Column(
            children: [
              SabiTopBar(
                title: title,
                onBack: _back,
                leadingIcon:
                    _step == _Step.intro
                        ? Iconsax.close_circle
                        : Iconsax.arrow_left,
              ),
              Expanded(
                child: ListView(
                  padding: EdgeInsets.fromLTRB(20.w, 12.h, 20.w, 24.h),
                  children: [
                    ...children,
                    if (_error != null) ...[
                      SizedBox(height: 16.h),
                      SabiNotice(
                        message: _error!,
                        icon: Iconsax.warning_2,
                        tone: SabiTone.red,
                      ),
                    ],
                  ],
                ),
              ),
              Container(
                padding: EdgeInsets.fromLTRB(20.w, 12.h, 20.w, 16.h),
                decoration: const BoxDecoration(
                  border: Border(top: BorderSide(color: AppColors.line)),
                ),
                child: bottom,
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _intro() => [
    const Align(
      alignment: Alignment.centerLeft,
      child: SabiToneIcon(icon: Iconsax.profile_2user, tone: SabiTone.purple),
    ),
    SizedBox(height: 16.h),
    Text('Your own social identity', style: AppText.h1),
    SizedBox(height: 8.h),
    Text(
      'Nostr is an open social network. Your profile belongs to you, not '
      'to an app, and works in any Nostr app.',
      style: AppText.body,
    ),
    SizedBox(height: 20.h),
    for (final (icon, tone, text) in const [
      (Iconsax.flash_1, SabiTone.orange, 'Receive zaps (Bitcoin tips)'),
      (Iconsax.message, SabiTone.green, 'Private, encrypted messages'),
      (Iconsax.global, SabiTone.purple, 'One profile across Nostr apps'),
    ])
      Padding(
        padding: EdgeInsets.only(bottom: 12.h),
        child: Row(
          children: [
            SabiToneIcon(icon: icon, tone: tone, size: 36.w),
            SizedBox(width: 12.w),
            Expanded(child: Text(text, style: AppText.title)),
          ],
        ),
      ),
    Align(
      alignment: Alignment.centerLeft,
      child: TextButton.icon(
        onPressed: () => WhatIsNostrModal.show(context),
        icon: Icon(Iconsax.info_circle, size: 18.sp, color: AppColors.primary),
        label: Text(
          'What is Nostr?',
          style: AppText.label.copyWith(color: AppColors.primary),
        ),
      ),
    ),
  ];

  Widget _introButtons() => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      SabiButton(
        label: 'Create my identity',
        loading: _busy,
        onPressed: _create,
      ),
      SizedBox(height: 10.h),
      SabiButton(
        label: 'I have keys',
        secondary: true,
        onPressed:
            _busy
                ? null
                : () => setState(() {
                  _step = _Step.import;
                  _error = null;
                }),
      ),
    ],
  );

  List<Widget> _importForm() => [
    const Align(
      alignment: Alignment.centerLeft,
      child: SabiToneIcon(icon: Iconsax.key, tone: SabiTone.purple),
    ),
    SizedBox(height: 16.h),
    Text('Import your private key', style: AppText.h1),
    SizedBox(height: 8.h),
    Text(
      'Paste the private key (nsec) from your other Nostr app. It stays on '
      'this phone.',
      style: AppText.body,
    ),
    SizedBox(height: 20.h),
    SabiTextField(
      controller: _nsecController,
      hint: 'nsec1…',
      private: true,
      icon: Iconsax.key,
      onChanged: (_) => setState(() => _error = null),
      suffix: SabiFieldButton(
        icon: Iconsax.clipboard_text,
        tooltip: 'Paste',
        onTap: _pasteKey,
      ),
    ),
  ];

  Widget _importButton() =>
      SabiButton(label: 'Import', loading: _busy, onPressed: _import);

  List<Widget> _created() => [
    const Align(
      alignment: Alignment.centerLeft,
      child: SabiToneIcon(icon: Iconsax.tick_circle, tone: SabiTone.green),
    ),
    SizedBox(height: 16.h),
    Text('Your identity is ready', style: AppText.h1),
    SizedBox(height: 8.h),
    Text(
      'Save your private key somewhere safe, like a password manager. It\'s '
      'the only way to use this identity in another app or on a new phone. '
      'Sabi can\'t recover it.',
      style: AppText.body,
    ),
    SizedBox(height: 20.h),
    _KeyBox(
      label: 'Public key (safe to share)',
      value: _npub ?? '',
      onCopy: () => _copy(_npub ?? '', 'Public key copied'),
    ),
    SizedBox(height: 12.h),
    _KeyBox(
      label: 'Private key (keep secret)',
      value: _nsec ?? '',
      hidden: !_showNsec,
      danger: true,
      onReveal: () => setState(() => _showNsec = !_showNsec),
      onCopy:
          () => _copy(
            _nsec ?? '',
            'Private key copied. Paste it only into your password manager.',
          ),
    ),
    SizedBox(height: 12.h),
    const SabiNotice(
      icon: Iconsax.danger,
      tone: SabiTone.red,
      message:
          'Anyone with your private key can post and message as you. Never '
          'share it, and Sabi will never ask for it.',
    ),
    SizedBox(height: 8.h),
    CheckboxListTile(
      value: _savedConfirmed,
      onChanged: (v) => setState(() => _savedConfirmed = v ?? false),
      contentPadding: EdgeInsets.zero,
      controlAffinity: ListTileControlAffinity.leading,
      activeColor: AppColors.primary,
      checkColor: AppColors.onPrimary,
      title: Text(
        'I\'ve saved my private key',
        style: AppText.body.copyWith(color: AppColors.textPrimary),
      ),
    ),
  ];

  Widget _createdButton() => SabiButton(
    label: 'Done',
    onPressed: _savedConfirmed ? () => _finish('Nostr identity created') : null,
  );
}

class _KeyBox extends StatelessWidget {
  const _KeyBox({
    required this.label,
    required this.value,
    required this.onCopy,
    this.hidden = false,
    this.danger = false,
    this.onReveal,
  });

  final String label;
  final String value;
  final VoidCallback onCopy;
  final bool hidden;
  final bool danger;
  final VoidCallback? onReveal;

  @override
  Widget build(BuildContext context) {
    final color = danger ? AppColors.accentRed : AppColors.primary;
    return SabiCard(
      padding: EdgeInsets.fromLTRB(14.w, 12.h, 4.w, 12.h),
      borderColor: danger ? AppColors.accentRed.withValues(alpha: 0.35) : null,
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: AppText.caption),
                SizedBox(height: 4.h),
                Text(
                  hidden ? '•••• •••• •••• •••• ••••' : value,
                  style: AppText.title.copyWith(fontSize: 13.sp),
                ),
              ],
            ),
          ),
          if (onReveal != null)
            IconButton(
              tooltip: hidden ? 'Show' : 'Hide',
              onPressed: onReveal,
              icon: Icon(
                hidden ? Iconsax.eye : Iconsax.eye_slash,
                size: 18.sp,
                color: AppColors.textSecondary,
              ),
            ),
          IconButton(
            tooltip: 'Copy',
            onPressed: onCopy,
            icon: Icon(Iconsax.copy, size: 18.sp, color: color),
          ),
        ],
      ),
    );
  }
}
