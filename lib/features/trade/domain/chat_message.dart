/// Local model for NIP-17 private chats in the Trade tab.
library;

enum ChatStatus {
  /// Outgoing, being encrypted / published.
  sending,

  /// Outgoing, accepted by at least one relay (or seen again via the
  /// self-copy).
  sent,

  /// Outgoing, no relay took it. Can be retried.
  failed,

  /// Incoming.
  received,
}

/// A listing a message is about: `a` tag (`30402:<pubkey>:<d>`) and the
/// `subject` tag (listing title).
class ListingRef {
  final String address;
  final String? title;
  const ListingRef({required this.address, this.title});

  /// Seller pubkey and `d` from [address], or null when it is not a
  /// `30402:<pubkey>:<d>` address.
  ({String pubkey, String d})? get coordinates {
    final parts = address.split(':');
    if (parts.length < 3 || parts[0] != '30402') return null;
    final d = parts.sublist(2).join(':');
    if (parts[1].length != 64 || d.isEmpty) return null;
    return (pubkey: parts[1], d: d);
  }
}

/// One chat message, keyed by the NIP-17 rumor id (dedupe key).
class ChatMessage {
  /// Rumor (kind 14) id.
  final String id;

  /// Counterparty hex pubkey (the conversation key).
  final String peer;

  /// Author hex pubkey.
  final String sender;
  final String content;

  /// Rumor `created_at` (real send time, unix seconds).
  final int createdAt;
  final bool outgoing;
  final ChatStatus status;
  final String? listingAddress;
  final String? listingTitle;

  /// Unsigned rumor JSON, kept only for outgoing messages that are not sent
  /// yet (so they can be retried).
  final Map<String, dynamic>? rumor;

  /// Local receive order: a per-identity, monotonically increasing number
  /// assigned when the message is first stored (0 = not stored yet). Read
  /// state is based on it, not on [createdAt]: NIP-17 messages can arrive
  /// late (relays, other devices) with an older rumor timestamp, and must
  /// still count as unread.
  final int seq;

  const ChatMessage({
    required this.id,
    required this.peer,
    required this.sender,
    required this.content,
    required this.createdAt,
    required this.outgoing,
    required this.status,
    this.listingAddress,
    this.listingTitle,
    this.rumor,
    this.seq = 0,
  });

  ListingRef? get listing =>
      listingAddress == null || listingAddress!.isEmpty
          ? null
          : ListingRef(address: listingAddress!, title: listingTitle);

  DateTime get time => DateTime.fromMillisecondsSinceEpoch(createdAt * 1000);

  ChatMessage copyWith({
    ChatStatus? status,
    Map<String, dynamic>? rumor,
    bool clearRumor = false,
    int? seq,
  }) => ChatMessage(
    id: id,
    peer: peer,
    sender: sender,
    content: content,
    createdAt: createdAt,
    outgoing: outgoing,
    status: status ?? this.status,
    listingAddress: listingAddress,
    listingTitle: listingTitle,
    rumor: clearRumor ? null : (rumor ?? this.rumor),
    seq: seq ?? this.seq,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'peer': peer,
    'sender': sender,
    'content': content,
    'created_at': createdAt,
    'outgoing': outgoing,
    'status': status.name,
    if (listingAddress != null) 'a': listingAddress,
    if (listingTitle != null) 'subject': listingTitle,
    if (rumor != null) 'rumor': rumor,
    if (seq > 0) 'seq': seq,
  };

  /// Null when the stored map is unreadable.
  static ChatMessage? fromJson(Map<dynamic, dynamic> json) {
    try {
      final rumor = json['rumor'];
      return ChatMessage(
        id: json['id'] as String,
        peer: json['peer'] as String,
        sender: json['sender'] as String,
        content: json['content'] as String,
        createdAt: json['created_at'] as int,
        outgoing: json['outgoing'] as bool,
        status: ChatStatus.values.firstWhere(
          (s) => s.name == json['status'],
          orElse: () => ChatStatus.received,
        ),
        listingAddress: json['a'] as String?,
        listingTitle: json['subject'] as String?,
        rumor: rumor is Map ? _deepCopy(rumor) : null,
        seq: json['seq'] is int ? json['seq'] as int : 0,
      );
    } catch (_) {
      return null;
    }
  }

  /// Hive returns `Map<dynamic, dynamic>` / `List<dynamic>`; convert back to
  /// JSON-shaped types.
  static Map<String, dynamic> _deepCopy(Map<dynamic, dynamic> m) =>
      jsonShape(m) as Map<String, dynamic>;

  static Object? jsonShape(Object? v) {
    if (v is Map) {
      return <String, dynamic>{
        for (final e in v.entries) '${e.key}': jsonShape(e.value),
      };
    }
    if (v is List) return [for (final x in v) jsonShape(x)];
    return v;
  }

  /// Oldest first, ties by id.
  static int compare(ChatMessage a, ChatMessage b) {
    final c = a.createdAt.compareTo(b.createdAt);
    return c != 0 ? c : a.id.compareTo(b.id);
  }
}

/// All messages with one counterparty.
class ChatConversation {
  final String peer;

  /// Oldest first.
  final List<ChatMessage> messages;

  /// Incoming messages the user has not seen yet.
  final int unreadCount;

  const ChatConversation({
    required this.peer,
    required this.messages,
    this.unreadCount = 0,
  });

  bool get unread => unreadCount > 0;

  /// Highest local [ChatMessage.seq] in the conversation (0 when empty).
  int get maxSeq {
    var max = 0;
    for (final m in messages) {
      if (m.seq > max) max = m.seq;
    }
    return max;
  }

  ChatMessage get last => messages.last;

  /// The most recent listing referenced in this conversation.
  ListingRef? get listing {
    for (final m in messages.reversed) {
      final l = m.listing;
      if (l != null) return l;
    }
    return null;
  }

  /// Groups [messages] by peer, newest conversation first. Unread = incoming
  /// messages whose local [ChatMessage.seq] is above the conversation's read
  /// mark in [readUpToSeq] (per peer). Sent messages never count.
  static List<ChatConversation> group(
    Iterable<ChatMessage> messages,
    Map<String, int> readUpToSeq,
  ) {
    final byPeer = <String, List<ChatMessage>>{};
    for (final m in messages) {
      (byPeer[m.peer] ??= []).add(m);
    }
    final out = [
      for (final e in byPeer.entries)
        ChatConversation(
          peer: e.key,
          messages: e.value..sort(ChatMessage.compare),
          unreadCount: countUnread(e.value, readUpToSeq[e.key] ?? 0),
        ),
    ]..sort((a, b) => ChatMessage.compare(b.last, a.last));
    return out;
  }

  /// Incoming messages in [messages] with a seq above [readUpToSeq].
  static int countUnread(Iterable<ChatMessage> messages, int readUpToSeq) =>
      messages.where((m) => !m.outgoing && m.seq > readUpToSeq).length;
}
