import 'package:sabi_wallet/features/trade/data/dm_service.dart';
import 'package:sabi_wallet/features/trade/domain/chat_message.dart';

/// In-memory [DmService] for widget tests (no crypto, no network).
class FakeDmService implements DmService {
  FakeDmService({
    this.myPubkey,
    List<ChatMessage>? messages,
    Map<String, int>? read,
    this.failDeliveries = 0,
  }) : messages = messages ?? [],
       read = read ?? {};

  @override
  final String? myPubkey;
  final List<ChatMessage> messages;
  final Map<String, int> read;

  /// The next N deliveries fail.
  int failDeliveries;

  final List<({String peer, String text, ListingRef? listing})> prepared = [];
  final List<String> delivered = [];
  int syncs = 0;

  @override
  Future<List<ChatMessage>> loadMessages() async =>
      List.of(messages)..sort(ChatMessage.compare);

  @override
  Future<Map<String, int>> loadReadState() async => Map.of(read);

  @override
  Future<void> markRead(String peer, int upToSecs) async =>
      read[peer] = upToSecs;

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
    return const DmSyncResult();
  }
}
