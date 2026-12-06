import 'package:breez_sdk_spark_flutter/breez_sdk_spark.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/services/breez_spark_service.dart';

import '../helpers/fake_breez_sdk.dart';

void main() {
  late FakeBreezSdk sdk;

  setUp(() {
    sdk = FakeBreezSdk();
    BreezSparkService.debugSetSdk(sdk);
  });

  tearDown(() => BreezSparkService.debugSetSdk(null));

  group('createInvoice', () {
    test('requests a BOLT11 invoice for the amount and memo', () async {
      final invoice = await BreezSparkService.createInvoice(
        sats: 2100,
        memo: 'Suya money',
      );

      expect(invoice, 'lnbc10u1pfakeinvoice');
      final method = sdk.receiveRequests.single.paymentMethod;
      expect(method, isA<ReceivePaymentMethod_Bolt11Invoice>());
      final bolt11 = method as ReceivePaymentMethod_Bolt11Invoice;
      expect(bolt11.amountSats, BigInt.from(2100));
      expect(bolt11.description, 'Suya money');
    });

    test('throws when the SDK is not initialized', () async {
      BreezSparkService.debugSetSdk(null);
      await expectLater(
        BreezSparkService.createInvoice(sats: 100),
        throwsA(isA<Exception>()),
      );
      expect(sdk.receiveRequests, isEmpty);
    });
  });

  group('incoming payments in history', () {
    test('receives are marked incoming with sats amounts', () async {
      sdk.payments = [
        FakeBreezSdk.payment(
          id: 'in-1',
          type: PaymentType.receive,
          amountSats: 5000,
          method: PaymentMethod.lightning,
        ),
        FakeBreezSdk.payment(id: 'out-1', amountSats: 1200, feeSats: 3),
      ];

      final records = await BreezSparkService.listPayments();

      final incoming = records.firstWhere((r) => r.id == 'in-1');
      expect(incoming.isIncoming, isTrue);
      expect(incoming.amountSats, 5000);
      final outgoing = records.firstWhere((r) => r.id == 'out-1');
      expect(outgoing.isIncoming, isFalse);
      expect(outgoing.feeSats, 3);
    });

    test('balance comes from the SDK', () async {
      sdk.balanceSats = 123456;
      expect(await BreezSparkService.getBalance(), 123456);
    });
  });
}
