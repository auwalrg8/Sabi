import 'dart:async';

import 'package:hive_flutter/hive_flutter.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';
import 'package:sabi_wallet/features/trade/data/chat_notifications.dart';
import 'package:sabi_wallet/features/trade/data/chat_settings.dart';
import 'package:sabi_wallet/features/trade/data/chat_store.dart';
import 'package:sabi_wallet/features/trade/data/dm_service.dart';
import 'package:sabi_wallet/services/nostr/nip17_gift_wrap.dart';
import 'package:sabi_wallet/services/nostr/nostr_profile_service.dart';
import 'package:sabi_wallet/services/nostr/relay_pool_manager.dart';

/// WorkManager unique name / task name of the periodic message check.
const String chatMessageSyncPeriodicTask = 'chatMessageSyncPeriodicTask';

/// Background check for new NIP-17 messages (WorkManager isolate, about
/// every 15 minutes on Android when the network is connected; best effort,
/// see docs/MARKETPLACE.md). No UI imports.
///
/// Each run: reads the settings (stop if notifications are off), skips if
/// the app currently holds the chat store, loads the private key straight
/// from secure storage (stops quietly without one), opens the encrypted
/// chat store, fetches and stores new gift wraps, and shows one
/// notification per conversation with new unread messages.
class ChatBackgroundSync {
  ChatBackgroundSync._();

  /// Overall time limit of one run.
  static const Duration timeLimit = Duration(minutes: 2);

  /// Entry point from the WorkManager callback. Never throws; returns true
  /// (the task "succeeded" also when there was nothing to do).
  static Future<bool> run() async {
    RelayPoolManager? pool;
    var opened = false;
    try {
      final settingsStore = SharedPrefsChatSettingsStore();
      final settings = await settingsStore.load();
      if (!settings.notificationsEnabled) return true;

      if (await ChatStoreLock.otherHolder(ChatStoreLock.background) != null) {
        // The app is open and uses the chat store; it syncs by itself.
        LoggerService.debug('[ChatBg] App holds the chat store, skipping');
        return true;
      }

      final privateKey = await NostrProfileService.readStoredPrivateKey();
      if (privateKey == null) return true; // no (signing) identity: quietly
      final identity = PrivateKeyDmIdentity(privateKey);

      await Hive.initFlutter();
      HiveChatKeyValue.lockOwner = ChatStoreLock.background;
      HiveChatKeyValue.maxLockWait = Duration.zero;
      if (!await ChatStoreLock.acquire(ChatStoreLock.background)) return true;
      opened = true;

      pool = RelayPoolManager();
      final store = ChatStore(HiveChatKeyValue());
      final service = NostrDmService(
        identity: identity,
        store: store,
        settings: settingsStore,
        relays: RelayPoolDmClient(pool),
      );
      final notifications = await check(
        service: service,
        store: store,
        me: identity.pubkey,
        settings: settings,
      ).timeout(timeLimit);
      await ChatNotificationPresenter().show(notifications);
      return true;
    } on TimeoutException {
      LoggerService.warn('[ChatBg] Message check timed out');
      return true;
    } catch (e) {
      LoggerService.warn('[ChatBg] Message check failed: ${e.runtimeType}');
      return true;
    } finally {
      try {
        await pool?.disconnect();
      } catch (_) {}
      if (opened) await HiveChatKeyValue.close();
    }
  }

  /// Syncs with [service] and returns the notifications to show for the
  /// new unread incoming messages (empty when offline or nothing is new).
  static Future<List<ChatNotificationContent>> check({
    required DmService service,
    required ChatStore store,
    required String me,
    required ChatSettings settings,
  }) async {
    final result = await service.sync();
    if (result.offline || result.newMessages.isEmpty) return const [];
    return buildChatNotifications(
      newMessages: result.newMessages,
      readUpToSeq: await store.readState(me),
      names: await store.peerNames(me),
      previews: settings.previews,
      muted: settings.mutedPeers,
    );
  }
}
