import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/features/wallet/presentation/screens/receive_screen.dart';
import 'package:sabi_wallet/services/breez_spark_service.dart';
import 'package:sabi_wallet/services/payment_notification_service.dart';

PaymentRecord _payment({
  bool incoming = true,
  int sats = 2,
  String? bolt11,
}) => PaymentRecord(
  id: 'p1',
  amountSats: sats,
  paymentTime: 0,
  isIncoming: incoming,
  bolt11: bolt11,
);

void main() {
  const invoice = 'lnbc20n1exampleinvoice';

  group('paymentPaysInvoice', () {
    test('an incoming payment for the same invoice pays it', () {
      expect(
        paymentPaysInvoice(
          _payment(bolt11: invoice.toUpperCase()),
          bolt11: invoice,
          invoiceSats: 2,
        ),
        isTrue,
      );
    });

    test('a payment for another invoice does not, even with the same amount',
        () {
      expect(
        paymentPaysInvoice(
          _payment(bolt11: 'lnbc20n1other'),
          bolt11: invoice,
          invoiceSats: 2,
        ),
        isFalse,
      );
    });

    test('without an invoice on the record, the amount decides', () {
      expect(
        paymentPaysInvoice(_payment(), bolt11: invoice, invoiceSats: 2),
        isTrue,
      );
      expect(
        paymentPaysInvoice(_payment(sats: 3), bolt11: invoice, invoiceSats: 2),
        isFalse,
      );
      // USDB invoices have no sats amount to match.
      expect(
        paymentPaysInvoice(_payment(), bolt11: invoice, invoiceSats: null),
        isFalse,
      );
    });

    test('an outgoing payment never pays the shown invoice', () {
      expect(
        paymentPaysInvoice(
          _payment(incoming: false, bolt11: invoice),
          bolt11: invoice,
          invoiceSats: 2,
        ),
        isFalse,
      );
    });
  });

  group('PaymentNotificationSync.pushFor', () {
    test('an outgoing payment raises no push', () {
      expect(PaymentNotificationSync.pushFor(_payment(incoming: false)), isNull);
    });

    test('an incoming payment says how much came in', () {
      final push = PaymentNotificationSync.pushFor(_payment(sats: 5))!;
      expect(push.title, 'Payment received');
      expect(push.body, 'You received 5 sats');
      expect(
        PaymentNotificationSync.pushFor(_payment(sats: 1))!.body,
        'You received 1 sat',
      );
    });
  });
}
