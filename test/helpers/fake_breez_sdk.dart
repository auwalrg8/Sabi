import 'dart:async';

import 'package:breez_sdk_spark_flutter/breez_sdk_spark.dart';

/// Hand-written fake of the Breez Spark SDK for unit tests.
///
/// Implements only the calls the send/receive/restore paths use; anything
/// else throws [UnimplementedError] via [noSuchMethod] so an unexpected SDK
/// call fails the test loudly. Requests are recorded for assertions.
class FakeBreezSdk implements BreezSdk {
  FakeBreezSdk({
    this.balanceSats = 0,
    this.recoverableFundsSats = 0,
    List<Payment>? payments,
  }) : payments = payments ?? [];

  int balanceSats;
  int recoverableFundsSats;
  List<Payment> payments;

  /// Status of the payment returned by [sendPayment].
  PaymentStatus sendStatus = PaymentStatus.completed;

  /// Status [getPayment] reports; null keeps the payment's own status.
  PaymentStatus? laterStatus;

  /// When true, [sendPayment] never completes (simulates a hung call).
  bool hangOnSend = false;

  /// Error thrown by [prepareSendPayment], if set.
  Object? prepareError;

  final List<PrepareSendPaymentRequest> prepareRequests = [];
  final List<SendPaymentRequest> sendRequests = [];
  final List<ReceivePaymentRequest> receiveRequests = [];
  final Map<String, Payment> _byId = {};

  static Payment payment({
    required String id,
    PaymentType type = PaymentType.send,
    PaymentStatus status = PaymentStatus.completed,
    int amountSats = 1000,
    int feeSats = 0,
    PaymentMethod method = PaymentMethod.spark,
    PaymentDetails? details,
    int timestampSecs = 1700000000,
  }) => Payment(
    id: id,
    paymentType: type,
    status: status,
    amount: BigInt.from(amountSats),
    fees: BigInt.from(feeSats),
    timestamp: BigInt.from(timestampSecs),
    method: method,
    details: details,
  );

  @override
  Future<GetInfoResponse> getInfo({required GetInfoRequest request}) async =>
      GetInfoResponse(
        identityPubkey: '02fake',
        balanceSats: BigInt.from(balanceSats),
        tokenBalances: tokenBalances,
        recoverableFundsSats: BigInt.from(recoverableFundsSats),
      );

  @override
  Future<PrepareSendPaymentResponse> prepareSendPayment({
    required PrepareSendPaymentRequest request,
  }) async {
    prepareRequests.add(request);
    if (prepareError != null) throw prepareError!;
    return PrepareSendPaymentResponse(
      paymentMethod: SendPaymentMethod.sparkAddress(
        address: 'sp1fakeaddress',
        fee: BigInt.from(2),
      ),
      amount: request.amount ?? BigInt.from(1000),
      feePolicy: FeePolicy.feesExcluded,
    );
  }

  @override
  Future<SendPaymentResponse> sendPayment({
    required SendPaymentRequest request,
  }) {
    sendRequests.add(request);
    if (hangOnSend) return Completer<SendPaymentResponse>().future;
    final sent = payment(
      id: 'pay-${sendRequests.length}',
      status: sendStatus,
      amountSats: request.prepareResponse.amount.toInt(),
      feeSats: 2,
    );
    _byId[sent.id] = sent;
    return Future.value(SendPaymentResponse(payment: sent));
  }

  @override
  Future<GetPaymentResponse> getPayment({
    required GetPaymentRequest request,
  }) async {
    final p = _byId[request.paymentId];
    if (p == null) throw StateError('unknown payment ${request.paymentId}');
    final status = laterStatus ?? p.status;
    return GetPaymentResponse(
      payment: payment(
        id: p.id,
        status: status,
        amountSats: p.amount.toInt(),
        feeSats: p.fees.toInt(),
      ),
    );
  }

  @override
  Future<FetchLightningSendStatusResponse> fetchLightningSendStatus({
    required FetchLightningSendStatusRequest request,
  }) async => const FetchLightningSendStatusResponse();

  /// Token balances getInfo returns, and the metadata getTokensMetadata knows.
  Map<String, TokenBalance> tokenBalances = {};
  List<TokenMetadata> tokensMetadata = [];

  @override
  Future<GetTokensMetadataResponse> getTokensMetadata({
    required GetTokensMetadataRequest request,
  }) async => GetTokensMetadataResponse(
    tokensMetadata: [
      for (final m in tokensMetadata)
        if (request.tokenIdentifiers.contains(m.identifier)) m,
    ],
  );

  @override
  Future<ReceivePaymentResponse> receivePayment({
    required ReceivePaymentRequest request,
  }) async {
    receiveRequests.add(request);
    return ReceivePaymentResponse(
      paymentRequest: 'lnbc10u1pfakeinvoice',
      fee: BigInt.zero,
    );
  }

  @override
  Future<ListPaymentsResponse> listPayments({
    required ListPaymentsRequest request,
  }) async => ListPaymentsResponse(payments: payments);

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError(
    'FakeBreezSdk: ${invocation.memberName} is not faked',
  );
}

