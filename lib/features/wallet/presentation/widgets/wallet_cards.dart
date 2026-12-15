import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/features/profile/presentation/providers/settings_provider.dart';
import 'package:sabi_wallet/features/wallet/domain/wallet_rails.dart';
import 'package:sabi_wallet/features/wallet/presentation/providers/balance_provider.dart';
import 'package:sabi_wallet/features/wallet/presentation/providers/rate_provider.dart';
import 'package:sabi_wallet/features/wallet/presentation/providers/wallet_rails_provider.dart';
import 'package:sabi_wallet/services/rate_service.dart';

extension WalletRailStyle on WalletRail {
  /// Card fill.
  Color get color => switch (this) {
    WalletRail.bitcoin => AppColors.surfaceCard,
    WalletRail.usdb => AppColors.railUsdb,
    WalletRail.usdt => AppColors.railUsdt,
    WalletRail.ecash => AppColors.railEcash,
  };

  IconData get icon => switch (this) {
    WalletRail.bitcoin => Icons.currency_bitcoin_rounded,
    WalletRail.usdb => Iconsax.dollar_circle,
    WalletRail.usdt => Iconsax.money_recive,
    WalletRail.ecash => Iconsax.coin_1,
  };

  /// Orange only for Bitcoin (the one place the accent belongs).
  Color get iconColor =>
      this == WalletRail.bitcoin ? AppColors.accentOrange : AppColors.textPrimary;
}

/// What a wallet card shows for its balance.
class RailBalanceView {
  const RailBalanceView({
    required this.primary,
    this.secondary,
    this.badge,
    this.isSetup = false,
    this.loading = false,
  });

  /// Still loading: cards show a grey placeholder instead of [primary].
  const RailBalanceView.loading({this.badge})
    : primary = 'Loading',
      secondary = null,
      isSetup = false,
      loading = true;

  /// Native unit: "25,000 sats", "$12.50".
  final String primary;

  /// Fiat equivalent ("≈ ₦39,000") or a hint ("Tap to set up").
  final String? secondary;

  /// Small label next to the title, e.g. "Beta".
  final String? badge;

  /// True when the rail is not set up yet (the card invites setup).
  final bool isSetup;

  final bool loading;

  static const hidden = '••••••';
}

String _fiat(double value, FiatCurrency currency) =>
    '${currency.symbol}${sabiGroup(value, decimals: currency == FiatCurrency.usd ? 2 : 0)}';

/// Formatted balance of [rail], from the balance and rate providers. With
/// [hidden], amounts are masked (Home's eye toggle).
RailBalanceView watchRailBalance(
  WidgetRef ref,
  WalletRail rail, {
  bool hidden = false,
}) {
  final currency = ref.watch(selectedFiatCurrencyProvider);
  final btcFiat = ref.watch(btcToFiatRateProvider).valueOrNull;

  String? fiatOfSats(int sats) =>
      btcFiat == null ? null : '≈ ${_fiat(satsToFiat(sats, btcFiat), currency)}';

  switch (rail) {
    case WalletRail.bitcoin:
      final btc = ref.watch(balanceNotifierProvider);
      if (hidden) return const RailBalanceView(primary: RailBalanceView.hidden);
      if (btc.isLoading && !btc.hasValue) {
        return const RailBalanceView.loading();
      }
      final sats = btc.valueOrNull ?? 0;
      return RailBalanceView(primary: sabiSats(sats), secondary: fiatOfSats(sats));

    case WalletRail.usdb:
      final usdb = ref.watch(usdbBalanceProvider).valueOrNull;
      final enabled = ref.watch(settingsNotifierProvider).stableBalanceEnabled;
      if (!enabled && (usdb ?? 0) == 0) {
        return const RailBalanceView(
          primary: '\$0.00',
          secondary: 'Tap to set up',
          isSetup: true,
        );
      }
      if (hidden) return const RailBalanceView(primary: RailBalanceView.hidden);
      if (usdb == null) {
        return const RailBalanceView.loading();
      }
      String? secondary;
      if (currency == FiatCurrency.ngn) {
        final usdNgn = ref.watch(usdToNgnRateProvider).valueOrNull;
        if (usdNgn != null) secondary = '≈ ${_fiat(usdb * usdNgn, currency)}';
      }
      return RailBalanceView(
        primary: '\$${sabiGroup(usdb, decimals: 2)}',
        secondary: secondary,
      );

    case WalletRail.usdt:
      if (hidden) return const RailBalanceView(primary: RailBalanceView.hidden);
      final usdt = ref.watch(usdtBalanceProvider).valueOrNull;
      if (usdt == null) return const RailBalanceView.loading();
      String? usdtSecondary;
      if (currency == FiatCurrency.ngn) {
        final usdNgn = ref.watch(usdToNgnRateProvider).valueOrNull;
        if (usdNgn != null) {
          usdtSecondary = '≈ ${_fiat(usdt * usdNgn, currency)}';
        }
      }
      return RailBalanceView(
        primary: '\$${sabiGroup(usdt, decimals: 2)}',
        secondary: usdtSecondary,
      );

    case WalletRail.ecash:
      if (!ref.watch(ecashAvailableProvider)) {
        return const RailBalanceView(
          primary: 'Coming soon',
          secondary: 'Private ecash payments',
          badge: 'Beta',
          isSetup: true,
        );
      }
      final async = ref.watch(ecashBalanceProvider);
      if (hidden) {
        return const RailBalanceView(
          primary: RailBalanceView.hidden,
          badge: 'Beta',
        );
      }
      final sats = async.valueOrNull;
      if (sats == null) {
        return async.isLoading
            ? const RailBalanceView.loading(badge: 'Beta')
            : const RailBalanceView(
              primary: '0 sats',
              secondary: 'Tap to open',
              badge: 'Beta',
            );
      }
      return RailBalanceView(
        primary: sabiSats(sats),
        secondary: fiatOfSats(sats),
        badge: 'Beta',
      );
  }
}

/// One wallet as a 24px card: icon, name, balance in its own unit and in
/// fiat. Used in the Home stack (front card) and the Wallet tab list.
class WalletRailCard extends ConsumerWidget {
  const WalletRailCard({
    super.key,
    required this.rail,
    required this.onTap,
    this.hidden = false,
  });

  final WalletRail rail;
  final VoidCallback onTap;
  final bool hidden;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final view = watchRailBalance(ref, rail, hidden: hidden);
    return Semantics(
      button: true,
      label: '${rail.title}, ${view.primary}',
      excludeSemantics: true,
      child: SabiCard(
        key: ValueKey('wallet_card_${rail.name}'),
        color: rail.color,
        padding: EdgeInsets.all(18.w),
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: Row(
          children: [
            _RailIcon(rail: rail),
            SizedBox(width: 14.w),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          rail.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.title,
                        ),
                      ),
                      if (view.badge != null) ...[
                        SizedBox(width: 6.w),
                        SabiBadge(label: view.badge!),
                      ],
                    ],
                  ),
                  SizedBox(height: 6.h),
                  if (view.loading)
                    SabiSkeleton(
                      key: ValueKey('wallet_card_${rail.name}_loading'),
                      width: 120.w,
                      height: 24.h,
                      color: Colors.white.withValues(alpha: 0.08),
                    )
                  else
                  Text(
                    view.primary,
                    key: ValueKey('wallet_card_${rail.name}_amount'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.display(
                      view.isSetup ? 18.sp : 22.sp,
                      color:
                          view.isSetup
                              ? AppColors.textSecondary
                              : AppColors.textPrimary,
                    ),
                  ),
                  if (view.secondary != null) ...[
                    SizedBox(height: 4.h),
                    Text(
                      view.secondary!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.caption.copyWith(
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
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
      ),
    );
  }
}

class _RailIcon extends StatelessWidget {
  const _RailIcon({required this.rail});

  final WalletRail rail;

  @override
  Widget build(BuildContext context) {
    final s = 44.w;
    return Container(
      width: s,
      height: s,
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.07),
        shape: BoxShape.circle,
      ),
      child: Icon(rail.icon, color: rail.iconColor, size: s * 0.5),
    );
  }
}

/// Bitnob-style wallet stack: the front card shows [front] in full and the
/// other rails peek out above it as coloured top edges. Tapping any card
/// (front or a peeking edge) calls [onSelect] with its rail.
class WalletStackDeck extends ConsumerWidget {
  const WalletStackDeck({
    super.key,
    required this.onSelect,
    this.front = WalletRail.bitcoin,
    this.hidden = false,
  });

  final ValueChanged<WalletRail> onSelect;
  final WalletRail front;
  final bool hidden;

  /// Visible height of each peeking card.
  static const double peek = 30;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Back to front: the farthest card is drawn first and sits highest.
    final behind = [
      for (final r in ref.watch(visibleWalletRailsProvider).reversed)
        if (r != front) r,
    ];
    return Stack(
      key: const ValueKey('wallet_stack'),
      clipBehavior: Clip.none,
      children: [
        for (var i = 0; i < behind.length; i++)
          Positioned(
            top: i * peek,
            left: (behind.length - i) * 12.0,
            right: (behind.length - i) * 12.0,
            child: _PeekCard(
              rail: behind[i],
              hidden: hidden,
              onTap: () => onSelect(behind[i]),
            ),
          ),
        Padding(
          padding: EdgeInsets.only(top: behind.length * peek),
          child: WalletRailCard(
            rail: front,
            hidden: hidden,
            onTap: () => onSelect(front),
          ),
        ),
      ],
    );
  }
}

/// The visible top edge of a card behind the front one: name and a short
/// balance on one line.
class _PeekCard extends ConsumerWidget {
  const _PeekCard({
    required this.rail,
    required this.onTap,
    required this.hidden,
  });

  final WalletRail rail;
  final VoidCallback onTap;
  final bool hidden;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final view = watchRailBalance(ref, rail, hidden: hidden);
    return Semantics(
      button: true,
      label: '${rail.title}, ${view.primary}',
      excludeSemantics: true,
      child: GestureDetector(
        key: ValueKey('wallet_peek_${rail.name}'),
        behavior: HitTestBehavior.opaque,
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: Container(
          // Taller than the visible strip: the lower part (with the bottom
          // corners) is covered by the next card.
          height: WalletStackDeck.peek + AppRadius.card,
          padding: EdgeInsets.fromLTRB(18.w, 7, 18.w, 0),
          alignment: Alignment.topLeft,
          decoration: BoxDecoration(
            color: rail.color,
            borderRadius: BorderRadius.circular(AppRadius.card),
            boxShadow: const [
              BoxShadow(
                color: Color(0x40000000),
                blurRadius: 10,
                offset: Offset(0, -2),
              ),
            ],
          ),
          child: Row(
            children: [
              Icon(rail.icon, size: 14.sp, color: rail.iconColor),
              SizedBox(width: 8.w),
              Expanded(
                child: Text(
                  rail.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.label.copyWith(
                    color: AppColors.textPrimary,
                    fontSize: 12.sp,
                  ),
                ),
              ),
              if (view.loading)
                SabiSkeleton(
                  width: 56.w,
                  height: 10.h,
                  color: Colors.white.withValues(alpha: 0.08),
                )
              else
                Text(
                  view.primary,
                  maxLines: 1,
                  style: AppText.label.copyWith(fontSize: 12.sp),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

