import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/features/cashu/domain/ecash_mint_info.dart';

import 'ecash_test_fakes.dart';

const _url = 'https://mint.example.com';

void main() {
  group('EcashMintInfo.parse', () {
    test('reads name, description, version, units and NUTs', () {
      final info = EcashMintInfo.parse(_url, satMintInfo());
      expect(info.name, 'Example mint');
      expect(info.description, 'A mint for tests.');
      expect(info.version, 'Nutshell/0.16.0');
      expect(info.units, {'sat'});
      expect(info.nuts.map((n) => n.number), [4, 5, 7, 9, 12]);
      expect(info.nuts.map((n) => n.label), [
        'NUT-04 Mint',
        'NUT-05 Melt',
        'NUT-07 Token state',
        'NUT-09 Restore',
        'NUT-12 DLEQ proofs',
      ]);
      expect(info.bolt11SatMint, isTrue);
      expect(info.bolt11SatMelt, isTrue);
      expect(info.supportsRestore, isTrue);
      expect(info.isSupported, isTrue);
      expect(info.unsupportedReason, isNull);
    });

    test('mints without sat are refused with a clear message', () {
      final info = EcashMintInfo.parse(_url, satMintInfo(units: ['usd']));
      expect(info.units, {'usd'});
      expect(info.isSupported, isFalse);
      expect(info.unsupportedReason, contains('does not use sats'));
      expect(info.unsupportedReason, contains('usd'));
    });

    test('sat plus other units is fine', () {
      final info = EcashMintInfo.parse(
        _url,
        satMintInfo(units: ['sat', 'usd']),
      );
      expect(info.units, {'sat', 'usd'});
      expect(info.isSupported, isTrue);
    });

    test('needs bolt11 sat minting and melting, not disabled', () {
      Map<String, Object?> body({bool mintOff = false, bool noMelt = false}) {
        final b = satMintInfo();
        final nuts = Map<String, Object?>.from(b['nuts'] as Map);
        if (mintOff) {
          nuts['4'] = {...(nuts['4'] as Map), 'disabled': true};
        }
        if (noMelt) {
          nuts['5'] = {
            'methods': [
              {'method': 'bolt12', 'unit': 'sat'},
            ],
          };
        }
        return {...b, 'nuts': nuts};
      }

      final mintOff = EcashMintInfo.parse(_url, body(mintOff: true));
      expect(mintOff.bolt11SatMint, isFalse);
      expect(mintOff.unsupportedReason, contains('NUT-04'));
      expect(mintOff.supportsNut(4), isFalse);

      final noMelt = EcashMintInfo.parse(_url, body(noMelt: true));
      expect(noMelt.bolt11SatMelt, isFalse);
      expect(noMelt.unsupportedReason, contains('NUT-05'));

      final neither = EcashMintInfo.parse(
        _url,
        body(mintOff: true, noMelt: true),
      );
      expect(neither.unsupportedReason, contains('cannot take or pay'));
    });

    test('no NUT-09 is allowed but flagged', () {
      final info = EcashMintInfo.parse(_url, satMintInfo(restore: false));
      expect(info.isSupported, isTrue);
      expect(info.supportsRestore, isFalse);
    });

    test('answers that are not NUT-06 throw', () {
      for (final body in [
        null,
        'html',
        42,
        <String, Object?>{},
        [1, 2],
      ]) {
        expect(
          () => EcashMintInfo.parse(_url, body),
          throwsA(isA<EcashMintCheckException>()),
          reason: '$body',
        );
      }
    });

    test('cleans and truncates text from the mint', () {
      final long = 'x' * 500;
      final info = EcashMintInfo.parse(_url, {
        ...satMintInfo(),
        'name': '  Evil\u202e mint\n\tname ',
        'description': long,
        'version': null,
      });
      expect(info.name, 'Evil mint name');
      expect(info.description.length, EcashMintInfo.maxDescriptionLength);
      expect(info.description, endsWith('…'));
      expect(info.version, '');
    });

    test('falls back to the host when there is no name', () {
      final info = EcashMintInfo.parse(_url, {...satMintInfo(), 'name': ''});
      expect(info.name, 'mint.example.com');
    });

    test('ignores junk NUT entries', () {
      final info = EcashMintInfo.parse(_url, {
        ...satMintInfo(),
        'nuts': {
          ...(satMintInfo()['nuts'] as Map),
          'abc': {'supported': true},
          '10': {'supported': false},
          '11': 'yes',
          '17': {
            'supported': [
              {'method': 'bolt11', 'unit': 'sat', 'commands': []},
            ],
          },
          '15': {
            'methods': [
              {'method': 'bolt11', 'unit': 'sat'},
            ],
          },
        },
      });
      expect(info.nuts.map((n) => n.number), [4, 5, 7, 9, 12, 15, 17]);
    });
  });
}
