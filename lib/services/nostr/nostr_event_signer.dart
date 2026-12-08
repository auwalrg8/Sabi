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
  /// Throws [ArgumentError] if the key is invalid, or [StateError] if the
  /// resulting signature does not verify.
  static Map<String, dynamic> signEventJson({
    required String privateKeyHex,
    required int kind,
    required List<List<String>> tags,
    required String content,
  }) {
    final pubKey = getPublicKey(privateKeyHex);
    final event = Event(pubKey, kind, tags, content);
    event.sign(privateKeyHex);
    if (event.sig.isEmpty || !event.isValid || !event.isSigned) {
      throw StateError('Failed to sign Nostr event');
    }
    return event.toJson();
  }
}
