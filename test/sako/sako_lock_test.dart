import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/features/sako/domain/sako_lock.dart';
import 'package:sako/sako.dart';

const key =
    '02aabbccddeeff00112233445566778899aabbccddeeff00112233445566778899';

void main() {
  group('SakoLockPlan (draft section 4)', () {
    test('no request: plain bearer token', () {
      for (final t in [null, '', '   ']) {
        final p = SakoLockPlan.fromRequest(t);
        expect(p.ok, isTrue);
        expect(p.lock, SakoLock.bearer);
        expect(p.receiverKey, isNull);
      }
    });

    test('a P2PK key in the request locks the token to it', () {
      final req =
          const SakoPaymentRequest(
            amount: 21,
            unit: 'sat',
            lockKind: 'P2PK',
            lockData: key,
          ).encode();
      final p = SakoLockPlan.fromRequest(req);
      expect(p.ok, isTrue);
      expect(p.lock, SakoLock.locked);
      expect(p.receiverKey, key);
    });

    test('a request without a lock key: bearer, never an error', () {
      final p = SakoLockPlan.fromRequest(
        const SakoPaymentRequest(amount: 21, unit: 'sat').encode(),
      );
      expect(p.ok, isTrue);
      expect(p.lock, SakoLock.bearer);
      expect(p.request, isNotNull);
    });

    test('a lock Sabi cannot make is refused, not sent unlocked', () {
      for (final r in [
        const SakoPaymentRequest(lockKind: 'HTLC', lockData: 'ab'),
        const SakoPaymentRequest(lockKind: 'P2PK', lockData: 'not-a-key'),
      ]) {
        final p = SakoLockPlan.fromRequest(r.encode());
        expect(p.ok, isFalse);
        expect(p.error, SakoLockPlan.unsupportedLock);
      }
    });

    test('garbage and other units are refused', () {
      expect(SakoLockPlan.fromRequest('hello').error, SakoLockPlan.notARequest);
      expect(
        SakoLockPlan.fromRequest(
          const SakoPaymentRequest(unit: 'usd').encode(),
        ).error,
        SakoLockPlan.wrongUnit,
      );
    });

    test('amount: the request fills an empty amount and must match', () {
      final p = SakoLockPlan.fromRequest(
        const SakoPaymentRequest(amount: 50).encode(),
      );
      expect(p.resolveAmount(0), 50);
      expect(p.amountError(50), isNull);
      expect(p.resolveAmount(60), 60);
      expect(p.amountError(60), contains('50 sats'));
      expect(SakoLockPlan.none.resolveAmount(7), 7);
    });

    test('mints: only a listed mint, trailing slash and case ignored', () {
      final p = SakoLockPlan.fromRequest(
        const SakoPaymentRequest(mints: ['https://Mint.example/']).encode(),
      );
      expect(p.mintError('https://mint.example'), isNull);
      expect(p.mintError('https://other.example'), contains('Mint.example'));
      expect(SakoLockPlan.none.mintError('https://x'), isNull);
    });

    test('the draft sms transport gives the number', () {
      final p = SakoLockPlan.fromRequest(
        const SakoPaymentRequest(
          transports: [PaymentTransport(type: 'sms', target: '+2348030000000')],
        ).encode(),
      );
      expect(p.smsTarget, '+2348030000000');
    });
  });
}
