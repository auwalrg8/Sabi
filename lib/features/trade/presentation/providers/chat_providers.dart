import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';
import 'package:sabi_wallet/features/trade/data/dm_service.dart';
import 'package:sabi_wallet/features/trade/domain/chat_message.dart';
import 'package:sabi_wallet/features/trade/presentation/providers/marketplace_providers.dart';

/// NIP-17 chat service. Overridden with a fake in tests.
final dmServiceProvider = Provider<DmService>((ref) => NostrDmService());

class ChatState {
  /// All messages of the current identity, oldest first.
  final List<ChatMessage> messages;

  /// peer -> unix seconds read up to.
  final Map<String, int> readUpTo;
  final bool syncing;

  /// The last sync reached no relay.
  final bool offline;

  /// Local history has been loaded.
  final bool loaded;

  const ChatState({
    this.messages = const [],
    this.readUpTo = const {},
    this.syncing = false,
    this.offline = false,
    this.loaded = false,
  });

  ChatState copyWith({
    List<ChatMessage>? messages,
    Map<String, int>? readUpTo,
    bool? syncing,
    bool? offline,
    bool? loaded,
  }) => ChatState(
    messages: messages ?? this.messages,
    readUpTo: readUpTo ?? this.readUpTo,
    syncing: syncing ?? this.syncing,
    offline: offline ?? this.offline,
    loaded: loaded ?? this.loaded,
  );
}

/// Local chat history plus send / retry / sync. Messages are fetched from
/// relays only when [refresh] is called (screen open or pull to refresh);
/// there is no background push.
class ChatController extends StateNotifier<ChatState> {
  ChatController(this._service, {Future<void> Function()? ready})
    : _ready = ready,
      super(const ChatState()) {
    load();
  }

  final DmService _service;
  final Future<void> Function()? _ready;
  Future<void>? _sync;

  String? get myPubkey => _service.myPubkey;

  Future<void> load() async {
    try {
      await _ready?.call();
      final messages = await _service.loadMessages();
      final read = await _service.loadReadState();
      if (!mounted) return;
      state = state.copyWith(messages: messages, readUpTo: read, loaded: true);
    } catch (e) {
      LoggerService.warn('Chat history unreadable: $e');
      if (mounted) state = state.copyWith(loaded: true);
    }
  }

  /// Fetches new messages from the relays (one at a time).
  Future<void> refresh() => _sync ??= _refresh().whenComplete(() => _sync = null);

  Future<void> _refresh() async {
    if (_service.myPubkey == null) {
      await load();
      return;
    }
    state = state.copyWith(syncing: true);
    var offline = false;
    try {
      offline = (await _service.sync()).offline;
    } catch (e) {
      LoggerService.warn('Chat sync failed: $e');
      offline = true;
    }
    await load();
    if (mounted) state = state.copyWith(syncing: false, offline: offline);
  }

  /// Stores the message (shown as sending right away), then publishes it in
  /// the background. Throws [DmException] for invalid input.
  Future<ChatMessage> send({
    required String peer,
    required String text,
    ListingRef? listing,
  }) async {
    final message = await _service.prepare(
      peer: peer,
      text: text,
      listing: listing,
    );
    _upsert(message);
    unawaited(_deliver(message));
    return message;
  }

  /// Retries a failed outgoing message.
  Future<void> retry(ChatMessage message) async {
    if (message.status != ChatStatus.failed) return;
    final sending = message.copyWith(status: ChatStatus.sending);
    _upsert(sending);
    await _deliver(sending);
  }

  Future<void> _deliver(ChatMessage message) async {
    ChatMessage result;
    try {
      result = await _service.deliver(message);
    } catch (e) {
      LoggerService.warn('Chat delivery failed: $e');
      result = message.copyWith(status: ChatStatus.failed);
    }
    _upsert(result);
  }

  /// Marks everything from [peer] up to now as read.
  Future<void> markRead(String peer) async {
    int newest = 0;
    for (final m in state.messages) {
      if (m.peer == peer && m.createdAt > newest) newest = m.createdAt;
    }
    if (newest == 0 || (state.readUpTo[peer] ?? 0) >= newest) return;
    state = state.copyWith(readUpTo: {...state.readUpTo, peer: newest});
    try {
      await _service.markRead(peer, newest);
    } catch (e) {
      LoggerService.warn('Chat read state not stored: $e');
    }
  }

  void _upsert(ChatMessage m) {
    if (!mounted) return;
    final list = [
      for (final x in state.messages)
        if (x.id != m.id) x,
      m,
    ]..sort(ChatMessage.compare);
    state = state.copyWith(messages: list);
  }
}

final chatControllerProvider =
    StateNotifierProvider<ChatController, ChatState>((ref) {
      // Rebuild (reload history) when the Nostr identity changes.
      ref.watch(marketplaceIdentityProvider.select((a) => a.valueOrNull?.pubkey));
      return ChatController(
        ref.watch(dmServiceProvider),
        ready: () => ref.read(marketplaceIdentityProvider.future),
      );
    });

/// Locally blocked sellers (their chats are hidden too).
final blockedSellersProvider = FutureProvider<Set<String>>((ref) async {
  try {
    return await ref.watch(marketplacePrefsProvider).blockedSellers();
  } catch (_) {
    return const {};
  }
});

/// Conversations, newest first, without blocked pubkeys.
final chatConversationsProvider = Provider<List<ChatConversation>>((ref) {
  final state = ref.watch(chatControllerProvider);
  final blocked = ref.watch(blockedSellersProvider).valueOrNull ?? const {};
  return ChatConversation.group(
    state.messages.where((m) => !blocked.contains(m.peer)),
    state.readUpTo,
  );
});

/// Number of conversations with unread messages.
final chatUnreadCountProvider = Provider<int>(
  (ref) => ref.watch(chatConversationsProvider).where((c) => c.unread).length,
);

/// One conversation (empty when there are no messages yet).
final chatConversationProvider = Provider.family<ChatConversation, String>((
  ref,
  peer,
) {
  for (final c in ref.watch(chatConversationsProvider)) {
    if (c.peer == peer) return c;
  }
  return ChatConversation(peer: peer, messages: const [], unread: false);
});
