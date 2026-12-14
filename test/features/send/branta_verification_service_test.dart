import 'dart:async';

import 'package:branta/branta.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/features/send/services/branta_verification_service.dart';

const _invoice = 'lnbc150n1pjexampleqqqsyqcyq5rqwzqfqypqdq5xysxxatsyp3k7enxv4js';
const _address = 'bc1qar0srrr7xfkvy5l643lydnw9re59gtzzwf5mdq';
const _verifyUrl = 'https://guardrail.branta.pro/v2/verify/abc';

Destination _matched(String value, DestinationType type) =>
    Destination(value: value, type: type, isEncrypted: false);

VerifyResult _match({
  String? platform = 'Acme Coffee',
  String? logo = 'https://guardrail.branta.pro/logo-dark.png',
  String? logoLight = 'https://guardrail.branta.pro/logo-light.png',
  Platform? parent,
  Platform? brand,
  List<Destination>? matched,
}) => VerifyResult(
  status: VerifyStatus.match,
  payments: [
    Payment(
      destinations: const [],
      platform: platform,
      platformLogoUrl: logo,
      platformLogoLightUrl: logoLight,
      parentPlatform: parent,
      brand: brand,
    ),
  ],
  matchedDestinations:
      matched ?? [_matched(_invoice, DestinationType.bolt11)],
  verifyUrl: _verifyUrl,
);

/// Fake [PayeeVerifier] for the service rules.
class _FakeVerifier implements PayeeVerifier {
  _FakeVerifier(this._answer);

  final Future<PayeeVerification> Function(String input) _answer;
  int calls = 0;

  @override
  Future<PayeeVerification> verify(String input) {
    calls++;
    return _answer(input);
  }
}

void main() {
  group('mapVerifyResult', () {
    test('match: name, logos, verify URL and matched destinations', () {
      final v = mapVerifyResult(_match());
      expect(v.status, PayeeStatus.match);
      expect(v.name, 'Acme Coffee');
      expect(v.logoUrl, 'https://guardrail.branta.pro/logo-dark.png');
      expect(v.logoLightUrl, 'https://guardrail.branta.pro/logo-light.png');
      expect(v.verifyUrl, _verifyUrl);
      expect(v.parentName, isNull);
      expect(v.matched.single.type, 'bolt11');
      expect(v.matched.single.value, _invoice);
    });

    test('logoFor picks the theme variant and falls back to the other', () {
      final both = mapVerifyResult(_match());
      expect(
        both.logoFor(Brightness.dark),
        'https://guardrail.branta.pro/logo-dark.png',
      );
      expect(
        both.logoFor(Brightness.light),
        'https://guardrail.branta.pro/logo-light.png',
      );
      final darkOnly = mapVerifyResult(_match(logoLight: ''));
      expect(
        darkOnly.logoFor(Brightness.light),
        'https://guardrail.branta.pro/logo-dark.png',
      );
      final none = mapVerifyResult(_match(logo: null, logoLight: null));
      expect(none.logoFor(Brightness.dark), isNull);
    });

    test('shared-key brand: brand is the card, parent is only a badge', () {
      final v = mapVerifyResult(
        _match(
          platform: 'Mama Put Kitchen',
          logo: '',
          logoLight: null,
          parent: const Platform(
            name: 'PayHub',
            logoUrl: 'https://guardrail.branta.pro/payhub.png',
          ),
        ),
      );
      expect(v.name, 'Mama Put Kitchen');
      expect(v.parentName, 'PayHub');
      // Empty brand logo: placeholder, never the parent's logo.
      expect(v.logoUrl, isNull);
      expect(v.logoLightUrl, isNull);
      expect(v.logoFor(Brightness.dark), isNull);
    });

    test('falls back to the payment brand when platform is empty', () {
      final v = mapVerifyResult(
        _match(
          platform: null,
          logo: null,
          logoLight: null,
          brand: const Platform(
            name: 'Corner Shop',
            logoUrl: 'https://guardrail.branta.pro/corner.png',
          ),
        ),
      );
      expect(v.name, 'Corner Shop');
      expect(v.logoUrl, 'https://guardrail.branta.pro/corner.png');
    });

    test('parent with the same name as the payee is not a badge', () {
      final v = mapVerifyResult(
        _match(parent: const Platform(name: 'Acme Coffee')),
      );
      expect(v.parentName, isNull);
    });

    test('unknown shows nothing', () {
      final v = mapVerifyResult(
        const VerifyResult(status: VerifyStatus.unknown, verifyUrl: _verifyUrl),
      );
      expect(v.status, PayeeStatus.unknown);
      expect(v.name, isNull);
      expect(v.matched, isEmpty);
    });

    test('tampered carries no card', () {
      final v = mapVerifyResult(
        const VerifyResult(
          status: VerifyStatus.tampered,
          verifyUrl: _verifyUrl,
        ),
      );
      expect(v.status, PayeeStatus.tampered);
      expect(v.name, isNull);
      expect(v.matched, isEmpty);
    });

    test('incomplete maps to incomplete', () {
      final v = mapVerifyResult(
        const VerifyResult(
          status: VerifyStatus.incomplete,
          verifyUrl: _verifyUrl,
        ),
      );
      expect(v.status, PayeeStatus.incomplete);
    });

    test('a match with nothing payable bound shows nothing', () {
      expect(
        mapVerifyResult(_match(matched: const [])).status,
        PayeeStatus.unknown,
      );
    });
  });

  group('BrantaPayeeVerifier', () {
    test('maps what the SDK lookup returns', () async {
      String? seen;
      final verifier = BrantaPayeeVerifier(
        lookup: (input) async {
          seen = input;
          return _match();
        },
      );
      final v = await verifier.verify('lightning:$_invoice');
      expect(seen, 'lightning:$_invoice');
      expect(v.status, PayeeStatus.match);
      expect(v.name, 'Acme Coffee');
    });

    test('uses staging in debug builds and production otherwise', () {
      // Tests run in debug mode without BRANTA_ENV.
      expect(BrantaPayeeVerifier.environment, BrantaEnvironment.staging);
      expect(
        BrantaPayeeVerifier.environmentFor('', debug: true),
        BrantaEnvironment.staging,
      );
      expect(
        BrantaPayeeVerifier.environmentFor('', debug: false),
        BrantaEnvironment.production,
      );
    });

    test('BRANTA_ENV overrides the default in any build', () {
      expect(
        BrantaPayeeVerifier.environmentFor('production', debug: true),
        BrantaEnvironment.production,
      );
      expect(
        BrantaPayeeVerifier.environmentFor('Staging', debug: false),
        BrantaEnvironment.staging,
      );
      // Unknown values (including localhost) fall back to the default.
      expect(
        BrantaPayeeVerifier.environmentFor('localhost', debug: false),
        BrantaEnvironment.production,
      );
    });
  });

  group('BrantaVerificationService', () {
    const matchResult = PayeeVerification(
      status: PayeeStatus.match,
      name: 'Acme Coffee',
      matched: [PayeeDestination(type: 'bolt11', value: _invoice)],
    );

    test('match passes through', () async {
      final service = BrantaVerificationService(
        _FakeVerifier((_) async => matchResult),
      );
      expect((await service.verify(_invoice)).status, PayeeStatus.match);
    });

    test('unknown, tampered and incomplete pass through', () async {
      for (final status in [
        PayeeStatus.unknown,
        PayeeStatus.tampered,
        PayeeStatus.incomplete,
      ]) {
        final service = BrantaVerificationService(
          _FakeVerifier((_) async => PayeeVerification(status: status)),
        );
        expect((await service.verify(_invoice)).status, status);
      }
    });

    test('a timeout becomes unknown', () async {
      final never = Completer<PayeeVerification>();
      final service = BrantaVerificationService(
        _FakeVerifier((_) => never.future),
        timeout: const Duration(milliseconds: 20),
      );
      final v = await service.verify(_invoice);
      expect(v.status, PayeeStatus.unknown);
      expect(v.name, isNull);
    });

    test('the default timeout is 3 seconds', () {
      final service = BrantaVerificationService(
        _FakeVerifier((_) async => matchResult),
      );
      expect(service.timeout, const Duration(seconds: 3));
      expect(service.cacheFor, const Duration(minutes: 5));
    });

    test('an exception becomes unknown', () async {
      final service = BrantaVerificationService(
        _FakeVerifier((_) async => throw const BrantaPaymentException('x')),
      );
      expect((await service.verify(_invoice)).status, PayeeStatus.unknown);
    });

    test('caches by exact input for 5 minutes', () async {
      var now = DateTime(2026, 12, 14, 12);
      final fake = _FakeVerifier((_) async => matchResult);
      final service = BrantaVerificationService(fake, clock: () => now);

      await service.verify(_invoice);
      await service.verify(_invoice);
      expect(fake.calls, 1);

      // A different input (even case) is a different lookup.
      await service.verify(_invoice.toUpperCase());
      expect(fake.calls, 2);

      now = now.add(const Duration(minutes: 4, seconds: 59));
      await service.verify(_invoice);
      expect(fake.calls, 2);

      now = now.add(const Duration(seconds: 2));
      await service.verify(_invoice);
      expect(fake.calls, 3);
    });

    test('incomplete, errors and timeouts are not cached', () async {
      final incomplete = _FakeVerifier(
        (_) async => const PayeeVerification(status: PayeeStatus.incomplete),
      );
      final s1 = BrantaVerificationService(incomplete);
      await s1.verify(_invoice);
      await s1.verify(_invoice);
      expect(incomplete.calls, 2);

      final failing = _FakeVerifier((_) async => throw StateError('boom'));
      final s2 = BrantaVerificationService(failing);
      await s2.verify(_invoice);
      await s2.verify(_invoice);
      expect(failing.calls, 2);
    });
  });

  group('checkPayeeBinding', () {
    final match = mapVerifyResult(
      _match(
        matched: [
          _matched(_invoice, DestinationType.bolt11),
          _matched(_address, DestinationType.bitcoinAddress),
        ],
      ),
    );

    test('bound when paying the matched invoice', () {
      expect(
        checkPayeeBinding(
          verification: match,
          verifiedIdentifier: _invoice,
          paidIdentifier: _invoice,
          paidType: PayeeDestinationType.bolt11,
        ),
        PayeeBinding.bound,
      );
    });

    test('bolt11 and bech32 compare without case', () {
      expect(
        checkPayeeBinding(
          verification: match,
          verifiedIdentifier: _invoice,
          paidIdentifier: _invoice.toUpperCase(),
          paidType: PayeeDestinationType.bolt11,
        ),
        PayeeBinding.bound,
      );
      expect(
        checkPayeeBinding(
          verification: match,
          verifiedIdentifier: _address,
          paidIdentifier: _address.toUpperCase(),
          paidType: PayeeDestinationType.bitcoinAddress,
        ),
        PayeeBinding.bound,
      );
    });

    test('base58 addresses must match exactly', () {
      const legacy = '1BoatSLRHtKNngkdXEeobR76b53LETtpyT';
      final v = mapVerifyResult(
        _match(matched: [_matched(legacy, DestinationType.bitcoinAddress)]),
      );
      expect(
        checkPayeeBinding(
          verification: v,
          verifiedIdentifier: legacy.toLowerCase(),
          paidIdentifier: legacy.toLowerCase(),
          paidType: PayeeDestinationType.bitcoinAddress,
        ),
        PayeeBinding.mismatch,
      );
    });

    test('stale when the destination changed after the lookup', () {
      expect(
        checkPayeeBinding(
          verification: match,
          verifiedIdentifier: _invoice,
          paidIdentifier: 'lnbc1differentinvoice',
          paidType: PayeeDestinationType.bolt11,
        ),
        PayeeBinding.stale,
      );
      expect(
        checkPayeeBinding(
          verification: match,
          verifiedIdentifier: null,
          paidIdentifier: _invoice,
          paidType: PayeeDestinationType.bolt11,
        ),
        PayeeBinding.stale,
      );
    });

    test('mismatch when the paid value is not what Branta matched', () {
      final onlyInvoice = mapVerifyResult(_match());
      const swapped = 'lnbc1swappedinvoice';
      expect(
        checkPayeeBinding(
          verification: onlyInvoice,
          verifiedIdentifier: swapped,
          paidIdentifier: swapped,
          paidType: PayeeDestinationType.bolt11,
        ),
        PayeeBinding.mismatch,
      );
    });

    test('mismatch when paying a type Branta did not match', () {
      final onlyInvoice = mapVerifyResult(_match());
      expect(
        checkPayeeBinding(
          verification: onlyInvoice,
          verifiedIdentifier: _address,
          paidIdentifier: _address,
          paidType: PayeeDestinationType.bitcoinAddress,
        ),
        PayeeBinding.mismatch,
      );
    });

    test('not applicable without a match', () {
      for (final v in [
        null,
        const PayeeVerification.unknown(),
        const PayeeVerification(status: PayeeStatus.tampered),
        const PayeeVerification(status: PayeeStatus.incomplete),
      ]) {
        expect(
          checkPayeeBinding(
            verification: v,
            verifiedIdentifier: _invoice,
            paidIdentifier: _invoice,
            paidType: PayeeDestinationType.bolt11,
          ),
          PayeeBinding.notApplicable,
        );
      }
    });

    test('asTampered drops the card', () {
      final t = match.asTampered();
      expect(t.status, PayeeStatus.tampered);
      expect(t.name, isNull);
      expect(t.matched, isEmpty);
    });
  });

  group('payeeTypeFor', () {
    test('maps on-chain and bolt11; Lightning addresses are not checked', () {
      expect(
        payeeTypeFor(isBitcoinAddress: true, value: _address),
        'bitcoin_address',
      );
      expect(payeeTypeFor(isBitcoinAddress: false, value: _invoice), 'bolt11');
      expect(
        payeeTypeFor(isBitcoinAddress: false, value: 'amina@sabi.ng'),
        isNull,
      );
    });
  });
}
