import 'package:breez_sdk_spark_flutter/breez_sdk_spark.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/services/breez_spark_service.dart';

import '../helpers/fake_breez_sdk.dart';

/// Advance fake time one second at a time so async work between timers runs.
Future<void> _advance(WidgetTester tester, {required int seconds}) async {
  for (var i = 0; i < seconds; i++) {
    await tester.pump(const Duration(seconds: 1));
  }
}

/// Records the error [future] fails with. Awaiting inside fake time would
/// hang, so tests pump time forward and then read [ValueNotifier.value].
ValueNotifier<Object?> _captureError(Future<Object?> future) {
  final error = ValueNotifier<Object?>(null);
  future.then<void>(
    (_) {},
    onError: (Object e) {
      error.value = e;
    },
  );
  return error;
}

void main() {
  late FakeBreezSdk sdk;

  setUp(() {
    sdk = FakeBreezSdk(balanceSats: 50000);
    BreezSparkService.debugSetSdk(sdk);
  });

  tearDown(() => BreezSparkService.debugSetSdk(null));

  group('sendPayment', () {
    test('throws when the SDK is not initialized', () async {
      BreezSparkService.debugSetSdk(null);
      await expectLater(
        BreezSparkService.sendPayment('lnbc1fake'),
        throwsA(isA<Exception>()),
      );
    });

    test('prepares with the destination and amount, then sends', () async {
      final result = await BreezSparkService.sendPayment(
        'user@example.com',
        sats: 1500,
      );

      expect(sdk.prepareRequests, hasLength(1));
      final prep = sdk.prepareRequests.single;
      expect(
        prep.paymentRequest,
        const PaymentRequest.input(input: 'user@example.com'),
      );
      expect(prep.amount, BigInt.from(1500));

      expect(sdk.sendRequests, hasLength(1));
      expect(BreezSparkService.extractSendAmountSats(result), 1500);
      expect(BreezSparkService.extractSendFeeSats(result), 2);
    });

    test('uses a fresh idempotency key for every send', () async {
      await BreezSparkService.sendPayment('a@example.com', sats: 10);
      await BreezSparkService.sendPayment('a@example.com', sats: 10);
      final keys = sdk.sendRequests.map((r) => r.idempotencyKey).toSet();
      expect(keys, hasLength(2));
      expect(keys.every((k) => k != null && k.isNotEmpty), isTrue);
    });

    test('a failed payment is reported as an error, not a success', () async {
      sdk.sendStatus = PaymentStatus.failed;
      await expectLater(
        BreezSparkService.sendPayment('a@example.com', sats: 10),
        throwsA(isA<Exception>()),
      );
    });

    test('prepare errors propagate and nothing is sent', () async {
      sdk.prepareError = Exception('invalid destination');
      await expectLater(
        BreezSparkService.sendPayment('garbage', sats: 10),
        throwsA(isA<Exception>()),
      );
      expect(sdk.sendRequests, isEmpty);
    });

    test('pending that later completes is returned as sent', () async {
      sdk.sendStatus = PaymentStatus.pending;
      sdk.laterStatus = PaymentStatus.completed;
      final result = await BreezSparkService.sendPayment(
        'a@example.com',
        sats: 700,
      );
      expect((result['payment'] as Payment).status, PaymentStatus.completed);
      expect(BreezSparkService.extractSendAmountSats(result), 700);
    });

    test('pending that later fails is reported as an error', () async {
      sdk.sendStatus = PaymentStatus.pending;
      sdk.laterStatus = PaymentStatus.failed;
      await expectLater(
        BreezSparkService.sendPayment('a@example.com', sats: 700),
        throwsA(isNot(isA<PaymentPendingException>())),
      );
    });

    // Real time (~30s): the service's pending-watch does not run on the
    // widget tester's fake clock.
    test(
      'outcome still unknown -> PaymentPendingException, not success',
      () async {
        sdk.sendStatus = PaymentStatus.pending; // getPayment keeps it pending
        Object? error;
        try {
          await BreezSparkService.sendPayment('a@example.com', sats: 700);
        } catch (e) {
          error = e;
        }
        expect(error, isA<PaymentPendingException>());
        expect(
          BreezSparkService.getUserFriendlyErrorMessage(error),
          BreezSparkService.paymentMayStillBeProcessingMessage,
        );
      },
      timeout: const Timeout(Duration(seconds: 90)),
    );

    testWidgets('a hung send times out as pending, never as a retryable failure', (
      tester,
    ) async {
      sdk.hangOnSend = true;
      final error = _captureError(
        BreezSparkService.sendPayment('a@example.com', sats: 700),
      );

      await _advance(tester, seconds: 50); // past the 45s timeout
      expect(error.value, isA<PaymentPendingException>());
    });
  });
}
