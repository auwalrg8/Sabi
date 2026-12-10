import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nostr_dart/nostr_dart.dart' as nostr;
import 'package:sabi_wallet/services/nostr/nip44.dart';

/// Official NIP-44 test vectors (paulmillr/nip44, nip44.vectors.json,
/// sha256 269ed0f6…5040 as published in the NIP-44 spec).
final Map<String, dynamic> _v2 =
    (jsonDecode(File('test/fixtures/nip44.vectors.json').readAsStringSync())
        as Map<String, dynamic>)['v2'];

List<Map<String, dynamic>> _list(String group, String name) =>
    (_v2[group][name] as List).cast<Map<String, dynamic>>();

Uint8List _hex(String s) => Uint8List.fromList([
  for (var i = 0; i < s.length; i += 2) int.parse(s.substring(i, i + 2), radix: 16),
]);

String _toHex(List<int> b) =>
    b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

void main() {
  test('fixture is the published vectors file', () {
    final digest = sha256.convert(
      File('test/fixtures/nip44.vectors.json').readAsBytesSync(),
    );
    expect(
      digest.toString(),
      '269ed0f69e4c192512cc779e78c555090cebc7c785b609e338a62afc3ce25040',
    );
  });

  group('valid', () {
    test('get_conversation_key', () {
      final vectors = _list('valid', 'get_conversation_key');
      expect(vectors, isNotEmpty);
      for (final v in vectors) {
        expect(
          _toHex(Nip44.conversationKey(v['sec1'], v['pub2'])),
          v['conversation_key'],
          reason: v['note'] as String?,
        );
      }
    });

    test('get_message_keys', () {
      final mk = _v2['valid']['get_message_keys'] as Map<String, dynamic>;
      final conv = _hex(mk['conversation_key'] as String);
      for (final v in (mk['keys'] as List).cast<Map<String, dynamic>>()) {
        final keys = Nip44.messageKeys(conv, _hex(v['nonce']));
        expect(_toHex(keys.chachaKey), v['chacha_key']);
        expect(_toHex(keys.chachaNonce), v['chacha_nonce']);
        expect(_toHex(keys.hmacKey), v['hmac_key']);
      }
    });

    test('calc_padded_len', () {
      for (final pair in (_v2['valid']['calc_padded_len'] as List)) {
        expect(Nip44.calcPaddedLen(pair[0] as int), pair[1], reason: '$pair');
      }
    });

    test('encrypt_decrypt', () {
      final vectors = _list('valid', 'encrypt_decrypt');
      expect(vectors, isNotEmpty);
      for (final v in vectors) {
        final conv = Nip44.conversationKey(
          v['sec1'],
          nostr.getPublicKey(v['sec2']),
        );
        expect(_toHex(conv), v['conversation_key']);
        // Symmetric.
        expect(
          _toHex(
            Nip44.conversationKey(v['sec2'], nostr.getPublicKey(v['sec1'])),
          ),
          v['conversation_key'],
        );
        final payload = Nip44.encrypt(
          v['plaintext'],
          conv,
          nonce: _hex(v['nonce']),
        );
        expect(payload, v['payload']);
        expect(Nip44.decrypt(v['payload'], conv), v['plaintext']);
      }
    });

    test('encrypt_decrypt_long_msg', () {
      for (final v in _list('valid', 'encrypt_decrypt_long_msg')) {
        final plaintext = (v['pattern'] as String) * (v['repeat'] as int);
        expect(
          sha256.convert(utf8.encode(plaintext)).toString(),
          v['plaintext_sha256'],
        );
        final conv = _hex(v['conversation_key']);
        final payload = Nip44.encrypt(plaintext, conv, nonce: _hex(v['nonce']));
        expect(
          sha256.convert(utf8.encode(payload)).toString(),
          v['payload_sha256'],
        );
        expect(Nip44.decrypt(payload, conv), plaintext);
      }
    });
  });

  group('invalid', () {
    test('encrypt_msg_lengths', () {
      final conv = Uint8List(32)..[0] = 1;
      for (final len in (_v2['invalid']['encrypt_msg_lengths'] as List)) {
        expect(
          () => Nip44.encrypt('a' * (len as int), conv),
          throwsA(isA<Nip44Exception>()),
          reason: 'length $len',
        );
      }
    });

    test('get_conversation_key', () {
      final vectors = _list('invalid', 'get_conversation_key');
      expect(vectors, isNotEmpty);
      for (final v in vectors) {
        expect(
          () => Nip44.conversationKey(v['sec1'], v['pub2']),
          throwsA(isA<Nip44Exception>()),
          reason: v['note'] as String?,
        );
      }
    });

    test('decrypt', () {
      final vectors = _list('invalid', 'decrypt');
      expect(vectors, isNotEmpty);
      for (final v in vectors) {
        expect(
          () => Nip44.decrypt(v['payload'], _hex(v['conversation_key'])),
          throwsA(isA<Nip44Exception>()),
          reason: v['note'] as String?,
        );
      }
    });
  });

  test('random nonce round trip and constant-time compare', () {
    final conv = Nip44.randomBytes(32);
    final a = Nip44.encrypt('Hi! Is this still available?', conv);
    final b = Nip44.encrypt('Hi! Is this still available?', conv);
    expect(a, isNot(b));
    expect(Nip44.decrypt(a, conv), 'Hi! Is this still available?');
    expect(Nip44.constantTimeEquals([1, 2, 3], [1, 2, 3]), isTrue);
    expect(Nip44.constantTimeEquals([1, 2, 3], [1, 2, 4]), isFalse);
    expect(Nip44.constantTimeEquals([1, 2], [1, 2, 3]), isFalse);
  });
}
