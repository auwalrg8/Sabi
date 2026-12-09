import 'package:sabi_wallet/features/trade/data/chat_background_scheduler.dart';
import 'package:sabi_wallet/features/trade/data/dm_service.dart';
import 'package:sabi_wallet/features/trade/domain/chat_message.dart';

/// In-memory [DmService] for widget tests (no crypto, no network).
///
/// Like the real store it assigns local sequence numbers: messages passed
/// to the constructor without a seq get 1, 2, ... in list order; later ones
/// continue from there.
class FakeDmService implements DmService {
  FakeDmService({
    this.myPubkey,
    List<ChatMessage>? messages,
    Map<String, int>? read,
    this.failDeliveries = 0,
  }) : messages = [],
       read = read ?? {} {
    for (final m in messages ?? const <ChatMessage>[]) {
      this.messages.add(m.seq > 0 ? m : m.copyWith(seq: ++_seq));
      if (m.seq > _seq) _seq = m.seq;
    }
  }

  @override
  final String? myPubkey;
  final List<ChatMessage> messages;

  /// peer -> read up to seq.
  final Map<String, int> read;
  final Map<String, String> names = {};
  int _seq = 0;

  /// The next N deliveries fail.
  int failDeliveries;

  final List<({String peer, String text, ListingRef? listing})> prepared = [];
  final List<String> delivered = [];
  int syncs = 0;

  /// Messages "arriving from relays" on the next [sync].
  final List<ChatMessage> incoming = [];

  @override
  Future<List<ChatMessage>> loadMessages() async =>
      List.of(messages)..sort(ChatMessage.compare);

  @override
  Future<Map<String, int>> loadReadState() async => Map.of(read);

  @override
  Future<void> markRead(String peer, int upToSeq) async {
    if ((read[peer] ?? 0) < upToSeq) read[peer] = upToSeq;
  }

  @override
  Future<Map<String, String>> peerNames() async => Map.of(names);

  @override
  Future<void> rememberPeerName(String peer, String name) async =>
      names[peer] = name;

  @override
  Future<ChatMessage> prepare({
    required String peer,
    required String text,
    ListingRef? listing,
  }) async {
    if (myPubkey == null) throw const DmException('No identity');
    prepared.add((peer: peer, text: text, listing: listing));
    final m = ChatMessage(
      id: 'msg${prepared.length}',
      peer: peer,
      sender: myPubkey!,
      content: text.trim(),
      createdAt: DateTime.now().millisecondsSinceEpoch ~/ 1000,
      outgoing: true,
      status: ChatStatus.sending,
      listingAddress: listing?.address,
      listingTitle: listing?.title,
      rumor: const {'kind': 14},
      seq: ++_seq,
    );
    messages.add(m);
    return m;
  }

  @override
  Future<ChatMessage> deliver(ChatMessage message) async {
    delivered.add(message.id);
    final ok = failDeliveries <= 0;
    if (!ok) failDeliveries--;
    final result = message.copyWith(
      status: ok ? ChatStatus.sent : ChatStatus.failed,
    );
    messages
      ..removeWhere((m) => m.id == message.id)
      ..add(result);
    return result;
  }

  @override
  Future<DmSyncResult> sync() async {
    syncs++;
    final added = <ChatMessage>[];
    for (final m in incoming) {
      if (messages.any((x) => x.id == m.id)) continue;
      final stored = m.copyWith(seq: ++_seq);
      messages.add(stored);
      added.add(stored);
    }
    incoming.clear();
    return DmSyncResult(newMessages: added);
  }
}

/// Records schedule changes instead of using WorkManager.
class FakeChatScheduler implements ChatBackgroundScheduler {
  final List<bool> applied = [];
  int permissionRequests = 0;

  @override
  Future<void> apply(bool enabled) async => applied.add(enabled);

  @override
  Future<bool> requestPermission() async {
    permissionRequests++;
    return true;
  }
}
