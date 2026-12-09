import 'package:sabi_wallet/services/nostr/nostr_keys.dart';

/// Pure helper for building signed Nostr events (NIP-01).
///
/// Uses [NostrKeys] / [Bip340] (not nostr_dart), so keys whose x-only pubkey
/// starts with zero hex digits get a correct 64-char pubkey and a valid
/// signature.
class NostrEventSigner {
  NostrEventSigner._();

  /// Builds and signs an event with [privateKeyHex] (32-byte hex secret key;
  /// shorter hex is left-padded).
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
    final pubKey = NostrKeys.publicKey(privateKeyHex);
    final created = createdAt ?? DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final id = eventId(
      pubkey: pubKey,
      createdAt: created,
      kind: kind,
      tags: tags,
      content: content,
    );
    final sig = NostrKeys.signId(privateKeyHex, id);
    return {
      'id': id,
      'pubkey': pubKey,
      'created_at': created,
      'kind': kind,
      'tags': tags,
      'content': content,
      'sig': sig,
    };
  }

  /// True if the event's id matches its content and its Schnorr signature
  /// verifies. Never throws.
  static bool verify(Map<String, dynamic> event) => NostrKeys.verifyEvent(event);

  /// Random private key for one-time use (e.g. NIP-59 gift wraps).
  static String generateEphemeralKey() => NostrKeys.generatePrivateKey();

  /// NIP-01 event id: sha256 of `[0, pubkey, created_at, kind, tags,
  /// content]` serialized as JSON.
  static String eventId({
    required String pubkey,
    required int createdAt,
    required int kind,
    required List<List<String>> tags,
    required String content,
  }) => NostrKeys.eventId(
    pubkey: pubkey,
    createdAt: createdAt,
    kind: kind,
    tags: tags,
    content: content,
  );
}
