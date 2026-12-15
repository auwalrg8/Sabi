import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:sako/sako.dart';

/// Whether this phone has met the same ecash before.
enum SakoReplayState {
  /// No proof of this token has been seen here.
  fresh,

  /// Seen here before, not claimed by this phone. A replayed or forwarded
  /// text, or the same token opened twice.
  seenBefore,

  /// This phone already claimed it. Claiming again will fail.
  claimedBefore,
}

/// One remembered fingerprint. Holds no secret.
class SakoSeenEntry {
  /// Creates an entry.
  const SakoSeenEntry({
    required this.firstSeenMs,
    required this.updatedMs,
    required this.claimed,
  });

  /// When the fingerprint was first recorded (ms since epoch).
  final int firstSeenMs;

  /// When it was last recorded or claimed (ms since epoch).
  final int updatedMs;

  /// True once this phone claimed it.
  final bool claimed;

  /// Copy with some fields changed.
  SakoSeenEntry copyWith({int? updatedMs, bool? claimed}) => SakoSeenEntry(
    firstSeenMs: firstSeenMs,
    updatedMs: updatedMs ?? this.updatedMs,
    claimed: claimed ?? this.claimed,
  );
}

/// Where fingerprints are kept (shared_preferences in the app).
abstract class SakoSeenStore {
  /// All remembered fingerprints.
  Future<Map<String, SakoSeenEntry>> load();

  /// Replaces everything remembered.
  Future<void> save(Map<String, SakoSeenEntry> entries);
}

/// In-memory store for tests.
class InMemorySakoSeenStore implements SakoSeenStore {
  Map<String, SakoSeenEntry> _m = {};

  @override
  Future<Map<String, SakoSeenEntry>> load() async => Map.of(_m);

  @override
  Future<void> save(Map<String, SakoSeenEntry> entries) async =>
      _m = Map.of(entries);
}

/// A local record of the ecash this phone has seen and claimed, so a
/// replayed SMS is flagged.
///
/// Privacy: only SHA-256 fingerprints of proof secrets are stored, never the
/// secrets or the token. A proof secret is 32 random bytes, so a fingerprint
/// cannot be turned back into the secret. The record is capped
/// ([maxEntries], oldest dropped) and can be cleared.
///
/// Limits, said plainly: this only knows what happened on this phone. It
/// cannot tell if someone else, or this phone before the app was
/// reinstalled, claimed the token. Only the mint can say that.
class SakoSeenTokens {
  /// Creates the record over [store].
  SakoSeenTokens(
    this._store, {
    DateTime Function()? now,
    this.maxEntries = 2000,
  }) : _now = now ?? DateTime.now;

  final SakoSeenStore _store;
  final DateTime Function() _now;

  /// Most fingerprints kept.
  final int maxEntries;

  /// SHA-256 of the proof [secret] under a fixed label, as hex.
  static String fingerprint(String secret) =>
      sha256.convert(utf8.encode('sako-seen-v1:$secret')).toString();

  /// The fingerprints of every proof in [token] (empty when unreadable).
  static List<String> fingerprintsOf(String token) {
    final view = parseCashuToken(token.trim());
    if (view == null) return const [];
    return [for (final p in view.proofs) fingerprint(p.secret)];
  }

  /// Whether this phone has seen or claimed any proof of [token].
  Future<SakoReplayState> check(String token) async {
    final fps = fingerprintsOf(token);
    if (fps.isEmpty) return SakoReplayState.fresh;
    final all = await _store.load();
    var seen = false;
    for (final fp in fps) {
      final e = all[fp];
      if (e == null) continue;
      if (e.claimed) return SakoReplayState.claimedBefore;
      seen = true;
    }
    return seen ? SakoReplayState.seenBefore : SakoReplayState.fresh;
  }

  /// Remembers that [token] was shown here (does not downgrade a claim).
  Future<void> markSeen(String token) => _mark(token, claimed: false);

  /// Remembers that this phone claimed [token].
  Future<void> markClaimed(String token) => _mark(token, claimed: true);

  /// Forgets everything (a user action; also useful in tests).
  Future<void> clear() => _store.save({});

  Future<void> _mark(String token, {required bool claimed}) async {
    final fps = fingerprintsOf(token);
    if (fps.isEmpty) return;
    final all = await _store.load();
    final ms = _now().millisecondsSinceEpoch;
    for (final fp in fps) {
      final e = all[fp];
      all[fp] =
          e == null
              ? SakoSeenEntry(firstSeenMs: ms, updatedMs: ms, claimed: claimed)
              : e.copyWith(updatedMs: ms, claimed: e.claimed || claimed);
    }
    if (all.length > maxEntries) {
      final byAge =
          all.entries.toList()
            ..sort((a, b) => a.value.updatedMs.compareTo(b.value.updatedMs));
      for (final e in byAge.take(all.length - maxEntries)) {
        all.remove(e.key);
      }
    }
    await _store.save(all);
  }
}
