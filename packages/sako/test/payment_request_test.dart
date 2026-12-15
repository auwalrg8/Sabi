import 'package:sako/sako.dart';
import 'package:test/test.dart';

void main() {
  const key =
      '02c6047f9441ed7d6d3045406e95c07cd85c778e4b8cef3ca7abac09b95c709ee5';

  test('round trip with an sms transport and a P2PK lock key', () {
    final r = SakoPaymentRequest(
      id: 'abc123',
      amount: 21,
      unit: 'sat',
      singleUse: true,
      mints: const ['https://testnut.cashudevkit.org'],
      description: 'test',
      transports: const [
        PaymentTransport(type: 'sms', target: '+2348000000000'),
        PaymentTransport(type: 'nostr', target: 'nprofile1xyz'),
      ],
      lockKind: 'P2PK',
      lockData: key,
    );
    final text = r.encode();
    expect(text, startsWith('creqA'));
    final back = SakoPaymentRequest.tryParse(text)!;
    expect(back.id, 'abc123');
    expect(back.amount, 21);
    expect(back.unit, 'sat');
    expect(back.singleUse, isTrue);
    expect(back.mints, ['https://testnut.cashudevkit.org']);
    expect(back.smsTransport!.target, '+2348000000000');
    expect(back.p2pkPubkey, key);
  });

  test('a request without a lock has no key; odd keys are ignored', () {
    final plain = SakoPaymentRequest(amount: 5, unit: 'sat').encode();
    expect(SakoPaymentRequest.tryParse(plain)!.p2pkPubkey, isNull);
    final odd =
        SakoPaymentRequest(lockKind: 'P2PK', lockData: 'not-a-key').encode();
    expect(SakoPaymentRequest.tryParse(odd)!.p2pkPubkey, isNull);
    final hash = SakoPaymentRequest(lockKind: 'HTLC', lockData: key).encode();
    expect(SakoPaymentRequest.tryParse(hash)!.p2pkPubkey, isNull);
  });

  test('garbage is null, never an exception', () {
    expect(SakoPaymentRequest.tryParse(''), isNull);
    expect(SakoPaymentRequest.tryParse('cashuBxyz'), isNull);
    expect(SakoPaymentRequest.tryParse('creqA!!!'), isNull);
    expect(SakoPaymentRequest.tryParse('creqAAAAA'), isNull);
  });
}
