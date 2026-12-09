import 'dart:math';

import 'package:sabi_wallet/core/services/logger_service.dart';
import 'package:sabi_wallet/features/trade/data/chat_store.dart';
import 'package:sabi_wallet/features/trade/data/marketplace_service.dart';
import 'package:sabi_wallet/features/trade/domain/chat_message.dart';
import 'package:sabi_wallet/services/nostr/models/models.dart';
import 'package:sabi_wallet/services/nostr/nip17_gift_wrap.dart';
import 'package:sabi_wallet/services/nostr/relay_pool_manager.dart';

/// Thrown for chat errors the user should see.
class DmException implements Exception {
  final String message;
  const DmException(this.message);
  @override
  String toString() => 'DmException: $message';
}

/// Result of fetching new gift wraps.
class DmSyncResult {
  /// New messages stored.
  final int received;

  /// No relay could be reached.
  final bool offline;
  const DmSyncResult({this.received = 0, this.offline = false});
}

/// Private chat for the Trade tab (NIP-17). Overridden with fakes in tests.
abstract class DmService {
  /// Own hex pubkey, or null without a signing identity.
  String? get myPubkey;

  /// Stored messages for the current identity, oldest first.
  Future<List<ChatMessage>> loadMessages();

  /// peer -> unix seconds read up to.
  Future<Map<String, int>> loadReadState();

  Future<void> markRead(String peer, int upToSecs);

  /// Creates and stores an outgoing message (status sending). Call
  /// [deliver] next to publish it.
  Future<ChatMessage> prepare({
    required String peer,
    required String text,
    ListingRef? listing,
  });

  /// Gift wraps and publishes [message] (also used to retry a failed one).
  /// Returns it with status sent or failed.
  Future<ChatMessage> deliver(ChatMessage message);

  /// Fetches new gift wraps addressed to us.
  Future<DmSyncResult> sync();
}

/// Relay transport for DMs, with explicit relay sets.
abstract class DmRelayClient {
  /// One-shot query; null when no relay could be reached.
  Future<List<NostrEvent>?> fetch(
    Map<String, dynamic> filter, {
    required List<String> relays,
    Duration timeout,
  });

  /// Number of relays the event was sent to.
  Future<int> publish(
    Map<String, dynamic> event, {
    required List<String> relays,
  });
}

/// [DmRelayClient] on the app's [RelayPoolManager].
class RelayPoolDmClient implements DmRelayClient {
  final RelayPoolManager _pool;
  RelayPoolDmClient([RelayPoolManager? pool])
    : _pool = pool ?? RelayPoolManager();

  @override
  Future<List<NostrEvent>?> fetch(
    Map<String, dynamic> filter, {
    required List<String> relays,
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final reachable = await _pool.connectRelays(relays);
    if (reachable.isEmpty && _pool.connectedCount == 0) return null;
    return _pool.fetch(
      filter: filter,
      timeoutSeconds: timeout.inSeconds.clamp(1, 60),
      maxEvents: 2000,
      relayUrls: relays,
      waitForEose: true,
    );
  }

  @override
  Future<int> publish(
    Map<String, dynamic> event, {
    required List<String> relays,
  }) => _pool.publish(event, relayUrls: relays);
}

/// NIP-17 private messages: kind 14 rumors, sealed (kind 13) and gift
/// wrapped (kind 1059) with NIP-44, sent to the recipient's kind 10050 relays
/// (falling back to the marketplace relays), plus a self-copy.
class NostrDmService implements DmService {
  NostrDmService({
    DmRelayClient? relays,
    NostrDmIdentity? identity,
    ChatStore? store,
    this.defaultRelays = kMarketplaceRelays,
    this.publishRelayListOnFirstSend = true,
    DateTime Function()? now,
    Random? random,
  }) : _relays = relays ?? RelayPoolDmClient(),
       _identity = identity ?? ProfileServiceDmIdentity(),
       _store = store ?? ChatStore(HiveChatKeyValue()),
       _now = now ?? DateTime.now,
       _random = random;

  final DmRelayClient _relays;
  final NostrDmIdentity _identity;
  final ChatStore _store;
  final DateTime Function() _now;
  final Random? _random;

  /// Used when a user has no kind 10050 list, and always for reading.
  final List<String> defaultRelays;

  /// On the first sent DM, publish a kind 10050 list with [defaultRelays]
  /// if the user has none, so others can reach them.
  final bool publishRelayListOnFirstSend;

  /// Max characters per message (keeps the double-encrypted wrap well under
  /// the NIP-44 plaintext limit).
  static const int maxLength = 2000;

  /// Max wraps fetched per sync.
  static const int fetchLimit = 500;

  static const String _relayListFlag = 'dm_relay_list_done';

  final Map<String, List<String>> _relayListCache = {};

  int get _nowSecs => _now().millisecondsSinceEpoch ~/ 1000;

  @override
  String? get myPubkey => _identity.pubkey;

  String _requireMe() {
    final me = _identity.pubkey;
    if (me == null || me.isEmpty) {
      throw const DmException('Set up a Nostr identity to chat');
    }
    return me;
  }

  @override
  Future<List<ChatMessage>> loadMessages() async {
    final me = _identity.pubkey;
    if (me == null) return const [];
    return _store.messages(me);
  }

  @override
  Future<Map<String, int>> loadReadState() async {
    final me = _identity.pubkey;
    if (me == null) return const {};
    return _store.readState(me);
  }

  @override
  Future<void> markRead(String peer, int upToSecs) async {
    final me = _identity.pubkey;
    if (me == null) return;
    await _store.markRead(me, peer, upToSecs);
  }

  @override
  Future<ChatMessage> prepare({
    required String peer,
    required String text,
    ListingRef? listing,
  }) async {
    final me = _requireMe();
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(peer)) {
      throw const DmException('Invalid recipient');
    }
    if (peer == me) throw const DmException('You cannot message yourself');
    final content = text.trim();
    if (content.isEmpty) throw const DmException('Write a message first');
    if (content.length > maxLength) {
      throw const DmException('Message is too long');
    }
    final rumor = DmRumor.chat(
      senderPubkey: me,
      receiverPubkey: peer,
      content: content,
      createdAt: _nowSecs,
      listingAddress: listing?.address,
      subject: listing?.title,
    );
    final message = ChatMessage(
      id: rumor.id,
      peer: peer,
      sender: me,
      content: content,
      createdAt: rumor.createdAt,
      outgoing: true,
      status: ChatStatus.sending,
      listingAddress: rumor.tag('a'),
      listingTitle: rumor.tag('subject'),
      rumor: rumor.toJson(),
    );
    await _store.put(me, message);
    return message;
  }

  @override
  Future<ChatMessage> deliver(ChatMessage message) async {
    final me = _requireMe();
    if (!message.outgoing || message.rumor == null || message.sender != me) {
      return message;
    }
    var result = message.copyWith(status: ChatStatus.failed);
    try {
      final rumor = DmRumor.fromJson(message.rumor!);
      final wraps = GiftWrap.wrapForRecipientAndSelf(
        sender: _identity,
        rumor: rumor,
        recipientPubkey: message.peer,
        nowSecs: _nowSecs,
        random: _random,
      );
      final theirRelays = await _relaysOf(message.peer);
      final sent = await _relays.publish(
        wraps.toRecipient,
        relays: theirRelays ?? defaultRelays,
      );
      if (sent > 0) {
        result = message.copyWith(status: ChatStatus.sent, clearRumor: true);
        try {
          final mine = await _relaysOf(me);
          await _relays.publish(wraps.toSelf, relays: mine ?? defaultRelays);
        } catch (e) {
          LoggerService.warn('DM self-copy not published: $e');
        }
        await ChatStore.quietly(
          () => _store.addSeenWraps(me, [wraps.toSelf['id'] as String]),
        );
        await _maybePublishRelayList(me);
      } else {
        LoggerService.warn('DM not accepted by any relay');
      }
    } catch (e) {
      LoggerService.warn('DM send failed: ${e.runtimeType}');
    }
    // A relay self-copy may have been synced meanwhile; never downgrade.
    final current = await _store.message(me, message.id);
    if (current != null &&
        current.status == ChatStatus.sent &&
        result.status != ChatStatus.sent) {
      return current;
    }
    await _store.put(me, result);
    return result;
  }

  @override
  Future<DmSyncResult> sync() async {
    final me = _requireMe();
    final startedAt = _nowSecs;
    final last = await _store.lastSync(me);
    final own = await _relaysOf(me) ?? const [];
    final relays = {...own, ...defaultRelays}.toList();
    final filter = <String, dynamic>{
      'kinds': [kGiftWrapKind],
      '#p': [me],
      // Wraps carry a created_at up to 2 days in the past.
      if (last != null) 'since': last - kGiftWrapTimeJitter.inSeconds,
      'limit': fetchLimit,
    };
    List<NostrEvent>? events;
    try {
      events = await _relays.fetch(filter, relays: relays);
    } catch (e) {
      LoggerService.warn('DM fetch failed: $e');
    }
    if (events == null) return const DmSyncResult(offline: true);

    final seen = await _store.seenWraps(me);
    final processed = <String>[];
    var received = 0;
    for (final e in events) {
      if (e.kind != kGiftWrapKind || seen.contains(e.id)) continue;
      processed.add(e.id);
      try {
        final opened = GiftWrap.unwrap(recipient: _identity, giftWrap: e.toJson());
        final message = messageFromRumor(me, opened.rumor);
        if (message != null && await _store.add(me, message)) received++;
      } on GiftWrapException catch (err) {
        LoggerService.debug('Skipping gift wrap: ${err.message}');
      }
      // Unwrapping is CPU bound; let the UI breathe between events.
      await Future<void>.delayed(Duration.zero);
    }
    await _store.addSeenWraps(me, processed);
    await _store.setLastSync(me, startedAt);
    if (received > 0) LoggerService.info('Received $received new DM(s)');
    return DmSyncResult(received: received);
  }

  /// Maps a rumor to a 1:1 [ChatMessage] for [me]. Null for other kinds,
  /// group chats (more than one counterparty) and notes to self.
  static ChatMessage? messageFromRumor(String me, DmRumor rumor) {
    if (rumor.kind != kChatMessageKind) return null;
    final outgoing = rumor.pubkey == me;
    final others =
        {rumor.pubkey, ...rumor.receivers}.where((p) => p != me).toSet();
    if (others.length != 1) return null;
    if (!outgoing && !rumor.receivers.contains(me)) return null;
    final a = rumor.tag('a');
    return ChatMessage(
      id: rumor.id,
      peer: others.first,
      sender: rumor.pubkey,
      content: rumor.content,
      createdAt: rumor.createdAt,
      outgoing: outgoing,
      status: outgoing ? ChatStatus.sent : ChatStatus.received,
      listingAddress: a != null && a.startsWith('30402:') ? a : null,
      listingTitle: rumor.tag('subject'),
    );
  }

  /// [pubkey]'s kind 10050 relays; null when they have none or no relay
  /// answered (callers fall back to [defaultRelays]).
  Future<List<String>?> _relaysOf(String pubkey) async {
    final cached = _relayListCache[pubkey];
    if (cached != null) return cached.isEmpty ? null : cached;
    List<NostrEvent>? events;
    try {
      events = await _relays.fetch(
        {
          'kinds': [kDmRelayListKind],
          'authors': [pubkey],
          'limit': 5,
        },
        relays: defaultRelays,
        timeout: const Duration(seconds: 5),
      );
    } catch (e) {
      LoggerService.warn('DM relay list fetch failed: $e');
    }
    if (events == null) return null;
    final list = DmRelayList.parse(events.map((e) => e.toJson()), pubkey);
    _relayListCache[pubkey] = list;
    return list.isEmpty ? null : list;
  }

  /// Once per identity, after the first sent DM: publish a kind 10050 list
  /// with [defaultRelays] unless the user already has one.
  Future<void> _maybePublishRelayList(String me) async {
    if (!publishRelayListOnFirstSend) return;
    try {
      if (await _store.flag(me, _relayListFlag)) return;
      if (_relayListCache[me]?.isNotEmpty ?? false) {
        await _store.setFlag(me, _relayListFlag);
        return;
      }
      if (!_relayListCache.containsKey(me)) return; // lookup failed: later
      final event = _identity.signEvent(
        kind: kDmRelayListKind,
        content: '',
        tags: DmRelayList.buildTags(defaultRelays),
      );
      if (event == null) return;
      final sent = await _relays.publish(event, relays: defaultRelays);
      if (sent > 0) {
        _relayListCache[me] = List.of(defaultRelays);
        await _store.setFlag(me, _relayListFlag);
        LoggerService.info('Published DM relay list (kind 10050)');
      }
    } catch (e) {
      LoggerService.warn('DM relay list not published: $e');
    }
  }
}
