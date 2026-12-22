import 'dart:async';

import 'package:breez_sdk_spark_flutter/breez_sdk_spark.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sabi_wallet/features/crosschain/domain/cross_chain_models.dart';
import 'package:sabi_wallet/features/crosschain/domain/cross_chain_order.dart';
import 'package:sabi_wallet/services/breez_spark_service.dart';
import 'package:sabi_wallet/services/cross_chain_service.dart';

/// The cross-chain (USDT) service on the connected SDK. Tests override it.
final crossChainServiceProvider = Provider<CrossChainService>(
  (ref) => CrossChainService(
    sdk: () => BreezSparkService.sdkOrNull,
    usdbTokenIdentifier: BreezSparkService.usdbTokenIdentifier,
  ),
);

/// USDT routes that can pay [address] from bitcoin, for the send flow. Fails
/// with SdkError.crossChainDisabled when the SDK was connected without
/// cross-chain support.
final crossChainSendRoutesProvider = FutureProvider.family
    .autoDispose<List<CrossChainRoutePair>, CrossChainAddressDetails>((
      ref,
      address,
    ) {
      return ref
          .watch(crossChainServiceProvider)
          .sendRoutes(address, funding: CrossChainFunding.bitcoin);
    });

/// USDT routes a sender can pay into this wallet, for the receive flow. Lists
/// routes landing in any asset; the Receive USDT screen keeps those that
/// credit bitcoin or USDB and offers only the landings each route supports.
final crossChainReceiveRoutesProvider =
    FutureProvider.autoDispose<List<CrossChainRoutePair>>((ref) {
      return ref.watch(crossChainServiceProvider).receiveRoutes(landing: null);
    });

/// How often an order that is not final yet is read again.
const crossChainOrderRefreshInterval = Duration(seconds: 10);

/// Re-runs the provider behind [ref] after [crossChainOrderRefreshInterval]
/// when [open] is true, so a converting order's status keeps up.
void _refreshWhileOpen(Ref ref, bool open) {
  if (!open) return;
  final timer = Timer(crossChainOrderRefreshInterval, ref.invalidateSelf);
  ref.onDispose(timer.cancel);
}

/// The cross-chain order behind a payment id (null for an ordinary payment).
/// Re-read every [crossChainOrderRefreshInterval] while its status is not
/// final; ref.invalidate re-reads it on demand.
final crossChainOrderProvider = FutureProvider.family
    .autoDispose<CrossChainOrder?, String>((ref, paymentId) async {
      final order = await ref
          .watch(crossChainServiceProvider)
          .getOrder(paymentId);
      _refreshWhileOpen(ref, order != null && !order.status.isFinal);
      return order;
    });

/// A key for [crossChainHistoryProvider] that changes whenever the listed
/// payments (or their statuses) change, so new orders show up.
String crossChainHistoryKey(Iterable<PaymentRecord> payments) =>
    [for (final p in payments) '${p.id}:${p.status?.name ?? ''}'].join(',');

/// Cross-chain orders among the wallet's recent payments, by payment id, for
/// the history rows. Keyed by [crossChainHistoryKey] of the rows shown; read
/// again every [crossChainOrderRefreshInterval] while any order is open.
final crossChainHistoryProvider = FutureProvider.family
    .autoDispose<Map<String, CrossChainOrder>, String>((ref, key) async {
      final orders = await ref.watch(crossChainServiceProvider).listOrders();
      _refreshWhileOpen(ref, orders.values.any((o) => !o.status.isFinal));
      return orders;
    });
