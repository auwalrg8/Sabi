import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sabi_wallet/services/breez_spark_service.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';

/// Direct balance provider that fetches from Breez SDK
final balanceProvider = FutureProvider<int>((ref) async {
  // Wait for SDK to be initialized before fetching balance
  if (!BreezSparkService.isInitialized) {
    return 0;
  }
  try {
    return await BreezSparkService.getBalance();
  } catch (e) {
    return 0;
  }
});

/// Provider to manually refresh balance with loading state
final balanceNotifierProvider =
    StateNotifierProvider<BalanceNotifier, AsyncValue<int>>((ref) {
      return BalanceNotifier();
    });

class BalanceNotifier extends StateNotifier<AsyncValue<int>> {
  StreamSubscription? _balanceStreamSubscription;

  BalanceNotifier() : super(const AsyncValue.data(0)) {
    // BreezSparkService pushes the balance on every SDK event that changes
    // it (sync, payment settled), with a slow fallback poll. No 3s timer.
    _balanceStreamSubscription = BreezSparkService.balanceStream.listen((
      balance,
    ) {
      if (mounted) {
        state = AsyncValue.data(balance);
      }
    });
    _loadBalance();
  }

  Future<void> _loadBalance() async {
    // Only fetch if SDK is initialized
    if (!BreezSparkService.isInitialized) {
      return; // Don't update state if SDK not ready
    }
    try {
      final balance = await BreezSparkService.getBalance();
      if (mounted) {
        state = AsyncValue.data(balance);
        LoggerService.debug('Balance provider updated: $balance sats');
      }
    } catch (e) {
      LoggerService.warn('Balance provider error: $e');
      // Don't update state on error - keep last known value
    }
  }

  Future<void> refresh() async {
    await _loadBalance();
  }

  @override
  void dispose() {
    _balanceStreamSubscription?.cancel();
    super.dispose();
  }
}

/// Sync health + recoverable funds reported by the SDK.
final walletSyncStatusProvider = StreamProvider<WalletSyncStatus>((ref) {
  return BreezSparkService.syncStatusStream;
});
