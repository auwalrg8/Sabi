import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/features/shorguard/domain/exposure_request.dart';

import 'shorguard_vectors.dart';

Map<String, dynamic> _json(ExposureRequest r) =>
    jsonDecode(r.toJson()) as Map<String, dynamic>;

Matcher _refused(ExposureInputProblem problem) => throwsA(
  isA<ExposureInputException>().having((e) => e.problem, 'problem', problem),
);

void main() {
  group('ExposureRequest.parse', () {
    test('single mainnet address', () {
      final r = ExposureRequest.parse('  $genesisP2pkh  ');
      expect(_json(r), {
        'network': 'bitcoin',
        'addresses': [genesisP2pkh],
      });
    });

    test('several addresses split on spaces, commas and new lines', () {
      final r = ExposureRequest.parse(
        '$genesisP2pkh, $segwitV0\n$taproot ; $p2sh',
      );
      expect(r.addresses, [genesisP2pkh, segwitV0, taproot, p2sh]);
      expect(r.network, ExposureNetwork.bitcoin);
    });

    test('bitcoin: URI from a QR code becomes the bare address', () {
      final r = ExposureRequest.parse('bitcoin:$segwitV0?amount=0.001&label=x');
      expect(r.addresses, [segwitV0]);
    });

    test('uppercase bech32 (QR alphanumeric mode) is accepted', () {
      final r = ExposureRequest.parse(segwitV0.toUpperCase());
      expect(r.addresses, [segwitV0.toUpperCase()]);
    });

    test('testnet and regtest addresses set the network', () {
      expect(
        ExposureRequest.parse(testnetSegwit).network,
        ExposureNetwork.testnet,
      );
      expect(_json(ExposureRequest.parse(testnetSegwit))['network'], 'testnet');
      expect(
        ExposureRequest.parse(
          'bcrt1qw508d6qejxtdg4y5r3zarvary0c5xw7kygt080',
        ).network,
        ExposureNetwork.regtest,
      );
    });

    test('bare xpub and descriptors go to descriptors', () {
      final r = ExposureRequest.parse('$xpub\nwpkh($xpub/0/*)#abcd1234');
      expect(r.descriptors, [xpub, 'wpkh($xpub/0/*)#abcd1234']);
      expect(r.addresses, isEmpty);
      expect(_json(r).containsKey('addresses'), isFalse);
    });

    test('tpub sets testnet', () {
      final tpub = 't${xpub.substring(1)}';
      expect(ExposureRequest.parse(tpub).network, ExposureNetwork.testnet);
    });

    test('raw transaction hex goes to raw_txs, lowercased', () {
      final r = ExposureRequest.parse(genesisTx.toUpperCase());
      expect(_json(r), {
        'network': 'bitcoin',
        'raw_txs': [genesisTx],
      });
    });

    test('mixed input', () {
      final r = ExposureRequest.parse('$genesisP2pkh $xpub $genesisTx');
      expect(r.addresses, [genesisP2pkh]);
      expect(r.descriptors, [xpub]);
      expect(r.rawTxs, [genesisTx]);
    });

    test('empty input is refused', () {
      expect(() => ExposureRequest.parse(''), _refused(ExposureInputProblem.empty));
      expect(
        () => ExposureRequest.parse('  \n , '),
        _refused(ExposureInputProblem.empty),
      );
    });

    test('garbage is refused', () {
      expect(
        () => ExposureRequest.parse('hello'),
        _refused(ExposureInputProblem.unrecognized),
      );
      expect(
        () => ExposureRequest.parse('$genesisP2pkh lnbc1somethinglightning'),
        _refused(ExposureInputProblem.unrecognized),
      );
      // A txid is not something Shorguard can classify offline.
      expect(
        () => ExposureRequest.parse('a' * 64),
        _refused(ExposureInputProblem.unrecognized),
      );
    });

    test('mixed networks are refused', () {
      expect(
        () => ExposureRequest.parse('$genesisP2pkh $testnetSegwit'),
        _refused(ExposureInputProblem.mixedNetworks),
      );
    });

    test('too many items are refused', () {
      final many = List.filled(ExposureRequest.maxItems + 1, segwitV0).join(' ');
      expect(
        () => ExposureRequest.parse(many),
        _refused(ExposureInputProblem.tooMany),
      );
    });
  });

  group('secrets never reach Shorguard', () {
    for (final (name, secret) in [
      ('xprv', xprv),
      ('xprv inside a descriptor', 'wpkh($xprv/0/*)'),
      ('tprv', 't${xprv.substring(1)}'),
      ('WIF uncompressed', wifUncompressed),
      ('WIF compressed', wifCompressed),
      ('WIF inside a descriptor', 'wpkh($wifCompressed)'),
      ('12-word recovery phrase', mnemonic12),
      ('recovery phrase with commas', mnemonic12.replaceAll(' ', ', ')),
      ('nsec', 'nsec1vl029mgpspedva04g90vltkh6fvh240zqtv9k0t9af8935ke9laqsnlfe5'),
      ('secret mixed with an address', '$genesisP2pkh $wifCompressed'),
    ]) {
      test('refuses $name', () {
        expect(ExposureRequest.looksSecret(secret), isTrue);
        expect(
          () => ExposureRequest.parse(secret),
          _refused(ExposureInputProblem.secret),
        );
      });
    }

    test('public data is not mistaken for a secret', () {
      for (final public in [
        genesisP2pkh,
        segwitV0,
        taproot,
        p2sh,
        testnetSegwit,
        xpub,
        'wpkh($xpub/0/*)',
        genesisTx,
        // Long random hex and taproot addresses must not look like WIF.
        'c${'9' * 51}',
        // Fewer than 12 words is not a phrase.
        'abandon abandon abandon abandon abandon abandon abandon abandon',
      ]) {
        expect(ExposureRequest.looksSecret(public), isFalse, reason: public);
      }
    });

    test('refusal message never repeats the input', () {
      try {
        ExposureRequest.parse(mnemonic12);
        fail('should throw');
      } on ExposureInputException catch (e) {
        expect(e.message, isNot(contains('abandon')));
        expect(e.toString(), isNot(contains('abandon')));
      }
    });
  });
}
