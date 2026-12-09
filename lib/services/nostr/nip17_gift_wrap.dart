import 'dart:convert';
import 'dart:math';

import 'package:sabi_wallet/services/nostr/nip44.dart';
import 'package:sabi_wallet/services/nostr/nostr_event_signer.dart';
import 'package:sabi_wallet/services/nostr/nostr_keys.dart';
import 'package:sabi_wallet/services/nostr/nostr_profile_service.dart';

/// NIP-17 private direct message (chat message rumor).
const int kChatMessageKind = 14;

/// NIP-59 seal.
const int kSealKind = 13;

/// NIP-59 gift wrap.
const int kGiftWrapKind = 1059;

/// NIP-17 relay list for receiving DMs.
const int kDmRelayListKind = 10050;

/// Seals and gift wraps get a `created_at` up to this far in the past so
/// relays cannot correlate them with the real send time (NIP-59).
const Duration kGiftWrapTimeJitter = Duration(days: 2);

/// The user's Nostr identity for private messages. Implementations keep the
/// private key to themselves and only expose signing and NIP-44.
abstract class NostrDmIdentity {
  /// Hex pubkey, or null when there is no identity.
  String? get pubkey;

  /// Signed NIP-01 event JSON, or null if signing is not possible.
  Map<String, dynamic>? signEvent({
    required int kind,
    required String content,
    required List<List<String>> tags,
    int? createdAt,
  });

  /// NIP-44 v2 encryption to / decryption from [peerPubkey]. Null when there
  /// is no private key; throws [Nip44Exception] on invalid input.
  String? nip44Encrypt(String peerPubkey, String plaintext);
  String? nip44Decrypt(String peerPubkey, String payload);
}

/// [NostrDmIdentity] backed by the app's key store ([NostrProfileService]).
class ProfileServiceDmIdentity implements NostrDmIdentity {
  final NostrProfileService _profile;
  ProfileServiceDmIdentity([NostrProfileService? profile])
    : _profile = profile ?? NostrProfileService();

  @override
  String? get pubkey => _profile.hasKeys ? _profile.currentPubkey : null;

  @override
  Map<String, dynamic>? signEvent({
    required int kind,
    required String content,
    required List<List<String>> tags,
    int? createdAt,
  }) => _profile.signEvent(
    kind: kind,
    content: content,
    tags: tags,
    createdAt: createdAt,
  );

  @override
  String? nip44Encrypt(String peerPubkey, String plaintext) =>
      _profile.nip44Encrypt(peerPubkey, plaintext);

  @override
  String? nip44Decrypt(String peerPubkey, String payload) =>
      _profile.nip44Decrypt(peerPubkey, payload);
}

/// [NostrDmIdentity] over a raw private key held in memory, for the
/// background message check (which must not initialise the full profile
/// service). Never log the key.
class PrivateKeyDmIdentity implements NostrDmIdentity {
  PrivateKeyDmIdentity(String privateKeyHex)
    : _priv = NostrKeys.normalizePrivateKey(privateKeyHex),
      pubkey = NostrKeys.publicKey(privateKeyHex);

  final String _priv;
  final Map<String, List<int>> _conversationKeys = {};

  @override
  final String pubkey;

  @override
  Map<String, dynamic>? signEvent({
    required int kind,
    required String content,
    required List<List<String>> tags,
    int? createdAt,
  }) => NostrEventSigner.signEventJson(
    privateKeyHex: _priv,
    kind: kind,
    tags: tags,
    content: content,
    createdAt: createdAt,
  );

  List<int> _key(String peer) =>
      _conversationKeys[peer] ??= Nip44.conversationKey(_priv, peer);

  @override
  String? nip44Encrypt(String peerPubkey, String plaintext) =>
      Nip44.encrypt(plaintext, _key(peerPubkey));

  @override
  String? nip44Decrypt(String peerPubkey, String payload) =>
      Nip44.decrypt(payload, _key(peerPubkey));
}

/// Thrown when a gift wrap cannot be built or opened. Messages never contain
/// keys or plaintext.
class GiftWrapException implements Exception {
  final String message;
  const GiftWrapException(this.message);
  @override
  String toString() => 'GiftWrapException: $message';
}

/// An unsigned kind 14 event (NIP-17 "rumor").
class DmRumor {
  final String id;
  final String pubkey;
  final int createdAt;
  final int kind;
  final List<List<String>> tags;
  final String content;

  const DmRumor({
    required this.id,
    required this.pubkey,
    required this.createdAt,
    required this.kind,
    required this.tags,
    required this.content,
  });

  /// Builds a kind 14 rumor and computes its id. [listingAddress]
  /// (`30402:<pubkey>:<d>`) and [subject] are added as `a` / `subject` tags.
  factory DmRumor.chat({
    required String senderPubkey,
    required String receiverPubkey,
    required String content,
    required int createdAt,
    String? listingAddress,
    String? subject,
  }) {
    final tags = <List<String>>[
      ['p', receiverPubkey],
      if (listingAddress != null && listingAddress.isNotEmpty)
        ['a', listingAddress],
      if (subject != null && subject.trim().isNotEmpty)
        ['subject', subject.trim()],
    ];
    return DmRumor(
      id: NostrEventSigner.eventId(
        pubkey: senderPubkey,
        createdAt: createdAt,
        kind: kChatMessageKind,
        tags: tags,
        content: content,
      ),
      pubkey: senderPubkey,
      createdAt: createdAt,
      kind: kChatMessageKind,
      tags: tags,
      content: content,
    );
  }

  /// Parses rumor JSON. Throws [GiftWrapException] when malformed or when
  /// the id does not match the content.
  factory DmRumor.fromJson(Map<String, dynamic> json) {
    try {
      final tags = [
        for (final t in json['tags'] as List)
          [for (final v in t as List) v as String],
      ];
      final pubkey = json['pubkey'] as String;
      final createdAt = json['created_at'] as int;
      final kind = json['kind'] as int;
      final content = json['content'] as String;
      final computed = NostrEventSigner.eventId(
        pubkey: pubkey,
        createdAt: createdAt,
        kind: kind,
        tags: tags,
        content: content,
      );
      final id = json['id'];
      if (id != null && id != computed) {
        throw const GiftWrapException('rumor id mismatch');
      }
      return DmRumor(
        id: computed,
        pubkey: pubkey,
        createdAt: createdAt,
        kind: kind,
        tags: tags,
        content: content,
      );
    } on GiftWrapException {
      rethrow;
    } catch (_) {
      throw const GiftWrapException('malformed rumor');
    }
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'pubkey': pubkey,
    'created_at': createdAt,
    'kind': kind,
    'tags': tags,
    'content': content,
  };

  String? tag(String name) {
    for (final t in tags) {
      if (t.length > 1 && t[0] == name) return t[1];
    }
    return null;
  }

  /// All `p` tag values.
  List<String> get receivers => [
    for (final t in tags)
      if (t.length > 1 && t[0] == 'p') t[1],
  ];
}

/// A gift wrap opened by its recipient.
class UnwrappedDm {
  /// The id of the gift wrap event (kind 1059) it came in.
  final String wrapId;
  final DmRumor rumor;
  const UnwrappedDm(this.wrapId, this.rumor);
}

/// NIP-59 gift wrapping for NIP-17 messages.
class GiftWrap {
  GiftWrap._();

  static final Random _random = Random.secure();

  static int _jittered(int nowSecs, Random random) =>
      nowSecs - random.nextInt(kGiftWrapTimeJitter.inSeconds);

  /// Kind 13 seal: [rumor] NIP-44 encrypted from the sender to
  /// [recipientPubkey], signed by the sender, empty tags, randomized
  /// `created_at`.
  static Map<String, dynamic> seal({
    required NostrDmIdentity sender,
    required DmRumor rumor,
    required String recipientPubkey,
    required int nowSecs,
    Random? random,
  }) {
    if (sender.pubkey == null || sender.pubkey != rumor.pubkey) {
      throw const GiftWrapException('rumor author is not the sender');
    }
    final encrypted = sender.nip44Encrypt(
      recipientPubkey,
      jsonEncode(rumor.toJson()),
    );
    if (encrypted == null) {
      throw const GiftWrapException('cannot encrypt without a private key');
    }
    final signed = sender.signEvent(
      kind: kSealKind,
      content: encrypted,
      tags: const [],
      createdAt: _jittered(nowSecs, random ?? _random),
    );
    if (signed == null) throw const GiftWrapException('could not sign seal');
    return signed;
  }

  /// Kind 1059 gift wrap of [seal] for [recipientPubkey], signed by a fresh
  /// random key that is discarded afterwards.
  static Map<String, dynamic> wrap({
    required Map<String, dynamic> seal,
    required String recipientPubkey,
    required int nowSecs,
    Random? random,
  }) {
    final ephemeral = NostrEventSigner.generateEphemeralKey();
    final content = Nip44.encrypt(
      jsonEncode(seal),
      Nip44.conversationKey(ephemeral, recipientPubkey),
    );
    return NostrEventSigner.signEventJson(
      privateKeyHex: ephemeral,
      kind: kGiftWrapKind,
      tags: [
        ['p', recipientPubkey],
      ],
      content: content,
      createdAt: _jittered(nowSecs, random ?? _random),
    );
  }

  /// Seals and wraps [rumor] for [recipientPubkey] and for the sender (so the
  /// sender's other devices and later syncs see their own message).
  static ({Map<String, dynamic> toRecipient, Map<String, dynamic> toSelf})
  wrapForRecipientAndSelf({
    required NostrDmIdentity sender,
    required DmRumor rumor,
    required String recipientPubkey,
    required int nowSecs,
    Random? random,
  }) {
    final me = sender.pubkey;
    if (me == null) throw const GiftWrapException('no identity');
    Map<String, dynamic> forKey(String pk) => wrap(
      seal: seal(
        sender: sender,
        rumor: rumor,
        recipientPubkey: pk,
        nowSecs: nowSecs,
        random: random,
      ),
      recipientPubkey: pk,
      nowSecs: nowSecs,
      random: random,
    );
    return (toRecipient: forKey(recipientPubkey), toSelf: forKey(me));
  }

  /// Opens a gift wrap addressed to [recipient]: decrypt the wrap, verify
  /// the seal's id and signature, decrypt the seal, and check that the
  /// rumor's author is the seal's signer. Throws [GiftWrapException] if any
  /// step fails (including [Nip44Exception]s, e.g. a bad MAC).
  static UnwrappedDm unwrap({
    required NostrDmIdentity recipient,
    required Map<String, dynamic> giftWrap,
  }) {
    if (giftWrap['kind'] != kGiftWrapKind) {
      throw const GiftWrapException('not a gift wrap');
    }
    if (!isAuthentic(giftWrap)) {
      throw const GiftWrapException('invalid gift wrap signature');
    }
    final wrapPubkey = giftWrap['pubkey'] as String;
    final seal = _decryptJson(recipient, wrapPubkey, giftWrap['content']);
    if (seal['kind'] != kSealKind) throw const GiftWrapException('not a seal');
    if (!isAuthentic(seal)) {
      throw const GiftWrapException('invalid seal signature');
    }
    final sealPubkey = seal['pubkey'] as String;
    final rumor = DmRumor.fromJson(
      _decryptJson(recipient, sealPubkey, seal['content']),
    );
    if (rumor.pubkey != sealPubkey) {
      throw const GiftWrapException('rumor author does not match seal');
    }
    return UnwrappedDm(giftWrap['id'] as String, rumor);
  }

  static Map<String, dynamic> _decryptJson(
    NostrDmIdentity recipient,
    String senderPubkey,
    Object? payload,
  ) {
    if (payload is! String) throw const GiftWrapException('missing content');
    final String? plaintext;
    try {
      plaintext = recipient.nip44Decrypt(senderPubkey, payload);
    } on Nip44Exception catch (e) {
      throw GiftWrapException('decryption failed (${e.message})');
    }
    if (plaintext == null) throw const GiftWrapException('no private key');
    try {
      final decoded = jsonDecode(plaintext);
      if (decoded is Map<String, dynamic>) return decoded;
    } on FormatException {
      // fall through
    }
    throw const GiftWrapException('malformed payload');
  }

  /// True if the event's id matches its content and its Schnorr signature
  /// verifies.
  static bool isAuthentic(Map<String, dynamic> event) =>
      NostrEventSigner.verify(event);
}

/// NIP-17 kind 10050 DM relay list helpers.
class DmRelayList {
  DmRelayList._();

  /// Max relays taken from someone's list (keeps fan-out bounded).
  static const int maxRelays = 5;

  /// `relay` tag URLs from the newest kind 10050 event in [events] authored
  /// by [pubkey]. Only `wss://` URLs are kept (deduplicated, max
  /// [maxRelays]). Empty when there is no list.
  static List<String> parse(Iterable<Map<String, dynamic>> events, String pubkey) {
    Map<String, dynamic>? newest;
    for (final e in events) {
      if (e['kind'] != kDmRelayListKind || e['pubkey'] != pubkey) continue;
      final c = (e['created_at'] as int?) ?? 0;
      if (newest == null || c > ((newest['created_at'] as int?) ?? 0)) {
        newest = e;
      }
    }
    if (newest == null) return const [];
    final out = <String>[];
    for (final t in (newest['tags'] as List? ?? const [])) {
      if (t is! List || t.length < 2 || t[0] != 'relay') continue;
      final url = normalizeRelayUrl('${t[1]}');
      if (url != null && !out.contains(url)) out.add(url);
      if (out.length >= maxRelays) break;
    }
    return out;
  }

  /// Tags for our own kind 10050 list.
  static List<List<String>> buildTags(List<String> relays) => [
    for (final r in relays) ['relay', r],
  ];

  /// `wss://host[/path]` without a trailing slash, or null if not a valid
  /// secure websocket URL.
  static String? normalizeRelayUrl(String raw) {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null || uri.scheme != 'wss' || uri.host.isEmpty) return null;
    if (uri.hasQuery || uri.hasFragment || uri.userInfo.isNotEmpty) return null;
    var s = uri.toString();
    while (s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
    }
    return s;
  }
}
