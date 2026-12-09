import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';
import 'package:sabi_wallet/features/trade/domain/chat_message.dart';

/// Minimal key-value backend for [ChatStore] (Hive in the app, memory in
/// tests).
abstract class ChatKeyValue {
  Future<Object?> get(String key);
  Future<void> put(String key, Object? value);
  Future<Iterable<String>> keys();
}

/// In-memory [ChatKeyValue] (tests).
class MemoryChatKeyValue implements ChatKeyValue {
  final Map<String, Object?> data = {};

  @override
  Future<Object?> get(String key) async => data[key];

  @override
  Future<void> put(String key, Object? value) async => data[key] = value;

  @override
  Future<Iterable<String>> keys() async => data.keys.toList();
}

/// Encrypted Hive box `trade_chat`. Follows the app's existing pattern for
/// sensitive boxes (`sabi_secure`, Breez): an AES key generated with
/// [Hive.generateSecureKey] and kept in the platform secure storage.
class HiveChatKeyValue implements ChatKeyValue {
  static const String boxName = 'trade_chat';
  static const String _keyName = 'trade_chat_hive_encryption_key';
  static const FlutterSecureStorage _secure = FlutterSecureStorage();

  Future<Box>? _box;

  Future<Box> _open() => _box ??= _openBox();

  static Future<Box> _openBox() async {
    final key = await _encryptionKey();
    return Hive.openBox(boxName, encryptionCipher: HiveAesCipher(key));
  }

  static Future<List<int>> _encryptionKey() async {
    final existing = await _secure.read(key: _keyName);
    if (existing != null && existing.isNotEmpty) {
      final bytes = base64Decode(existing);
      if (bytes.length == 32) return bytes;
    }
    final key = Hive.generateSecureKey();
    await _secure.write(key: _keyName, value: base64Encode(key));
    return key;
  }

  @override
  Future<Object?> get(String key) async => (await _open()).get(key);

  @override
  Future<void> put(String key, Object? value) async =>
      (await _open()).put(key, value);

  @override
  Future<Iterable<String>> keys() async =>
      (await _open()).keys.whereType<String>().toList();
}

/// Local chat history, scoped per own pubkey ([owner]) so switching Nostr
/// identities never mixes conversations.
///
/// Messages are deduplicated by rumor id.
class ChatStore {
  ChatStore(this._kv);

  final ChatKeyValue _kv;

  /// Max wrap ids remembered as already processed.
  static const int maxSeenWraps = 5000;

  static String _msgPrefix(String owner) => 'msg|$owner|';
  static String _msgKey(String owner, String id) => '${_msgPrefix(owner)}$id';
  static String _metaKey(String owner, String name) => 'meta|$owner|$name';

  Future<List<ChatMessage>> messages(String owner) async {
    final prefix = _msgPrefix(owner);
    final out = <ChatMessage>[];
    for (final k in await _kv.keys()) {
      if (!k.startsWith(prefix)) continue;
      final raw = await _kv.get(k);
      final m = raw is Map ? ChatMessage.fromJson(raw) : null;
      if (m != null) out.add(m);
    }
    return out..sort(ChatMessage.compare);
  }

  Future<ChatMessage?> message(String owner, String id) async {
    final raw = await _kv.get(_msgKey(owner, id));
    return raw is Map ? ChatMessage.fromJson(raw) : null;
  }

  /// Stores [m] if its rumor id is new and returns true. For a known id,
  /// returns false; a relay copy of one of our own messages (status
  /// [ChatStatus.sent]) upgrades a local sending/failed copy to sent.
  Future<bool> add(String owner, ChatMessage m) async {
    final existing = await message(owner, m.id);
    if (existing == null) {
      await put(owner, m);
      return true;
    }
    if (m.status == ChatStatus.sent &&
        (existing.status == ChatStatus.sending ||
            existing.status == ChatStatus.failed)) {
      await put(
        owner,
        existing.copyWith(status: ChatStatus.sent, clearRumor: true),
      );
    }
    return false;
  }

  /// Writes [m], replacing any message with the same id.
  Future<void> put(String owner, ChatMessage m) =>
      _kv.put(_msgKey(owner, m.id), m.toJson());

  /// Read marks: peer -> unix seconds of the newest message seen.
  Future<Map<String, int>> readState(String owner) async {
    final raw = await _kv.get(_metaKey(owner, 'read'));
    if (raw is! Map) return {};
    return {
      for (final e in raw.entries)
        if (e.value is int) '${e.key}': e.value as int,
    };
  }

  Future<void> markRead(String owner, String peer, int upTo) async {
    final state = await readState(owner);
    if ((state[peer] ?? 0) >= upTo) return;
    state[peer] = upTo;
    await _kv.put(_metaKey(owner, 'read'), state);
  }

  Future<int?> lastSync(String owner) async {
    final v = await _kv.get(_metaKey(owner, 'last_sync'));
    return v is int ? v : null;
  }

  Future<void> setLastSync(String owner, int secs) =>
      _kv.put(_metaKey(owner, 'last_sync'), secs);

  Future<Set<String>> seenWraps(String owner) async {
    final v = await _kv.get(_metaKey(owner, 'seen_wraps'));
    return v is List ? v.whereType<String>().toSet() : <String>{};
  }

  Future<void> addSeenWraps(String owner, Iterable<String> ids) async {
    if (ids.isEmpty) return;
    final v = await _kv.get(_metaKey(owner, 'seen_wraps'));
    final list = v is List ? v.whereType<String>().toList() : <String>[];
    final known = list.toSet();
    for (final id in ids) {
      if (known.add(id)) list.add(id);
    }
    final capped =
        list.length > maxSeenWraps
            ? list.sublist(list.length - maxSeenWraps)
            : list;
    await _kv.put(_metaKey(owner, 'seen_wraps'), capped);
  }

  Future<bool> flag(String owner, String name) async =>
      (await _kv.get(_metaKey(owner, 'flag_$name'))) == true;

  Future<void> setFlag(String owner, String name) =>
      _kv.put(_metaKey(owner, 'flag_$name'), true);

  /// Logs and swallows storage errors for best-effort writes.
  static Future<void> quietly(Future<void> Function() op) async {
    try {
      await op();
    } catch (e) {
      LoggerService.warn('Chat store write failed: $e');
    }
  }
}
