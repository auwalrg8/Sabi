import 'package:breez_sdk_spark_flutter/breez_sdk_spark.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/features/crosschain/domain/cross_chain_limits.dart';
import 'package:sabi_wallet/features/crosschain/domain/cross_chain_models.dart';
import 'package:sabi_wallet/features/crosschain/domain/cross_chain_order.dart';
import 'package:sabi_wallet/l10n/app_localizations.dart';
import 'package:sabi_wallet/services/payment_error_messages.dart';

import '../../helpers/fake_breez_sdk.dart';
import '../../helpers/fake_cross_chain_sdk.dart';

void main() {
  group('formatBaseUnits', () {
    test('formats exactly, without floating point', () {
      expect(formatBaseUnits(BigInt.from(1250000), 6), '1.25');
      expect(formatBaseUnits(BigInt.from(5000000), 6), '5');
      expect(formatBaseUnits(BigInt.from(5), 6), '0.000005');
      expect(
        formatBaseUnits(BigInt.from(5000000), 6, minFractionDigits: 2),
        '5.00',
      );
      expect(formatBaseUnits(BigInt.parse('1000000000000000000'), 18), '1');
      expect(formatBaseUnits(BigInt.from(-1500000), 6), '-1.5');
      expect(formatBaseUnits(BigInt.from(1234), 0), '1234');
    });
  });

  group('asset grouping', () {
    test('USDT0 counts as USDT, other assets do not', () {
      expect(crossChainAssetGroup('USDT0'), 'USDT');
      expect(isUsdtRoute(route(asset: 'USDT0')), isTrue);
      expect(isUsdtRoute(route(asset: 'usdt')), isTrue);
      expect(isUsdtRoute(route(asset: 'USDC')), isFalse);
    });
  });

  group('checkCrossChainLimits', () {
    test('no limits, or an empty block, means unpublished and allowed', () {
      final none = checkCrossChainLimits(null, amount: BigInt.one);
      expect(none.status, CrossChainLimitStatus.unpublished);
      expect(none.allowed, isTrue);
      expect(
        checkCrossChainLimits(limits(), amount: BigInt.one).status,
        CrossChainLimitStatus.unpublished,
      );
    });

    test('below the minimum amount is too small, with the bound', () {
      final r = checkCrossChainLimits(
        limits(min: 1200, minUsd: 500),
        amount: BigInt.from(1000),
      );
      expect(r.status, CrossChainLimitStatus.tooSmall);
      expect(r.allowed, isFalse);
      expect(r.boundAmount, BigInt.from(1200));
      expect(r.boundUsdCents, BigInt.from(500));
    });

    test('the USD bounds are checked when the USD value is known', () {
      final lim = limits(minUsd: 500, maxUsd: 10000);
      expect(
        checkCrossChainLimits(
          lim,
          amount: BigInt.one,
          usdCents: BigInt.from(499),
        ).status,
        CrossChainLimitStatus.tooSmall,
      );
      expect(
        checkCrossChainLimits(
          lim,
          amount: BigInt.one,
          usdCents: BigInt.from(10001),
        ).status,
        CrossChainLimitStatus.tooLarge,
      );
      expect(
        checkCrossChainLimits(
          lim,
          amount: BigInt.one,
          usdCents: BigInt.from(500),
        ).status,
        CrossChainLimitStatus.within,
      );
      // Unknown USD value: only the amount bounds can be checked.
      expect(
        checkCrossChainLimits(lim, amount: BigInt.one).status,
        CrossChainLimitStatus.within,
      );
    });

    test('above the maximum amount is too large', () {
      final r = checkCrossChainLimits(
        limits(min: 10, max: 100),
        amount: BigInt.from(101),
      );
      expect(r.status, CrossChainLimitStatus.tooLarge);
      expect(r.boundAmount, BigInt.from(100));
      expect(
        checkCrossChainLimits(
          limits(min: 10, max: 100),
          amount: BigInt.from(100),
        ).status,
        CrossChainLimitStatus.within,
      );
    });
  });

  group('route limits per funding asset', () {
    final r = route(
      bitcoinLimits: limits(min: 1200, minUsd: 500, maxUsd: 5910000),
      usdbLimits: limits(minUsd: 500),
    );

    test('a bitcoin send uses the sats and, with a rate, the USD bounds', () {
      expect(
        checkSendLimits(
          r,
          CrossChainFunding.bitcoin,
          BigInt.from(1000),
          usdbTokenIdentifier: fakeUsdbId,
        ).status,
        CrossChainLimitStatus.tooSmall,
      );
      // 5000 sats at 100000 USD/BTC = 5 USD = 500 cents: allowed.
      expect(
        checkSendLimits(
          r,
          CrossChainFunding.bitcoin,
          BigInt.from(5000),
          usdbTokenIdentifier: fakeUsdbId,
          btcUsdRate: 100000,
        ).status,
        CrossChainLimitStatus.within,
      );
      // 4000 sats at the same rate = 400 cents: below the USD minimum.
      expect(
        checkSendLimits(
          r,
          CrossChainFunding.bitcoin,
          BigInt.from(4000),
          usdbTokenIdentifier: fakeUsdbId,
          btcUsdRate: 100000,
        ).status,
        CrossChainLimitStatus.tooSmall,
      );
    });

    test('a USDB send values the amount at one dollar per token', () {
      expect(
        checkSendLimits(
          r,
          CrossChainFunding.usdb,
          BigInt.from(4990000),
          usdbTokenIdentifier: fakeUsdbId,
        ).status,
        CrossChainLimitStatus.tooSmall,
      );
      expect(
        checkSendLimits(
          r,
          CrossChainFunding.usdb,
          BigInt.from(5000000),
          usdbTokenIdentifier: fakeUsdbId,
        ).status,
        CrossChainLimitStatus.within,
      );
    });

    test('a route that does not take the asset has no entry for it', () {
      final onlyBtc = route(usdb: false);
      expect(
        routeSupportsFunding(
          onlyBtc,
          CrossChainFunding.usdb,
          usdbTokenIdentifier: fakeUsdbId,
        ),
        isFalse,
      );
      expect(
        routeSupportsFunding(
          onlyBtc,
          CrossChainFunding.bitcoin,
          usdbTokenIdentifier: fakeUsdbId,
        ),
        isTrue,
      );
    });

    test('a receive is checked in the external asset own decimals', () {
      final tron = route(bitcoinLimits: limits(minUsd: 1500));
      // 14.99 USDT (6 decimals) is under the 15 USD minimum, 15 is not.
      expect(
        checkReceiveLimits(
          tron,
          BigInt.from(14990000),
          usdbTokenIdentifier: fakeUsdbId,
        ).status,
        CrossChainLimitStatus.tooSmall,
      );
      expect(
        checkReceiveLimits(
          tron,
          BigInt.from(15000000),
          usdbTokenIdentifier: fakeUsdbId,
        ).status,
        CrossChainLimitStatus.within,
      );
      // An 18-decimal asset (USDT on BSC): 15 USDT is 15 * 10^18.
      final bsc = route(
        chain: 'BSC',
        decimals: 18,
        bitcoinLimits: limits(minUsd: 1500),
      );
      expect(
        checkReceiveLimits(
          bsc,
          BigInt.parse('15000000000000000000'),
          usdbTokenIdentifier: fakeUsdbId,
        ).status,
        CrossChainLimitStatus.within,
      );
    });
  });

  group('conversion status mapper', () {
    test('maps every SDK status', () {
      expect(
        mapConversionStatus(ConversionStatus.pending),
        CrossChainOrderStatus.inProgress,
      );
      expect(
        mapConversionStatus(ConversionStatus.completed),
        CrossChainOrderStatus.completed,
      );
      expect(
        mapConversionStatus(ConversionStatus.refundNeeded),
        CrossChainOrderStatus.refundPending,
      );
      expect(
        mapConversionStatus(ConversionStatus.refunded),
        CrossChainOrderStatus.refunded,
      );
      expect(
        mapConversionStatus(ConversionStatus.failed),
        CrossChainOrderStatus.failed,
      );
    });

    test('only in-progress and refund-pending orders are not final', () {
      final open = CrossChainOrderStatus.values.where((s) => !s.isFinal);
      expect(open, [
        CrossChainOrderStatus.inProgress,
        CrossChainOrderStatus.refundPending,
      ]);
    });

    Payment orchestra({
      ConversionStatus status = ConversionStatus.pending,
      PaymentStatus paymentStatus = PaymentStatus.completed,
      PaymentType type = PaymentType.send,
      BigInt? delivered,
    }) => FakeBreezSdk.payment(
      id: 'p1',
      type: type,
      status: paymentStatus,
      details: PaymentDetails.spark(
        conversionInfo: ConversionInfo.orchestra(
          chain: 'Tron',
          asset: 'USDT',
          recipientAddress: 'TRecipient',
          estimatedOut: BigInt.from(4900000),
          deliveredAmount: delivered,
          externalTxHash: delivered == null ? null : '0xabc',
          status: status,
          feeAmount: BigInt.from(100000),
          assetDecimals: 6,
          orderId: 'o1',
          quoteId: 'q1',
        ),
      ),
    );

    test('reads the order from a payment', () {
      final order =
          crossChainOrderOf(
            orchestra(
              status: ConversionStatus.completed,
              delivered: BigInt.from(4890000),
            ),
          )!;
      expect(order.paymentId, 'p1');
      expect(order.isSend, isTrue);
      expect(order.status, CrossChainOrderStatus.completed);
      expect(order.chain, 'Tron');
      expect(order.counterpartyAddress, 'TRecipient');
      expect(order.shownAmount, BigInt.from(4890000));
      expect(order.externalTxHash, '0xabc');
      expect(order.orderId, 'o1');
    });

    test('shows the estimate until a delivered amount is known', () {
      final order = crossChainOrderOf(orchestra())!;
      expect(order.shownAmount, BigInt.from(4900000));
      expect(order.status, CrossChainOrderStatus.inProgress);
    });

    test('a receive is not a send', () {
      expect(
        crossChainOrderOf(orchestra(type: PaymentType.receive))!.isSend,
        isFalse,
      );
    });

    test('a pending order on a failed Spark payment is failed', () {
      expect(
        crossChainOrderOf(
          orchestra(paymentStatus: PaymentStatus.failed),
        )!.status,
        CrossChainOrderStatus.failed,
      );
      // A refunded order keeps its own status.
      expect(
        crossChainOrderOf(
          orchestra(
            status: ConversionStatus.refunded,
            paymentStatus: PaymentStatus.failed,
          ),
        )!.status,
        CrossChainOrderStatus.refunded,
      );
    });

    test('ordinary payments are not cross-chain orders', () {
      expect(crossChainOrderOf(FakeBreezSdk.payment(id: 'x')), isNull);
      expect(
        crossChainOrderOf(
          FakeBreezSdk.payment(
            id: 'x',
            details: const PaymentDetails.spark(
              conversionInfo: ConversionInfo.amm(
                poolId: 'p',
                conversionId: 'c',
                status: ConversionStatus.completed,
              ),
            ),
          ),
        ),
        isNull,
      );
    });
  });

  group('error mapping', () {
    SdkError outOfRange({required bool tooSmall}) =>
        SdkError.crossChainAmountOutOfRange(
          reason: 'x',
          tooSmall: tooSmall,
          docsUrl: '',
        );

    test('classifies the three SDK errors and the service errors', () {
      expect(
        crossChainErrorKind(outOfRange(tooSmall: true)),
        CrossChainErrorKind.amountTooSmall,
      );
      expect(
        crossChainErrorKind(outOfRange(tooSmall: false)),
        CrossChainErrorKind.amountTooLarge,
      );
      expect(
        crossChainErrorKind(
          const SdkError.crossChainRouteUnavailable(
            reason: 'x',
            temporary: true,
            docsUrl: '',
          ),
        ),
        CrossChainErrorKind.routeTemporarilyUnavailable,
      );
      expect(
        crossChainErrorKind(
          const SdkError.crossChainRouteUnavailable(
            reason: 'x',
            temporary: false,
            docsUrl: '',
          ),
        ),
        CrossChainErrorKind.routeUnavailable,
      );
      expect(
        crossChainErrorKind(const SdkError.crossChainDisabled(docsUrl: '')),
        CrossChainErrorKind.disabled,
      );
      expect(
        crossChainErrorKind(const CrossChainQuoteExpiredException()),
        CrossChainErrorKind.quoteExpired,
      );
      expect(
        crossChainErrorKind(
          CrossChainLimitException(
            const CrossChainLimitResult(CrossChainLimitStatus.tooLarge),
          ),
        ),
        CrossChainErrorKind.amountTooLarge,
      );
      expect(crossChainErrorKind(Exception('other')), isNull);
      expect(crossChainErrorKind(const SdkError.networkError('x')), isNull);
    });

    test('friendlyPaymentError gives each kind its own message', () {
      String friendly(Object e) =>
          friendlyPaymentError(e, mayStillBeProcessing: 'processing');
      expect(
        friendly(outOfRange(tooSmall: true)),
        PaymentErrorMessages.crossChainAmountTooSmall,
      );
      expect(
        friendly(outOfRange(tooSmall: false)),
        PaymentErrorMessages.crossChainAmountTooLarge,
      );
      expect(
        friendly(
          const SdkError.crossChainRouteUnavailable(
            reason: 'x',
            temporary: false,
            docsUrl: '',
          ),
        ),
        PaymentErrorMessages.crossChainRouteUnavailable,
      );
      expect(
        friendly(
          const SdkError.crossChainRouteUnavailable(
            reason: 'x',
            temporary: true,
            docsUrl: '',
          ),
        ),
        PaymentErrorMessages.crossChainRouteTemporarilyUnavailable,
      );
      expect(
        friendly(const SdkError.crossChainDisabled(docsUrl: '')),
        PaymentErrorMessages.crossChainDisabled,
      );
      expect(
        friendly(const CrossChainSendUnknownOutcomeException(retrySafe: false)),
        'processing',
      );
      expect(
        friendly(const CrossChainNotReadyException()),
        PaymentErrorMessages.notReady,
      );
    });

    for (final code in ['en', 'ha', 'yo']) {
      test('every kind has a message in $code', () {
        final l10n = lookupAppLocalizations(Locale(code));
        final texts = {
          for (final k in CrossChainErrorKind.values)
            crossChainErrorText(l10n, k),
        };
        expect(texts.length, CrossChainErrorKind.values.length);
        expect(texts.every((t) => t.trim().isNotEmpty), isTrue);
      });
    }

    test('the English ARB texts match the English constants', () {
      final l10n = lookupAppLocalizations(const Locale('en'));
      for (final k in CrossChainErrorKind.values) {
        expect(crossChainErrorText(l10n, k), crossChainErrorEnglish(k));
      }
    });
  });
}
