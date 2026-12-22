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

/// The cross-chain order behind a payment id, re-read on demand with
/// ref.invalidate while its status is not final.
final crossChainOrderProvider = FutureProvider.family
    .autoDispose<CrossChainOrder?, String>((ref, paymentId) {
      return ref.watch(crossChainServiceProvider).getOrder(paymentId);
    });
