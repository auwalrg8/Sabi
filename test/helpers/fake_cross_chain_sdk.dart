import 'dart:async';

import 'package:breez_sdk_spark_flutter/breez_sdk_spark.dart';

const fakeUsdbId = 'btkn1fakeusdb';

CrossChainRouteLimits limits({int? min, int? max, int? minUsd, int? maxUsd}) =>
    CrossChainRouteLimits(
      minAmount: min == null ? null : BigInt.from(min),
      maxAmount: max == null ? null : BigInt.from(max),
      minUsdCents: minUsd == null ? null : BigInt.from(minUsd),
      maxUsdCents: maxUsd == null ? null : BigInt.from(maxUsd),
    );

/// A route; by default USDT on Tron, payable from bitcoin and USDB.
CrossChainRoutePair route({
  String chain = 'Tron',
  String asset = 'USDT',
  int decimals = 6,
  bool bitcoin = true,
  bool usdb = true,
  CrossChainRouteLimits? bitcoinLimits,
  CrossChainRouteLimits? usdbLimits,
}) => CrossChainRoutePair(
  provider: CrossChainProvider.orchestra,
  chain: chain,
  asset: asset,
  decimals: decimals,
  exactOutEligible: false,
  acceptedAssets: [
    if (bitcoin)
      CrossChainAcceptedAsset(
        asset: const SparkAsset.bitcoin(),
        limits: bitcoinLimits,
      ),
    if (usdb)
      CrossChainAcceptedAsset(
        asset: const SparkAsset.token(tokenIdentifier: fakeUsdbId),
        limits: usdbLimits,
      ),
  ],
  deliveryMethods: const [DeliveryMethod.spark],
);

const evmAddress = CrossChainAddressDetails(
  address: '0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913',
  addressFamily: CrossChainAddressFamily.evm,
);

/// Hand-written fake of the SDK calls the cross-chain service uses. Anything
/// else throws, so an unexpected call fails the test.
class FakeCrossChainSdk implements BreezSdk {
  FakeCrossChainSdk({required this.now});

  final DateTime Function() now;

  List<CrossChainRoutePair> sendRoutes = [];
  List<CrossChainRoutePair> receiveRoutes = [];
  InputType? parseResult;
  Object? parseError;
  Object? prepareError;
  Object? sendError;

  /// When true, [sendPayment] never completes.
  bool hangOnSend = false;

  /// How long a prepared quote lasts.
  Duration quoteLifetime = const Duration(seconds: 60);

  /// Quote expiry text to use instead of one built from [quoteLifetime].
  String? expiresAtText;

  /// Set to give [receivePayment] no cross-chain info.
  bool receiveWithoutInfo = false;

  /// Thrown by [receivePayment] when set.
  Object? receiveError;

  /// Thrown by [getCrossChainRoutes] when set.
  Object? routesError;

  /// How long a receive order (deposit address) lasts.
  Duration depositLifetime = const Duration(minutes: 10);

  Payment? paymentToReturn;

  final List<CrossChainRouteFilter> routeFilters = [];
  final List<PrepareSendPaymentRequest> prepareRequests = [];
  final List<SendPaymentRequest> sendRequests = [];
  final List<ReceivePaymentRequest> receiveRequests = [];
  final List<String> parsed = [];

  @override
  Future<InputType> parse({required String input}) async {
    parsed.add(input);
    if (parseError != null) throw parseError!;
    return parseResult!;
  }

  @override
  Future<List<CrossChainRoutePair>> getCrossChainRoutes({
    required CrossChainRouteFilter filter,
  }) async {
    routeFilters.add(filter);
    if (routesError != null) throw routesError!;
    return filter is CrossChainRouteFilter_Send ? sendRoutes : receiveRoutes;
  }

  @override
  Future<PrepareSendPaymentResponse> prepareSendPayment({
    required PrepareSendPaymentRequest request,
  }) async {
    prepareRequests.add(request);
    if (prepareError != null) throw prepareError!;
    final crossChain = request.paymentRequest as PaymentRequest_CrossChain;
    final amount = request.amount ?? BigInt.zero;
    return PrepareSendPaymentResponse(
      paymentMethod: SendPaymentMethod.crossChainAddress(
        route: crossChain.route,
        recipientAddress: crossChain.address,
        amountIn: amount,
        assetAmountIn: amount,
        estimatedOut: BigInt.from(4900000),
        feeAmount: BigInt.from(100000),
        serviceFeeAmount: BigInt.from(10000),
        sourceTransferFeeSats: BigInt.zero,
        feeMode: CrossChainFeeMode.feesExcluded,
        expiresAt:
            expiresAtText ?? now().add(quoteLifetime).toUtc().toIso8601String(),
        providerContext: CrossChainProviderContext.orchestra(
          quoteId: 'q-${prepareRequests.length}',
          depositAddress: 'spark1deposit',
          depositAmount: amount,
        ),
      ),
      amount: amount,
      tokenIdentifier: request.tokenIdentifier,
      feePolicy: request.feePolicy ?? FeePolicy.feesExcluded,
    );
  }

  @override
  Future<SendPaymentResponse> sendPayment({
    required SendPaymentRequest request,
  }) async {
    sendRequests.add(request);
    if (hangOnSend) return Completer<SendPaymentResponse>().future;
    if (sendError != null) throw sendError!;
    return SendPaymentResponse(
      payment:
          paymentToReturn ??
          Payment(
            id: 'pay-${sendRequests.length}',
            paymentType: PaymentType.send,
            status: PaymentStatus.pending,
            amount: request.prepareResponse.amount,
            fees: BigInt.zero,
            timestamp: BigInt.from(1700000000),
            method: PaymentMethod.spark,
          ),
    );
  }

  @override
  Future<ReceivePaymentResponse> receivePayment({
    required ReceivePaymentRequest request,
  }) async {
    receiveRequests.add(request);
    if (receiveError != null) throw receiveError!;
    final method = request.paymentMethod as ReceivePaymentMethod_CrossChain;
    // The first order keeps the plain names; later ones are numbered so a
    // test can tell a regenerated address apart.
    final n = receiveRequests.length;
    final address = n == 1 ? 'TDeposit' : 'TDeposit$n';
    final token = method.destination is SparkAsset_Token;
    return ReceivePaymentResponse(
      paymentRequest: 'tron:$address?amount=5',
      fee: BigInt.zero,
      crossChainInfo:
          receiveWithoutInfo
              ? null
              : CrossChainReceiveInfo(
                quoteId: 'rq-$n',
                depositAddress: address,
                depositAmount: method.amount,
                expectedReceivedAmount:
                    token ? BigInt.from(4900000) : BigInt.from(4800),
                destinationAsset: token ? 'USDB' : 'BTC',
                tokenIdentifier: token ? fakeUsdbId : null,
                serviceFeeAmount: BigInt.from(10000),
                serviceFeeAsset: 'USDT',
                serviceFeeAssetDecimals: 6,
                expiresAt: BigInt.from(
                  now().add(depositLifetime).millisecondsSinceEpoch ~/ 1000,
                ),
              ),
    );
  }

  @override
  Future<GetPaymentResponse> getPayment({
    required GetPaymentRequest request,
  }) async => GetPaymentResponse(payment: paymentToReturn!);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(
        'FakeCrossChainSdk: unexpected call ${invocation.memberName}',
      );
}
