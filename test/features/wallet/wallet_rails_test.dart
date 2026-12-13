import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/features/wallet/domain/wallet_rails.dart';
import 'package:sabi_wallet/services/breez_spark_service.dart';

PaymentRecord _payment(
  String id,
  int sats,
  DateTime at, {
  bool incoming = false,
}) => PaymentRecord(
  id: id,
  amountSats: sats,
  paymentTime: at.millisecondsSinceEpoch,
  isIncoming: incoming,
);

void main() {
  group('tokenUnits', () {
    test('applies the token decimals', () {
      expect(tokenUnits(BigInt.from(1250000), 6), 1.25);
      expect(tokenUnits(BigInt.from(5), 0), 5);
      expect(tokenUnits(BigInt.zero, 6), 0);
    });
  });

  group('totalFiat', () {
    test('sums every rail in fiat', () {
      final total = totalFiat(
        bitcoinSats: 100000000,
        usdb: 2,
        ecashSats: 50000000,
        btcFiatRate: 1000,
        usdFiatRate: 1500,
      );
      expect(total, 1000 + 500 + 3000);
    });

    test('skips unknown rails and returns null when nothing converts', () {
      expect(
        totalFiat(
          bitcoinSats: 100000000,
          usdb: 3,
          ecashSats: null,
          btcFiatRate: 1000,
          usdFiatRate: null,
        ),
        1000,
      );
      expect(
        totalFiat(
          bitcoinSats: 1,
          usdb: 1,
          ecashSats: 1,
          btcFiatRate: null,
          usdFiatRate: null,
        ),
        isNull,
      );
    });
  });

  group('billPaymentIds', () {
    final t0 = DateTime(2026, 12, 1, 12);

    test('matches an outgoing payment to an order of the same amount', () {
      final ids = billPaymentIds(
        [
          _payment('bill', 2000, t0.add(const Duration(minutes: 2))),
          _payment('other', 3000, t0.add(const Duration(minutes: 2))),
          _payment('in', 2000, t0.add(const Duration(minutes: 1)),
              incoming: true),
        ],
        [(sats: 2000, createdAt: t0)],
      );
      expect(ids, {'bill'});
    });

    test('ignores payments outside the window', () {
      final ids = billPaymentIds(
        [_payment('late', 2000, t0.add(const Duration(minutes: 30)))],
        [(sats: 2000, createdAt: t0)],
      );
      expect(ids, isEmpty);
    });

    test('uses each order once', () {
      final ids = billPaymentIds(
        [
          _payment('a', 2000, t0.add(const Duration(minutes: 1))),
          _payment('b', 2000, t0.add(const Duration(minutes: 2))),
        ],
        [(sats: 2000, createdAt: t0)],
      );
      expect(ids, {'a'});
    });
  });

  group('filterActivity', () {
    final now = DateTime(2026, 12, 1);
    final payments = [
      _payment('in', 1, now, incoming: true),
      _payment('out', 2, now),
      _payment('bill', 3, now),
    ];

    test('filters by direction and bills', () {
      List<String> ids(ActivityFilter f) => [
        for (final p in filterActivity(payments, f, billIds: {'bill'})) p.id,
      ];
      expect(ids(ActivityFilter.all), ['in', 'out', 'bill']);
      expect(ids(ActivityFilter.received), ['in']);
      expect(ids(ActivityFilter.sent), ['out', 'bill']);
      expect(ids(ActivityFilter.bills), ['bill']);
    });
  });
}
