import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:sako/sako.dart';
import 'package:sako/src/base64url.dart';
import 'package:sako/src/cbor.dart';
import 'package:test/test.dart';

import 'support/synthetic.dart';

List<Map<String, dynamic>> cdkVectors() =>
    ((jsonDecode(
                  File(
                    'test/vectors/cdk_synthetic_tokens.json',
                  ).readAsStringSync(),
                )
                as Map<String, dynamic>)['vectors']
            as List<dynamic>)
        .cast<Map<String, dynamic>>();

SakoToken roundTrip(String token, [SakoOptions o = const SakoOptions()]) {
  final msg = SakoEncoder(random: Random(0)).encodeToken(token, options: o);
  final asm = SakoAssembler();
  for (final f in msg.frames.reversed) {
    asm.add(f);
  }
  return asm.take() as SakoToken;
}

void main() {
  group('CDK-encoded synthetic vectors', () {
    final vectors = cdkVectors();

    test('there are vectors, and none carries a real-token prefix', () {
      expect(vectors, hasLength(greaterThanOrEqualTo(20)));
      final raw =
          File('test/vectors/cdk_synthetic_tokens.json').readAsStringSync();
      expect(raw.contains('cashuB'), isTrue, reason: 'only in the description');
      expect(RegExp(r'cashuB[A-Za-z0-9_-]{40,}').hasMatch(raw), isFalse);
    });

    test('CDK lengths equal the real test-mint lengths (Appendix A)', () {
      // docs/SAKO_SPEC.md Appendix A, measured 15 Dec 2026:
      // name -> (proofs, cashuB chars) for the real tokens.
      const appendixA = {
        'testmint_shaped_1sat': (1, 238),
        'testmint_shaped_1sat_dleq': (1, 382),
        'testmint_shaped_10sat': (2, 386),
        'testmint_shaped_10sat_dleq': (2, 674),
        'testmint_shaped_100sat': (3, 538),
        'testmint_shaped_100sat_dleq': (3, 970),
        'testmint_shaped_1000sat': (6, 994),
        'testmint_shaped_1000sat_dleq': (6, 1858),
        'testmint_shaped_5000sat_8proofs': (8, 1298),
        'testmint_shaped_5000sat_8proofs_dleq': (8, 2450),
      };
      for (final MapEntry(key: name, value: (proofs, chars))
          in appendixA.entries) {
        final v = vectors.firstWhere((v) => v['name'] == name);
        expect(v['proofs'], proofs, reason: name);
        expect(v['cashu_chars'], chars, reason: name);
        expect('cashuB${v['cashu_body']}'.length, chars, reason: name);
      }
    });

    for (final v in vectors) {
      final name = v['name'] as String;
      final token = 'cashuB${v['cashu_body']}';
      final expectAll = v['expect'] as Map<String, dynamic>;

      test('$name: encodes to the recorded frames', () {
        for (final (key, opts) in [
          ('single', const SakoOptions(transferId: 'TEST')),
          (
            'single_with_dleq',
            const SakoOptions(transferId: 'TEST', includeDleq: true),
          ),
          (
            'parts',
            const SakoOptions(mode: SakoMode.parts, transferId: 'TEST'),
          ),
          (
            'parts_with_dleq',
            const SakoOptions(
              mode: SakoMode.parts,
              transferId: 'TEST',
              includeDleq: true,
            ),
          ),
        ]) {
          final want = expectAll[key] as Map<String, dynamic>;
          final m = SakoEncoder().encodeToken(token, options: opts);
          expect(m.frames, want['frames'], reason: '$name $key');
          expect(m.payloadType.name, want['payload_type']);
          expect(m.payloadBytes, want['payload_bytes']);
          expect(m.segmentCount, want['sms_segments']);
          expect(m.characterCount, want['chars']);
          expect(m.dleqStripped, want['dleq_stripped']);
        }
      });

      test('$name: exact round trip with DLEQ kept', () {
        final back = roundTrip(token, const SakoOptions(includeDleq: true));
        expect(back.toCashuB(), token);
      });

      test('$name: DLEQ stripped round trip == stripDleq(original)', () {
        final back = roundTrip(token);
        expect(back.toCashuB(), CashuTokens.stripDleq(token));
        expect(CashuTokens.hasDleq(back.toCashuB()), isFalse);
        if (v['has_dleq'] == true) {
          // Removing "d": {e,s,r} saves 111 CBOR bytes per proof (2-byte key
          // + 109-byte map); CDK's own "d": null form would save 108.
          final before = decodeBase64Url(v['cashu_body'] as String)!.length;
          final after = decodeBase64Url(back.toCashuB().substring(6))!.length;
          expect(before - after, 111 * (v['proofs'] as int));
        }
      });

      test('$name: compact unless P2PK-locked', () {
        final m = SakoEncoder().encodeToken(token);
        expect(
          m.payloadType,
          v['p2pk_locked'] == true
              ? SakoPayloadType.rawToken
              : SakoPayloadType.compactToken,
        );
      });
    }
  });

  group('property: random compactable tokens (seeded)', () {
    test('2000 tokens: compact, exact round trip in single and parts', () {
      final r = Random(20261221);
      for (var i = 0; i < 2000; i++) {
        final spec = randomCompactableSpec(r);
        final token = buildToken(r, spec);
        final opts = SakoOptions(
          includeDleq: true,
          mode: i.isEven ? SakoMode.single : SakoMode.parts,
          maxFrameChars: 40 + r.nextInt(121),
        );
        final m = SakoEncoder(random: r).encodeToken(token, options: opts);
        expect(m.payloadType, SakoPayloadType.compactToken, reason: 'case $i');
        for (final f in m.frames) {
          expect(Gsm7.isBasic(f), isTrue);
          if (opts.mode == SakoMode.parts) {
            expect(f.length, lessThanOrEqualTo(opts.maxFrameChars));
          }
        }
        final shuffled = [...m.frames]..shuffle(r);
        final asm = SakoAssembler();
        for (final f in shuffled) {
          asm.add(f);
        }
        final back = asm.take() as SakoToken;
        expect(back.token, token, reason: 'case $i');
        expect(back.type, SakoPayloadType.compactToken);
      }
    });

    test('compact is always smaller than the raw fallback', () {
      final r = Random(99);
      for (var i = 0; i < 300; i++) {
        final token = buildToken(r, randomCompactableSpec(r));
        final compact = SakoEncoder().encodeToken(
          token,
          options: const SakoOptions(includeDleq: true),
        );
        // A raw cashuB payload is its CBOR plus 6 bytes of framing.
        final cbor =
            decodeBase64Url(token.replaceFirst('cashu:', '').substring(6))!;
        expect(compact.payloadBytes, lessThan(cbor.length + 6));
      }
    });
  });

  group('raw fallback keeps the token exactly', () {
    final r = Random(5);
    final cases = <String, TokenSpec>{
      'P2PK (NUT-10) secret': simpleSpec(2, secrets: SecretKind.p2pk),
      'uppercase hex secret': simpleSpec(2, secrets: SecretKind.upperHex),
      'unit usd': simpleSpec(1)..unit = 'usd',
      'witness field': simpleSpec(1)..extraProofField = 'w',
      'spend-info field': simpleSpec(1)..extraProofField = 'si',
      'NUT-28 pe field': simpleSpec(1)..extraProofField = 'pe',
      'non power-of-two amount': simpleSpec(2)..amountOverride = 3,
      'mixed DLEQ layout': simpleSpec(3, dleq: DleqLayout.mixed),
      'mint URL over 255 bytes': simpleSpec(1)
        ..mint = 'https://${'m' * 260}.example',
      'memo over 255 bytes': simpleSpec(1)..memo = 'x' * 256,
    };
    for (final MapEntry(key: name, value: spec) in cases.entries) {
      test(name, () {
        final token = buildToken(r, spec);
        final m = SakoEncoder().encodeToken(
          token,
          options: const SakoOptions(includeDleq: true),
        );
        expect(m.payloadType, SakoPayloadType.rawToken);
        expect(
          roundTrip(token, const SakoOptions(includeDleq: true)).token,
          token,
        );
      });
    }

    test('non-CBOR-canonical, cashuA, standard-base64 and odd strings', () {
      final odd = [
        // valid base64url, but the CBOR uses a non-minimal header
        'cashuB${encodeBase64Url([0xB8, 0x00])}',
        // deprecated V3 JSON token (synthetic, not a real token)
        'cashuA${base64Url.encode(utf8.encode('{"token":[]}'))}',
        // standard base64 characters
        'cashuBo2Fh+/8=',
        'cashu:cashuBo2FhYg',
      ];
      for (final t in odd) {
        final m = SakoEncoder().encodeToken(t);
        expect(m.payloadType, SakoPayloadType.rawToken);
        expect(roundTrip(t).token, t);
      }
    });

    test('raw CBOR form is used when the base64 is canonical', () {
      final token = buildToken(r, simpleSpec(2, secrets: SecretKind.p2pk));
      final cbor = decodeBase64Url(token.substring(6))!;
      final m = SakoEncoder().encodeToken(token);
      // header + form byte + CBOR + CRC-32
      expect(m.payloadBytes, cbor.length + 6);
    });
  });

  group('DLEQ handling', () {
    test('default strips DLEQ, includeDleq keeps it', () {
      final r = Random(11);
      final token = buildToken(r, simpleSpec(3, dleq: DleqLayout.map));
      expect(CashuTokens.hasDleq(token), isTrue);
      final stripped = SakoEncoder().encodeToken(token);
      final kept = SakoEncoder().encodeToken(
        token,
        options: const SakoOptions(includeDleq: true),
      );
      expect(stripped.dleqStripped, isTrue);
      expect(kept.dleqStripped, isFalse);
      // 96 bytes per proof in the compact form.
      expect(kept.payloadBytes - stripped.payloadBytes, 3 * 96);
    });

    test('stripDleq removes only the d entries and keeps the rest', () {
      final r = Random(12);
      final token = buildToken(r, simpleSpec(2, dleq: DleqLayout.map));
      final stripped = CashuTokens.stripDleq(token);
      final a = decodeCbor(decodeBase64Url(token.substring(6))!) as CborMap;
      final b = decodeCbor(decodeBase64Url(stripped.substring(6))!) as CborMap;
      expect(b.textKeys, a.textKeys);
      final pa =
          ((a['t']! as CborArray).items.first as CborMap)['p']! as CborArray;
      final pb =
          ((b['t']! as CborArray).items.first as CborMap)['p']! as CborArray;
      for (var i = 0; i < pa.items.length; i++) {
        expect((pb.items[i] as CborMap).textKeys, ['a', 's', 'c']);
        for (final k in ['a', 's', 'c']) {
          expect(
            encodeCbor((pb.items[i] as CborMap)[k]!),
            encodeCbor((pa.items[i] as CborMap)[k]!),
          );
        }
      }
      expect(stripped.endsWith('='), token.endsWith('='));
    });

    test('stripDleq leaves tokens without DLEQ and junk untouched', () {
      final r = Random(13);
      final t = buildToken(r, simpleSpec(2));
      expect(CashuTokens.stripDleq(t), same(t));
      expect(CashuTokens.stripDleq('cashuBnot-cbor'), 'cashuBnot-cbor');
      expect(CashuTokens.hasDleq('nonsense'), isFalse);
    });
  });

  group('payload decoding errors', () {
    String single(List<int> payload) {
      final core = 'SAKO1.${encodeBase64Url(payload)}';
      return '$core.${_fcs(core)}';
    }

    test('flipping any payload bit is caught (frame or payload checksum)', () {
      final r = Random(3);
      final token = buildToken(r, simpleSpec(2));
      final m = SakoEncoder().encodeToken(token);
      final payloadText = m.frames.single.split('.')[1];
      final bytes = decodeBase64Url(payloadText)!;
      for (var bit = 0; bit < bytes.length * 8; bit++) {
        final copy = Uint8List.fromList(bytes);
        copy[bit >> 3] ^= 1 << (bit & 7);
        // Rebuild a well-formed frame around the damaged payload so only
        // the payload CRC-32 can catch it.
        final asm = SakoAssembler();
        final frame = 'SAKO1.${encodeBase64Url(copy)}';
        final fixed = '$frame.${_fcs(frame)}';
        expect(asm.add(fixed).errors, isEmpty);
        expect(asm.take, throwsA(isA<SakoException>()), reason: 'bit $bit');
      }
    });

    test('unknown version, sealed type, reserved types', () {
      List<int> withCrc(List<int> b) {
        final crc = _crc32(b);
        return [
          ...b,
          crc >> 24 & 255,
          crc >> 16 & 255,
          crc >> 8 & 255,
          crc & 255,
        ];
      }

      expect(
        () => SakoPayload.parse(single(withCrc([0x20, 1, 2]))),
        throwsA(isA<SakoUnsupportedVersion>()),
      );
      expect(
        () => SakoPayload.parse(single(withCrc([0x13, 1, 2]))),
        throwsA(isA<SakoUnsupportedPayload>().having((e) => e.type, 'type', 3)),
      );
      expect(
        () => SakoPayload.parse(single(withCrc([0x1F, 1, 2]))),
        throwsA(isA<SakoUnsupportedPayload>()),
      );
      expect(
        () => SakoPayload.parse(single(withCrc([0x10, 0xFF, 2]))),
        throwsA(isA<SakoFormatError>()),
      );
    });
  });

  group('requests and input validation', () {
    test('payment requests travel verbatim', () {
      for (final req in ['creqAo2FpZGFiYw', 'creqb1qyqszqgpqyqszqgpqyqsz']) {
        final m = SakoEncoder().encodeRequest(req);
        expect(m.payloadType, SakoPayloadType.request);
        final p = SakoPayload.parse(m.frames.single) as SakoRequest;
        expect(p.request, req);
      }
    });

    test('rejects non-token input', () {
      expect(
        () => SakoEncoder().encodeToken('hello'),
        throwsA(isA<SakoFormatError>()),
      );
      expect(
        () => SakoEncoder().encodeRequest('cashuBxyz'),
        throwsA(isA<SakoFormatError>()),
      );
    });

    test('surrounding whitespace is ignored', () {
      final r = Random(4);
      final t = buildToken(r, simpleSpec(1));
      expect(roundTrip('  $t\n').token, t);
    });

    test('toString never reveals token contents', () {
      final r = Random(6);
      final t = buildToken(r, simpleSpec(1));
      final m = SakoEncoder().encodeToken(t);
      final p = roundTrip(t);
      for (final s in [m.toString(), p.toString()]) {
        expect(s.contains(t.substring(6, 20)), isFalse);
        expect(s.contains(m.frames.single.substring(6, 20)), isFalse);
      }
    });
  });
}

int _crc32(List<int> b) {
  var c = 0xFFFFFFFF;
  for (final x in b) {
    c ^= x;
    for (var k = 0; k < 8; k++) {
      c = (c & 1) != 0 ? 0xEDB88320 ^ (c >>> 1) : c >>> 1;
    }
  }
  return c ^ 0xFFFFFFFF;
}

String _fcs(String core) {
  var c = 0xFFFF;
  for (final b in ascii.encode(core)) {
    c ^= b << 8;
    for (var k = 0; k < 8; k++) {
      c = (c & 0x8000) != 0 ? ((c << 1) ^ 0x1021) & 0xFFFF : (c << 1) & 0xFFFF;
    }
  }
  return encode18Bits(c);
}
