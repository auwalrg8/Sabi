import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';
import 'package:sabi_wallet/features/cashu/presentation/providers/cashu_providers.dart';
import 'package:sabi_wallet/features/profile/presentation/providers/settings_provider.dart';
import 'package:sabi_wallet/features/vtu/presentation/providers/vtu_providers.dart';
import 'package:sabi_wallet/features/wallet/domain/wallet_rails.dart';
import 'package:sabi_wallet/features/wallet/presentation/providers/balance_provider.dart';
import 'package:sabi_wallet/services/breez_spark_service.dart';

/// Whether the Cashu ecash rail is shown: on for everyone unless the user
/// hid it in Settings (Show Ecash). Tests override it.
final ecashAvailableProvider = Provider<bool>(
  (ref) => ref.watch(settingsNotifierProvider.select((s) => s.showEcash)),
);

/// Whether the USDT rail is shown: off until the USDT token id is verified
/// (`BreezSparkService.usdtVerified`). Tests override it.
final usdtAvailableProvider = Provider<bool>(
  (ref) => BreezSparkService.usdtRailEnabled,
);

/// The wallets to show, in order: Ecash is left out when the user hid it and
/// USDT while it is not available.
final visibleWalletRailsProvider = Provider<List<WalletRail>>((ref) {
  final ecash = ref.watch(ecashAvailableProvider);
  final usdt = ref.watch(usdtAvailableProvider);
  return [
    for (final r in WalletRail.values)
      if ((r != WalletRail.ecash || ecash) && (r != WalletRail.usdt || usdt))
        r,
  ];
});

/// USDB balance in dollars (see [BreezSparkService.getUsdbBalance]).
/// Re-read whenever the sats balance changes, i.e. after every sync or
/// payment. Null when unknown.
final usdbBalanceProvider = FutureProvider<double?>((ref) async {
  ref.watch(balanceNotifierProvider);
  return BreezSparkService.getUsdbBalance();
});

/// USDT balance in dollars (see [BreezSparkService.getUsdtBalance]), read on
/// the same schedule as [usdbBalanceProvider]. Null when unknown, or when the
/// USDT rail is not available (the SDK is then not asked at all).
final usdtBalanceProvider = FutureProvider<double?>((ref) async {
  if (!ref.watch(usdtAvailableProvider)) return null;
  ref.watch(balanceNotifierProvider);
  return BreezSparkService.getUsdtBalance();
});

/// Ecash balance in sats across all mints. Null when ecash is not available
/// (the native library is then never loaded) or the wallet can't be opened.
final ecashBalanceProvider = FutureProvider<int?>((ref) async {
  if (!ref.watch(ecashAvailableProvider)) return null;
  try {
    final service = await ref.watch(ecashServiceProvider.future);
    return await service.totalBalance();
  } catch (e) {
    LoggerService.warn('Ecash balance unavailable: ${e.runtimeType}');
    return null;
  }
});

/// Utilities orders, reduced to what [billPaymentIds] needs for the "Bills"
/// activity filter. Empty until the orders are loaded.
final billOrdersProvider = Provider<List<BillOrder>>((ref) {
  final orders = ref.watch(vtuOrdersProvider).valueOrNull ?? const [];
  return [for (final o in orders) (sats: o.amountSats, createdAt: o.createdAt)];
});

