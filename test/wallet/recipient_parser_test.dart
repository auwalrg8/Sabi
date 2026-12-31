import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/features/wallet/domain/recipient_parser.dart';

/// Synthetic invoices are enough for amount parsing: only the human-readable
/// part and the bech32 separator matter here. The data blob never contains
/// `1`, so `filler` never adds a second separator.
const String _filler = 'qqqqqqqqqq';

void main() {
  group('parseRecipient: kinds', () {
    test('mainnet Lightning invoice', () {
      final r = parseRecipient('lnbc2500u1$_filler');
      expect(r.kind, ParsedRecipientKind.lightningInvoice);
      expect(r.value, 'lnbc2500u1$_filler');
      expect(r.amountSats, 250000);
      expect(r.isBitcoinAddress, isFalse);
    });

    test('testnet Lightning invoice', () {
      final r = parseRecipient('lntb100u1$_filler');
      expect(r.kind, ParsedRecipientKind.lightningInvoice);
      expect(r.amountSats, 10000);
    });

    test('regtest Lightning invoice (lnbcrt)', () {
      final r = parseRecipient('lnbcrt100u1$_filler');
      expect(r.kind, ParsedRecipientKind.lightningInvoice);
      expect(r.amountSats, 10000);
    });

    test('Lightning address', () {
      final r = parseRecipient('user@example.com');
      expect(r.kind, ParsedRecipientKind.lightningAddress);
      expect(r.value, 'user@example.com');
      expect(r.amountSats, isNull);
    });

    test('npubx.cash address is a Lightning address, not an npub', () {
      const a =
          'npub1z8hql8rq7kdzk4v6jl4wx8tja4qexdvh00t03xguz2qltfgxh0qshyavtd'
          '@npubx.cash';
      final r = parseRecipient(a);
      expect(r.kind, ParsedRecipientKind.lightningAddress);
      expect(r.value, a);
    });

    test('npub is not mistaken for an on-chain address', () {
      final r = parseRecipient('npub1qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq');
      expect(r.kind, ParsedRecipientKind.npub);
      expect(r.isBitcoinAddress, isFalse);
    });

    test('Sabi @username', () {
      final r = parseRecipient('@alice');
      expect(r.kind, ParsedRecipientKind.sabiName);
      expect(r.value, '@alice');
    });

    test('phone number with country code', () {
      final r = parseRecipient('+2348012345678');
      expect(r.kind, ParsedRecipientKind.phone);
    });

    test('local phone number', () {
      final r = parseRecipient('08012345678');
      expect(r.kind, ParsedRecipientKind.phone);
    });

    test('bitcoin bech32 address', () {
      const address = 'bc1qar0srrr7xfkvy5l643lydnw9re59gtzzwf5mdq';
      final r = parseRecipient(address);
      expect(r.kind, ParsedRecipientKind.bitcoinAddress);
      expect(r.value, address);
      expect(r.isBitcoinAddress, isTrue);
    });

    test('bitcoin base58 address', () {
      final r = parseRecipient('1BoatSLRHtKNngkdXEeobR76b53LETtpyT');
      expect(r.kind, ParsedRecipientKind.bitcoinAddress);
    });

    test('bitcoin p2sh address', () {
      final r = parseRecipient('3J98t1WpEZ73CNmQviecrnyiWrnqRhWNLy');
      expect(r.kind, ParsedRecipientKind.bitcoinAddress);
    });

    test('junk input is unknown', () {
      final r = parseRecipient('hello world');
      expect(r.kind, ParsedRecipientKind.unknown);
      expect(r.value, 'hello world');
    });

    test('empty input is unknown', () {
      final r = parseRecipient('');
      expect(r.kind, ParsedRecipientKind.unknown);
      expect(r.value, '');
    });

    test('whitespace-only input is unknown', () {
      final r = parseRecipient('   \n\t ');
      expect(r.kind, ParsedRecipientKind.unknown);
      expect(r.value, '');
    });
  });

  group('parseRecipient: normalisation', () {
    test('strips a lowercase lightning: prefix', () {
      final r = parseRecipient('lightning:lnbc2500u1$_filler');
      expect(r.kind, ParsedRecipientKind.lightningInvoice);
      expect(r.value, 'lnbc2500u1$_filler');
      expect(r.amountSats, 250000);
    });

    test('strips an uppercase LIGHTNING: prefix', () {
      final r = parseRecipient('LIGHTNING:LNBC2500U1QQQQQQQQQQ');
      expect(r.kind, ParsedRecipientKind.lightningInvoice);
      expect(r.value, 'LNBC2500U1QQQQQQQQQQ');
      expect(r.amountSats, 250000);
    });

    test('strips a mixed-case Lightning: prefix', () {
      final r = parseRecipient('Lightning:lnbc2500u1$_filler');
      expect(r.kind, ParsedRecipientKind.lightningInvoice);
      expect(r.amountSats, 250000);
    });

    test('trims surrounding whitespace', () {
      final r = parseRecipient('  lnbc2500u1$_filler  ');
      expect(r.kind, ParsedRecipientKind.lightningInvoice);
      expect(r.value, 'lnbc2500u1$_filler');
      expect(r.amountSats, 250000);
    });

    test('trims newlines and tabs', () {
      final r = parseRecipient('\n\tlnbc2500u1$_filler\n');
      expect(r.kind, ParsedRecipientKind.lightningInvoice);
      expect(r.amountSats, 250000);
    });
  });

  group('parseRecipient: BOLT11 amounts', () {
    test('amountless invoice has no amount', () {
      final r = parseRecipient('lnbc1$_filler');
      expect(r.kind, ParsedRecipientKind.lightningInvoice);
      expect(r.amountSats, isNull);
    });

    test('whole-bitcoin amount (1 BTC)', () {
      final r = parseRecipient('lnbc11$_filler');
      expect(r.amountSats, 100000000);
    });

    test('whole-bitcoin amount (5 BTC)', () {
      final r = parseRecipient('lnbc51$_filler');
      expect(r.amountSats, 500000000);
    });

    test('milli-bitcoin (m) amount', () {
      final r = parseRecipient('lnbc1m1$_filler');
      expect(r.amountSats, 100000);
    });

    test('micro-bitcoin (u) amount', () {
      final r = parseRecipient('lnbc2500u1$_filler');
      expect(r.amountSats, 250000);
    });

    test('nano-bitcoin (n) amount', () {
      final r = parseRecipient('lnbc10n1$_filler');
      expect(r.amountSats, 1);
    });

    test('pico-bitcoin (p) below one satoshi is null', () {
      final r = parseRecipient('lnbc100p1$_filler');
      expect(r.amountSats, isNull);
    });

    test('uppercase invoice still reports its amount', () {
      final r = parseRecipient('LNBC2500U1QQQQQQQQQQ');
      expect(r.kind, ParsedRecipientKind.lightningInvoice);
      expect(r.value, 'LNBC2500U1QQQQQQQQQQ');
      expect(r.amountSats, 250000);
    });

    test('malformed invoice has no amount', () {
      expect(parseRecipient('lnbc').amountSats, isNull);
      expect(parseRecipient('not-an-invoice').amountSats, isNull);
    });
  });

  group('parseRecipient: BIP21', () {
    test('uses the lightning= invoice', () {
      final r = parseRecipient(
        'bitcoin:bc1qar0srrr7xfkvy5l643lydnw9re59gtzzwf5mdq'
        '?lightning=lnbc2500u1$_filler',
      );
      expect(r.kind, ParsedRecipientKind.lightningInvoice);
      expect(r.value, 'lnbc2500u1$_filler');
      expect(r.amountSats, 250000);
    });

    test('uses an uppercase lightning= invoice', () {
      final r = parseRecipient(
        'bitcoin:bc1qar0srrr7xfkvy5l643lydnw9re59gtzzwf5mdq'
        '?lightning=LNBC2500U1QQQQQQQQQQ',
      );
      expect(r.kind, ParsedRecipientKind.lightningInvoice);
      expect(r.amountSats, 250000);
    });

    test('is case-insensitive for the query key', () {
      final r = parseRecipient(
        'bitcoin:bc1qar0srrr7xfkvy5l643lydnw9re59gtzzwf5mdq'
        '?LIGHTNING=lnbc2500u1$_filler',
      );
      expect(r.kind, ParsedRecipientKind.lightningInvoice);
      expect(r.amountSats, 250000);
    });

    test('without lightning= it is an on-chain address', () {
      const address = 'bc1qar0srrr7xfkvy5l643lydnw9re59gtzzwf5mdq';
      final r = parseRecipient('bitcoin:$address?amount=0.001');
      expect(r.kind, ParsedRecipientKind.bitcoinAddress);
      expect(r.value, address);
    });

    test('empty lightning= falls back to the address', () {
      const address = 'bc1qar0srrr7xfkvy5l643lydnw9re59gtzzwf5mdq';
      final r = parseRecipient('bitcoin:$address?lightning=');
      expect(r.kind, ParsedRecipientKind.bitcoinAddress);
      expect(r.value, address);
    });
  });

  group('parseRecipient: BIP21 safety', () {
    const address = 'bc1qar0srrr7xfkvy5l643lydnw9re59gtzzwf5mdq';

    test('malformed percent-encoding does not throw', () {
      // Valid percent-escapes that decode to invalid UTF-8 used to make
      // Uri.queryParameters throw and crash the Send screen.
      final r = parseRecipient('bitcoin:$address?lightning=%FFF');
      expect(r.kind, ParsedRecipientKind.unknown);
    });

    test('other malformed encodings fall back to unknown', () {
      for (final q in ['%C3', '%80', '%ED%A0%80', '%E2%82']) {
        expect(
          parseRecipient('bitcoin:$address?lightning=$q').kind,
          ParsedRecipientKind.unknown,
          reason: 'query lightning=$q',
        );
      }
    });

    test('unsupported required (req-) parameter aborts the URI', () {
      final r = parseRecipient('bitcoin:$address?req-foo=bar');
      expect(r.kind, ParsedRecipientKind.unknown);
    });

    test('required parameter aborts even when lightning= is present', () {
      final r = parseRecipient(
        'bitcoin:$address?req-unknown=1&lightning=lnbc2500u1$_filler',
      );
      expect(r.kind, ParsedRecipientKind.unknown);
    });

    test('req- is detected case-insensitively', () {
      expect(
        parseRecipient('bitcoin:$address?REQ-foo=bar').kind,
        ParsedRecipientKind.unknown,
      );
    });
  });

  group('parseRecipient: empty wrappers', () {
    test('bare lightning: is unknown', () {
      final r = parseRecipient('lightning:');
      expect(r.kind, ParsedRecipientKind.unknown);
      expect(r.value, '');
    });

    test('bare bitcoin: is unknown', () {
      expect(parseRecipient('bitcoin:').kind, ParsedRecipientKind.unknown);
    });

    test('bitcoin: with empty lightning= is unknown', () {
      expect(
        parseRecipient('bitcoin:?lightning=').kind,
        ParsedRecipientKind.unknown,
      );
    });
  });

  group('parseBolt11AmountSats', () {
    test('amountless invoice', () {
      expect(parseBolt11AmountSats('lnbc1$_filler'), isNull);
    });

    test('all multipliers', () {
      expect(parseBolt11AmountSats('lnbc1m1$_filler'), 100000);
      expect(parseBolt11AmountSats('lnbc2500u1$_filler'), 250000);
      expect(parseBolt11AmountSats('lnbc10n1$_filler'), 1);
      expect(parseBolt11AmountSats('lnbc100p1$_filler'), isNull);
    });

    test('accepts a lightning: prefix', () {
      expect(parseBolt11AmountSats('LIGHTNING:LNBC2500U1QQQQQQQQQQ'), 250000);
    });

    test('fractional nano amounts round to the nearest satoshi', () {
      // 15n = 1.5 sats -> 2, 5n = 0.5 sat -> 1, 4n = 0.4 sat -> null.
      // This matches the original double-based `.round()` behaviour.
      expect(parseBolt11AmountSats('lnbc15n1$_filler'), 2);
      expect(parseBolt11AmountSats('lnbc5n1$_filler'), 1);
      expect(parseBolt11AmountSats('lnbc4n1$_filler'), isNull);
    });

    test('positive pico conversions', () {
      expect(parseBolt11AmountSats('lnbc10000p1$_filler'), 1);
      expect(parseBolt11AmountSats('lnbc20000p1$_filler'), 2);
      expect(parseBolt11AmountSats('lnbc9999p1$_filler'), 1);
      expect(parseBolt11AmountSats('lnbc4999p1$_filler'), isNull);
    });

    test('zero amount is rejected', () {
      expect(parseBolt11AmountSats('lnbc01$_filler'), isNull);
    });

    test('impossible oversized amount is rejected', () {
      // 9,999,999,999 BTC exceeds the 21,000,000 BTC supply.
      expect(parseBolt11AmountSats('lnbc99999999991$_filler'), isNull);
      // Digits beyond int64 do not parse.
      expect(
        parseBolt11AmountSats('lnbc99999999999999999999991$_filler'),
        isNull,
      );
    });

    test('overflowing amount is rejected before multiplication', () {
      // amount * 1e8 would wrap to 256 sats in signed 64-bit arithmetic;
      // the amount is bounds-checked before the multiply, so this is null.
      expect(parseBolt11AmountSats('lnbc289999418908380491$_filler'), isNull);
    });

    test('pico amount near int64 max does not overflow while rounding', () {
      // 9,223,372,036,854,775,807 pBTC = 922,337,203,685,477.5807 sats,
      // which rounds to 922,337,203,685,478. The rounding offset must not
      // overflow (adding 5,000 to the raw amount would wrap negative).
      expect(
        parseBolt11AmountSats('lnbc9223372036854775807p1$_filler'),
        922337203685478,
      );
    });

    test('amount exactly at the supply limit is accepted', () {
      // 21,000,000 BTC = 2,100,000,000,000,000 sats.
      expect(parseBolt11AmountSats('lnbc210000001$_filler'), 2100000000000000);
    });

    test('amount just over the supply limit is rejected', () {
      // 21,000,001 BTC is one above the cap.
      expect(parseBolt11AmountSats('lnbc210000011$_filler'), isNull);
    });

    test('rejects empty and non-invoice input', () {
      expect(parseBolt11AmountSats(''), isNull);
      expect(parseBolt11AmountSats('garbage'), isNull);
      expect(parseBolt11AmountSats('user@example.com'), isNull);
    });
  });
}
