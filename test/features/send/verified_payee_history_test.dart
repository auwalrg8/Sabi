import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/features/send/data/verified_payee_store.dart';
import 'package:sabi_wallet/features/wallet/domain/activity_search.dart';
import 'package:sabi_wallet/services/breez_spark_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

PaymentRecord _payment({
  String id = 'pay-1',
  String? bolt11,
  String? txid,
  bool incoming = false,
}) => PaymentRecord(
  id: id,
  amountSats: 2500,
  paymentTime: 0,
  bolt11: bolt11,
  txid: txid,
  isIncoming: incoming,
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('VerifiedPayeeStore', () {
    final payee = VerifiedPayee(
      name: 'Acme Coffee',
      logoUrl: 'https://guardrail.branta.pro/logo.png',
      verifiedAt: DateTime(2026, 12, 14),
    );

    test('saves name and logo and finds them by id, invoice or txid', () async {
      final store = VerifiedPayeeStore();
      await store.save(payee, paymentId: 'pay-1', bolt11: 'LNBC1ABC');
      await store.save(payee, txid: 'deadbeef');
      final all = await store.load();

      final byId = VerifiedPayeeStore.lookup(all, _payment());
      expect(byId?.name, 'Acme Coffee');
      expect(byId?.logoUrl, 'https://guardrail.branta.pro/logo.png');
      expect(
        VerifiedPayeeStore.lookup(all, _payment(id: 'x', bolt11: 'lnbc1abc'))
            ?.name,
        'Acme Coffee',
      );
      expect(
        VerifiedPayeeStore.lookup(all, _payment(id: 'x', txid: 'DEADBEEF'))
            ?.name,
        'Acme Coffee',
      );
      expect(VerifiedPayeeStore.lookup(all, _payment(id: 'other')), isNull);
    });

    test('received payments never show a payee', () async {
      final store = VerifiedPayeeStore();
      await store.save(payee, paymentId: 'pay-1');
      final all = await store.load();
      expect(VerifiedPayeeStore.lookup(all, _payment(incoming: true)), isNull);
    });

    test('nothing is saved without an identifier', () async {
      final store = VerifiedPayeeStore();
      await store.save(payee);
      expect(await store.load(), isEmpty);
    });
  });

  group('activityMatchesQuery', () {
    test('finds a payment by its verified payee name, offline', () {
      expect(
        activityMatchesQuery(
          query: 'acme',
          title: 'Acme Coffee',
          amountSats: 2500,
          payeeName: 'Acme Coffee',
        ),
        isTrue,
      );
      expect(
        activityMatchesQuery(
          query: 'acme',
          title: 'Sent',
          amountSats: 2500,
          payeeName: 'Acme Coffee',
        ),
        isTrue,
      );
    });

    test('matches the note and the amount, and an empty query', () {
      expect(
        activityMatchesQuery(
          query: 'rent',
          title: 'Sent',
          amountSats: 1,
          description: 'December rent',
        ),
        isTrue,
      );
      expect(
        activityMatchesQuery(query: '2,500', title: 'Sent', amountSats: 2500),
        isTrue,
      );
      expect(
        activityMatchesQuery(query: '  ', title: 'Sent', amountSats: 1),
        isTrue,
      );
      expect(
        activityMatchesQuery(query: 'pizza', title: 'Sent', amountSats: 1),
        isFalse,
      );
    });
  });
}
