import 'package:sabi_wallet/features/trade/data/dm_service.dart';
import 'package:sabi_wallet/services/nostr/models/models.dart';
import 'package:sabi_wallet/services/nostr/nip17_gift_wrap.dart';
import 'package:sabi_wallet/services/nostr/nip44.dart';
import 'package:sabi_wallet/services/nostr/nostr_event_signer.dart';
import 'package:sabi_wallet/services/nostr/nostr_keys.dart';
import 'package:sabi_wallet/services/nostr/relay_pool_manager.dart';

/// Fixed test-only keys (never real user keys).
const aliceKey =
    '5ee1c8000ab28edd64d74a7d951ac2dd559814887b1b9e1ac7c5f89e96125c12';
const bobKey =
    '7f7ff03d123792d6ac594bfa67bf6d0c0ab55b6b1fdb6249303fe861f1ccba9a';
const carolKey =
    '3b5a0d4c6c1f8a2e9d7b6a5c4e3f2a1b0c9d8e7f6a5b4c3d2e1f0a9b8c7d6e5f';

String pubOf(String priv) => NostrKeys.publicKey(priv);

/// [NostrDmIdentity] over a raw test key.
class KeyDmIdentity implements NostrDmIdentity {
  KeyDmIdentity(this.priv);
  final String? priv;

  @override
  String? get pubkey => priv == null ? null : pubOf(priv!);

  @override
  Map<String, dynamic>? signEvent({
    required int kind,
    required String content,
    required List<List<String>> tags,
    int? createdAt,
  }) =>
      priv == null
          ? null
          : NostrEventSigner.signEventJson(
            privateKeyHex: priv!,
            kind: kind,
            tags: tags,
            content: content,
            createdAt: createdAt,
          );

  @override
  String? nip44Encrypt(String peerPubkey, String plaintext) =>
      priv == null
          ? null
          : Nip44.encrypt(plaintext, Nip44.conversationKey(priv!, peerPubkey));

  @override
  String? nip44Decrypt(String peerPubkey, String payload) =>
      priv == null
          ? null
          : Nip44.decrypt(payload, Nip44.conversationKey(priv!, peerPubkey));
}

/// In-memory relay network: each published event is stored with the relay
/// set it was sent to; fetches match NIP-01 filters over the relays asked.
class FakeDmRelays implements DmRelayClient {
  FakeDmRelays({this.offline = false});

  bool offline;
  final List<({Map<String, dynamic> event, List<String> relays})> published =
      [];
  final List<({Map<String, dynamic> filter, List<String> relays})> fetches =
      [];

  /// Whether each fetch / publish opted into NIP-42 auth.
  final List<bool> fetchAuth = [];
  final List<bool> publishAuth = [];

  /// Seeds an event on [relays].
  void seed(Map<String, dynamic> event, List<String> relays) =>
      published.add((event: event, relays: relays));

  List<Map<String, dynamic>> publishedOfKind(int kind) => [
    for (final p in published)
      if (p.event['kind'] == kind) p.event,
  ];

  @override
  Future<List<NostrEvent>?> fetch(
    Map<String, dynamic> filter, {
    required List<String> relays,
    Duration timeout = const Duration(seconds: 8),
    RelayAuthSigner? auth,
  }) async {
    fetches.add((filter: filter, relays: relays));
    fetchAuth.add(auth != null);
    if (offline) return null;
    final out = <String, NostrEvent>{};
    for (final p in published) {
      if (!p.relays.any(relays.contains)) continue;
      final e = NostrEvent.fromJson(p.event);
      if (_matches(e, filter)) out[e.id] = e;
    }
    return out.values.toList();
  }

  @override
  Future<int> publish(
    Map<String, dynamic> event, {
    required List<String> relays,
    RelayAuthSigner? auth,
  }) async {
    publishAuth.add(auth != null);
    if (offline) return 0;
    published.add((event: event, relays: List.of(relays)));
    return relays.length;
  }

  static bool _matches(NostrEvent e, Map<String, dynamic> f) {
    final kinds = f['kinds'] as List?;
    if (kinds != null && !kinds.contains(e.kind)) return false;
    final authors = f['authors'] as List?;
    if (authors != null && !authors.contains(e.pubkey)) return false;
    final since = f['since'] as int?;
    if (since != null && e.createdAt < since) return false;
    for (final key in f.keys.where((k) => k.startsWith('#'))) {
      final values = (f[key] as List).cast<String>();
      final name = key.substring(1);
      if (!e.tags.any(
        (t) => t.length > 1 && t[0] == name && values.contains(t[1]),
      )) {
        return false;
      }
    }
    return true;
  }
}
