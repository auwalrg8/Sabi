import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';

/// Full-screen celebration shown when an incoming payment lands.
/// Closes on tap or after 10 seconds.
class PaymentReceivedScreen extends StatefulWidget {
  final int amountSats;
  final String description;

  const PaymentReceivedScreen({
    super.key,
    required this.amountSats,
    this.description = '',
  });

  @override
  State<PaymentReceivedScreen> createState() => _PaymentReceivedScreenState();
}

class _PaymentReceivedScreenState extends State<PaymentReceivedScreen>
    with TickerProviderStateMixin {
  static const _maxFallingSats = 30;

  late final AnimationController _scaleController;
  late final AnimationController _fadeController;
  late final Animation<double> _scaleAnimation;
  late final Animation<double> _fadeAnimation;

  final List<FallingSat> _fallingSats = [];
  Timer? _satTimer;
  Timer? _autoCloseTimer;
  final Random _random = Random();

  @override
  void initState() {
    super.initState();
    HapticFeedback.heavyImpact();

    _scaleController = AnimationController(
      duration: const Duration(milliseconds: 800),
      vsync: this,
    );
    _scaleAnimation = CurvedAnimation(
      parent: _scaleController,
      curve: Curves.elasticOut,
    );
    _fadeController = AnimationController(
      duration: const Duration(milliseconds: 600),
      vsync: this,
    );
    _fadeAnimation = CurvedAnimation(
      parent: _fadeController,
      curve: Curves.easeIn,
    );

    _scaleController.forward();
    Future.delayed(const Duration(milliseconds: 200), () {
      if (mounted) _fadeController.forward();
    });

    _startFallingSats();
    _autoCloseTimer = Timer(const Duration(seconds: 10), _close);
  }

  void _close() {
    if (!mounted) return;
    // Only close this screen, never a route pushed on top of it.
    if (ModalRoute.of(context)?.isCurrent ?? false) {
      Navigator.of(context).pop();
    }
  }

  void _startFallingSats() {
    _satTimer = Timer.periodic(const Duration(milliseconds: 150), (timer) {
      if (!mounted || _fallingSats.length >= _maxFallingSats) {
        timer.cancel();
        return;
      }
      setState(() {
        _fallingSats.add(
          FallingSat(
            left: _random.nextDouble() * MediaQuery.of(context).size.width,
            animationController: AnimationController(
              duration: Duration(milliseconds: 1500 + _random.nextInt(1000)),
              vsync: this,
            )..forward(),
          ),
        );
      });
    });
  }

  @override
  void dispose() {
    _scaleController.dispose();
    _fadeController.dispose();
    _satTimer?.cancel();
    _autoCloseTimer?.cancel();
    for (final sat in _fallingSats) {
      sat.animationController.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _close,
        child: Stack(
          children: [
            ..._fallingSats.map(_buildFallingSat),
            Center(
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: 32.w),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    FadeTransition(
                      opacity: _fadeAnimation,
                      child: const SabiResultBadge(
                        icon: Iconsax.arrow_down,
                        tone: SabiTone.green,
                      ),
                    ),
                    SizedBox(height: 8.h),
                    FadeTransition(
                      opacity: _fadeAnimation,
                      child: Text('Payment received', style: AppText.h1),
                    ),
                    SizedBox(height: 14.h),
                    ScaleTransition(
                      scale: _scaleAnimation,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: SabiAmountText(
                          amount: '+${sabiGroup(widget.amountSats)}',
                          suffix: 'sats',
                          size: 56.sp,
                          color: AppColors.accentGreen,
                        ),
                      ),
                    ),
                    if (widget.description.isNotEmpty) ...[
                      SizedBox(height: 18.h),
                      FadeTransition(
                        opacity: _fadeAnimation,
                        child: Text(
                          widget.description,
                          textAlign: TextAlign.center,
                          style: AppText.body.copyWith(fontSize: 15.sp),
                        ),
                      ),
                    ],
                    SizedBox(height: 48.h),
                    FadeTransition(
                      opacity: _fadeAnimation,
                      child: Text(
                        'Tap anywhere to close',
                        style: AppText.caption,
                      ),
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

  Widget _buildFallingSat(FallingSat sat) {
    return AnimatedBuilder(
      animation: sat.animationController,
      builder: (context, child) {
        final screenHeight = MediaQuery.of(context).size.height;
        final progress = sat.animationController.value;

        return Positioned(
          left: sat.left,
          top: progress * screenHeight - 30,
          child: Opacity(
            opacity: (1.0 - progress) * 0.8,
            child: Transform.rotate(angle: progress * 2 * pi, child: child),
          ),
        );
      },
      child: Text(
        '₿',
        style: TextStyle(
          color: AppColors.primary,
          fontSize: 22.sp,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}

class FallingSat {
  final double left;
  final AnimationController animationController;

  FallingSat({required this.left, required this.animationController});
}
