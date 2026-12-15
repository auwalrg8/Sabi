import 'dart:typed_data';

import 'package:sako/sako.dart';
import 'package:test/test.dart';

CashuDleqView _dleq() =>
    CashuDleqView(e: Uint8List(32), s: Uint8List(32), r: Uint8List(32));

CashuProofView _proof(String secret, int amount, {bool dleq = true}) =>
    CashuProofView(
      keysetId: '00aabbccddeeff00',
      amount: amount,
      secret: secret,
      c: Uint8List(33),
      dleq: dleq ? _dleq() : null,
    );

CashuTokenView _view(List<CashuProofView> proofs) =>
    CashuTokenView(mint: 'https://mint.example', unit: 'sat', proofs: proofs);

const _keys = {1: 'k1', 2: 'k2', 4: 'k4'};

SakoKeysLookup _cached(Map<int, String>? keys) =>
    (id) => id == '00aabbccddeeff00' ? keys : null;

void main() {
  group('classifySakoDleq', () {
    test('valid: every proof has a DLEQ and verifies', () {
      final r = classifySakoDleq(
        _view([_proof('a', 1), _proof('b', 2)]),
        mintKnown: true,
        keysFor: _cached(_keys),
        verify: (p, k) => true,
      );
      expect(r.state, SakoDleqState.valid);
      expect(r.isValid, isTrue);
      expect(r.blocksClaim, isFalse);
      expect(r.verifiedCount, 2);
      expect(r.proofCount, 2);
      expect(r.meaning, contains('does not prove they are unspent'));
    });

    test('invalid: a tampered proof fails, and it wins over missing keys', () {
      final r = classifySakoDleq(
        _view([_proof('a', 1), _proof('tampered', 2), _proof('c', 8)]),
        mintKnown: true,
        keysFor: _cached(_keys), // no key for amount 8
        verify: (p, k) => p.secret != 'tampered',
      );
      expect(r.state, SakoDleqState.invalid);
      expect(r.blocksClaim, isTrue);
      expect(r.verifiedCount, 1);
    });

    test('noDleqInToken: stripped proofs', () {
      final r = classifySakoDleq(
        _view([_proof('a', 1, dleq: false), _proof('b', 2, dleq: false)]),
        mintKnown: true,
        keysFor: _cached(_keys),
        verify: (p, k) => fail('nothing to verify'),
      );
      expect(r.state, SakoDleqState.noDleqInToken);
      expect(r.isInconclusive, isTrue);
    });

    test('noDleqInToken: only some proofs carry a DLEQ', () {
      final r = classifySakoDleq(
        _view([_proof('a', 1), _proof('b', 2, dleq: false)]),
        mintKnown: true,
        keysFor: _cached(_keys),
        verify: (p, k) => true,
      );
      expect(r.state, SakoDleqState.noDleqInToken);
      expect(r.verifiedCount, 1);
    });

    test('mintKeysNotCached: no keys for the keyset or the amount', () {
      final none = classifySakoDleq(
        _view([_proof('a', 1)]),
        mintKnown: true,
        keysFor: _cached(null),
        verify: (p, k) => true,
      );
      expect(none.state, SakoDleqState.mintKeysNotCached);
      final noAmount = classifySakoDleq(
        _view([_proof('a', 1), _proof('b', 64)]),
        mintKnown: true,
        keysFor: _cached(_keys),
        verify: (p, k) => true,
      );
      expect(noAmount.state, SakoDleqState.mintKeysNotCached);
    });

    test('unknownMint: wins before anything else is looked at', () {
      final r = classifySakoDleq(
        _view([_proof('a', 1)]),
        mintKnown: false,
        keysFor: _cached(_keys),
        verify: (p, k) => fail('must not verify for an unknown mint'),
      );
      expect(r.state, SakoDleqState.unknownMint);
      expect(r.isInconclusive, isTrue);
    });

    test('a token with no proofs has no DLEQ', () {
      final r = classifySakoDleq(
        _view([]),
        mintKnown: true,
        keysFor: _cached(_keys),
        verify: (p, k) => true,
      );
      expect(r.state, SakoDleqState.noDleqInToken);
      expect(r.proofCount, 0);
    });

    test('every state has a plain-English meaning without em dashes', () {
      for (final s in SakoDleqState.values) {
        final m = SakoDleqResult(s).meaning;
        expect(m, isNotEmpty);
        expect(m, isNot(contains('\u2014')));
      }
    });

    test('the keys given to verify are the ones for that amount', () {
      final seen = <String>[];
      classifySakoDleq(
        _view([_proof('a', 1), _proof('b', 4)]),
        mintKnown: true,
        keysFor: _cached(_keys),
        verify: (p, k) {
          seen.add(k);
          return true;
        },
      );
      expect(seen, ['k1', 'k4']);
    });
  });
}
