import 'dart:math';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/services/seed_phrase_security.dart';
import 'package:sabi_wallet/features/home/providers/suggestions_provider.dart';
import 'package:sabi_wallet/features/onboarding/presentation/screens/wallet_creation_animation_screen.dart';
import 'package:sabi_wallet/core/services/secure_storage_service.dart';
import 'package:sabi_wallet/services/breez_spark_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:bip39/bip39.dart' as bip39;

/// Number of words the user must re-enter to prove they wrote the phrase down.
const int _kVerifyWordCount = 4;

class SeedPhraseScreen extends ConsumerStatefulWidget {
  final bool isRestoring;

  /// True when backing up a wallet that already exists (from Home/Settings).
  /// After verification the user is returned to where they came from instead
  /// of the wallet-creation animation.
  final bool isExistingWallet;

  const SeedPhraseScreen({
    super.key,
    this.isRestoring = false,
    this.isExistingWallet = false,
  });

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

  /// Load the wallet's actual mnemonic. This screen never generates a seed of
  /// its own: a phrase that does not belong to the wallet would give the user
  /// a backup that cannot restore their funds.
  Future<void> _loadMnemonic() async {
    String? mnemonic;
    try {
      mnemonic = await BreezSparkService.getMnemonic();
      if (mnemonic == null || mnemonic.isEmpty) {
        final storage = ref.read(secureStorageServiceProvider);
        mnemonic = await storage.getMnemonic();
      }
    } catch (e) {
      debugPrint('SeedPhraseScreen: failed to load mnemonic: $e');
    }

    if (!mounted) return;

    final normalized = mnemonic?.trim().split(RegExp(r'\s+')).join(' ');
    if (normalized == null ||
        normalized.isEmpty ||
        !bip39.validateMnemonic(normalized)) {
      setState(() {
        _isLoading = false;
        _loadError =
            'Your recovery phrase could not be loaded. Please restart the app and try again.';
      });
      return;
    }

    setState(() {
      _seedWords = normalized.split(' ');
      _isLoading = false;
    });
  }

  void _onRevealPressed() {
    setState(() => _isRevealed = true);
  }

  void _onHidePressed() {
    setState(() => _isRevealed = false);
  }

  void _onWroteThemDown() {
    setState(() => _isRevealed = false);
    Navigator.push(
      context,
      MaterialPageRoute(
        builder:
            (_) => VerifyBackupScreen(
              seedWords: _seedWords,
              isExistingWallet: widget.isExistingWallet,
            ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return Scaffold(
        backgroundColor: AppColors.background,
        body: Center(
          child: CircularProgressIndicator(color: AppColors.primary),
        ),
      );
    }

    final wordCount = _seedWords.length;

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(31.w, 29.h, 31.w, 30.h),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  GestureDetector(
                    onTap: () => Navigator.pop(context),
                    child: SizedBox(
                      width: 24.w,
                      height: 24.h,
                      child: CustomPaint(painter: BackArrowPainter()),
                    ),
                  ),
                  SizedBox(width: 10.w),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _loadError != null
                              ? 'Recovery Phrase'
                              : 'Your $wordCount-Word Recovery Phrase',
                          style: TextStyle(
                            color: AppColors.textPrimary,
                            fontSize: 18.sp,
                            fontWeight: FontWeight.w500,
                            height: 32 / 18,
                          ),
                        ),
                        if (_loadError == null)
                          Text(
                            'Write down all $wordCount words in order',
                            style: TextStyle(
                              color: AppColors.textTertiary,
                              fontSize: 12.sp,
                              fontWeight: FontWeight.w400,
                              height: 20 / 12,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              SizedBox(height: 28.h),
              Expanded(
                child: SingleChildScrollView(
                  child:
                      _loadError != null
                          ? Text(
                            _loadError!,
                            style: TextStyle(
                              color: AppColors.accentRed,
                              fontSize: 14.sp,
                              height: 1.5,
                            ),
                          )
                          : Column(
                            spacing: 25.h,
                            children: [
                              _buildWarningCard(),
                              _buildSeedPhraseCard(),
                              _buildSecurityTipsCard(),
                            ],
                          ),
                ),
              ),
              SizedBox(height: 24.h),
              if (_loadError == null) _buildBottomButton(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildWarningCard() {
    return Container(
      padding: EdgeInsets.all(21.h),
      decoration: BoxDecoration(
        color: Color(0xFF111128).withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(20.r),
        border: Border.all(color: AppColors.accentRed, width: 1),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.15),
            blurRadius: 8,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 24.w,
            height: 24.h,
            child: CustomPaint(painter: WarningIconPainter()),
          ),
          SizedBox(width: 12.w),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Never share your recovery phrase',
                  style: TextStyle(
                    color: AppColors.accentRed,
                    fontSize: 14.sp,
                    fontWeight: FontWeight.w700,
                    height: 24 / 14,
                  ),
                ),
                SizedBox(height: 7.h),
                Text(
                  'Anyone with these ${_seedWords.length} words can take your Bitcoin. Write them on paper and store them somewhere safe and offline.',
                  style: TextStyle(
                    color: Color(0xFFD1D5DB),
                    fontSize: 12.sp,
                    fontWeight: FontWeight.w400,
                    height: 22 / 12,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSeedPhraseCard() {
    return Container(
      padding: EdgeInsets.all(24.h),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(20.r),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.15),
            blurRadius: 8,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        children: [
          Stack(
            children: [
              _buildSeedGrid(),
              if (!_isRevealed)
                Positioned.fill(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8.r),
                    child: BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 8, sigmaY: 8),
                      child: Container(color: Colors.transparent),
                    ),
                  ),
                ),
            ],
          ),
          SizedBox(height: 16.h),
          if (!_isRevealed) _buildRevealButton() else _buildHideButton(),
        ],
      ),
    );
  }

  Widget _buildSeedGrid() {
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        childAspectRatio: 2.2,
        crossAxisSpacing: 12,
        mainAxisSpacing: 12,
      ),
      itemCount: _seedWords.length,
      itemBuilder: (context, index) {
        return Container(
          padding: EdgeInsets.symmetric(horizontal: 12.w, vertical: 12.h),
          decoration: BoxDecoration(
            color: AppColors.background,
            borderRadius: BorderRadius.circular(8.r),
          ),
          child: Row(
            children: [
              Text(
                '${index + 1}.',
                style: TextStyle(
                  color: Color(0xFF6B7280),
                  fontSize: 12.sp,
                  fontWeight: FontWeight.w400,
                  height: 20 / 12,
                ),
              ),
              SizedBox(width: 12.w),
              Text(
                // Keep the words out of the widget tree until revealed so the
                // blur is not the only thing protecting them.
                _isRevealed ? _seedWords[index] : '••••••',
                style: TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 14.sp,
                  fontWeight: FontWeight.w500,
                  height: 24 / 14,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildRevealButton() {
    return SizedBox(
      width: double.infinity,
      height: 52.h,
      child: ElevatedButton(
        onPressed: _onRevealPressed,
        style: ElevatedButton.styleFrom(
          backgroundColor: AppColors.primary,
          foregroundColor: AppColors.textPrimary,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16.r),
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SizedBox(
              width: 20.w,
              height: 20.h,
              child: CustomPaint(painter: EyeIconPainter()),
            ),
            SizedBox(width: 8.w),
            Text(
              'Reveal Recovery Phrase',
              style: TextStyle(
                fontSize: 14.sp,
                color: AppColors.surface,
                fontWeight: FontWeight.w500,
                height: 24 / 14,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHideButton() {
    return SizedBox(
      width: double.infinity,
      height: 52.h,
      child: OutlinedButton(
        onPressed: _onHidePressed,
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.primary,
          side: const BorderSide(color: AppColors.primary, width: 1),
          elevation: 0,
          backgroundColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16.r),
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SizedBox(
              width: 20.w,
              height: 20.h,
              child: CustomPaint(painter: EyeOffIconPainter()),
            ),
            SizedBox(width: 8.w),
            Text(
              'Hide Recovery Phrase',
              style: TextStyle(
                fontSize: 14.sp,
                fontWeight: FontWeight.w500,
                height: 24 / 14,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSecurityTipsCard() {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 20.w, vertical: 20.h),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(20.r),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.15),
            blurRadius: 8,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        spacing: 11.h,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Security Tips',
            style: TextStyle(
              color: AppColors.textPrimary,
              fontSize: 14.sp,
              fontWeight: FontWeight.w500,
              height: 24 / 14,
            ),
          ),

          _buildSecurityTip(
            'Write it on paper. Never take a screenshot, copy it, or save it in notes, email, chat or cloud storage.',
          ),
          _buildSecurityTip('Keep copies in more than one safe place'),
          _buildSecurityTip(
            'Never share it with anyone, including Sabi support',
          ),
        ],
      ),
    );
  }

  Widget _buildSecurityTip(String text) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: SizedBox(
            width: 16,
            height: 16,
            child: CustomPaint(painter: CheckIconPainter()),
          ),
        ),
        SizedBox(width: 12.w),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              color: Color(0xFF9CA3AF),
              fontSize: 12.sp,
              fontWeight: FontWeight.w400,
              height: 20 / 12,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildBottomButton() {
    return SizedBox(
      width: double.infinity,
      height: 52.h,
      child: ElevatedButton(
        onPressed: _isRevealed ? _onWroteThemDown : null,
        style: ElevatedButton.styleFrom(
          backgroundColor: AppColors.primary,
          disabledBackgroundColor: AppColors.disabled,
          foregroundColor: AppColors.surface,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16.r),
          ),
        ),
        child: Text(
          'I Wrote Them Down',
          style: TextStyle(
            fontSize: 14.sp,
            fontWeight: FontWeight.w500,
            height: 24 / 14,
          ),
        ),
      ),
    );
  }
}

class VerifyBackupScreen extends ConsumerStatefulWidget {
  final List<String> seedWords;
  final bool isExistingWallet;

  const VerifyBackupScreen({
    super.key,
    required this.seedWords,
    this.isExistingWallet = false,
  });

  @override
  ConsumerState<VerifyBackupScreen> createState() => _VerifyBackupScreenState();
}

class _VerifyBackupScreenState extends ConsumerState<VerifyBackupScreen> {
  final _random = Random.secure();
  late List<int> _positions;
  late List<TextEditingController> _controllers;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _controllers = List.generate(
      _kVerifyWordCount,
      (_) => TextEditingController(),
    );
    _pickPositions();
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

  @override
  void dispose() {
    for (final c in _controllers) {
      c.dispose();
    }
    super.dispose();
  }

  bool _canVerify() =>
      !_isSaving && _controllers.every((c) => c.text.trim().isNotEmpty);

  Future<void> _onVerify() async {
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
      setState(_pickPositions);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Some words did not match. Check your written copy and try these words.',
            style: TextStyle(color: AppColors.surface),
          ),
          backgroundColor: AppColors.accentRed,
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8.r),
          ),
        ),
      );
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

    if (widget.isExistingWallet) {
      Navigator.of(context).popUntil((route) => route.isFirst);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Backup verified. Your wallet is protected.',
            style: TextStyle(color: AppColors.surface),
          ),
          backgroundColor: AppColors.accentGreen,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    // Show wallet creation animation, then navigate to home
    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(builder: (_) => const WalletCreationAnimationScreen()),
      (route) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(31.w, 29.h, 31.w, 30.h),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  GestureDetector(
                    onTap: () => Navigator.pop(context),
                    child: SizedBox(
                      width: 24.w,
                      height: 24.h,
                      child: CustomPaint(painter: BackArrowPainter()),
                    ),
                  ),
                  SizedBox(width: 10.w),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Verify Your Backup',
                          style: TextStyle(
                            color: AppColors.textPrimary,
                            fontSize: 18.sp,
                            fontWeight: FontWeight.w500,
                            height: 32 / 18,
                          ),
                        ),
                        Text(
                          'Enter the requested words to confirm',
                          style: TextStyle(
                            color: Color(0xFF9CA3AF),
                            fontSize: 12.sp,
                            fontWeight: FontWeight.w400,
                            height: 20 / 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              SizedBox(height: 28.h),
              Expanded(
                child: SingleChildScrollView(
                  child: Container(
                    padding: EdgeInsets.symmetric(
                      horizontal: 24.w,
                      vertical: 24.h,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(20.r),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.15),
                          blurRadius: 8,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: Column(
                      spacing: 16.h,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Using your written copy, enter the words at these positions.',
                          style: TextStyle(
                            color: Color(0xFF9CA3AF),
                            fontSize: 12.sp,
                            fontWeight: FontWeight.w400,
                            height: 20 / 12,
                          ),
                        ),
                        for (var i = 0; i < _positions.length; i++)
                          _buildWordInput(
                            'Word #${_positions[i] + 1}',
                            _controllers[i],
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              SizedBox(height: 24.h),
              SizedBox(
                width: double.infinity,
                height: 52.h,
                child: ElevatedButton(
                  onPressed: _canVerify() ? _onVerify : null,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    disabledBackgroundColor: AppColors.disabled,
                    foregroundColor: AppColors.textPrimary,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16.r),
                    ),
                  ),
                  child: Text(
                    'Verify & Continue',
                    style: TextStyle(
                      fontSize: 14.sp,
                      fontWeight: FontWeight.w500,
                      height: 24 / 14,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildWordInput(String label, TextEditingController controller) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            color: Color(0xFF9CA3AF),
            fontSize: 12.sp,
            fontWeight: FontWeight.w400,
            height: 20 / 12,
          ),
        ),
        SizedBox(height: 8.h),
        Container(
          height: 52.h,
          decoration: BoxDecoration(
            color: AppColors.background,
            borderRadius: BorderRadius.circular(16.r),
            border: Border.all(color: Color(0xFF374151), width: 1),
          ),
          child: TextField(
            controller: controller,
            autocorrect: false,
            enableSuggestions: false,
            enableIMEPersonalizedLearning: false,
            keyboardType: TextInputType.visiblePassword,
            style: TextStyle(
              color: AppColors.textPrimary,
              fontSize: 16.sp,
              fontWeight: FontWeight.w400,
            ),
            decoration: InputDecoration(
              hintText: 'Enter word',
              hintStyle: TextStyle(
                color: Color(0xFFCCCCCC),
                fontSize: 16.sp,
                fontWeight: FontWeight.w400,
              ),
              border: InputBorder.none,
              contentPadding: EdgeInsets.symmetric(
                horizontal: 17.w,
                vertical: 13.h,
              ),
            ),
            onChanged: (_) => setState(() {}),
          ),
        ),
      ],
    );
  }
}

class BackArrowPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint =
        Paint()
          ..color = AppColors.textPrimary
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round;

    final path = Path();
    path.moveTo(size.width * 0.5, size.width * 0.79);
    path.lineTo(size.width * 0.21, size.width * 0.5);
    path.lineTo(size.width * 0.5, size.width * 0.21);

    canvas.drawPath(path, paint);

    canvas.drawLine(
      Offset(size.width * 0.79, size.width * 0.5),
      Offset(size.width * 0.21, size.width * 0.5),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class WarningIconPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint =
        Paint()
          ..color = AppColors.accentRed
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round;

    final path = Path();
    path.moveTo(size.width * 0.906, size.width * 0.75);
    path.lineTo(size.width * 0.572, size.width * 0.167);
    path.cubicTo(
      size.width * 0.565,
      size.width * 0.154,
      size.width * 0.543,
      size.width * 0.145,
      size.width * 0.540,
      size.width * 0.136,
    );
    path.cubicTo(
      size.width * 0.529,
      size.width * 0.125,
      size.width * 0.518,
      size.width * 0.124,
      size.width * 0.495,
      size.width * 0.124,
    );
    path.cubicTo(
      size.width * 0.485,
      size.width * 0.124,
      size.width * 0.471,
      size.width * 0.125,
      size.width * 0.458,
      size.width * 0.136,
    );
    path.cubicTo(
      size.width * 0.448,
      size.width * 0.145,
      size.width * 0.427,
      size.width * 0.154,
      size.width * 0.427,
      size.width * 0.167,
    );
    path.lineTo(size.width * 0.094, size.width * 0.75);
    path.cubicTo(
      size.width * 0.086,
      size.width * 0.763,
      size.width * 0.083,
      size.width * 0.780,
      size.width * 0.083,
      size.width * 0.794,
    );
    path.cubicTo(
      size.width * 0.083,
      size.width * 0.807,
      size.width * 0.087,
      size.width * 0.824,
      size.width * 0.094,
      size.width * 0.837,
    );
    path.cubicTo(
      size.width * 0.101,
      size.width * 0.851,
      size.width * 0.114,
      size.width * 0.864,
      size.width * 0.125,
      size.width * 0.874,
    );
    path.cubicTo(
      size.width * 0.138,
      size.width * 0.883,
      size.width * 0.153,
      size.width * 0.888,
      size.width * 0.167,
      size.width * 0.875,
    );
    path.lineTo(size.width * 0.833, size.width * 0.875);
    path.cubicTo(
      size.width * 0.848,
      size.width * 0.875,
      size.width * 0.862,
      size.width * 0.870,
      size.width * 0.875,
      size.width * 0.861,
    );
    path.cubicTo(
      size.width * 0.888,
      size.width * 0.851,
      size.width * 0.898,
      size.width * 0.838,
      size.width * 0.906,
      size.width * 0.825,
    );
    path.cubicTo(
      size.width * 0.913,
      size.width * 0.812,
      size.width * 0.917,
      size.width * 0.796,
      size.width * 0.917,
      size.width * 0.783,
    );
    path.cubicTo(
      size.width * 0.917,
      size.width * 0.770,
      size.width * 0.913,
      size.width * 0.763,
      size.width * 0.906,
      size.width * 0.75,
    );
    path.close();

    canvas.drawPath(path, paint);

    canvas.drawLine(
      Offset(size.width * 0.5, size.width * 0.375),
      Offset(size.width * 0.5, size.width * 0.542),
      paint,
    );

    canvas.drawLine(
      Offset(size.width * 0.5, size.width * 0.708),
      Offset(size.width * 0.504, size.width * 0.708),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class EyeIconPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint =
        Paint()
          ..color = AppColors.surface
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round;

    final path1 = Path();
    path1.moveTo(size.width * 0.086, size.width * 0.515);
    path1.cubicTo(
      size.width * 0.120,
      size.width * 0.403,
      size.width * 0.177,
      size.width * 0.333,
      size.width * 0.251,
      size.width * 0.284,
    );
    path1.cubicTo(
      size.width * 0.325,
      size.width * 0.235,
      size.width * 0.411,
      size.width * 0.208,
      size.width * 0.500,
      size.width * 0.208,
    );
    path1.cubicTo(
      size.width * 0.589,
      size.width * 0.208,
      size.width * 0.675,
      size.width * 0.235,
      size.width * 0.749,
      size.width * 0.284,
    );
    path1.cubicTo(
      size.width * 0.823,
      size.width * 0.333,
      size.width * 0.880,
      size.width * 0.403,
      size.width * 0.914,
      size.width * 0.515,
    );
    path1.cubicTo(
      size.width * 0.880,
      size.width * 0.597,
      size.width * 0.823,
      size.width * 0.666,
      size.width * 0.749,
      size.width * 0.716,
    );
    path1.cubicTo(
      size.width * 0.675,
      size.width * 0.765,
      size.width * 0.589,
      size.width * 0.792,
      size.width * 0.500,
      size.width * 0.792,
    );
    path1.cubicTo(
      size.width * 0.411,
      size.width * 0.792,
      size.width * 0.325,
      size.width * 0.765,
      size.width * 0.251,
      size.width * 0.716,
    );
    path1.cubicTo(
      size.width * 0.177,
      size.width * 0.666,
      size.width * 0.120,
      size.width * 0.597,
      size.width * 0.086,
      size.width * 0.515,
    );
    path1.close();

    canvas.drawPath(path1, paint);

    final path2 = Path();
    path2.addOval(
      Rect.fromCircle(
        center: Offset(size.width * 0.5, size.width * 0.5),
        radius: size.width * 0.125,
      ),
    );

    canvas.drawPath(path2, paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class EyeOffIconPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint =
        Paint()
          ..color = AppColors.primary
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round;

    final path1 = Path();
    path1.moveTo(size.width * 0.447, size.width * 0.212);
    path1.cubicTo(
      size.width * 0.544,
      size.width * 0.199,
      size.width * 0.642,
      size.width * 0.205,
      size.width * 0.727,
      size.width * 0.270,
    );
    path1.cubicTo(
      size.width * 0.811,
      size.width * 0.319,
      size.width * 0.868,
      size.width * 0.395,
      size.width * 0.914,
      size.width * 0.485,
    );

    canvas.drawPath(path1, paint);

    final path2 = Path();
    path2.moveTo(size.width * 0.587, size.width * 0.590);
    path2.cubicTo(
      size.width * 0.563,
      size.width * 0.613,
      size.width * 0.532,
      size.width * 0.625,
      size.width * 0.499,
      size.width * 0.625,
    );
    path2.cubicTo(
      size.width * 0.466,
      size.width * 0.625,
      size.width * 0.435,
      size.width * 0.613,
      size.width * 0.412,
      size.width * 0.588,
    );
    path2.cubicTo(
      size.width * 0.388,
      size.width * 0.565,
      size.width * 0.375,
      size.width * 0.534,
      size.width * 0.375,
      size.width * 0.501,
    );
    path2.cubicTo(
      size.width * 0.375,
      size.width * 0.468,
      size.width * 0.387,
      size.width * 0.437,
      size.width * 0.410,
      size.width * 0.413,
    );

    canvas.drawPath(path2, paint);

    final path3 = Path();
    path3.moveTo(size.width * 0.729, size.width * 0.729);
    path3.cubicTo(
      size.width * 0.673,
      size.width * 0.762,
      size.width * 0.611,
      size.width * 0.782,
      size.width * 0.547,
      size.width * 0.789,
    );
    path3.cubicTo(
      size.width * 0.484,
      size.width * 0.796,
      size.width * 0.419,
      size.width * 0.789,
      size.width * 0.358,
      size.width * 0.769,
    );
    path3.cubicTo(
      size.width * 0.297,
      size.width * 0.748,
      size.width * 0.241,
      size.width * 0.715,
      size.width * 0.194,
      size.width * 0.671,
    );
    path3.cubicTo(
      size.width * 0.147,
      size.width * 0.627,
      size.width * 0.110,
      size.width * 0.574,
      size.width * 0.086,
      size.width * 0.515,
    );
    path3.cubicTo(
      size.width * 0.123,
      size.width * 0.396,
      size.width * 0.188,
      size.width * 0.321,
      size.width * 0.271,
      size.width * 0.271,
    );

    canvas.drawPath(path3, paint);

    canvas.drawLine(
      Offset(size.width * 0.083, size.width * 0.083),
      Offset(size.width * 0.917, size.width * 0.917),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class CheckIconPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint =
        Paint()
          ..color = Color(0xFF00FFB2)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round;

    final path1 = Path();
    path1.moveTo(size.width * 0.908, size.width * 0.417);
    path1.cubicTo(
      size.width * 0.927,
      size.width * 0.510,
      size.width * 0.914,
      size.width * 0.607,
      size.width * 0.870,
      size.width * 0.692,
    );
    path1.cubicTo(
      size.width * 0.826,
      size.width * 0.776,
      size.width * 0.755,
      size.width * 0.933,
      size.width * 0.667,
      size.width * 0.878,
    );
    path1.cubicTo(
      size.width * 0.580,
      size.width * 0.823,
      size.width * 0.482,
      size.width * 0.894,
      size.width * 0.390,
      size.width * 0.902,
    );
    path1.cubicTo(
      size.width * 0.298,
      size.width * 0.910,
      size.width * 0.218,
      size.width * 0.821,
      size.width * 0.162,
      size.width * 0.743,
    );
    path1.cubicTo(
      size.width * 0.106,
      size.width * 0.665,
      size.width * 0.079,
      size.width * 0.572,
      size.width * 0.084,
      size.width * 0.477,
    );
    path1.cubicTo(
      size.width * 0.089,
      size.width * 0.382,
      size.width * 0.127,
      size.width * 0.291,
      size.width * 0.191,
      size.width * 0.220,
    );
    path1.cubicTo(
      size.width * 0.255,
      size.width * 0.150,
      size.width * 0.341,
      size.width * 0.103,
      size.width * 0.435,
      size.width * 0.088,
    );
    path1.cubicTo(
      size.width * 0.529,
      size.width * 0.073,
      size.width * 0.632,
      size.width * 0.091,
      size.width * 0.708,
      size.width * 0.139,
    );

    canvas.drawPath(path1, paint);

    final path2 = Path();
    path2.moveTo(size.width * 0.375, size.width * 0.458);
    path2.lineTo(size.width * 0.500, size.width * 0.583);
    path2.lineTo(size.width * 0.917, size.width * 0.167);

    canvas.drawPath(path2, paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
