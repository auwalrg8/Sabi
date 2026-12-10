import 'dart:convert';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';
import 'package:sabi_wallet/features/trade/domain/chat_message.dart';
import 'package:sabi_wallet/services/nostr/nostr_profile_service.dart';

/// Android channel for chat notifications ("Messages").
const String kChatChannelId = 'sabi_wallet_messages';
const String kChatChannelName = 'Messages';
const String kChatChannelDescription = 'New private messages in Trade';

/// Notification tap payload action that opens Trade > Messages.
const String kOpenMessagesAction = 'open_messages';

/// Tap payload of chat notifications (no peer or content in it).
String chatNotificationPayload() =>
    jsonEncode({'type': 'chat_message', 'action': kOpenMessagesAction});

/// True for a tapped notification that should open Trade > Messages.
bool isOpenMessagesPayload(Map<String, dynamic>? data) =>
    data != null &&
    (data['action'] == kOpenMessagesAction || data['type'] == 'chat_message');

/// One notification for one conversation.
class ChatNotificationContent {
  final int id;
  final String title;
  final String body;
  const ChatNotificationContent({
    required this.id,
    required this.title,
    required this.body,
  });
}

/// `npub1abcd…wxyz` for a hex pubkey (no UI dependencies).
String chatShortNpub(String pubkeyHex) {
  final npub = NostrProfileService.hexToNpub(pubkeyHex) ?? pubkeyHex;
  if (npub.length <= 20) return npub;
  return '${npub.substring(0, 10)}…${npub.substring(npub.length - 6)}';
}

/// Stable notification id per conversation, so a newer check replaces the
/// previous notification of the same chat instead of stacking.
int chatNotificationId(String peer) {
  final head = peer.length >= 7 ? peer.substring(0, 7) : peer.padRight(7, '0');
  return 0x10000000 + (int.tryParse(head, radix: 16) ?? peer.hashCode & 0xfffffff);
}

/// Builds one notification per conversation with new unread incoming
/// messages in [newMessages] (from one background check).
///
/// Without [previews] the text never contains message content: "New
/// message from NAME", where the name comes only from [names] (the local
/// cache) and otherwise is a short npub. [muted] peers (blocked sellers) are
/// skipped.
List<ChatNotificationContent> buildChatNotifications({
  required Iterable<ChatMessage> newMessages,
  required Map<String, int> readUpToSeq,
  required Map<String, String> names,
  required bool previews,
  Set<String> muted = const {},
}) {
  final byPeer = <String, List<ChatMessage>>{};
  for (final m in newMessages) {
    if (m.outgoing || muted.contains(m.peer)) continue;
    if (m.seq <= (readUpToSeq[m.peer] ?? 0)) continue;
    (byPeer[m.peer] ??= []).add(m);
  }
  final out = <ChatNotificationContent>[];
  for (final e in byPeer.entries) {
    final messages = e.value..sort(ChatMessage.compare);
    final name = names[e.key]?.trim();
    final who = name == null || name.isEmpty ? chatShortNpub(e.key) : name;
    final count = messages.length;
    final String body;
    if (previews) {
      final text = messages.last.content.replaceAll(RegExp(r'\s+'), ' ').trim();
      final clipped = text.length > 140 ? '${text.substring(0, 140)}…' : text;
      body = count > 1 ? '($count) $clipped' : clipped;
    } else {
      body =
          count > 1
              ? '$count new messages. Tap to read them.'
              : 'Tap to read it.';
    }
    out.add(
      ChatNotificationContent(
        id: chatNotificationId(e.key),
        title: 'New message from $who',
        body: body,
      ),
    );
  }
  return out;
}

/// Shows chat notifications with flutter_local_notifications on the
/// "Messages" channel. Works in the background isolate.
class ChatNotificationPresenter {
  ChatNotificationPresenter([FlutterLocalNotificationsPlugin? plugin])
    : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  final FlutterLocalNotificationsPlugin _plugin;
  bool _initialized = false;

  Future<void> _init() async {
    if (_initialized) return;
    const settings = InitializationSettings(
      android: AndroidInitializationSettings('ic_notification'),
      iOS: DarwinInitializationSettings(),
    );
    await _plugin.initialize(settings);
    _initialized = true;
  }

  Future<void> show(List<ChatNotificationContent> notifications) async {
    if (notifications.isEmpty) return;
    try {
      await _init();
      const details = NotificationDetails(
        android: AndroidNotificationDetails(
          kChatChannelId,
          kChatChannelName,
          channelDescription: kChatChannelDescription,
          importance: Importance.high,
          priority: Priority.high,
          icon: 'ic_notification',
          category: AndroidNotificationCategory.message,
          visibility: NotificationVisibility.private,
        ),
        iOS: DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: true,
        ),
      );
      for (final n in notifications) {
        await _plugin.show(
          n.id,
          n.title,
          n.body,
          details,
          payload: chatNotificationPayload(),
        );
      }
      LoggerService.debug('Chat notifications shown: ${notifications.length}');
    } catch (e) {
      LoggerService.warn('Chat notification failed: ${e.runtimeType}');
    }
  }
}
