import 'package:breez_sdk_spark_flutter/breez_sdk_spark.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/features/crosschain/domain/cross_chain_models.dart';
import 'package:sabi_wallet/services/cross_chain_service.dart';

import '../helpers/fake_breez_sdk.dart';
import '../helpers/fake_cross_chain_sdk.dart';

void main() {
  late DateTime clock;
  late FakeCrossChainSdk sdk;
  late CrossChainService service;
  var keyCounter = 0;

  setUp(() {
    clock = DateTime.utc(2026, 12, 15, 12);
    keyCounter = 0;
    sdk = FakeCrossChainSdk(now: () => clock);
    service = CrossChainService(
      sdk: () => sdk,
      usdbTokenIdentifier: fakeUsdbId,
      now: () => clock,
      newIdempotencyKey: () => 'key-${++keyCounter}',
      sendTimeout: const Duration(milliseconds: 50),
    );
  });

  Future<CrossChainQuote> quote({
    CrossChainFunding funding = CrossChainFunding.bitcoin,
    int amount = 50000,
    CrossChainRoutePair? onRoute,
    FeePolicy policy = FeePolicy.feesExcluded,
    int? slippage,
  }) => service.prepareSend(
    address: evmAddress.address,
    route: onRoute ?? route(),
    funding: funding,
    amount: BigInt.from(amount),
    feePolicy: policy,
    maxSlippageBps: slippage,
  );

  test('every call fails clearly while the SDK is not connected', () async {
    final offline = CrossChainService(
      sdk: () => null,
      usdbTokenIdentifier: fakeUsdbId,
    );
    expect(
      offline.parseAddress('x'),
      throwsA(isA<CrossChainNotReadyException>()),
    );
    expect(
      offline.receiveRoutes(),
      throwsA(isA<CrossChainNotReadyException>()),
    );
  });

  group('parseAddress', () {
    test('returns the details of a cross-chain address', () async {
      sdk.parseResult = const InputType.crossChainAddress(evmAddress);
      expect(await service.parseAddress('  0x833…  '), evmAddress);
      expect(sdk.parsed, ['0x833…']);
    });

    test('is null for other inputs and for unreadable text', () async {
      sdk.parseResult = const InputType.url('https://x.test');
      expect(await service.parseAddress('https://x.test'), isNull);
      sdk.parseError = const SdkError.invalidInput('nope');
      expect(await service.parseAddress('???'), isNull);
    });

    test('other SDK errors are passed on', () async {
      sdk.parseError = const SdkError.networkError('down');
      expect(service.parseAddress('x'), throwsA(isA<SdkError_NetworkError>()));
    });
  });

  group('routes', () {
    test('send routes: USDT only, payable from the funding, sorted', () async {
      sdk.sendRoutes = [
        route(chain: 'Tron'),
        route(chain: 'Arbitrum', asset: 'USDC'),
        route(chain: 'Solana', usdb: false),
        route(chain: 'Arbitrum One', asset: 'USDT0'),
        route(chain: 'Base', bitcoin: false),
      ];
      final bitcoin = await service.sendRoutes(
        evmAddress,
        funding: CrossChainFunding.bitcoin,
      );
      expect(bitcoin.map((r) => r.chain), ['Arbitrum One', 'Solana', 'Tron']);
      final usdb = await service.sendRoutes(
        evmAddress,
        funding: CrossChainFunding.usdb,
      );
      expect(usdb.map((r) => r.chain), ['Arbitrum One', 'Base', 'Tron']);
      final all = await service.sendRoutes(evmAddress, usdtOnly: false);
      expect(all.length, 5);
      final filter = sdk.routeFilters.first as CrossChainRouteFilter_Send;
      expect(filter.addressDetails, evmAddress);
      expect(filter.deliveryMethod, isNull);
    });

    test('receive routes only list those that credit the wallet', () async {
      sdk.receiveRoutes = [
        route(chain: 'Tron'),
        route(chain: 'Ethereum', bitcoin: false),
      ];
      final routes = await service.receiveRoutes();
      expect(routes.map((r) => r.chain), ['Tron']);
      final usdb = await service.receiveRoutes(landing: CrossChainFunding.usdb);
      expect(usdb.map((r) => r.chain), ['Ethereum', 'Tron']);
      expect(sdk.routeFilters.first, isA<CrossChainRouteFilter_Receive>());
    });
  });

  group('prepareSend', () {
    test('bitcoin-funded: sats, no token, a fresh idempotency key', () async {
      final q = await quote(slippage: 100);
      final req = sdk.prepareRequests.single;
      expect(req.amount, BigInt.from(50000));
      expect(req.tokenIdentifier, isNull);
      expect(req.feePolicy, FeePolicy.feesExcluded);
      final pr = req.paymentRequest as PaymentRequest_CrossChain;
      expect(pr.address, evmAddress.address);
      expect(pr.maxSlippageBps, 100);
      expect(q.funding, CrossChainFunding.bitcoin);
      expect(q.idempotencyKey, 'key-1');
      expect(q.retrySafe, isTrue);
      expect(q.estimatedOut, BigInt.from(4900000));
      expect(q.feeAmount, BigInt.from(100000));
      expect(q.serviceFeeAmount, BigInt.from(10000));
      expect(q.recipientAddress, evmAddress.address);
      expect(q.expiresAt, clock.add(const Duration(seconds: 60)));
    });

    test('USDB-funded: the USDB token, no idempotency key', () async {
      final q = await quote(
        funding: CrossChainFunding.usdb,
        amount: 5000000,
        policy: FeePolicy.feesIncluded,
      );
      final req = sdk.prepareRequests.single;
      expect(req.tokenIdentifier, fakeUsdbId);
      expect(req.feePolicy, FeePolicy.feesIncluded);
      expect(q.idempotencyKey, isNull);
      expect(q.retrySafe, isFalse);
    });

    test('rejects bad requests without calling the SDK', () async {
      expect(
        quote(amount: 0),
        throwsA(isA<CrossChainInvalidRequestException>()),
      );
      expect(
        quote(slippage: 9),
        throwsA(isA<CrossChainInvalidRequestException>()),
      );
      expect(
        quote(slippage: 501),
        throwsA(isA<CrossChainInvalidRequestException>()),
      );
      expect(
        quote(funding: CrossChainFunding.usdb, onRoute: route(usdb: false)),
        throwsA(isA<CrossChainInvalidRequestException>()),
      );
      await Future<void>.delayed(Duration.zero);
      expect(sdk.prepareRequests, isEmpty);
    });

    test(
      'an amount outside the published limits is refused up front',
      () async {
        final limited = route(bitcoinLimits: limits(min: 1200, max: 1000000));
        await expectLater(
          quote(amount: 1000, onRoute: limited),
          throwsA(
            isA<CrossChainLimitException>().having(
              (e) => e.result.status,
              'status',
              CrossChainLimitStatus.tooSmall,
            ),
          ),
        );
        expect(sdk.prepareRequests, isEmpty);
        // Limits can be left to the provider.
        await service.prepareSend(
          address: evmAddress.address,
          route: limited,
          funding: CrossChainFunding.bitcoin,
          amount: BigInt.from(1000),
          enforceLimits: false,
        );
        expect(sdk.prepareRequests.length, 1);
      },
    );

    test('SDK errors reach the caller untouched', () async {
      sdk.prepareError = const SdkError.crossChainDisabled(docsUrl: '');
      expect(quote(), throwsA(isA<SdkError_CrossChainDisabled>()));
    });
  });

  group('quote expiry', () {
    test('a quote is good until a few seconds before it lapses', () async {
      final q = await quote();
      expect(service.isExpired(q), isFalse);
      clock = clock.add(const Duration(seconds: 54));
      expect(service.isExpired(q), isFalse);
      clock = clock.add(const Duration(seconds: 2));
      expect(service.isExpired(q), isTrue);
    });

    test('an unreadable expiry counts as 30 seconds', () async {
      sdk.expiresAtText = 'soon';
      final q = await quote();
      expect(q.expiresAt, clock.add(CrossChainQuote.fallbackLifetime));
    });

    test(
      'refreshIfExpired keeps a good quote and renews a lapsed one',
      () async {
        final q = await quote(slippage: 50, policy: FeePolicy.feesIncluded);
        expect(await service.refreshIfExpired(q), same(q));
        expect(sdk.prepareRequests.length, 1);

        clock = clock.add(const Duration(minutes: 2));
        final fresh = await service.refreshIfExpired(q);
        expect(fresh, isNot(same(q)));
        expect(sdk.prepareRequests.length, 2);
        final again = sdk.prepareRequests.last;
        expect(again.amount, BigInt.from(50000));
        expect(again.feePolicy, FeePolicy.feesIncluded);
        expect(
          (again.paymentRequest as PaymentRequest_CrossChain).maxSlippageBps,
          50,
        );
        expect(fresh.expiresAt.isAfter(clock), isTrue);
        expect(fresh.idempotencyKey, 'key-2');
      },
    );
  });

  group('sendPrepared', () {
    test('sends the SDK quote with the idempotency key', () async {
      final q = await quote();
      final payment = await service.sendPrepared(q);
      expect(payment.id, 'pay-1');
      final req = sdk.sendRequests.single;
      expect(req.idempotencyKey, 'key-1');
      expect(req.prepareResponse, same(q.prepared));
    });

    test('refuses a quote that lapsed, without calling the SDK', () async {
      final q = await quote();
      clock = clock.add(const Duration(minutes: 5));
      expect(
        service.sendPrepared(q),
        throwsA(isA<CrossChainQuoteExpiredException>()),
      );
      await Future<void>.delayed(Duration.zero);
      expect(sdk.sendRequests, isEmpty);
    });

    test('never retries: an SDK error is thrown once', () async {
      final q = await quote();
      sdk.sendError = const SdkError.networkError('down');
      await expectLater(
        service.sendPrepared(q),
        throwsA(isA<SdkError_NetworkError>()),
      );
      expect(sdk.sendRequests.length, 1);
    });

    test('a USDB-funded quote can be submitted only once', () async {
      final q = await quote(funding: CrossChainFunding.usdb, amount: 5000000);
      sdk.sendError = const SdkError.networkError('down');
      await expectLater(
        service.sendPrepared(q),
        throwsA(isA<SdkError_NetworkError>()),
      );
      sdk.sendError = null;
      await expectLater(
        service.sendPrepared(q),
        throwsA(isA<CrossChainInvalidRequestException>()),
      );
      expect(sdk.sendRequests.length, 1);
      expect(sdk.sendRequests.single.idempotencyKey, isNull);
    });

    test(
      'a bitcoin-funded quote may be sent again with the same key',
      () async {
        final q = await quote();
        sdk.sendError = const SdkError.networkError('down');
        await expectLater(
          service.sendPrepared(q),
          throwsA(isA<SdkError_NetworkError>()),
        );
        sdk.sendError = null;
        await service.sendPrepared(q);
        expect(sdk.sendRequests.map((r) => r.idempotencyKey), [
          'key-1',
          'key-1',
        ]);
      },
    );

    test('a call that hangs ends as an unknown outcome', () async {
      sdk.hangOnSend = true;
      final btc = await quote();
      await expectLater(
        service.sendPrepared(btc),
        throwsA(
          isA<CrossChainSendUnknownOutcomeException>().having(
            (e) => e.retrySafe,
            'retrySafe',
            isTrue,
          ),
        ),
      );
      final usdb = await quote(
        funding: CrossChainFunding.usdb,
        amount: 5000000,
      );
      await expectLater(
        service.sendPrepared(usdb),
        throwsA(
          isA<CrossChainSendUnknownOutcomeException>().having(
            (e) => e.retrySafe,
            'retrySafe',
            isFalse,
          ),
        ),
      );
    });
  });

  group('receive', () {
    test('creates an order that lands as bitcoin by default', () async {
      final r = route();
      final deposit = await service.receive(
        route: r,
        amount: BigInt.from(15000000),
        refundAddress: '  TRefund  ',
        maxSlippageBps: 100,
      );
      final method =
          sdk.receiveRequests.single.paymentMethod
              as ReceivePaymentMethod_CrossChain;
      expect(method.route, r);
      expect(method.amount, BigInt.from(15000000));
      expect(method.destination, isNull);
      expect(method.refundAddress, 'TRefund');
      expect(method.maxSlippageBps, 100);
      expect(deposit.depositAddress, 'TDeposit');
      expect(deposit.depositAmount, BigInt.from(15000000));
      expect(deposit.expectedReceivedAmount, BigInt.from(4800));
      expect(deposit.paymentRequest, 'tron:TDeposit?amount=5');
      expect(deposit.depositDecimals, 6);
      expect(deposit.expiresAt, clock.add(const Duration(minutes: 10)));
      expect(deposit.isExpired(clock), isFalse);
      expect(deposit.isExpired(clock.add(const Duration(minutes: 11))), isTrue);
    });

    test('can land in USDB and leaves an empty refund address out', () async {
      await service.receive(
        route: route(),
        amount: BigInt.from(15000000),
        landing: CrossChainFunding.usdb,
        refundAddress: '   ',
      );
      final method =
          sdk.receiveRequests.single.paymentMethod
              as ReceivePaymentMethod_CrossChain;
      expect(
        method.destination,
        const SparkAsset.token(tokenIdentifier: fakeUsdbId),
      );
      expect(method.refundAddress, isNull);
    });

    test('checks the limits and the request before calling the SDK', () async {
      final limited = route(bitcoinLimits: limits(minUsd: 1500));
      await expectLater(
        service.receive(route: limited, amount: BigInt.from(14000000)),
        throwsA(isA<CrossChainLimitException>()),
      );
      await expectLater(
        service.receive(route: limited, amount: BigInt.zero),
        throwsA(isA<CrossChainInvalidRequestException>()),
      );
      await expectLater(
        service.receive(
          route: route(bitcoin: false),
          amount: BigInt.from(15000000),
        ),
        throwsA(isA<CrossChainInvalidRequestException>()),
      );
      await expectLater(
        service.receive(
          route: route(),
          amount: BigInt.from(15000000),
          targetOverpayBps: 501,
        ),
        throwsA(isA<CrossChainInvalidRequestException>()),
      );
      expect(sdk.receiveRequests, isEmpty);
    });

    test('a response without deposit details is an error', () async {
      sdk.receiveWithoutInfo = true;
      expect(
        service.receive(route: route(), amount: BigInt.from(15000000)),
        throwsA(isA<CrossChainInvalidRequestException>()),
      );
    });
  });

  test('getOrder reads the cross-chain order of a payment', () async {
    sdk.paymentToReturn = FakeBreezSdk.payment(
      id: 'p9',
      details: PaymentDetails.spark(
        conversionInfo: ConversionInfo.orchestra(
          chain: 'Solana',
          asset: 'USDT',
          recipientAddress: 'SoRecipient',
          estimatedOut: BigInt.from(1000000),
          status: ConversionStatus.refundNeeded,
          assetDecimals: 6,
          orderId: 'o9',
          quoteId: 'q9',
        ),
      ),
    );
    final order = await service.getOrder('p9');
    expect(order!.chain, 'Solana');
    expect(order.status.name, 'refundPending');
  });
}
