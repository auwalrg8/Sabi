import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/features/wallet/domain/wallet_rails.dart';
import 'package:sabi_wallet/features/wallet/presentation/providers/balance_provider.dart';
import 'package:sabi_wallet/features/wallet/presentation/providers/pending_payments_provider.dart';
import 'package:sabi_wallet/features/wallet/presentation/providers/rate_provider.dart';
import 'package:sabi_wallet/features/wallet/presentation/providers/recent_transactions_provider.dart';
import 'package:sabi_wallet/features/wallet/presentation/providers/wallet_rails_provider.dart';
import 'package:sabi_wallet/features/wallet/presentation/screens/transactions_screen.dart';
import 'package:sabi_wallet/features/wallet/presentation/screens/wallet_rail_screen.dart';
import 'package:sabi_wallet/features/wallet/presentation/widgets/activity_widgets.dart';
import 'package:sabi_wallet/features/wallet/presentation/widgets/wallet_cards.dart';
import 'package:sabi_wallet/services/rate_service.dart';

/// The Wallet tab: total across wallets, one card per wallet, and the
/// filterable activity list. The full history screen (pending payments,
/// on-chain deposits, debug info) stays one tap away.
class WalletTabScreen extends ConsumerStatefulWidget {
  const WalletTabScreen({super.key});

  @override
  ConsumerState<WalletTabScreen> createState() => _WalletTabScreenState();
}

class _WalletTabScreenState extends ConsumerState<WalletTabScreen> {
  ActivityFilter _filter = ActivityFilter.all;

  void _openHistory() => Navigator.of(context).push(
    MaterialPageRoute(builder: (_) => const TransactionsScreen()),
  );

  Future<void> _refresh() async {
    await Future.wait([
      ref.read(balanceNotifierProvider.notifier).refresh(),
      ref.read(allTransactionsNotifierProvider.notifier).refresh(),
    ]);
    ref.invalidate(usdbBalanceProvider);
    ref.invalidate(ecashBalanceProvider);
  }

  @override
  Widget build(BuildContext context) {
    final payments = ref.watch(allTransactionsNotifierProvider);
    final pending = ref.watch(pendingPaymentsProvider).valueOrNull ?? const [];

    return Scaffold(
      backgroundColor: AppColors.bgCanvas,
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          color: AppColors.textPrimary,
          backgroundColor: AppColors.surfaceCard,
          onRefresh: _refresh,
          child: ListView(
            key: const ValueKey('wallet_tab'),
            padding: EdgeInsets.fromLTRB(20.w, 16.h, 20.w, 28.h),
            children: [
              Text(
                'WALLETS',
                style: AppText.h1.copyWith(letterSpacing: 1.2),
              ),
              SizedBox(height: 14.h),
              const _TotalSummary(),
              SizedBox(height: 18.h),
              for (final rail in WalletRail.values) ...[
                WalletRailCard(
                  rail: rail,
                  onTap: () => openWalletRail(context, ref, rail),
                ),
                SizedBox(height: 10.h),
              ],
              SizedBox(height: 14.h),
              Row(
                children: [
                  Expanded(child: Text('Activity', style: AppText.h2)),
                  if (pending.isNotEmpty) ...[
                    SabiBadge(
                      label: '${pending.length} pending',
                      tone: SabiTone.yellow,
                    ),
                    SizedBox(width: 8.w),
                  ],
                  TextButton.icon(
                    key: const ValueKey('full_history_button'),
                    onPressed: _openHistory,
                    icon: Icon(Iconsax.receipt_1, size: 15.sp),
                    label: const Text('Full history'),
                  ),
                ],
              ),
              SizedBox(height: 10.h),
              ActivityFilterPills(
                selected: _filter,
                onChanged: (f) => setState(() => _filter = f),
              ),
              SizedBox(height: 12.h),
              payments.when(
                data:
                    (list) => ActivityRows(
                      payments: list,
                      filter: _filter,
                      limit: 30,
                    ),
                loading:
                    () => const Padding(
                      padding: EdgeInsets.all(24),
                      child: Center(
                        child: CircularProgressIndicator.adaptive(),
                      ),
                    ),
                error:
                    (_, __) =>
                        ActivityRows(payments: const [], filter: _filter),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "Total across wallets": every rail converted to the user's fiat currency.
class _TotalSummary extends ConsumerWidget {
  const _TotalSummary();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currency = ref.watch(selectedFiatCurrencyProvider);
    final btcFiat = ref.watch(btcToFiatRateProvider).valueOrNull;
    // Dollars to the selected currency: 1 for USD, the USD/NGN rate for NGN.
    final usdFiat =
        currency == FiatCurrency.usd
            ? 1.0
            : ref.watch(usdToNgnRateProvider).valueOrNull;
    final sats = ref.watch(balanceNotifierProvider).valueOrNull;
    final total = totalFiat(
      bitcoinSats: sats,
      usdb: ref.watch(usdbBalanceProvider).valueOrNull,
      ecashSats: ref.watch(ecashBalanceProvider).valueOrNull,
      btcFiatRate: btcFiat,
      usdFiatRate: usdFiat,
    );
    final decimals = currency == FiatCurrency.usd ? 2 : 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Total across wallets', style: AppText.label),
        SizedBox(height: 6.h),
        Text(
          total == null
              ? sabiSats(sats ?? 0)
              : '${currency.symbol}${sabiGroup(total, decimals: decimals)}',
          key: const ValueKey('wallet_total'),
          style: AppText.display(34.sp),
        ),
      ],
    );
  }
}
