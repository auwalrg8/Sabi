import 'package:breez_sdk_spark_flutter/breez_sdk_spark.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/services/breez_spark_service.dart';

import '../helpers/fake_breez_sdk.dart';

TokenMetadata _meta(String ticker, int decimals) => TokenMetadata(
  identifier: BreezSparkService.usdtTokenIdentifier,
  issuerPublicKey: '02issuer',
  name: ticker,
  ticker: ticker,
  decimals: decimals,
  maxSupply: BigInt.from(1000000),
  isFreezable: false,
);

void main() {
  late FakeBreezSdk sdk;

  setUp(() {
    sdk = FakeBreezSdk();
    BreezSparkService.debugSetSdk(sdk);
  });

  tearDown(() => BreezSparkService.debugSetSdk(null));

  test('the USDT rail stays off until the token id is verified', () {
    expect(BreezSparkService.usdtVerified, isFalse);
    expect(BreezSparkService.usdtRailEnabled, isFalse);
    expect(
      BreezSparkService.usdtTokenIdentifier,
      isNot(BreezSparkService.usdbTokenIdentifier),
    );
  });

  group('getUsdtBalance', () {
    test('is 0 when the wallet holds none', () async {
      expect(await BreezSparkService.getUsdtBalance(), 0);
    });

    test('uses the decimals from the token metadata', () async {
      sdk.tokenBalances = {
        BreezSparkService.usdtTokenIdentifier: TokenBalance(
          balance: BigInt.from(1250000000),
          tokenMetadata: _meta('USDT', 8),
        ),
      };
      expect(await BreezSparkService.getUsdtBalance(), 12.5);
      sdk.tokenBalances = {
        BreezSparkService.usdtTokenIdentifier: TokenBalance(
          balance: BigInt.from(1250000),
          tokenMetadata: _meta('USDT', 6),
        ),
      };
      expect(await BreezSparkService.getUsdtBalance(), 1.25);
    });

    test('does not count USDB as USDT', () async {
      sdk.tokenBalances = {
        BreezSparkService.usdbTokenIdentifier: TokenBalance(
          balance: BigInt.from(5000000),
          tokenMetadata: _meta('USDB', 6),
        ),
      };
      expect(await BreezSparkService.getUsdtBalance(), 0);
      expect(await BreezSparkService.getUsdbBalance(), 5);
    });
  });

  group('createTokenInvoiceForUnits', () {
    test('asks for a Spark invoice in raw units for the USDT token', () async {
      sdk.tokensMetadata = [_meta('USDT', 8)];
      await BreezSparkService.createTokenInvoiceForUnits(
        units: 12.5,
        tokenIdentifier: BreezSparkService.usdtTokenIdentifier,
        expectedTicker: BreezSparkService.usdtTicker,
        memo: 'test',
      );
      final method =
          sdk.receiveRequests.single.paymentMethod
              as ReceivePaymentMethod_SparkInvoice;
      expect(method.amount, BigInt.from(1250000000));
      expect(method.tokenIdentifier, BreezSparkService.usdtTokenIdentifier);
    });

    test('refuses a token whose ticker is not USDT', () async {
      sdk.tokensMetadata = [_meta('SCAM', 8)];
      await expectLater(
        BreezSparkService.createTokenInvoiceForUnits(
          units: 1,
          tokenIdentifier: BreezSparkService.usdtTokenIdentifier,
          expectedTicker: BreezSparkService.usdtTicker,
        ),
        throwsException,
      );
      expect(sdk.receiveRequests, isEmpty);
    });

    test('refuses an unknown token and a zero amount', () async {
      await expectLater(
        BreezSparkService.createTokenInvoiceForUnits(
          units: 1,
          tokenIdentifier: BreezSparkService.usdtTokenIdentifier,
        ),
        throwsException,
      );
      sdk.tokensMetadata = [_meta('USDT', 8)];
      await expectLater(
        BreezSparkService.createTokenInvoiceForUnits(
          units: 0,
          tokenIdentifier: BreezSparkService.usdtTokenIdentifier,
        ),
        throwsArgumentError,
      );
    });
  });
}
