import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:nostr_dart/nostr_dart.dart';

/// Pure helper for building signed Nostr events (NIP-01).
///
/// nostr_dart's [Event] constructor computes `id` and `created_at` but leaves
/// `sig` empty until [Event.sign] is called, and [Event.sign] silently does
/// nothing for an invalid key. This helper signs and verifies the result so
/// callers never publish an unsigned event.
class NostrEventSigner {
  NostrEventSigner._();

  /// Builds and signs an event with [privateKeyHex] (32-byte hex secret key).
  ///
  /// The author pubkey is derived from the private key so the signature
  /// always matches. Returns the NIP-01 JSON map ready for publishing.
  ///
  /// [createdAt] (unix seconds) defaults to now; NIP-59 seals and gift wraps
  /// pass a randomized past timestamp.
  ///
  /// Throws [ArgumentError] if the key is invalid, or [StateError] if the
  /// resulting signature does not verify.
  static Map<String, dynamic> signEventJson({
    required String privateKeyHex,
    required int kind,
    required List<List<String>> tags,
    required String content,
    int? createdAt,
  }) {
    final pubKey = getPublicKey(privateKeyHex);
    final event = Event(pubKey, kind, tags, content);
    if (createdAt != null) {
      event
        ..createdAt = createdAt
        ..id = eventId(
          pubkey: pubKey,
          createdAt: createdAt,
          kind: kind,
          tags: tags,
          content: content,
        );
    }
    // nostr_dart's BIP-340 signer occasionally (~1-2% of calls) produces a
    // signature that does not verify (it is 126 hex chars instead of 128).
    // Signing again uses fresh aux randomness, so a few retries make this
    // reliable; a bad key still fails every attempt and throws below.
    for (var attempt = 0; attempt < 5; attempt++) {
      event.sign(privateKeyHex);
      if (event.sig.isNotEmpty && event.isValid && event.isSigned) {
        return event.toJson();
      }
    }
    throw StateError('Failed to sign Nostr event');
  }

  /// Random private key for one-time use (e.g. NIP-59 gift wraps).
  ///
  /// nostr_dart's `getPublicKey` drops leading zero hex digits, so for
  /// about 1 in 16 random keys it returns a 63-character pubkey that its own
  /// `Event` constructor then rejects. Such keys are skipped.
  static String generateEphemeralKey() {
    for (var attempt = 0; attempt < 64; attempt++) {
      final key = generatePrivateKey();
      if (key.length == 64 && getPublicKey(key).length == 64) return key;
    }
    throw StateError('Failed to generate a key');
  }

  /// NIP-01 event id: sha256 of `[0, pubkey, created_at, kind, tags,
  /// content]` serialized as JSON.
  static String eventId({
    required String pubkey,
    required int createdAt,
    required int kind,
    required List<List<String>> tags,
    required String content,
  }) =>
      sha256
          .convert(
            utf8.encode(jsonEncode([0, pubkey, createdAt, kind, tags, content])),
          )
          .toString();
}
