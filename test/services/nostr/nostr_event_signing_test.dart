import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nostr_dart/nostr_dart.dart';
import 'package:sabi_wallet/services/nostr/nostr_event_signer.dart';
import 'package:sabi_wallet/services/nostr/zap_service.dart';

/// Recomputes the NIP-01 event id from the JSON fields.
String _expectedId(Map<String, dynamic> e) {
  final serialized = jsonEncode([
    0,
    e['pubkey'],
    e['created_at'],
    e['kind'],
    e['tags'],
    e['content'],
  ]);
  return sha256.convert(utf8.encode(serialized)).toString();
}

void _expectSigned(Map<String, dynamic> json, String privKey, int kind) {
  expect(json['id'], isA<String>());
  expect(json['sig'], isA<String>());
  expect((json['id'] as String).length, 64);
  expect((json['sig'] as String).length, 128);
  expect(json['pubkey'], getPublicKey(privKey));
  expect(json['kind'], kind);
  expect(json['id'], _expectedId(json));

  // Round-trip through the package parser and verify the Schnorr signature.
  final parsed = Event.fromJson(json);
  expect(parsed.isValid, isTrue, reason: 'id must match serialized event');
  expect(parsed.isSigned, isTrue, reason: 'signature must verify');
}

void main() {
  // Fixed test-only key (never a real user key).
  const privKey =
      '5ee1c8000ab28edd64d74a7d951ac2dd559814887b1b9e1ac7c5f89e96125c12';

  group('NostrEventSigner', () {
    test('signs kind 0 profile metadata event', () {
      final content = jsonEncode({
        'name': 'sabi',
        'lud16': 'sabi@example.com',
      });
      final json = NostrEventSigner.signEventJson(
        privateKeyHex: privKey,
        kind: 0,
        tags: const [],
        content: content,
      );
      _expectSigned(json, privKey, 0);
      expect(json['content'], content);
    });

    test('signs kind 3 follow list event', () {
      final json = NostrEventSigner.signEventJson(
        privateKeyHex: privKey,
        kind: 3,
        tags: [
          ['p', getPublicKey(generatePrivateKey())],
        ],
        content: '',
      );
      _expectSigned(json, privKey, 3);
    });

    test('tampered content fails verification', () {
      final json = NostrEventSigner.signEventJson(
        privateKeyHex: privKey,
        kind: 0,
        tags: const [],
        content: '{}',
      );
      final tampered = Map<String, dynamic>.from(json)..['content'] = '{"x":1}';
      expect(Event.fromJson(tampered).isValid, isFalse);
    });

    test('rejects invalid private key', () {
      expect(
        () => NostrEventSigner.signEventJson(
          privateKeyHex: 'not-a-key',
          kind: 0,
          tags: const [],
          content: '',
        ),
        throwsArgumentError,
      );
    });
  });

  group('ZapService.buildSignedZapRequest', () {
    test('signs NIP-57 zap request (kind 9734)', () {
      final recipient = getPublicKey(generatePrivateKey());
      final tags = <List<String>>[
        ['p', recipient],
        ['amount', '21000'],
        ['relays', 'wss://relay.example.com'],
        ['lnurl', 'lnurl1test'],
      ];
      final json = ZapService.buildSignedZapRequest(
        privateKeyHex: privKey,
        tags: tags,
        comment: 'Great post ⚡',
      );
      _expectSigned(json, privKey, 9734);
      expect(json['tags'], tags);
      expect(json['content'], 'Great post ⚡');
    });
  });

  test('signEventJson always returns a verifying signature', () {
    // nostr_dart alone yields a non-verifying signature in ~1-2% of calls;
    // the signer retries, so 300 signatures in a row must all verify.
    for (var i = 0; i < 300; i++) {
      final json = NostrEventSigner.signEventJson(
        privateKeyHex: privKey,
        kind: 1,
        tags: const [],
        content: 'probe $i',
      );
      _expectSigned(json, privKey, 1);
    }
  });
}
