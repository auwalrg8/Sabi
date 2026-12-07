import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:flutter_confetti/flutter_confetti.dart';
import 'package:sabi_wallet/services/rate_service.dart';
import 'package:sabi_wallet/features/wallet/presentation/providers/rate_provider.dart';
import 'package:sabi_wallet/features/profile/presentation/providers/settings_provider.dart';
import 'package:sabi_wallet/features/wallet/presentation/providers/onchain_deposits_provider.dart';
import 'package:sabi_wallet/features/wallet/presentation/providers/auto_claim_manager.dart';
import 'package:sabi_wallet/features/wallet/presentation/screens/onchain_deposits_screen.dart';

class BalanceCard extends ConsumerStatefulWidget {
  final int balanceSats;
  final bool showConfetti;
  final bool isOnline;
  final bool isBalanceHidden;
  final VoidCallback? onToggleHide;

  const BalanceCard({
    super.key,
    required this.balanceSats,
    this.showConfetti = false,
    this.isOnline = true,
    this.isBalanceHidden = false,
    this.onToggleHide,
  });

  @override
  ConsumerState<BalanceCard> createState() => _BalanceCardState();
}

class _BalanceCardState extends ConsumerState<BalanceCard> {
  // Naira-first: show the fiat value as the headline, tap to flip to sats.
  bool _showFiat = true;
  // When Stable Balance is enabled, toggle primary display between sats/BTC and USDB
  bool _showStable = false;
  double? _btcToFiatRate; // user-selected fiat rate (NGN or USD)
  double? _btcToUsdRate; // always fetch USD rate for USDB display
  FiatCurrency _currentCurrency = FiatCurrency.ngn;
  String? _lastShownAutoClaimId;

  @override
  void initState() {
    super.initState();
    _loadRate();

    if (widget.showConfetti) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        HapticFeedback.heavyImpact();
      });
    }
  }

  Future<void> _loadRate() async {
    final currency = ref.read(selectedFiatCurrencyProvider);
    final rate = await RateService.getBtcToFiatRate(currency);
    if (mounted) {
      setState(() {
        _btcToFiatRate = rate;
        _currentCurrency = currency;
      });
    }
    // Always load USD rate for Stable Balance display
    try {
      final usdRate = await RateService.getBtcToFiatRate(FiatCurrency.usd);
      if (mounted) setState(() => _btcToUsdRate = usdRate);
    } catch (_) {}
  }

  void _toggleCurrency() {
    HapticFeedback.selectionClick();
    setState(() {
      // If stable is enabled and stable is currently showing, flip back to sats
      if (_showStable) {
        _showStable = false;
        _showFiat = false;
      } else {
        _showFiat = !_showFiat;
      }
    });
  }

  void _toggleStablePrimary() {
    HapticFeedback.selectionClick();
    setState(() => _showStable = !_showStable);
  }

  String _formatSats(int sats) {
    return sats.toString().replaceAllMapped(
      RegExp(r'(\d)(?=(\d{3})+(?!\d))'),
      (match) => '${match[1]},',
    );
  }

  String _satsToBTC(int sats) {
    // 1 BTC = 100,000,000 sats
    final btc = sats / 100000000;
    return btc.toStringAsFixed(5);
  }

  @override
  Widget build(BuildContext context) {
    // Watch for currency changes
    final selectedCurrency = ref.watch(selectedFiatCurrencyProvider);

    // Reload rate if currency changed
    if (selectedCurrency != _currentCurrency) {
      _currentCurrency = selectedCurrency;
      _loadRate();
    }

    final stableEnabled = ref.watch(settingsNotifierProvider).stableBalanceEnabled;

    return Stack(
      children: [
        // Ensure auto-claim manager is instantiated (app-wide)
        Builder(
          builder: (_) {
            ref.read(autoClaimManagerProvider);
            return const SizedBox.shrink();
          },
        ),

        Semantics(
          button: true,
          label: 'Balance. Tap to switch currency',
          child: GestureDetector(
            onTap: _toggleCurrency,
            child: Container(
              width: double.infinity,
              padding: EdgeInsets.fromLTRB(20.w, 18.h, 20.w, 18.h),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(24.r),
                border: Border.all(
                  color: AppColors.primary.withValues(alpha: 0.22),
                ),
                gradient: const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFF1F1F3A), Color(0xFF15152A)],
                ),
              ),
              foregroundDecoration: BoxDecoration(
                borderRadius: BorderRadius.circular(24.r),
                gradient: RadialGradient(
                  center: const Alignment(1.1, -1.2),
                  radius: 1.3,
                  colors: [
                    AppColors.primary.withValues(alpha: 0.28),
                    AppColors.primary.withValues(alpha: 0),
                  ],
                  stops: const [0, 0.6],
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Header: label, hide toggle, optional stable switch
                  Row(
                    children: [
                      Text(
                        'Total balance',
                        style: TextStyle(
                          color: AppColors.textSecondary,
                          fontSize: 13.sp,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      SizedBox(width: 6.w),
                      GestureDetector(
                        onTap: widget.onToggleHide,
                        behavior: HitTestBehavior.opaque,
                        child: Padding(
                          padding: EdgeInsets.all(4.w),
                          child: Icon(
                            widget.isBalanceHidden
                                ? Iconsax.eye_slash
                                : Iconsax.eye,
                            color: AppColors.textSecondary,
                            size: 16.sp,
                          ),
                        ),
                      ),
                      const Spacer(),
                      if (stableEnabled)
                        GestureDetector(
                          onTap: _toggleStablePrimary,
                          child: Container(
                            padding: EdgeInsets.symmetric(
                              horizontal: 10.w,
                              vertical: 4.h,
                            ),
                            decoration: BoxDecoration(
                              color:
                                  _showStable
                                      ? AppColors.primary
                                      : Colors.white.withValues(alpha: 0.06),
                              borderRadius: BorderRadius.circular(20.r),
                            ),
                            child: Text(
                              _showStable ? 'USDB' : 'sats',
                              style: TextStyle(
                                color:
                                    _showStable
                                        ? AppColors.onPrimary
                                        : AppColors.textSecondary,
                                fontSize: 11.sp,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  SizedBox(height: 10.h),
                  // Headline amount
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 250),
                    transitionBuilder:
                        (child, anim) => FadeTransition(
                          opacity: anim,
                          child: SlideTransition(
                            position: Tween(
                              begin: const Offset(0, 0.15),
                              end: Offset.zero,
                            ).animate(anim),
                            child: child,
                          ),
                        ),
                    child: KeyedSubtree(
                      key: ValueKey(
                        '${widget.isBalanceHidden}-$_showStable-$_showFiat',
                      ),
                      child: _buildHeadline(),
                    ),
                  ),
                  SizedBox(height: 10.h),
                  // Secondary line + switch hint
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          widget.isBalanceHidden ? '' : _secondaryLine(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: const Color(0xFF9A9AB2),
                            fontSize: 13.sp,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      Container(
                        padding: EdgeInsets.symmetric(
                          horizontal: 8.w,
                          vertical: 4.h,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.primary.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(20.r),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Iconsax.refresh,
                              size: 11.sp,
                              color: AppColors.primary,
                            ),
                            SizedBox(width: 4.w),
                            Text(
                              'Tap to switch',
                              style: TextStyle(
                                color: AppColors.primary,
                                fontSize: 11.sp,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  // On-chain breakdown: total unclaimed on-chain deposits
                  Builder(
                    builder: (ctx) {
                      final deposits = ref.watch(onchainDepositsListProvider);
                      final unclaimed = deposits.fold<int>(
                        0,
                        (p, e) => p + e.amountSats,
                      );
                      // Listen for auto-claim events to surface SnackBar
                      final event = ref.watch(autoClaimEventProvider);
                      if (event != null && event.id != _lastShownAutoClaimId) {
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                'Auto-claimed ${event.amountSats} sats from ${event.txid.substring(0, 8)}...',
                              ),
                            ),
                          );
                          _lastShownAutoClaimId = event.id;
                          // Clear the event after showing
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            ref.read(autoClaimEventProvider.notifier).state =
                                null;
                          });
                        });
                      }
                      if (unclaimed <= 0) return const SizedBox.shrink();
                      return GestureDetector(
                        onTap: () {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => const OnchainDepositsScreen(),
                            ),
                          );
                        },
                        child: Padding(
                          padding: EdgeInsets.only(top: 10.h),
                          child: Row(
                            children: [
                              Text(
                                'On-chain: ${_formatSats(unclaimed)} sats',
                                style: TextStyle(
                                  color: AppColors.textSecondary,
                                  fontSize: 12.sp,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              SizedBox(width: 6.w),
                              Icon(
                                Icons.open_in_new,
                                size: 13.sp,
                                color: AppColors.textSecondary,
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
        // Confetti overlay
        if (widget.showConfetti)
          const Positioned.fill(child: IgnorePointer(child: Confetti())),
      ],
    );
  }

  /// Big headline: hidden dots, USDB, fiat (default) or sats.
  Widget _buildHeadline() {
    final big = AppText.display(36.sp);
    final unit = AppText.display(20.sp, color: AppColors.textSecondary);

    if (widget.isBalanceHidden) {
      return Text('••••••', style: big.copyWith(letterSpacing: 6));
    }

    Widget amount(String prefix, String value, {String? suffix}) => FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          if (prefix.isNotEmpty)
            Text(prefix, style: unit.copyWith(color: AppColors.primary)),
          if (prefix.isNotEmpty) SizedBox(width: 2.w),
          Text(value, style: big),
          if (suffix != null) Text(' $suffix', style: unit),
        ],
      ),
    );

    if (_showStable && _btcToUsdRate != null) {
      return amount('\$', _formatFiat(widget.balanceSats, _btcToUsdRate!));
    }
    if (_showFiat && _btcToFiatRate != null) {
      return amount(
        _currentCurrency.symbol,
        _formatFiat(widget.balanceSats, _btcToFiatRate!),
      );
    }
    return amount('', _formatSats(widget.balanceSats), suffix: 'sats');
  }

  /// Line under the headline: the other unit(s).
  String _secondaryLine() {
    final sats = '${_formatSats(widget.balanceSats)} sats';
    if (_showStable && _btcToUsdRate != null) return '≈ $sats';
    if (_showFiat && _btcToFiatRate != null) return '≈ $sats';
    if (_btcToFiatRate != null) {
      return '≈ ${_currentCurrency.symbol}${_formatFiat(widget.balanceSats, _btcToFiatRate!)} · ${_satsToBTC(widget.balanceSats)} BTC';
    }
    return '≈ ${_satsToBTC(widget.balanceSats)} BTC';
  }

  String _formatFiat(int sats, double rate) {
    final btc = sats / 100000000;
    final fiatValue = btc * rate;
    // Use 2 decimal places for USD, 0 for NGN
    final decimals = _currentCurrency == FiatCurrency.usd ? 2 : 0;
    return fiatValue
        .toStringAsFixed(decimals)
        .replaceAllMapped(
          RegExp(r'(\d)(?=(\d{3})+(?!\d))'),
          (match) => '${match[1]},',
        );
  }
}
