import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:sako/src/base64url.dart';
import 'package:sako/src/cbor.dart';
import 'package:sako/src/checksum.dart';
import 'package:test/test.dart';

void main() {
  group('checksums', () {
    test('CRC-32/ISO-HDLC check value', () {
      expect(crc32(ascii.encode('123456789')), 0xCBF43926);
      expect(crc32(const <int>[]), 0);
    });

    test('CRC-16/CCITT-FALSE check value', () {
      expect(crc16CcittFalse(ascii.encode('123456789')), 0x29B1);
    });

    test('CRC-32 detects every single-bit flip of a random buffer', () {
      final r = Random(1);
      final data = Uint8List.fromList(
        List.generate(300, (_) => r.nextInt(256)),
      );
      final good = crc32(data);
      for (var i = 0; i < data.length * 8; i++) {
        data[i >> 3] ^= 1 << (i & 7);
        expect(crc32(data), isNot(good));
        data[i >> 3] ^= 1 << (i & 7);
      }
    });
  });

  group('base64url', () {
    test('round trip, padded and unpadded, all lengths', () {
      final r = Random(2);
      for (var n = 0; n < 200; n++) {
        final b = Uint8List.fromList(List.generate(n, (_) => r.nextInt(256)));
        expect(decodeBase64Url(encodeBase64Url(b)), b);
        expect(decodeBase64Url(encodeBase64Url(b, pad: true)), b);
      }
    });

    test('rejects standard alphabet, bad padding and non-canonical bits', () {
      expect(decodeBase64Url('ab+/'), isNull);
      expect(decodeBase64Url('QQ='), isNull); // wrong pad count
      expect(decodeBase64Url('Q'), isNull); // impossible length
      expect(decodeBase64Url('QR'), isNull); // non-zero trailing bits
      expect(decodeBase64Url('QQ'), [0x41]);
      expect(decodeBase64Url('QQ=='), [0x41]);
      expect(decodeBase64Url('a b'), isNull);
    });

    test('encode18Bits', () {
      expect(encode18Bits(0), 'AAA');
      expect(encode18Bits(0x3FFFF), '___');
      expect(encode18Bits(0x29B1), 'Cmx');
    });
  });

  group('cbor', () {
    test('re-encodes every CDK-encoded vector byte for byte', () {
      final vectors =
          (jsonDecode(
                    File(
                      'test/vectors/cdk_synthetic_tokens.json',
                    ).readAsStringSync(),
                  )
                  as Map<String, dynamic>)['vectors']
              as List<dynamic>;
      for (final v in vectors.cast<Map<String, dynamic>>()) {
        final bytes = decodeBase64Url(v['cashu_body'] as String)!;
        expect(encodeCbor(decodeCbor(bytes)), bytes, reason: '${v['name']}');
      }
    });

    test('shortest-form integer headers', () {
      for (final (v, len) in [
        (0, 1),
        (23, 1),
        (24, 2),
        (255, 2),
        (256, 3),
        (65535, 3),
        (65536, 5),
        (0xFFFFFFFF, 5),
        (0x100000000, 9),
      ]) {
        final enc = encodeCbor(CborUint.int(v));
        expect(enc.length, len, reason: '$v');
        expect((decodeCbor(enc) as CborUint).value, BigInt.from(v));
      }
      final max = BigInt.parse('ffffffffffffffff', radix: 16);
      expect((decodeCbor(encodeCbor(CborUint(max))) as CborUint).value, max);
    });

    test('rejects indefinite lengths, tags, floats, truncation, trailing', () {
      for (final hex in [
        '9f01ff',
        'c11a514b67b0',
        'f93c00',
        '5820',
        '0101',
        '7f',
        'a1',
      ]) {
        final b = Uint8List.fromList([
          for (var i = 0; i < hex.length; i += 2)
            int.parse(hex.substring(i, i + 2), radix: 16),
        ]);
        expect(
          () => decodeCbor(b),
          throwsA(isA<CborFormatException>()),
          reason: hex,
        );
      }
    });

    test('non-minimal input is detectable by re-encoding', () {
      final nonMinimal = Uint8List.fromList([0x18, 0x05]); // 5 in two bytes
      final item = decodeCbor(nonMinimal);
      expect(encodeCbor(item), isNot(nonMinimal));
    });
  });
}
