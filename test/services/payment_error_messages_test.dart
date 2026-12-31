import 'package:breez_sdk_spark_flutter/breez_sdk_spark.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/services/breez_spark_service.dart';
import 'package:sabi_wallet/services/payment_error_messages.dart';

String _map(Object? e) => BreezSparkService.getUserFriendlyErrorMessage(e);

void main() {
  group('friendly payment errors', () {
    test('SdkError.invalidInput -> enter a valid invoice or address', () {
      const error = SdkError.invalidInput('Unrecognized input type');
      expect(_map(error), PaymentErrorMessages.invalidDestination);
      expect(
        PaymentErrorMessages.invalidDestination,
        'Enter a valid Lightning invoice or Bitcoin address.',
      );
    });

    test('invalidInput about an amount -> amount message', () {
      expect(
        _map(const SdkError.invalidInput('Amount is below the minimum')),
        PaymentErrorMessages.invalidAmount,
      );
    });

    test('the SDK minimum is named in the message', () {
      const message =
          'That amount is too small. Send at least 330 sats to this address.';
      expect(
        _map(
          const SdkError.invalidInput(
            'Amount is below the minimum of 330 sats required for this address',
          ),
        ),
        message,
      );
      expect(PaymentErrorMessages.belowMinimum(330), message);
    });

    test('Spark insufficient funds -> balance message', () {
      expect(
        _map(const SdkError.sparkError('Tree service error: insufficient funds')),
        PaymentErrorMessages.insufficientFunds,
      );
    });

    test('raw invalidInput text (wrapped / rethrown) is also mapped', () {
      expect(
        _map(Exception('SdkError.invalidInput(field0: Invalid input)')),
        PaymentErrorMessages.invalidDestination,
      );
    });

    test('typed SDK errors', () {
      expect(
        _map(const SdkError.insufficientFunds()),
        PaymentErrorMessages.insufficientFunds,
      );
      expect(
        _map(const SdkError.networkError('dns failure')),
        PaymentErrorMessages.network,
      );
      expect(
        _map(const SdkError.lnurlError('404 from callback')),
        PaymentErrorMessages.lnurl,
      );
    });

    test('keyword mapping kept from the previous behaviour', () {
      expect(_map(Exception('invoice expired')), PaymentErrorMessages.expired);
      expect(_map(Exception('no route found')), PaymentErrorMessages.noRoute);
      expect(
        _map(Exception('SDK not initialized')),
        PaymentErrorMessages.notReady,
      );
      expect(
        _map(Exception('Payment may still be processing')),
        BreezSparkService.paymentMayStillBeProcessingMessage,
      );
    });

    test('unknown errors never leak developer strings', () {
      for (final e in [
        const SdkError.generic('weird'),
        const SdkError.sparkError('boom'),
        Exception('Payment failed'),
        StateError('x'),
        null,
      ]) {
        final msg = _map(e);
        expect(msg, isNot(contains('SdkError')), reason: '$e');
        expect(msg, isNot(contains('Exception')), reason: '$e');
        expect(msg, isNot(contains('field0')), reason: '$e');
      }
      expect(_map(Exception('Payment failed')), PaymentErrorMessages.generic);
    });
  });
}
