import 'package:breez_sdk_spark_flutter/breez_sdk_spark.dart';

/// On-chain (Bitcoin L1) rules shared by the claim, refund and send flows.
/// Pure functions so they can be unit-tested without the SDK.

/// Max fee the SDK may spend to claim a deposit on its own (Breez docs:
/// "Claiming on-chain deposits"): the fastest network-recommended fee rate
/// plus 1 sat/vB, plus 0.1% of the deposit amount.
///
/// Before this the app passed null, which turns SDK auto-claim off. Deposits
/// were then only claimed by [AutoClaimManager] while the app was open and
/// the fee was within its cap, so a deposit to a Sabi wallet could sit
/// unclaimed ("sent but never received").
MaxFee sabiDepositClaimFee() => MaxFee(
  onchain: MaxOnchainFee.networkRecommended(leewaySatPerVbyte: BigInt.one),
  proportionalPpm: 1000,
);

/// Fee cap for the app's own fallback claim of a deposit the SDK gave up
/// on: 2% of the deposit, at least 200 sats, at most 20,000 sats.
int autoClaimFeeCapSats(int amountSats) {
  final cap = (amountSats * 2) ~/ 100;
  if (cap < 200) return 200;
  if (cap > 20000) return 20000;
  return cap;
}

enum AutoClaimAction { skip, claim }

/// How long to wait before re-checking a deposit whose claim failed or whose
/// fee was above the cap. Network fees change, so these must not be final.
const Duration autoClaimRetryAfter = Duration(minutes: 10);

/// Decides whether the app should try to claim [deposit] itself.
///
/// * Not mature yet (under 3 confirmations): skip, the standard claim is not
///   available. Faster claims are offered on the Pending Deposits screen.
/// * The SDK has not failed a claim yet ([sdkClaimFailed] false): skip, the
///   SDK claims it within [sabiDepositClaimFee]; claiming too would race it.
/// * Already claimed: skip.
/// * Failed or over the fee cap before: retry after [autoClaimRetryAfter].
AutoClaimAction decideAutoClaim({
  required bool isMature,
  required bool sdkClaimFailed,
  Map<dynamic, dynamic>? meta,
  required int nowMs,
  bool inProgress = false,
}) {
  if (!isMature || inProgress || !sdkClaimFailed) return AutoClaimAction.skip;
  final state = meta?['state'];
  if (state == 'claimed') return AutoClaimAction.skip;
  if (state == 'needs_approval' || state == 'failed') {
    final last = meta?['lastAttemptMs'];
    final lastMs = last is int ? last : 0;
    return nowMs - lastMs >= autoClaimRetryAfter.inMilliseconds
        ? AutoClaimAction.claim
        : AutoClaimAction.skip;
  }
  return AutoClaimAction.claim;
}

final RegExp _txidPattern = RegExp(r'^[0-9a-fA-F]{64}$');

/// True for a Bitcoin transaction id (64 hex chars). Spark/Lightning payment
/// ids are not txids and must not get a block explorer link.
bool isBitcoinTxid(String? value) =>
    value != null && _txidPattern.hasMatch(value);

/// mempool.space page for a Bitcoin transaction (shows confirmations).
Uri mempoolTxUri(String txid) => Uri.parse('https://mempool.space/tx/$txid');

/// Whether an on-chain send fee quote has expired. The SDK gives
/// [expiresAt] in Unix seconds; a millisecond value is also accepted.
bool isOnchainFeeQuoteExpired(BigInt expiresAt, DateTime now) {
  var ms = expiresAt.toInt();
  if (ms <= 0) return false; // no expiry given
  if (ms < 100000000000) ms *= 1000; // seconds -> ms
  return now.millisecondsSinceEpoch >= ms;
}
