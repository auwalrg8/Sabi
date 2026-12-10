import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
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

/// Cross-isolate guard for the `trade_chat` Hive box.
///
/// Hive is not safe for two isolates writing the same box, and the
/// background message check (WorkManager isolate) can run while the app is
/// alive. Whoever opens the box records itself here (SharedPreferences,
/// re-read on every check) and refreshes a heartbeat while it keeps the box
/// open; the other side waits or skips. The app releases it when it goes to
/// the background. Best effort (check-then-write, not atomic), with a stale
/// timeout in case an isolate dies while holding it.
class ChatStoreLock {
  ChatStoreLock._();

  static const String ui = 'ui';
  static const String background = 'bg';
  static const String _holderKey = 'trade_chat_lock_holder';
  static const String _atKey = 'trade_chat_lock_at';

  /// A holder that has not refreshed its heartbeat for this long is ignored.
  static const Duration staleAfter = Duration(seconds: 45);
  static const Duration heartbeat = Duration(seconds: 15);

  static Future<SharedPreferences> _prefs() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    return prefs;
  }

  /// Who else holds the box right now (fresh heartbeat), or null.
  static Future<String?> otherHolder(String me) async {
    final prefs = await _prefs();
    final holder = prefs.getString(_holderKey);
    final at = prefs.getInt(_atKey) ?? 0;
    if (holder == null || holder == me) return null;
    final age = DateTime.now().millisecondsSinceEpoch - at;
    return age > staleAfter.inMilliseconds ? null : holder;
  }

  /// Takes the lock for [me]. Waits (polling) while another isolate holds it,
  /// up to [maxWait]; returns false if it is still held then.
  static Future<bool> acquire(
    String me, {
    Duration maxWait = Duration.zero,
  }) async {
    final deadline = DateTime.now().add(maxWait);
    while (await otherHolder(me) != null) {
      if (DateTime.now().isAfter(deadline)) return false;
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    await touch(me);
    return true;
  }

  static Future<void> touch(String me) async {
    final prefs = await _prefs();
    await prefs.setString(_holderKey, me);
    await prefs.setInt(_atKey, DateTime.now().millisecondsSinceEpoch);
  }

  static Future<void> release(String me) async {
    final prefs = await _prefs();
    if (prefs.getString(_holderKey) != me) return;
    await prefs.remove(_holderKey);
    await prefs.remove(_atKey);
  }
}

/// Encrypted Hive box `trade_chat`. Follows the app's existing pattern for
/// sensitive boxes (`sabi_secure`, Breez): an AES key generated with
/// [Hive.generateSecureKey] and kept in the platform secure storage.
///
/// The box is shared per isolate (static) and guarded by [ChatStoreLock]:
/// the app closes it when it goes to the background ([suspend]) so the
/// background message check can use it.
class HiveChatKeyValue implements ChatKeyValue {
  static const String boxName = 'trade_chat';
  static const String _keyName = 'trade_chat_hive_encryption_key';
  static const FlutterSecureStorage _secure = FlutterSecureStorage();

  /// [ChatStoreLock] owner name of this isolate.
  static String lockOwner = ChatStoreLock.ui;

  /// How long the app waits for the background check to finish with the box.
  static Duration maxLockWait = const Duration(seconds: 90);

  static Future<Box>? _box;
  static Timer? _heartbeat;
  static Timer? _idleClose;
  static bool _suspended = false;

  Future<Box> _open() {
    _idleClose?.cancel();
    return _box ??= _openBox().catchError((Object e) {
      _box = null;
      throw e;
    });
  }

  static Future<Box> _openBox() async {
    try {
      final ok = await ChatStoreLock.acquire(lockOwner, maxWait: maxLockWait);
      if (!ok) {
        // The background check never opens the box while the app holds it.
        if (lockOwner != ChatStoreLock.ui) {
          throw StateError('Chat store in use by the app');
        }
        LoggerService.warn('Chat store lock still held; opening anyway');
      }
      _heartbeat?.cancel();
      _heartbeat = Timer.periodic(
        ChatStoreLock.heartbeat,
        (_) => ChatStoreLock.touch(lockOwner).catchError((_) {}),
      );
    } on StateError {
      rethrow;
    } catch (e) {
      // SharedPreferences unavailable: proceed without the guard.
      LoggerService.warn('Chat store lock unavailable: ${e.runtimeType}');
    }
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

  /// While suspended, the box is closed again shortly after each use.
  void _afterUse() {
    if (!_suspended) return;
    _idleClose?.cancel();
    _idleClose = Timer(const Duration(seconds: 5), close);
  }

  /// App went to the background: close the box and release the lock so the
  /// background check can run. Later uses reopen it (and close it again).
  static Future<void> suspend() async {
    _suspended = true;
    await close();
  }

  /// App is in the foreground again; the box is reopened on the next use.
  static void resume() => _suspended = false;

  /// Closes the box (pending writes are flushed) and releases the lock.
  static Future<void> close() async {
    _idleClose?.cancel();
    _heartbeat?.cancel();
    final box = _box;
    _box = null;
    if (box != null) {
      try {
        await (await box).close();
      } catch (e) {
        LoggerService.warn('Chat store close failed: ${e.runtimeType}');
      }
    }
    try {
      await ChatStoreLock.release(lockOwner);
    } catch (_) {}
  }

  @override
  Future<Object?> get(String key) async {
    try {
      return (await _open()).get(key);
    } finally {
      _afterUse();
    }
  }

  @override
  Future<void> put(String key, Object? value) async {
    try {
      await (await _open()).put(key, value);
    } finally {
      _afterUse();
    }
  }

  @override
  Future<Iterable<String>> keys() async {
    try {
      return (await _open()).keys.whereType<String>().toList();
    } finally {
      _afterUse();
    }
  }
}

/// Local chat history, scoped per own pubkey ([owner]) so switching Nostr
/// identities never mixes conversations.
///
/// Messages are deduplicated by rumor id. Each stored message gets a local
/// sequence number ([ChatMessage.seq], monotonically increasing per owner,
/// assigned on first insert); read state is a per-conversation `readUpToSeq`.
class ChatStore {
  ChatStore(this._kv);

  final ChatKeyValue _kv;

  /// Max wrap ids remembered as already processed.
  static const int maxSeenWraps = 5000;

  /// Max remembered peer display names.
  static const int maxNames = 300;

  /// Storage layout version. 2 = local sequence numbers + seq read marks.
  static const int schemaVersion = 2;

  final Map<String, Future<void>> _migrations = {};
  Future<void> _tail = Future.value();

  static String _msgPrefix(String owner) => 'msg|$owner|';
  static String _msgKey(String owner, String id) => '${_msgPrefix(owner)}$id';
  static String _metaKey(String owner, String name) => 'meta|$owner|$name';

  /// Runs [op] after every earlier mutation of this store has finished, so
  /// read-modify-write steps (sequence numbers, read marks) never interleave.
  Future<T> _serial<T>(Future<T> Function() op) {
    final result = _tail.then((_) => op());
    _tail = result.then((_) {}, onError: (_) {});
    return result;
  }

  Future<void> _ready(String owner) =>
      _migrations[owner] ??= _migrate(owner).catchError((Object e) {
        _migrations.remove(owner);
        throw e;
      });

  /// Upgrades data written before schema 2: assigns sequence numbers in
  /// stored (oldest first) order and converts the old per-peer read
  /// timestamps into seq read marks, so messages that were read stay read.
  Future<void> _migrate(String owner) async {
    final v = await _kv.get(_metaKey(owner, 'schema'));
    if (v is int && v >= schemaVersion) return;
    await _serial(() async {
      final all = await _rawMessages(owner);
      var counter = await _counter(owner);
      final readSeq = await readState(owner, migrate: false);
      final oldRead = await _kv.get(_metaKey(owner, 'read'));
      final readSecs = <String, int>{
        if (oldRead is Map)
          for (final e in oldRead.entries)
            if (e.value is int) '${e.key}': e.value as int,
      };
      for (final m in all) {
        var current = m;
        if (m.seq <= 0) {
          current = m.copyWith(seq: ++counter);
          await _kv.put(_msgKey(owner, m.id), current.toJson());
        }
        final secs = readSecs[m.peer];
        if (secs != null &&
            m.createdAt <= secs &&
            current.seq > (readSeq[m.peer] ?? 0)) {
          readSeq[m.peer] = current.seq;
        }
      }
      await _kv.put(_metaKey(owner, 'seq'), counter);
      await _kv.put(_metaKey(owner, 'read_seq'), readSeq);
      await _kv.put(_metaKey(owner, 'schema'), schemaVersion);
    });
  }

  Future<int> _counter(String owner) async {
    final v = await _kv.get(_metaKey(owner, 'seq'));
    return v is int ? v : 0;
  }

  /// Next sequence number. Call inside [_serial].
  Future<int> _nextSeq(String owner) async {
    final next = await _counter(owner) + 1;
    await _kv.put(_metaKey(owner, 'seq'), next);
    return next;
  }

  Future<List<ChatMessage>> _rawMessages(String owner) async {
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

  /// All messages, oldest first (by rumor time).
  Future<List<ChatMessage>> messages(String owner) async {
    await _ready(owner);
    return _rawMessages(owner);
  }

  Future<ChatMessage?> message(String owner, String id) async {
    final raw = await _kv.get(_msgKey(owner, id));
    return raw is Map ? ChatMessage.fromJson(raw) : null;
  }

  /// Stores [m] if its rumor id is new (with the next sequence number) and
  /// returns the stored copy. For a known id, returns null; a relay copy of
  /// one of our own messages (status [ChatStatus.sent]) upgrades a local
  /// sending/failed copy to sent.
  Future<ChatMessage?> insert(String owner, ChatMessage m) async {
    await _ready(owner);
    return _serial(() async {
      final existing = await message(owner, m.id);
      if (existing == null) {
        final stored = m.copyWith(seq: await _nextSeq(owner));
        await _kv.put(_msgKey(owner, m.id), stored.toJson());
        return stored;
      }
      if (m.status == ChatStatus.sent &&
          (existing.status == ChatStatus.sending ||
              existing.status == ChatStatus.failed)) {
        await _kv.put(
          _msgKey(owner, m.id),
          existing.copyWith(status: ChatStatus.sent, clearRumor: true).toJson(),
        );
      }
      return null;
    });
  }

  /// [insert] returning whether the message was new.
  Future<bool> add(String owner, ChatMessage m) async =>
      await insert(owner, m) != null;

  /// Writes [m], replacing any message with the same id. Keeps the stored
  /// sequence number (or assigns the next one for a new message) and
  /// returns the stored copy.
  Future<ChatMessage> put(String owner, ChatMessage m) async {
    await _ready(owner);
    return _serial(() async {
      var seq = m.seq;
      if (seq <= 0) {
        seq = (await message(owner, m.id))?.seq ?? 0;
        if (seq <= 0) seq = await _nextSeq(owner);
      }
      final stored = m.copyWith(seq: seq);
      await _kv.put(_msgKey(owner, m.id), stored.toJson());
      return stored;
    });
  }

  /// Read marks: peer -> highest local sequence number the user has seen.
  Future<Map<String, int>> readState(String owner, {bool migrate = true}) async {
    if (migrate) await _ready(owner);
    final raw = await _kv.get(_metaKey(owner, 'read_seq'));
    if (raw is! Map) return {};
    return {
      for (final e in raw.entries)
        if (e.value is int) '${e.key}': e.value as int,
    };
  }

  /// Moves [peer]'s read mark forward to [upToSeq] (never backwards).
  Future<void> markRead(String owner, String peer, int upToSeq) async {
    await _ready(owner);
    await _serial(() async {
      final state = await readState(owner, migrate: false);
      if ((state[peer] ?? 0) >= upToSeq) return;
      state[peer] = upToSeq;
      await _kv.put(_metaKey(owner, 'read_seq'), state);
    });
  }

  /// Display names remembered for peers (shown in notifications, which
  /// must not fetch profiles). peer -> name.
  Future<Map<String, String>> peerNames(String owner) async {
    final raw = await _kv.get(_metaKey(owner, 'names'));
    if (raw is! Map) return {};
    return {
      for (final e in raw.entries)
        if (e.value is String) '${e.key}': e.value as String,
    };
  }

  Future<void> rememberName(String owner, String peer, String name) async {
    final clean = name.trim();
    if (clean.isEmpty) return;
    await _serial(() async {
      final names = await peerNames(owner);
      if (names[peer] == clean) return;
      names.remove(peer);
      names[peer] = clean;
      while (names.length > maxNames) {
        names.remove(names.keys.first);
      }
      await _kv.put(_metaKey(owner, 'names'), names);
    });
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
    await _serial(() async {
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
    });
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
