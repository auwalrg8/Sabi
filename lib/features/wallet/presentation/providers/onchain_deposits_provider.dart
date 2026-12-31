import 'dart:async';

import 'package:breez_sdk_spark_flutter/breez_sdk_spark.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:sabi_wallet/services/breez_spark_service.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';

class OnchainDeposit {
  final String txid;
  final int vout;
  final int amountSats;

  /// Reached the standard claim depth (3 confirmations on mainnet).
  /// The SDK does not expose a confirmation count on a deposit; that is
  /// only available from a claim quote.
  final bool isMature;
  final int firstSeenMs;

  /// The SDK tried to claim this deposit and could not (usually the fee was
  /// above its max claim fee). Only then does the app's fallback claim run.
  final bool sdkClaimFailed;

  /// Set once a refund of this deposit has been made.
  final String? refundTxId;

  OnchainDeposit({
    required this.txid,
    required this.vout,
    required this.amountSats,
    required this.isMature,
    required this.firstSeenMs,
    this.sdkClaimFailed = false,
    this.refundTxId,
  });

  /// Built from the SDK's [DepositInfo]. The previous dynamic parser read a
  /// `confirmations` field that DepositInfo never had, so every deposit was
  /// replaced by an empty placeholder (no txid, 0 confirmations) and the
  /// auto-claim never ran.
  factory OnchainDeposit.fromDepositInfo(DepositInfo d, {int? firstSeenMs}) {
    return OnchainDeposit(
      txid: d.txid,
      vout: d.vout,
      amountSats: d.amountSats.toInt(),
      isMature: d.isMature,
      firstSeenMs: firstSeenMs ?? DateTime.now().millisecondsSinceEpoch,
      sdkClaimFailed: d.claimError != null,
      refundTxId: d.refundTxId,
    );
  }

  String get key => '$txid:$vout';

  Map<String, dynamic> toMap() => {
        'txid': txid,
        'vout': vout,
        'amountSats': amountSats,
        'isMature': isMature,
        'firstSeenMs': firstSeenMs,
        'sdkClaimFailed': sdkClaimFailed,
        'refundTxId': refundTxId,
      };

  static OnchainDeposit fromMap(Map m) => OnchainDeposit(
        txid: m['txid'] ?? '',
        vout: m['vout'] ?? 0,
        amountSats: m['amountSats'] ?? 0,
        isMature: m['isMature'] == true,
        firstSeenMs: m['firstSeenMs'] ?? 0,
        sdkClaimFailed: m['sdkClaimFailed'] == true,
        refundTxId: m['refundTxId'] as String?,
      );
}

class OnchainDepositsNotifier extends StateNotifier<List<OnchainDeposit>> {
  Timer? _pollTimer;
  StreamSubscription<void>? _depositEventsSub;
  final Box _box;

  OnchainDepositsNotifier._(this._box) : super([]) {
    _loadFromBox();
    _startPolling();
  }

  /// Public accessor to deposits to avoid accessing protected `state`.
  List<OnchainDeposit> get deposits => state;

  static Future<OnchainDepositsNotifier> create() async {
    await Hive.initFlutter();
    final box = await Hive.openBox('onchain_deposits');
    return OnchainDepositsNotifier._(box);
  }

  Future<void> _loadFromBox() async {
    try {
      final items = _box.get('deposits', defaultValue: []) as List;
      state = items.map((e) => OnchainDeposit.fromMap(Map.from(e))).toList();
    } catch (e) {
      LoggerService.warn('Failed to load deposits from box: $e');
    }
  }

  void _startPolling() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(seconds: 30), (_) async {
      await pollOnce();
    });
    // Refresh right away when the SDK reports deposit changes.
    _depositEventsSub?.cancel();
    _depositEventsSub = BreezSparkService.depositsChanged.listen((_) {
      pollOnce();
    });
    // initial
    pollOnce();
  }

  Future<void> pollOnce() async {
    try {
      final deposits = await BreezSparkService.listUnclaimedDeposits();
      // Keep when each deposit was first seen across polls.
      final firstSeen = {for (final d in state) d.key: d.firstSeenMs};
      final parsed = deposits
          .map((d) => OnchainDeposit.fromDepositInfo(
                d,
                firstSeenMs: firstSeen['${d.txid}:${d.vout}'],
              ))
          .toList();
      state = parsed;
      await _box.put('deposits', parsed.map((e) => e.toMap()).toList());
    } catch (e) {
      LoggerService.warn('Failed to poll unclaimed deposits: $e');
    }
  }

  Future<void> claim(OnchainDeposit dep, {int maxFeeSats = 1000}) async {
    try {
      await BreezSparkService.claimDeposit(
        txid: dep.txid,
        vout: dep.vout,
        maxFeeSats: maxFeeSats,
      );
      // After claim, refresh
      await pollOnce();
    } catch (e) {
      LoggerService.warn('Claim failed: $e');
      rethrow;
    }
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _depositEventsSub?.cancel();
    super.dispose();
  }
}

final onchainDepositsProvider = FutureProvider<OnchainDepositsNotifier>((ref) async {
  final notifier = await OnchainDepositsNotifier.create();
  ref.onDispose(() => notifier.dispose());
  return notifier;
});

final onchainDepositsListProvider = Provider<List<OnchainDeposit>>((ref) {
  final notifier = ref.watch(onchainDepositsProvider).valueOrNull;
  if (notifier == null) return [];
  // Rebuild whenever the notifier's list changes (previously this provider
  // only ever saw the first value, so AutoClaimManager missed new deposits).
  final sub = notifier.stream.listen((_) => ref.invalidateSelf());
  ref.onDispose(sub.cancel);
  return notifier.deposits;
});
