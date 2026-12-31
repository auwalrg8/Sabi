import 'dart:async';

import 'package:sabi_wallet/features/cashu/data/ecash_bootstrap.dart';
import 'package:bip39/bip39.dart' as bip39;
// The English word list is not exported from the package's public API.
// ignore: implementation_imports
import 'package:bip39/src/wordlists/english.dart' as bip39_english;
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/services/secure_storage_service.dart';
import 'package:sabi_wallet/core/services/seed_phrase_security.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/services/breez_spark_service.dart';
import 'package:sabi_wallet/services/firebase/fcm_token_registration_service.dart';
import 'package:sabi_wallet/services/firebase/webhook_bridge_services.dart';

import '../../domain/wallet_creation_error.dart';
import '../widgets/onboarding_widgets.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';

final Set<String> _wordSet = bip39_english.WORDLIST.toSet();

/// True when [word] is a BIP39 English word.
bool isRecoveryWord(String word) => _wordSet.contains(word);

/// True when [partial] could still become a recovery word as the user types.
bool couldBeRecoveryWord(String partial) =>
    partial.isEmpty || bip39_english.WORDLIST.any((w) => w.startsWith(partial));

/// Result of checking a typed or pasted recovery phrase.
class RecoveryPhraseCheck {
  const RecoveryPhraseCheck(this.words, this.unknown, this.error);

  /// The words, lower-cased, in order.
  final List<String> words;

  /// Words that are not in the BIP39 word list.
  final List<String> unknown;

  /// Why the phrase can't be used, or null when it can.
  final String? error;

  String get mnemonic => words.join(' ');
}

/// Normalises [text] (case, spaces, new lines, numbering such as "1." from a
/// copied list) and checks it is a 12 or 24-word BIP39 phrase.
RecoveryPhraseCheck checkRecoveryPhrase(String text) {
  final words =
      text
          .toLowerCase()
          .split(RegExp(r'[^a-z]+'))
          .where((w) => w.isNotEmpty)
          .toList();
  final unknown = words.where((w) => !isRecoveryWord(w)).toList();
  String? error;
  if (words.isEmpty) {
    error = 'Enter your recovery phrase';
  } else if (unknown.isNotEmpty) {
    error =
        unknown.length == 1
            ? '"${unknown.first}" isn\'t a recovery word. Check the spelling.'
            : '${unknown.length} words aren\'t recovery words: '
                '${unknown.take(3).join(', ')}${unknown.length > 3 ? '…' : ''}';
  } else if (words.length != 12 && words.length != 24) {
    error =
        'A recovery phrase has 12 or 24 words. You entered ${words.length}.';
  } else if (!bip39.validateMnemonic(words.join(' '))) {
    error =
        'These words aren\'t a valid recovery phrase. Check that they\'re '
        'in the right order.';
  }
  return RecoveryPhraseCheck(words, unknown, error);
}

/// Restores a wallet from its 12 or 24-word recovery phrase.
class SeedRecoveryScreen extends ConsumerStatefulWidget {
  const SeedRecoveryScreen({super.key});

  @override
  ConsumerState<SeedRecoveryScreen> createState() => _SeedRecoveryScreenState();
}

class _SeedRecoveryScreenState extends ConsumerState<SeedRecoveryScreen> {
  final TextEditingController _pasteController = TextEditingController();
  List<TextEditingController> _controllers = [];
  List<FocusNode> _focusNodes = [];
  int _wordCount = 12; // New wallets use 12 words; older wallets use 24
  bool _usePasteMode = true;
  bool _isRestoring = false;
  bool _pastedFromClipboard = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    SeedPhraseSecurity.enableSecureScreen();
    _createFields();
  }

  @override
  void dispose() {
    SeedPhraseSecurity.disableSecureScreen();
    _pasteController.dispose();
    _disposeFields();
    super.dispose();
  }

  void _disposeFields() {
    for (final c in _controllers) {
      c.dispose();
    }
    for (final f in _focusNodes) {
      f.dispose();
    }
  }

  /// Rebuilds the word fields for [_wordCount], keeping words already typed.
  void _createFields() {
    final old = _controllers.map((c) => c.text).toList();
    _disposeFields();
    _controllers = List.generate(
      _wordCount,
      (i) => TextEditingController(text: i < old.length ? old[i] : ''),
    );
    _focusNodes = List.generate(_wordCount, (_) => FocusNode());
  }

  void _setMode(int index) {
    final paste = index == 0;
    if (paste == _usePasteMode) return;
    setState(() {
      // Carry the words over so switching modes never loses what was typed.
      if (paste) {
        final typed = _controllers.map((c) => c.text.trim()).join(' ').trim();
        if (typed.isNotEmpty) _pasteController.text = typed;
      } else {
        final words = checkRecoveryPhrase(_pasteController.text).words;
        if (words.length > 12) _wordCount = 24;
        _createFields();
        for (var i = 0; i < _wordCount; i++) {
          _controllers[i].text = i < words.length ? words[i] : '';
        }
      }
      _usePasteMode = paste;
      _errorMessage = null;
    });
  }

  void _setWordCount(int count) {
    if (count == _wordCount) return;
    setState(() {
      _wordCount = count;
      _createFields();
      _errorMessage = null;
    });
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty || !mounted) return;
    setState(() {
      _pasteController.text = text;
      _pastedFromClipboard = true;
      _errorMessage = null;
    });
  }

  void _onWordChanged(int index, String value) {
    final words = value.trim().split(RegExp(r'\s+'));
    if (words.length > 1) {
      // Several words pasted into one field: spread them over the fields.
      for (var i = 0; i < words.length && index + i < _wordCount; i++) {
        _controllers[index + i].text = words[i].toLowerCase();
      }
      final next = (index + words.length).clamp(0, _wordCount - 1);
      _focusNodes[next].requestFocus();
    } else if (value.endsWith(' ') && index < _wordCount - 1) {
      _controllers[index].text = value.trim();
      _focusNodes[index + 1].requestFocus();
    }
    setState(() => _errorMessage = null);
  }

  String get _input =>
      _usePasteMode
          ? _pasteController.text
          : _controllers.map((c) => c.text.trim()).join(' ');

  Future<void> _restoreWallet() async {
    FocusScope.of(context).unfocus();
    if (!_usePasteMode && _controllers.any((c) => c.text.trim().isEmpty)) {
      setState(() => _errorMessage = 'Enter all $_wordCount words');
      return;
    }
    final check = checkRecoveryPhrase(_input);
    if (check.error != null) {
      setState(() => _errorMessage = check.error);
      return;
    }
    final mnemonic = check.mnemonic;

    setState(() {
      _isRestoring = true;
      _errorMessage = null;
    });

    try {
      await BreezSparkService.initializeSparkSDK(
        mnemonic: mnemonic,
        isRestore: true,
      );

      // Persist mnemonic and backup status so the UI knows it is backed up.
      final storage = ref.read(secureStorageServiceProvider);
      await storage.saveWalletSeed(mnemonic);
      await storage.saveBackupStatus('seed');
      // The phrase also brings back the Nostr identity (and, when Ecash
      // opens, the ecash: docs/ONE_RECOVERY_PHRASE.md).
      unawaited(ensureDerivedNostrIdentity());

      // Don't leave a pasted recovery phrase sitting on the clipboard.
      if (_usePasteMode || _pastedFromClipboard) {
        await Clipboard.setData(const ClipboardData(text: ''));
      }

      await BreezSparkService.setOnboardingComplete();
      BreezWebhookBridgeService().startListening();
      FCMTokenRegistrationService().registerToken();

      if (!mounted) return;
      // Clear the whole onboarding stack so Back can't return to it.
      Navigator.of(context).pushNamedAndRemoveUntil('/home', (_) => false);
    } catch (e, st) {
      final failure = WalletCreationFailure.from(e);
      LoggerService.error(
        'SeedRecoveryScreen: restore failed: ${failure.detail}',
        stackTrace: st,
      );
      // Key and bridge problems get their specific message; anything else
      // keeps the restore wording.
      final generic = WalletCreationFailure.from(Object()).userMessage;
      final message =
          failure.userMessage == generic
              ? 'We couldn\'t restore your wallet. Check your internet '
                  'connection and try again.'
              : failure.userMessage;
      if (!mounted) return;
      setState(() {
        _isRestoring = false;
        _errorMessage =
            kDebugMode ? '$message\n\nDebug: ${failure.detail}' : message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    // While the wallet restores, show a full step instead of the form, and
    // keep Back from abandoning a restore half way.
    if (_isRestoring) {
      return const PopScope(canPop: false, child: _RestoringView());
    }
    return OnboardingScaffold(
      title: 'Restore wallet',
      bottom: SabiButton(label: 'Restore wallet', onPressed: _restoreWallet),
      children: [
        const OnboardingIntro(
          icon: Iconsax.key,
          title: 'Enter your recovery phrase',
          body:
              'The 12 or 24 words you wrote down when you backed up your '
              'wallet, in the same order.',
        ),
        SizedBox(height: 20.h),
        SabiSegmented(
          labels: const ['Paste phrase', 'Type words'],
          index: _usePasteMode ? 0 : 1,
          onChanged: _setMode,
        ),
        SizedBox(height: 16.h),
        if (_usePasteMode) _buildPasteField() else _buildWordGrid(),
        if (_errorMessage != null) ...[
          SizedBox(height: 16.h),
          SabiNotice(
            message: _errorMessage!,
            icon: Iconsax.warning_2,
            tone: SabiTone.red,
          ),
        ],
        SizedBox(height: 16.h),
        const SabiNotice(
          icon: Iconsax.lock_1,
          tone: SabiTone.neutral,
          message:
              'Your words never leave this phone. Sabi will never ask you '
              'for them.',
        ),
      ],
    );
  }

  Widget _buildPasteField() {
    final check = checkRecoveryPhrase(_pasteController.text);
    final count = check.words.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SabiTextField(
          controller: _pasteController,
          hint: 'word1 word2 word3 …',
          private: true,
          keyboardType: TextInputType.multiline,
          maxLines: 5,
          minLines: 4,
          error: check.unknown.isNotEmpty,
          onChanged: (_) => setState(() => _errorMessage = null),
        ),
        SizedBox(height: 10.h),
        Row(
          children: [
            Expanded(
              child: Text(
                count == 0
                    ? '12 or 24 words'
                    : check.unknown.isNotEmpty
                    ? 'Check: ${check.unknown.take(3).join(', ')}'
                    : '$count ${count == 1 ? 'word' : 'words'}',
                style: AppText.caption.copyWith(
                  color:
                      check.unknown.isNotEmpty
                          ? AppColors.accentRed
                          : count == 12 || count == 24
                          ? AppColors.accentGreen
                          : AppColors.textTertiary,
                ),
              ),
            ),
            SizedBox(width: 8.w),
            SabiFilterPill(
              label: 'Paste',
              icon: Iconsax.clipboard_text,
              selected: false,
              onTap: _pasteFromClipboard,
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildWordGrid() {
    final half = _wordCount ~/ 2;
    Widget column(int from) => Expanded(
      child: Column(
        children: [
          for (var i = from; i < from + half; i++)
            Padding(
              padding: EdgeInsets.only(bottom: 8.h),
              child: _WordField(
                index: i,
                controller: _controllers[i],
                focusNode: _focusNodes[i],
                last: i == _wordCount - 1,
                onChanged: (v) => _onWordChanged(i, v),
                onSubmitted: () {
                  if (i < _wordCount - 1) _focusNodes[i + 1].requestFocus();
                },
              ),
            ),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: Text('Number of words', style: AppText.label)),
            for (final n in const [12, 24])
              Padding(
                padding: EdgeInsets.only(left: 8.w),
                child: SabiFilterPill(
                  label: '$n',
                  selected: _wordCount == n,
                  onTap: () => _setWordCount(n),
                ),
              ),
          ],
        ),
        SizedBox(height: 12.h),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [column(0), SizedBox(width: 8.w), column(half)],
        ),
      ],
    );
  }
}

/// Full-screen step shown while the wallet restores from the phrase.
class _RestoringView extends StatelessWidget {
  const _RestoringView();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: const ValueKey('seed_recovery_restoring'),
      backgroundColor: AppColors.bgCanvas,
      body: SafeArea(
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 24.w),
          child: Column(
            children: [
              const Spacer(flex: 3),
              Container(
                width: 76.w,
                height: 76.w,
                decoration: const BoxDecoration(
                  color: AppColors.surfaceCard,
                  shape: BoxShape.circle,
                ),
                padding: EdgeInsets.all(22.w),
                child: const CircularProgressIndicator(
                  strokeWidth: 2.5,
                  color: AppColors.textPrimary,
                ),
              ),
              SizedBox(height: 24.h),
              Text(
                'Restoring your wallet',
                style: AppText.h1,
                textAlign: TextAlign.center,
              ),
              SizedBox(height: 8.h),
              Text(
                'Finding your balance and payment history. This can take '
                'a minute, so keep the app open.',
                style: AppText.body,
                textAlign: TextAlign.center,
              ),
              const Spacer(flex: 4),
              const SabiNotice(
                icon: Iconsax.lock_1,
                tone: SabiTone.neutral,
                message:
                    'Your words never leave this phone. Sabi will never ask '
                    'you for them.',
              ),
              SizedBox(height: 16.h),
            ],
          ),
        ),
      ),
    );
  }
}

/// One numbered word input; turns red once its text can't be a valid word.
class _WordField extends StatelessWidget {
  const _WordField({
    required this.index,
    required this.controller,
    required this.focusNode,
    required this.last,
    required this.onChanged,
    required this.onSubmitted,
  });

  final int index;
  final TextEditingController controller;
  final FocusNode focusNode;
  final bool last;
  final ValueChanged<String> onChanged;
  final VoidCallback onSubmitted;

  @override
  Widget build(BuildContext context) {
    final text = controller.text.trim().toLowerCase();
    final bad =
        focusNode.hasFocus
            ? !couldBeRecoveryWord(text)
            : text.isNotEmpty && !isRecoveryWord(text);
    return Container(
      height: 46.h,
      decoration: BoxDecoration(
        color: AppColors.surfaceCard,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        border: Border.all(
          color:
              bad
                  ? AppColors.statusDanger.withValues(alpha: 0.7)
                  : Colors.transparent,
        ),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 30.w,
            child: Text(
              '${index + 1}',
              textAlign: TextAlign.center,
              style: AppText.caption.copyWith(color: AppColors.textMuted),
            ),
          ),
          Expanded(
            child: TextField(
              controller: controller,
              focusNode: focusNode,
              autocorrect: false,
              enableSuggestions: false,
              enableIMEPersonalizedLearning: false,
              keyboardType: TextInputType.visiblePassword,
              textInputAction:
                  last ? TextInputAction.done : TextInputAction.next,
              cursorColor: AppColors.textPrimary,
              style: AppText.title,
              decoration: InputDecoration(
                isDense: true,
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                contentPadding: EdgeInsets.only(right: 10.w),
                hintText: 'word',
                hintStyle: AppText.body.copyWith(color: AppColors.textMuted),
              ),
              onChanged: onChanged,
              onSubmitted: (_) => onSubmitted(),
            ),
          ),
        ],
      ),
    );
  }
}
