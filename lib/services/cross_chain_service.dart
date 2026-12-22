import 'dart:async';

import 'package:breez_sdk_spark_flutter/breez_sdk_spark.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';
import 'package:sabi_wallet/features/crosschain/domain/cross_chain_limits.dart';
import 'package:sabi_wallet/features/crosschain/domain/cross_chain_models.dart';
import 'package:sabi_wallet/features/crosschain/domain/cross_chain_order.dart';
import 'package:uuid/uuid.dart';

/// Sends and receives USDC/USDT on other chains (Ethereum-family chains,
/// Solana, Tron) through the Breez SDK's cross-chain support (Orchestra by
/// Flashnet). The Spark side is bitcoin or USDB; USDT itself is never held.
///
/// Modelled on Breez's Glow wallet (github.com/breez/glow-web). The SDK is
/// reached through [sdk] so tests can pass a fake; the SDK must have been
/// connected with Config.crossChainConfig set (see BreezSparkService), or
/// every call here fails with SdkError.crossChainDisabled.
///
/// The service never retries a send by itself.
class CrossChainService {
  CrossChainService({
    required BreezSdk? Function() sdk,
    required this.usdbTokenIdentifier,
    DateTime Function()? now,
    String Function()? newIdempotencyKey,
    this.sendTimeout = const Duration(seconds: 60),
  }) : _sdk = sdk,
       _now = now ?? DateTime.now,
       _newKey = newIdempotencyKey ?? (() => const Uuid().v4());

  final BreezSdk? Function() _sdk;
  final DateTime Function() _now;
  final String Function() _newKey;

  /// Token identifier of the USDB stable-balance token.
  final String usdbTokenIdentifier;

  /// How long a send call may take before its outcome is reported as unknown.
  final Duration sendTimeout;

  /// The service's clock (tests set it); quote countdowns use this.
  DateTime get now => _now();

  /// SDK limits for slippage and target overpay, in basis points.
  static const minSlippageBps = 10;
  static const maxSlippageBps = 500;
  static const maxTargetOverpayBps = 500;

  /// A quote this close to expiry is treated as expired (the SDK checks
  /// again at send time).
  static const expirySkew = Duration(seconds: 5);

  /// Quotes already handed to the SDK. A USDB-funded quote is sent once only.
  final Set<CrossChainQuote> _submitted = Set.identity();

  BreezSdk _requireSdk() {
    final sdk = _sdk();
    if (sdk == null) throw const CrossChainNotReadyException();
    return sdk;
  }

  String? _tokenFor(CrossChainFunding funding) =>
      funding == CrossChainFunding.usdb ? usdbTokenIdentifier : null;

  // ---------------------------------------------------------------- parsing

  /// Parses [input] and returns its cross-chain details when it is an address
  /// on another chain: a bare EVM, Solana or Tron address, or an EIP-681,
  /// Solana Pay or Tron URI. Null for anything else (Lightning, Bitcoin,
  /// Spark, unreadable text).
  Future<CrossChainAddressDetails?> parseAddress(String input) async {
    final sdk = _requireSdk();
    try {
      final parsed = await sdk.parse(input: input.trim());
      return parsed is InputType_CrossChainAddress ? parsed.field0 : null;
    } on SdkError_InvalidInput {
      return null;
    }
  }

  // ----------------------------------------------------------------- routes

  /// Routes that can pay [address]. With [funding] only the routes paid from
  /// that asset; with [usdtOnly] (the default) only USDT routes.
  Future<List<CrossChainRoutePair>> sendRoutes(
    CrossChainAddressDetails address, {
    CrossChainFunding? funding,
    bool usdtOnly = true,
  }) async {
    final routes = await _requireSdk().getCrossChainRoutes(
      filter: CrossChainRouteFilter.send(
        addressDetails: address,
        deliveryMethod: null,
      ),
    );
    return _filter(routes, funding: funding, usdtOnly: usdtOnly);
  }

  /// Routes a sender can pay into this wallet. With [landing] only routes that
  /// credit that asset (the SDK lists routes that only land a token, which a
  /// bitcoin wallet cannot use); with [contractAddress] one token contract.
  Future<List<CrossChainRoutePair>> receiveRoutes({
    CrossChainFunding? landing = CrossChainFunding.bitcoin,
    String? contractAddress,
    bool usdtOnly = true,
  }) async {
    final routes = await _requireSdk().getCrossChainRoutes(
      filter: CrossChainRouteFilter.receive(
        contractAddress: contractAddress,
        deliveryMethod: null,
      ),
    );
    return _filter(routes, funding: landing, usdtOnly: usdtOnly);
  }

  List<CrossChainRoutePair> _filter(
    List<CrossChainRoutePair> routes, {
    required CrossChainFunding? funding,
    required bool usdtOnly,
  }) {
    final kept = [
      for (final r in routes)
        if ((!usdtOnly || isUsdtRoute(r)) &&
            (funding == null ||
                routeSupportsFunding(
                  r,
                  funding,
                  usdbTokenIdentifier: usdbTokenIdentifier,
                )))
          r,
    ];
    kept.sort((a, b) => a.chain.toLowerCase().compareTo(b.chain.toLowerCase()));
    return kept;
  }

  // ----------------------------------------------------------------- limits

  /// Checks a send amount against the route's published bounds before asking
  /// for a quote. [btcUsdRate] (dollars per BTC) lets a bitcoin-funded amount
  /// be checked against the USD bounds too.
  CrossChainLimitResult checkSend(
    CrossChainRoutePair route,
    CrossChainFunding funding,
    BigInt amount, {
    double? btcUsdRate,
  }) => checkSendLimits(
    route,
    funding,
    amount,
    usdbTokenIdentifier: usdbTokenIdentifier,
    btcUsdRate: btcUsdRate,
  );

  /// Checks what the sender will pay (in the route's asset) against the bounds.
  CrossChainLimitResult checkReceive(
    CrossChainRoutePair route,
    BigInt amount, {
    CrossChainFunding landing = CrossChainFunding.bitcoin,
  }) => checkReceiveLimits(
    route,
    amount,
    landing: landing,
    usdbTokenIdentifier: usdbTokenIdentifier,
  );

  // ------------------------------------------------------------------- send

  /// Gets a quote for sending [amount] (sats when [funding] is bitcoin, USDB
  /// base units when usdb) to [address] over [route].
  ///
  /// With [feePolicy] feesIncluded the fees come out of [amount]; by default
  /// they are added on top. [maxSlippageBps] is 10 to 500 (SDK default 100).
  /// With [enforceLimits] an amount outside the published bounds throws
  /// [CrossChainLimitException] without calling the provider.
  Future<CrossChainQuote> prepareSend({
    required String address,
    required CrossChainRoutePair route,
    required CrossChainFunding funding,
    required BigInt amount,
    FeePolicy feePolicy = FeePolicy.feesExcluded,
    int? maxSlippageBps,
    double? btcUsdRate,
    bool enforceLimits = true,
  }) async {
    if (amount <= BigInt.zero) {
      throw const CrossChainInvalidRequestException('Amount must be positive');
    }
    _validateBps(
      maxSlippageBps,
      min: minSlippageBps,
      max: CrossChainService.maxSlippageBps,
    );
    if (!routeSupportsFunding(
      route,
      funding,
      usdbTokenIdentifier: usdbTokenIdentifier,
    )) {
      throw const CrossChainInvalidRequestException(
        'This route cannot be paid from that balance',
      );
    }
    if (enforceLimits) {
      final limits = checkSend(route, funding, amount, btcUsdRate: btcUsdRate);
      if (!limits.allowed) throw CrossChainLimitException(limits);
    }
    final sdk = _requireSdk();
    final response = await sdk.prepareSendPayment(
      request: PrepareSendPaymentRequest(
        paymentRequest: PaymentRequest.crossChain(
          address: address,
          route: route,
          maxSlippageBps: maxSlippageBps,
          targetOverpayBps: null,
        ),
        amount: amount,
        tokenIdentifier: _tokenFor(funding),
        conversionOptions: null,
        feePolicy: feePolicy,
      ),
    );
    return CrossChainQuote.fromPrepared(
      prepared: response,
      funding: funding,
      requestedAmount: amount,
      feePolicy: feePolicy,
      maxSlippageBps: maxSlippageBps,
      preparedAt: _now(),
      // The SDK dedupes a repeated bitcoin-funded send on this key. A USDB
      // (token) first leg has no such hook and rejects a caller key.
      idempotencyKey: funding == CrossChainFunding.bitcoin ? _newKey() : null,
    );
  }

  /// True when [quote] has lapsed, or is within [expirySkew] of lapsing.
  bool isExpired(CrossChainQuote quote) =>
      quote.isExpired(_now(), skew: expirySkew);

  /// Returns [quote] while it is still good, else a fresh quote prepared with
  /// the same request. Show a refreshed quote to the user again before
  /// sending: its estimated delivery and fee may have changed.
  Future<CrossChainQuote> refreshIfExpired(
    CrossChainQuote quote, {
    double? btcUsdRate,
  }) async {
    if (!isExpired(quote)) return quote;
    return prepareSend(
      address: quote.recipientAddress,
      route: quote.route,
      funding: quote.funding,
      amount: quote.requestedAmount,
      feePolicy: quote.feePolicy,
      maxSlippageBps: quote.maxSlippageBps,
      btcUsdRate: btcUsdRate,
    );
  }

  /// Sends a quote the user confirmed. Never retries.
  ///
  /// Throws [CrossChainQuoteExpiredException] when the quote lapsed (use
  /// [refreshIfExpired] and confirm again), and an SdkError as the SDK
  /// reports it. A USDB-funded quote can be submitted once: its first leg is a
  /// token transfer with no idempotency guard, so a second call is refused
  /// even if the first failed or timed out; check the payment list, then
  /// prepare a new quote. A bitcoin-funded quote may be submitted again with
  /// the same idempotency key, which cannot pay twice.
  ///
  /// A call that does not answer within [sendTimeout] throws
  /// [CrossChainSendUnknownOutcomeException]: the payment may still go through.
  Future<Payment> sendPrepared(CrossChainQuote quote) async {
    if (isExpired(quote)) throw const CrossChainQuoteExpiredException();
    if (!quote.retrySafe && _submitted.contains(quote)) {
      throw const CrossChainInvalidRequestException(
        'This USDB-funded quote was already submitted',
      );
    }
    final sdk = _requireSdk();
    _submitted.add(quote);
    try {
      final response = await sdk
          .sendPayment(
            request: SendPaymentRequest(
              prepareResponse: quote.prepared,
              options: null,
              idempotencyKey: quote.idempotencyKey,
            ),
          )
          .timeout(sendTimeout);
      return response.payment;
    } on TimeoutException {
      LoggerService.warn('Cross-chain send timed out; outcome unknown');
      throw CrossChainSendUnknownOutcomeException(retrySafe: quote.retrySafe);
    }
  }

  // ---------------------------------------------------------------- receive

  /// Creates a receive order: the sender pays [amount] (base units of the
  /// route's own asset, so USDT with 6 decimals: 1000000 = 1 USDT) and the
  /// wallet is credited in [landing].
  ///
  /// The SDK has no exact-out mode for receives, so the credited amount comes
  /// back lower than [amount] by the fees ([CrossChainDeposit.expectedReceivedAmount]).
  /// [refundAddress] is where a failed deposit is returned, when the provider
  /// supports it.
  Future<CrossChainDeposit> receive({
    required CrossChainRoutePair route,
    required BigInt amount,
    CrossChainFunding landing = CrossChainFunding.bitcoin,
    String? refundAddress,
    CrossChainFeeMode? feeMode,
    int? maxSlippageBps,
    int? targetOverpayBps,
    bool enforceLimits = true,
  }) async {
    if (amount <= BigInt.zero) {
      throw const CrossChainInvalidRequestException('Amount must be positive');
    }
    _validateBps(
      maxSlippageBps,
      min: minSlippageBps,
      max: CrossChainService.maxSlippageBps,
    );
    _validateBps(targetOverpayBps, min: 0, max: maxTargetOverpayBps);
    if (!routeSupportsFunding(
      route,
      landing,
      usdbTokenIdentifier: usdbTokenIdentifier,
    )) {
      throw const CrossChainInvalidRequestException(
        'This route does not credit that balance',
      );
    }
    if (enforceLimits) {
      final limits = checkReceive(route, amount, landing: landing);
      if (!limits.allowed) throw CrossChainLimitException(limits);
    }
    final trimmedRefund = refundAddress?.trim();
    final response = await _requireSdk().receivePayment(
      request: ReceivePaymentRequest(
        paymentMethod: ReceivePaymentMethod.crossChain(
          route: route,
          amount: amount,
          destination:
              landing == CrossChainFunding.usdb
                  ? SparkAsset.token(tokenIdentifier: usdbTokenIdentifier)
                  : null,
          feeMode: feeMode,
          maxSlippageBps: maxSlippageBps,
          targetOverpayBps: targetOverpayBps,
          refundAddress:
              (trimmedRefund == null || trimmedRefund.isEmpty)
                  ? null
                  : trimmedRefund,
        ),
      ),
    );
    return CrossChainDeposit.fromResponse(route, response);
  }

  // ----------------------------------------------------------------- orders

  /// Reads one payment from the SDK and returns its cross-chain order (null
  /// when it is not one). Used to follow an order until its status is final.
  Future<CrossChainOrder?> getOrder(String paymentId) async {
    final response = await _requireSdk().getPayment(
      request: GetPaymentRequest(paymentId: paymentId),
    );
    return crossChainOrderOf(response.payment);
  }

  /// The cross-chain orders among the newest [limit] payments, by payment
  /// id, for the history rows. Empty while the SDK is not connected, so
  /// history still renders its ordinary rows.
  Future<Map<String, CrossChainOrder>> listOrders({int limit = 100}) async {
    final sdk = _sdk();
    if (sdk == null) return const {};
    final response = await sdk.listPayments(
      request: ListPaymentsRequest(limit: limit),
    );
    return crossChainOrdersOf(response.payments);
  }

  void _validateBps(int? value, {required int min, required int max}) {
    if (value != null && (value < min || value > max)) {
      throw CrossChainInvalidRequestException(
        'Basis points must be between $min and $max',
      );
    }
  }
}
