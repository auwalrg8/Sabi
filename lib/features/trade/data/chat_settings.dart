import 'package:sabi_wallet/core/services/logger_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Device-local chat (NIP-17) settings. No UI imports: also read by the
/// background message check.
class ChatSettings {
  /// "Message notifications" as chosen by the user; null = never chosen.
  final bool? notificationsChoice;

  /// The user has sent or received at least one DM on this device.
  final bool hasActivity;

  /// "Show message previews" in notifications (default off: only who it is
  /// from, never the text).
  final bool previews;

  /// "Publish my DM relays automatically" (kind 10050 after the first sent
  /// DM; default on).
  final bool publishDmRelays;

  /// Blocked sellers (mirrored from the marketplace prefs so the background
  /// check, which must not open that box, can skip their messages).
  final Set<String> mutedPeers;

  const ChatSettings({
    this.notificationsChoice,
    this.hasActivity = false,
    this.previews = false,
    this.publishDmRelays = true,
    this.mutedPeers = const {},
  });

  /// Notifications are on when the user switched them on, or by default once
  /// they have sent or received a DM.
  bool get notificationsEnabled => notificationsChoice ?? hasActivity;

  ChatSettings copyWith({
    bool? notificationsChoice,
    bool? hasActivity,
    bool? previews,
    bool? publishDmRelays,
    Set<String>? mutedPeers,
  }) => ChatSettings(
    notificationsChoice: notificationsChoice ?? this.notificationsChoice,
    hasActivity: hasActivity ?? this.hasActivity,
    previews: previews ?? this.previews,
    publishDmRelays: publishDmRelays ?? this.publishDmRelays,
    mutedPeers: mutedPeers ?? this.mutedPeers,
  );
}

abstract class ChatSettingsStore {
  Future<ChatSettings> load();
  Future<void> setNotifications(bool on);
  Future<void> setPreviews(bool on);
  Future<void> setPublishDmRelays(bool on);
  Future<void> setMutedPeers(Set<String> peers);

  /// Records that the user sent or received a DM (turns notifications on by
  /// default unless the user chose otherwise).
  Future<void> markActivity();
}

/// [ChatSettingsStore] in SharedPreferences (re-read on every [load], so the
/// background isolate and the app see each other's changes).
class SharedPrefsChatSettingsStore implements ChatSettingsStore {
  static const String _notifications = 'trade_chat_notifications';
  static const String _activity = 'trade_chat_has_activity';
  static const String _previews = 'trade_chat_notification_previews';
  static const String _publishRelays = 'trade_chat_publish_dm_relays';
  static const String _muted = 'trade_chat_muted_peers';

  Future<SharedPreferences> _prefs() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    return prefs;
  }

  @override
  Future<ChatSettings> load() async {
    try {
      final p = await _prefs();
      return ChatSettings(
        notificationsChoice: p.getBool(_notifications),
        hasActivity: p.getBool(_activity) ?? false,
        previews: p.getBool(_previews) ?? false,
        publishDmRelays: p.getBool(_publishRelays) ?? true,
        mutedPeers: (p.getStringList(_muted) ?? const []).toSet(),
      );
    } catch (e) {
      LoggerService.warn('Chat settings unavailable: ${e.runtimeType}');
      return const ChatSettings();
    }
  }

  Future<void> _set(String key, bool value) async =>
      (await _prefs()).setBool(key, value);

  @override
  Future<void> setNotifications(bool on) => _set(_notifications, on);

  @override
  Future<void> setPreviews(bool on) => _set(_previews, on);

  @override
  Future<void> setPublishDmRelays(bool on) => _set(_publishRelays, on);

  @override
  Future<void> setMutedPeers(Set<String> peers) async {
    final p = await _prefs();
    final sorted = peers.toList()..sort();
    final current = p.getStringList(_muted) ?? const [];
    if (current.join(',') == sorted.join(',')) return;
    await p.setStringList(_muted, sorted);
  }

  @override
  Future<void> markActivity() async {
    final p = await _prefs();
    if (p.getBool(_activity) != true) await p.setBool(_activity, true);
  }
}

/// In-memory [ChatSettingsStore] (tests).
class MemoryChatSettingsStore implements ChatSettingsStore {
  MemoryChatSettingsStore([this.value = const ChatSettings()]);

  ChatSettings value;

  @override
  Future<ChatSettings> load() async => value;

  @override
  Future<void> setNotifications(bool on) async =>
      value = value.copyWith(notificationsChoice: on);

  @override
  Future<void> setPreviews(bool on) async =>
      value = value.copyWith(previews: on);

  @override
  Future<void> setPublishDmRelays(bool on) async =>
      value = value.copyWith(publishDmRelays: on);

  @override
  Future<void> setMutedPeers(Set<String> peers) async =>
      value = value.copyWith(mutedPeers: Set.of(peers));

  @override
  Future<void> markActivity() async =>
      value = value.copyWith(hasActivity: true);
}
