import 'dart:math';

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
import 'package:sabi_wallet/features/cashu/application/ecash_recovery.dart';
import 'package:sabi_wallet/features/cashu/application/ecash_service.dart';
import 'package:sabi_wallet/features/cashu/domain/ecash_backup_quiz.dart';
import 'package:sabi_wallet/features/onboarding/presentation/widgets/onboarding_widgets.dart';

/// Warning shown before and next to the ecash recovery words.
const ecashWordsWarning =
    'These words control your ecash. Anyone with them can take it. Sabi '
    'cannot recover them. Never share them or type them anywhere else.';

/// Device lock / app PIN check before the words are shown. Tests pass their
/// own.
typedef EcashAuthenticate = Future<bool> Function(BuildContext context);

/// Turns Android FLAG_SECURE on or off. Defaults to [SeedPhraseSecurity].
typedef EcashSecureScreen = Future<void> Function(bool secure);

Future<void> _defaultSecure(bool secure) =>
    secure
        ? SeedPhraseSecurity.enableSecureScreen()
        : SeedPhraseSecurity.disableSecureScreen();

enum _BackupStep { intro, words, confirm }

/// "Back up recovery words": unlock → warning + 12 numbered words → enter 3
/// random words → marked backed up. Screenshots are blocked while the words
/// or the answers are on screen, and the words are hidden again (unlock
/// needed) when the app goes to the background. Pops `true` when done.
class EcashBackupScreen extends ConsumerStatefulWidget {
  const EcashBackupScreen({
    super.key,
    required this.recovery,
    this.authenticate,
    this.secureScreen,
    this.random,
  });

  final EcashRecovery recovery;
  final EcashAuthenticate? authenticate;
  final EcashSecureScreen? secureScreen;
  final Random? random;

  @override
  ConsumerState<EcashBackupScreen> createState() => _EcashBackupScreenState();
}

class _EcashBackupScreenState extends ConsumerState<EcashBackupScreen>
    with WidgetsBindingObserver {
  _BackupStep _step = _BackupStep.intro;
  List<String> _words = const [];
  EcashBackupQuiz? _quiz;
  List<TextEditingController> _answers = const [];
  String? _error;
  String? _quizMessage;
  bool _busy = false;
  bool _secure = false;

  EcashSecureScreen get _setSecure => widget.secureScreen ?? _defaultSecure;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _setSecureFlag(false);
    _disposeAnswers();
    _words = const [];
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Leaving the app hides the words; they need a new unlock to come back.
    // FLAG_SECURE stays on until this screen closes so the recent-apps
    // preview never shows them.
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      if (_step != _BackupStep.intro && mounted) _reset();
    }
  }

  void _setSecureFlag(bool on) {
    if (_secure == on) return;
    _secure = on;
    _setSecure(on);
  }

  void _disposeAnswers() {
    for (final c in _answers) {
      c.clear();
      c.dispose();
    }
    _answers = const [];
  }

  void _reset() {
    _disposeAnswers();
    setState(() {
      _words = const [];
      _quiz = null;
      _quizMessage = null;
      _step = _BackupStep.intro;
    });
  }

  Future<bool> _authenticate() {
    final custom = widget.authenticate;
    if (custom != null) return custom(context);
    return SeedPhraseSecurity.authenticate(
      context,
      ref.read(secureStorageServiceProvider),
    );
  }

  Future<void> _reveal() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (!await _authenticate()) {
        if (mounted) setState(() => _busy = false);
        return;
      }
      _setSecureFlag(true);
      final words = await widget.recovery.revealWords();
      if (!mounted) return;
      HapticFeedback.lightImpact();
      setState(() {
        _words = words;
        _step = _BackupStep.words;
        _busy = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error =
              'Could not load your recovery words. ${ecashErrorMessage(e)}';
        });
      }
    }
  }

  void _startConfirm() {
    final quiz = EcashBackupQuiz(_words, random: widget.random);
    _disposeAnswers();
    setState(() {
      _quiz = quiz;
      _answers = List.generate(quiz.askCount, (_) => TextEditingController());
      _quizMessage = null;
      _step = _BackupStep.confirm;
    });
  }

  Future<void> _check() async {
    final quiz = _quiz!;
    FocusScope.of(context).unfocus();
    final result = quiz.check([for (final c in _answers) c.text]);
    switch (result) {
      case EcashQuizResult.correct:
        setState(() => _busy = true);
        await widget.recovery.markBackedUp();
        if (!mounted) return;
        for (final c in _answers) {
          c.clear();
        }
        _words = const [];
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            backgroundColor: AppColors.accentGreen,
            behavior: SnackBarBehavior.floating,
            content: Text(
              'Ecash recovery words backed up.',
              style: TextStyle(color: AppColors.onPrimary),
            ),
          ),
        );
        Navigator.of(context).pop(true);
      case EcashQuizResult.wrong:
        HapticFeedback.heavyImpact();
        setState(() {
          _quizMessage =
              'Some words didn\'t match. Check your written copy and try '
              'again.';
        });
      case EcashQuizResult.wrongNewPositions:
        HapticFeedback.heavyImpact();
        for (final c in _answers) {
          c.clear();
        }
        setState(() {
          _quizMessage =
              'Still not matching, so here are different words. Check your '
              'written copy.';
        });
    }
  }

  @override
  Widget build(BuildContext context) => switch (_step) {
    _BackupStep.intro => _intro(),
    _BackupStep.words => _wordsView(),
    _BackupStep.confirm => _confirmView(),
  };

  Widget _warning() => const SabiNotice(
    key: Key('ecash-words-warning'),
    icon: Iconsax.danger,
    tone: SabiTone.red,
    message: ecashWordsWarning,
  );

  Widget _intro() => OnboardingScaffold(
    title: 'Ecash recovery words',
    bottom: SabiButton(
      key: const Key('ecash-backup-reveal'),
      label: 'Show my words',
      icon: Iconsax.eye,
      loading: _busy,
      onPressed: _reveal,
    ),
    children: [
      const OnboardingIntro(
        icon: Iconsax.key,
        title: 'Back up your ecash',
        body:
            'Your ecash wallet has its own 12 recovery words, separate from '
            'your main wallet. Write them on paper to get your ecash back if '
            'you lose this phone.',
      ),
      SizedBox(height: 16.h),
      _warning(),
      SizedBox(height: 12.h),
      Text(
        'You\'ll unlock your phone first. Make sure nobody can see your '
        'screen.',
        style: AppText.caption,
      ),
      if (_error != null) ...[
        SizedBox(height: 12.h),
        SabiNotice(tone: SabiTone.red, message: _error!),
      ],
    ],
  );

  Widget _wordsView() => OnboardingScaffold(
    title: 'Ecash recovery words',
    bottom: SabiButton(
      key: const Key('ecash-backup-written'),
      label: 'I\'ve written them down',
      onPressed: _startConfirm,
    ),
    children: [
      Text('Write down these ${_words.length} words', style: AppText.h1),
      SizedBox(height: 8.h),
      Text(
        'On paper, in this order. You\'ll be asked for 3 of them next.',
        style: AppText.body,
      ),
      SizedBox(height: 16.h),
      _warning(),
      SizedBox(height: 16.h),
      SabiCard(
        key: const Key('ecash-backup-words'),
        padding: EdgeInsets.all(12.w),
        child: SeedWordGrid(words: _words),
      ),
    ],
  );

  Widget _confirmView() {
    final quiz = _quiz!;
    final positions = quiz.positions;
    final filled = _answers.every((c) => c.text.trim().isNotEmpty);
    return OnboardingScaffold(
      title: 'Check your backup',
      onBack: () => setState(() => _step = _BackupStep.words),
      bottom: SabiButton(
        key: const Key('ecash-backup-confirm'),
        label: 'Confirm backup',
        loading: _busy,
        onPressed: filled && !_busy ? _check : null,
      ),
      children: [
        const OnboardingIntro(
          icon: Iconsax.task_square,
          title: 'Enter these words',
          body:
              'Use your written copy to fill in the words at these positions.',
        ),
        SizedBox(height: 16.h),
        if (_quizMessage != null) ...[
          SabiNotice(
            key: const Key('ecash-backup-mismatch'),
            icon: Iconsax.warning_2,
            tone: SabiTone.red,
            message: _quizMessage!,
          ),
          SizedBox(height: 16.h),
        ],
        for (var i = 0; i < positions.length; i++) ...[
          Text('Word #${positions[i] + 1}', style: AppText.label),
          SizedBox(height: 8.h),
          SabiTextField(
            key: ValueKey('ecash-verify-$i'),
            controller: _answers[i],
            hint: 'Enter word ${positions[i] + 1}',
            private: true,
            textInputAction:
                i == positions.length - 1
                    ? TextInputAction.done
                    : TextInputAction.next,
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp('[a-zA-Z]')),
            ],
            onChanged: (_) => setState(() {}),
          ),
          SizedBox(height: 16.h),
        ],
      ],
    );
  }
}

enum _RestoreStep { form, restoring, done }

/// "Restore from recovery words": 12 words → checks → NUT-09 restore from
/// the mint → "Restored N sats". Replaces the ecash wallet on this device.
/// Pops `true` when the wallet was replaced.
class EcashRestoreScreen extends StatefulWidget {
  const EcashRestoreScreen({
    super.key,
    required this.recovery,
    required this.service,
    this.secureScreen,
    this.onBackUpFirst,
  });

  final EcashRecovery recovery;

  /// The current wallet (for its balance).
  final EcashService service;
  final EcashSecureScreen? secureScreen;

  /// Opens the backup flow for the current words (when they hold sats and
  /// are not backed up).
  final Future<void> Function()? onBackUpFirst;

  @override
  State<EcashRestoreScreen> createState() => _EcashRestoreScreenState();
}

class _EcashRestoreScreenState extends State<EcashRestoreScreen> {
  final _words = TextEditingController();
  _RestoreStep _step = _RestoreStep.form;
  int? _balance;
  EcashRestoreBlock? _gate;
  bool _confirmed = false;
  String? _error;
  int _restored = 0;

  EcashSecureScreen get _setSecure => widget.secureScreen ?? _defaultSecure;

  @override
  void initState() {
    super.initState();
    _setSecure(true);
    _loadGate();
  }

  @override
  void dispose() {
    _setSecure(false);
    _words.clear();
    _words.dispose();
    super.dispose();
  }

  Future<void> _loadGate() async {
    try {
      // Restoring replaces the wallet at every mint, so gate on the total.
      final balance = await widget.service.totalBalance();
      final gate = await widget.recovery.restoreGate(balance);
      if (!mounted) return;
      setState(() {
        _balance = balance;
        _gate = gate;
      });
    } catch (e) {
      if (mounted) setState(() => _error = ecashErrorMessage(e));
    }
  }

  Future<void> _backUpFirst() async {
    await widget.onBackUpFirst?.call();
    if (mounted) await _loadGate();
  }

  Future<void> _restore() async {
    FocusScope.of(context).unfocus();
    final invalid = EcashRecovery.validateWords(_words.text);
    if (invalid != null) {
      setState(() => _error = invalid);
      return;
    }
    setState(() {
      _error = null;
      _step = _RestoreStep.restoring;
    });
    try {
      final sats = await widget.recovery.restore(
        _words.text,
        currentBalance: _balance ?? 0,
        confirmedReplace: _confirmed,
      );
      _words.clear();
      if (!mounted) return;
      setState(() {
        _restored = sats;
        _step = _RestoreStep.done;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _step = _RestoreStep.form;
        _error =
            e is EcashRestoreException
                ? e.message
                : 'Restore failed. ${ecashErrorMessage(e)}';
      });
    }
  }

  @override
  Widget build(BuildContext context) => switch (_step) {
    _RestoreStep.form => _form(),
    // Stay here until the mint answers: leaving would hide the result.
    _RestoreStep.restoring => PopScope(
      canPop: false,
      child: OnboardingScaffold(
        title: 'Restore ecash',
        onBack: () {},
        children: [
          SizedBox(height: 80.h),
          const Center(
            child: CircularProgressIndicator(color: AppColors.primary),
          ),
          SizedBox(height: 16.h),
          Text(
            'Asking the mint for your ecash…',
            key: const Key('ecash-restore-progress'),
            textAlign: TextAlign.center,
            style: AppText.body,
          ),
        ],
      ),
    ),
    _RestoreStep.done => OnboardingScaffold(
      title: 'Restore ecash',
      onBack: () => Navigator.of(context).pop(true),
      bottom: SabiButton(
        label: 'Done',
        onPressed: () => Navigator.of(context).pop(true),
      ),
      children: [
        SizedBox(height: 40.h),
        const Center(
          child: SabiToneIcon(icon: Iconsax.tick_circle, tone: SabiTone.green),
        ),
        SizedBox(height: 16.h),
        Text(
          'Restored ${sabiSats(_restored)}',
          key: const Key('ecash-restore-result'),
          textAlign: TextAlign.center,
          style: AppText.h1,
        ),
        SizedBox(height: 8.h),
        Text(
          _restored == 0
              ? 'The mint found no unspent ecash for these words. The wallet '
                  'now uses them.'
              : 'Your ecash wallet on this device now uses these words.',
          textAlign: TextAlign.center,
          style: AppText.body,
        ),
      ],
    ),
  };

  Widget _form() {
    final balance = _balance;
    final blocked = _gate == EcashRestoreBlock.currentNotBackedUp;
    final needsConfirm = _gate == EcashRestoreBlock.needsConfirmation;
    final canRestore =
        balance != null && !blocked && (!needsConfirm || _confirmed);
    return OnboardingScaffold(
      title: 'Restore ecash',
      bottom: SabiButton(
        key: const Key('ecash-restore-submit'),
        label: 'Restore',
        icon: Iconsax.refresh,
        onPressed: canRestore ? _restore : null,
      ),
      children: [
        const OnboardingIntro(
          icon: Iconsax.key,
          title: 'Enter your 12 ecash words',
          body:
              'Use the recovery words of an ecash wallet (not your main '
              'wallet), separated by spaces.',
        ),
        SizedBox(height: 16.h),
        SabiNotice(
          key: const Key('ecash-restore-warning'),
          icon: Iconsax.warning_2,
          tone: SabiTone.yellow,
          message:
              balance != null && balance > 0
                  ? 'This replaces the ecash wallet on this device, which '
                      'holds ${sabiSats(balance)}. You can only get those '
                      'back with its current recovery words.'
                  : 'This replaces the ecash wallet on this device.',
        ),
        if (blocked) ...[
          SizedBox(height: 12.h),
          SabiNotice(
            key: const Key('ecash-restore-blocked'),
            icon: Iconsax.danger,
            tone: SabiTone.red,
            message:
                'Your current ecash words are not backed up. Back them up '
                'first, or the ${sabiSats(balance ?? 0)} in this wallet '
                'will be lost.',
          ),
          if (widget.onBackUpFirst != null) ...[
            SizedBox(height: 12.h),
            SabiButton(
              key: const Key('ecash-restore-backup-first'),
              label: 'Back up current words',
              secondary: true,
              onPressed: _backUpFirst,
            ),
          ],
        ],
        SizedBox(height: 16.h),
        SabiTextField(
          key: const Key('ecash-restore-words'),
          controller: _words,
          hint: 'word1 word2 word3 …',
          maxLines: 4,
          minLines: 3,
          private: true,
          error: _error != null,
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'[a-zA-Z\s]')),
          ],
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          },
        ),
        if (_error != null) ...[
          SizedBox(height: 8.h),
          Text(
            _error!,
            key: const Key('ecash-restore-error'),
            style: AppText.caption.copyWith(color: AppColors.accentRed),
          ),
        ],
        if (needsConfirm) ...[
          SizedBox(height: 12.h),
          CheckboxListTile(
            key: const Key('ecash-restore-confirm'),
            value: _confirmed,
            onChanged: (v) => setState(() => _confirmed = v ?? false),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            activeColor: AppColors.primary,
            title: Text(
              'I have the current words written down and want to replace '
              'this ecash wallet.',
              style: AppText.body,
            ),
          ),
        ],
      ],
    );
  }
}
