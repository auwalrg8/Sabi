import 'dart:math';
import 'dart:ui';

import 'package:bip39/bip39.dart' as bip39;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/services/secure_storage_service.dart';
import 'package:sabi_wallet/core/services/seed_phrase_security.dart';
import 'package:sabi_wallet/core/services/sensitive_clipboard.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/features/home/providers/suggestions_provider.dart';
import 'package:sabi_wallet/services/breez_spark_service.dart';

import '../widgets/onboarding_widgets.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';

/// Shown before the recovery phrase is copied.
const seedCopyWarning =
    'Anyone with these words can take your funds. Only paste them somewhere '
    'private.';

/// Shown after the recovery phrase is copied.
const seedCopiedMessage = 'Copied. Clipboard clears in 60 seconds.';

/// Number of words the user must re-enter to prove they wrote the phrase down.
const int _kVerifyWordCount = 4;

/// Shows the wallet's recovery phrase so the user can write it down.
class SeedPhraseScreen extends ConsumerStatefulWidget {
  /// True when backing up a wallet that already exists (from Home or
  /// Settings). Kept for callers; the flow is the same either way.
  final bool isExistingWallet;

  const SeedPhraseScreen({super.key, this.isExistingWallet = false});

  @override
  ConsumerState<SeedPhraseScreen> createState() => _SeedPhraseScreenState();
}

class _SeedPhraseScreenState extends ConsumerState<SeedPhraseScreen> {
  List<String> _seedWords = [];
  bool _isRevealed = false;
  bool _isLoading = true;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    SeedPhraseSecurity.enableSecureScreen();
    _loadMnemonic();
  }

  @override
  void dispose() {
    SeedPhraseSecurity.disableSecureScreen();
    _seedWords = [];
    super.dispose();
  }

  /// Copy the phrase after a warning. The clipboard is cleared again after
  /// 60 seconds if it still holds the phrase ([SensitiveClipboard]).
  Future<void> _copyPhrase() async {
    final confirmed = await showSabiBottomSheet<bool>(
      context: context,
      builder:
          (ctx) => Column(
            key: const ValueKey('seed_copy_sheet'),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                width: 52.w,
                height: 52.w,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppColors.statusDanger.withValues(alpha: 0.14),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Iconsax.danger,
                  size: 24.sp,
                  color: AppColors.statusDanger,
                ),
              ),
              SizedBox(height: 16.h),
              Text('Copy recovery phrase?', style: AppText.h2),
              SizedBox(height: 8.h),
              Text(seedCopyWarning, style: AppText.body),
              SizedBox(height: 24.h),
              SabiPrimaryButton(
                key: const ValueKey('seed_copy_confirm'),
                label: 'Copy',
                onPressed: () => Navigator.pop(ctx, true),
              ),
              SizedBox(height: 10.h),
              SabiSecondaryButton(
                key: const ValueKey('seed_copy_cancel'),
                label: 'Cancel',
                onPressed: () => Navigator.pop(ctx, false),
              ),
            ],
          ),
    );
    if (confirmed != true || !mounted || _seedWords.isEmpty) return;
    await ref.read(sensitiveClipboardProvider).copy(_seedWords.join(' '));
    HapticFeedback.mediumImpact();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        key: ValueKey('seed_copied_toast'),
        behavior: SnackBarBehavior.floating,
        content: Text(seedCopiedMessage),
      ),
    );
  }

  /// Load the wallet's actual mnemonic. This screen never generates a seed of
  /// its own: a phrase that does not belong to the wallet would give the user
  /// a backup that cannot restore their funds.
  Future<void> _loadMnemonic() async {
    String? mnemonic;
    try {
      mnemonic = await BreezSparkService.getMnemonic();
    } catch (e) {
      LoggerService.warn('SeedPhraseScreen: wallet store unavailable: ${e.runtimeType}');
    }
    // Fall back to the copy in secure storage, also when the wallet store
    // could not be read at all.
    if (mnemonic == null || mnemonic.isEmpty) {
      try {
        mnemonic = await ref.read(secureStorageServiceProvider).getMnemonic();
      } catch (e) {
        LoggerService.warn('SeedPhraseScreen: failed to load mnemonic: ${e.runtimeType}');
      }
    }

    if (!mounted) return;

    final normalized = mnemonic?.trim().split(RegExp(r'\s+')).join(' ');
    if (normalized == null ||
        normalized.isEmpty ||
        !bip39.validateMnemonic(normalized)) {
      setState(() {
        _isLoading = false;
        _loadError =
            'We couldn\'t load your recovery phrase. Close Sabi, open it '
            'again and try once more.';
      });
      return;
    }

    setState(() {
      _seedWords = normalized.split(' ');
      _isLoading = false;
    });
  }

  void _onWroteThemDown() {
    setState(() => _isRevealed = false);
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => VerifyBackupScreen(seedWords: _seedWords),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return Scaffold(
        backgroundColor: AppColors.bgCanvas,
        body: SafeArea(
          child: Padding(
            padding: EdgeInsets.all(20.w),
            child: const SabiSkeletonList(count: 6),
          ),
        ),
      );
    }

    if (_loadError != null) {
      return OnboardingScaffold(
        title: 'Recovery phrase',
        children: [
          SabiNotice(
            message: _loadError!,
            icon: Iconsax.warning_2,
            tone: SabiTone.red,
          ),
        ],
      );
    }

    final count = _seedWords.length;
    return OnboardingScaffold(
      title: 'Recovery phrase',
      bottom: SabiButton(
        label: 'I\'ve written them down',
        onPressed: _isRevealed ? _onWroteThemDown : null,
      ),
      children: [
        Text('Write down these $count words', style: AppText.h1),
        SizedBox(height: 8.h),
        Text(
          'On paper, in this order. You\'ll be asked for a few of them next.',
          style: AppText.body,
        ),
        SizedBox(height: 20.h),
        _PhraseCard(
          words: _seedWords,
          revealed: _isRevealed,
          onReveal: () {
            HapticFeedback.lightImpact();
            setState(() => _isRevealed = true);
          },
        ),
        if (_isRevealed && widget.isExistingWallet) ...[
          SizedBox(height: 12.h),
          Align(
            child: SabiPillButton(
              key: const ValueKey('seed_copy'),
              label: 'Copy',
              icon: Iconsax.copy,
              expand: false,
              background: AppColors.surfaceElevated,
              foreground: AppColors.textPrimary,
              onPressed: _copyPhrase,
            ),
          ),
        ],
        if (_isRevealed)
          Align(
            child: TextButton.icon(
              onPressed: () => setState(() => _isRevealed = false),
              icon: Icon(
                Iconsax.eye_slash,
                size: 18.sp,
                color: AppColors.textSecondary,
              ),
              label: Text('Hide words', style: AppText.label),
            ),
          ),
        SizedBox(height: 12.h),
        SabiNotice(
          icon: Iconsax.danger,
          tone: SabiTone.red,
          message:
              'Never share these words. Anyone who has them can take your '
              'money, and Sabi support will never ask for them.',
        ),
        SizedBox(height: 12.h),
        const OnboardingTips(
          title: 'Keep it safe',
          tips: [
            'Write it on paper. No screenshots, notes, email, chat or cloud.',
            'Keep copies in more than one safe place.',
            'Check every word is spelled right.',
          ],
        ),
      ],
    );
  }
}

/// The word grid, blurred behind a "tap to reveal" cover until [revealed].
class _PhraseCard extends StatelessWidget {
  const _PhraseCard({
    required this.words,
    required this.revealed,
    required this.onReveal,
  });

  final List<String> words;
  final bool revealed;
  final VoidCallback onReveal;

  @override
  Widget build(BuildContext context) {
    return SabiCard(
      padding: EdgeInsets.all(12.w),
      child: Stack(
        children: [
          ImageFiltered(
            enabled: !revealed,
            imageFilter: ImageFilter.blur(sigmaX: 9, sigmaY: 9),
            child: ExcludeSemantics(
              excluding: !revealed,
              child: SeedWordGrid(words: words),
            ),
          ),
          if (!revealed)
            Positioned.fill(
              child: Material(
                color: AppColors.surfaceCard.withValues(alpha: 0.55),
                borderRadius: BorderRadius.circular(AppRadius.sm),
                child: InkWell(
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                  onTap: onReveal,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      SabiToneIcon(icon: Iconsax.eye, size: 48.w),
                      SizedBox(height: 12.h),
                      Text('Tap to reveal', style: AppText.title),
                      SizedBox(height: 4.h),
                      Text(
                        'Make sure nobody can see your screen',
                        style: AppText.caption,
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Asks for a few random words of the phrase. The wallet only counts as
/// backed up once they match.
class VerifyBackupScreen extends ConsumerStatefulWidget {
  final List<String> seedWords;

  const VerifyBackupScreen({super.key, required this.seedWords});

  @override
  ConsumerState<VerifyBackupScreen> createState() => _VerifyBackupScreenState();
}

class _VerifyBackupScreenState extends ConsumerState<VerifyBackupScreen> {
  final _random = Random.secure();
  late List<int> _positions;
  late final List<TextEditingController> _controllers;
  late final List<FocusNode> _focusNodes;
  bool _isSaving = false;
  bool _mismatch = false;

  @override
  void initState() {
    super.initState();
    SeedPhraseSecurity.enableSecureScreen();
    _controllers = List.generate(
      _kVerifyWordCount,
      (_) => TextEditingController(),
    );
    _focusNodes = List.generate(_kVerifyWordCount, (_) => FocusNode());
    _pickPositions();
  }

  @override
  void dispose() {
    // The phrase screen underneath keeps the secure flag on until it closes.
    for (final c in _controllers) {
      c.dispose();
    }
    for (final f in _focusNodes) {
      f.dispose();
    }
    super.dispose();
  }

  /// Pick distinct random word positions (0-based), sorted ascending, so the
  /// user cannot pass by remembering a fixed handful of words.
  void _pickPositions() {
    final all = List<int>.generate(widget.seedWords.length, (i) => i)
      ..shuffle(_random);
    _positions = all.take(_kVerifyWordCount).toList()..sort();
    for (final c in _controllers) {
      c.clear();
    }
  }

  bool get _canVerify =>
      !_isSaving && _controllers.every((c) => c.text.trim().isNotEmpty);

  Future<void> _onVerify() async {
    FocusScope.of(context).unfocus();
    var allCorrect = true;
    for (var i = 0; i < _positions.length; i++) {
      final entered = _controllers[i].text.trim().toLowerCase();
      if (entered != widget.seedWords[_positions[i]]) {
        allCorrect = false;
        break;
      }
    }

    if (!allCorrect) {
      // Ask for a fresh set of words on every failed attempt.
      HapticFeedback.heavyImpact();
      setState(() {
        _pickPositions();
        _mismatch = true;
      });
      return;
    }

    setState(() => _isSaving = true);

    // Only now is the wallet considered backed up.
    final storage = ref.read(secureStorageServiceProvider);
    await storage.saveBackupStatus('seed');
    try {
      await ref
          .read(suggestionsProvider.notifier)
          .markCompleted(SuggestionType.backup);
    } catch (_) {}

    if (!mounted) return;

    // Backups start from Home or Settings; go back to the app's first screen.
    final messenger = ScaffoldMessenger.of(context);
    Navigator.of(context).popUntil((route) => route.isFirst);
    messenger.showSnackBar(
      const SnackBar(
        backgroundColor: AppColors.accentGreen,
        behavior: SnackBarBehavior.floating,
        content: Text(
          'Backup checked. Your wallet is protected.',
          style: TextStyle(color: AppColors.textPrimary),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return OnboardingScaffold(
      title: 'Check your backup',
      bottom: SabiButton(
        label: 'Confirm backup',
        loading: _isSaving,
        onPressed: _canVerify ? _onVerify : null,
      ),
      children: [
        const OnboardingIntro(
          icon: Iconsax.task_square,
          title: 'Enter these words',
          body:
              'Use your written copy to fill in the words at these '
              'positions.',
        ),
        SizedBox(height: 16.h),
        if (_mismatch) ...[
          const SabiNotice(
            icon: Iconsax.warning_2,
            tone: SabiTone.red,
            message:
                'Some words didn\'t match. Check your written copy and try '
                'these words instead.',
          ),
          SizedBox(height: 16.h),
        ],
        for (var i = 0; i < _positions.length; i++) ...[
          Text('Word #${_positions[i] + 1}', style: AppText.label),
          SizedBox(height: 8.h),
          SabiTextField(
            key: ValueKey('verify-${_positions[i]}'),
            controller: _controllers[i],
            focusNode: _focusNodes[i],
            hint: 'Enter word ${_positions[i] + 1}',
            private: true,
            textInputAction:
                i == _positions.length - 1
                    ? TextInputAction.done
                    : TextInputAction.next,
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp('[a-zA-Z]')),
            ],
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) {
              if (i < _positions.length - 1) {
                _focusNodes[i + 1].requestFocus();
              } else if (_canVerify) {
                _onVerify();
              }
            },
          ),
          SizedBox(height: 16.h),
        ],
      ],
    );
  }
}
