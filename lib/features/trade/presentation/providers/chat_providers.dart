import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';
import 'package:sabi_wallet/features/trade/data/chat_background_scheduler.dart';
import 'package:sabi_wallet/features/trade/data/chat_settings.dart';
import 'package:sabi_wallet/features/trade/data/dm_service.dart';
import 'package:sabi_wallet/features/trade/domain/chat_message.dart';
import 'package:sabi_wallet/features/trade/presentation/providers/marketplace_providers.dart';
import 'package:sabi_wallet/services/nostr/models/models.dart';

/// Chat settings storage. Overridden in tests.
final chatSettingsStoreProvider = Provider<ChatSettingsStore>(
  (ref) => SharedPrefsChatSettingsStore(),
);

/// Background message check scheduler. Overridden in tests.
final chatBackgroundSchedulerProvider = Provider<ChatBackgroundScheduler>(
  (ref) => WorkmanagerChatScheduler(),
);

/// NIP-17 chat service. Overridden with a fake in tests.
final dmServiceProvider = Provider<DmService>(
  (ref) => NostrDmService(settings: ref.watch(chatSettingsStoreProvider)),
);

/// Chat settings (Chat settings sheet) and the background check schedule
/// that follows "Message notifications". State is null until loaded.
class ChatSettingsController extends StateNotifier<ChatSettings?> {
  ChatSettingsController(this._store, this._scheduler) : super(null) {
    load();
  }

  final ChatSettingsStore _store;
  final ChatBackgroundScheduler _scheduler;

  /// Re-reads the settings (they also change from the DM service, e.g. the
  /// first DM turns notifications on by default) and applies the schedule.
  Future<void> load() async {
    final settings = await _store.load();
    if (!mounted) return;
    state = settings;
    await _apply(settings.notificationsEnabled);
  }

  Future<void> _apply(bool enabled) async {
    try {
      await _scheduler.apply(enabled);
    } catch (e) {
      LoggerService.warn('Chat schedule not applied: ${e.runtimeType}');
    }
  }

  Future<void> setNotifications(bool on) async {
    state = (state ?? const ChatSettings()).copyWith(notificationsChoice: on);
    await _store.setNotifications(on);
    if (on) await _scheduler.requestPermission();
    await _apply(on);
  }

  Future<void> setPreviews(bool on) async {
    state = (state ?? const ChatSettings()).copyWith(previews: on);
    await _store.setPreviews(on);
  }

  Future<void> setPublishDmRelays(bool on) async {
    state = (state ?? const ChatSettings()).copyWith(publishDmRelays: on);
    await _store.setPublishDmRelays(on);
  }
}

final chatSettingsControllerProvider =
    StateNotifierProvider<ChatSettingsController, ChatSettings?>(
      (ref) => ChatSettingsController(
        ref.watch(chatSettingsStoreProvider),
        ref.watch(chatBackgroundSchedulerProvider),
      ),
    );

class ChatState {
  /// All messages of the current identity, oldest first.
  final List<ChatMessage> messages;

  /// peer -> highest local sequence number ([ChatMessage.seq]) seen.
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

/// Local chat history plus send / retry / sync. In the app, messages are
/// fetched from relays when [refresh] is called (Messages / thread opened,
/// pull to refresh, app resumed on the Trade tab). While the app is closed a
/// best-effort periodic background check stores new messages; [load] picks
/// them up. There is no real-time push.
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

  /// Marks every message stored so far in the conversation with [peer] as
  /// seen (read mark = its highest local sequence number). Call when the
  /// thread is visible and scrolled to the newest message.
  Future<void> markRead(String peer) async {
    var newest = 0;
    for (final m in state.messages) {
      if (m.peer == peer && m.seq > newest) newest = m.seq;
    }
    if (newest == 0 || (state.readUpTo[peer] ?? 0) >= newest) return;
    state = state.copyWith(readUpTo: {...state.readUpTo, peer: newest});
    try {
      await _service.markRead(peer, newest);
    } catch (e) {
      LoggerService.warn('Chat read state not stored: ${e.runtimeType}');
    }
  }

  final Set<String> _namedPeers = {};

  /// Remembers [peer]'s display name for notifications (once per session).
  Future<void> rememberName(String peer, String name) async {
    if (name.trim().isEmpty || !_namedPeers.add('$peer|$name')) return;
    try {
      await _service.rememberPeerName(peer, name);
    } catch (e) {
      LoggerService.warn('Chat peer name not stored: ${e.runtimeType}');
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
      // Mirror blocked sellers for the background check (no notifications
      // from them).
      ref.listen<AsyncValue<Set<String>>>(blockedSellersProvider, (_, next) {
        final blocked = next.valueOrNull;
        if (blocked == null) return;
        ref
            .read(chatSettingsStoreProvider)
            .setMutedPeers(blocked)
            .catchError((Object e) {
              LoggerService.warn('Muted peers not stored: ${e.runtimeType}');
            });
      }, fireImmediately: true);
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

/// Total unread incoming messages across conversations (badge count on
/// Messages and on the Trade tab).
final chatUnreadCountProvider = Provider<int>(
  (ref) => ref
      .watch(chatConversationsProvider)
      .fold(0, (sum, c) => sum + c.unreadCount),
);

/// One conversation (empty when there are no messages yet).
final chatConversationProvider = Provider.family<ChatConversation, String>((
  ref,
  peer,
) {
  for (final c in ref.watch(chatConversationsProvider)) {
    if (c.peer == peer) return c;
  }
  return ChatConversation(peer: peer, messages: const []);
});

/// The peer's real profile name (not an npub fallback), or null.
String? profileName(NostrProfile? p) {
  final display = p?.displayName?.trim();
  if (display != null && display.isNotEmpty) return display;
  final name = p?.name?.trim();
  return name != null && name.isNotEmpty ? name : null;
}

/// Call from build: once [peer]'s profile is loaded, remembers its name in
/// the encrypted chat store so notifications can show it without fetching
/// profiles (deduplicated per session).
void rememberPeerName(WidgetRef ref, String peer) {
  final name = profileName(ref.watch(sellerProfileProvider(peer)).valueOrNull);
  if (name == null) return;
  final chat = ref.read(chatControllerProvider.notifier);
  Future.microtask(() => chat.rememberName(peer, name));
}
