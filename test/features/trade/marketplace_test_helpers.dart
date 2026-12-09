import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:nostr_dart/nostr_dart.dart' as nostr;
import 'package:sabi_wallet/features/trade/data/marketplace_service.dart';
import 'package:sabi_wallet/services/nostr/models/models.dart';
import 'package:sabi_wallet/services/nostr/nostr_event_signer.dart';

/// Fixed test-only keys (never real user keys).
const sellerKey =
    '5ee1c8000ab28edd64d74a7d951ac2dd559814887b1b9e1ac7c5f89e96125c12';
const otherKey =
    '7f7ff03d123792d6ac594bfa67bf6d0c0ab55b6b1fdb6249303fe861f1ccba9a';

String pubOf(String priv) => nostr.getPublicKey(priv);

/// Signs an event with an explicit created_at (for dedupe/expiry tests).
NostrEvent signedEvent({
  required String priv,
  required int kind,
  required List<List<String>> tags,
  String content = '',
  int? createdAt,
}) {
  final ev = nostr.Event(pubOf(priv), kind, tags, content);
  if (createdAt != null) {
    ev.createdAt = createdAt;
    ev.id =
        sha256
            .convert(
              utf8.encode(
                jsonEncode([0, ev.pubKey, createdAt, kind, tags, content]),
              ),
            )
            .toString();
  }
  // nostr_dart's BIP-340 signer occasionally (~1-2%) emits a signature
  // that does not verify (126 hex chars). Re-sign (fresh aux randomness)
  // until it verifies so tests stay deterministic.
  for (var attempt = 0; attempt < 20; attempt++) {
    ev.sign(priv);
    if (ev.isValid && ev.isSigned) break;
  }
  return NostrEvent.fromJson(ev.toJson());
}

/// Fake transport: answers REQs from an in-memory event list, applying the
/// subset of NIP-01 filter semantics the service uses.
class FakeRelayClient implements MarketplaceRelayClient {
  final List<NostrEvent> stored;
  final List<Map<String, dynamic>> published = [];
  final List<Map<String, dynamic>> filters = [];
  bool offline;
  int relaysAccepting;

  FakeRelayClient({
    List<NostrEvent>? stored,
    this.offline = false,
    this.relaysAccepting = 3,
  }) : stored = stored ?? [];

  @override
  Future<List<NostrEvent>?> fetch(
    Map<String, dynamic> filter, {
    Duration timeout = const Duration(seconds: 8),
  }) async {
    filters.add(filter);
    if (offline) return null;
    final all = [...stored, ...published.map((j) => NostrEvent.fromJson(j))];
    return all.where((e) => _matches(e, filter)).toList();
  }

  @override
  Future<int> publish(Map<String, dynamic> event) async {
    if (offline) return 0;
    published.add(event);
    return relaysAccepting;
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

class KeySigner implements MarketplaceSigner {
  final String? priv;
  KeySigner(this.priv);

  @override
  String? get pubkey => priv == null ? null : pubOf(priv!);

  @override
  Map<String, dynamic>? sign({
    required int kind,
    required String content,
    required List<List<String>> tags,
  }) =>
      priv == null
          ? null
          : NostrEventSigner.signEventJson(
            privateKeyHex: priv!,
            kind: kind,
            tags: tags,
            content: content,
          );
}

class MemoryCache implements MarketplaceListingCache {
  List<Map<String, dynamic>> data = [];

  @override
  Future<List<Map<String, dynamic>>> load() async =>
      data.map((e) => Map<String, dynamic>.from(e)).toList();

  @override
  Future<void> save(List<Map<String, dynamic>> events) async {
    data = events.map((e) => Map<String, dynamic>.from(e)).toList();
  }
}
