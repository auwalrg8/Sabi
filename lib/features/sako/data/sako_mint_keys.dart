import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sabi_wallet/features/sako/domain/sako_dleq.dart';

/// Mint keyset public keys cached in shared_preferences (public data, not
/// secret). One JSON map: mint -> keyset id -> amount -> compressed key.
class SharedPrefsSakoMintKeysStore implements SakoMintKeysStore {
  const SharedPrefsSakoMintKeysStore();

  static const key = 'sako_mint_keys_v1';

  Future<Map<String, dynamic>> _load() async {
    final raw = (await SharedPreferences.getInstance()).getString(key);
    if (raw == null) return {};
    try {
      final d = jsonDecode(raw);
      return d is Map<String, dynamic> ? d : {};
    } catch (_) {
      return {};
    }
  }

  @override
  Future<SakoKeysetKeys?> keysFor(String mintUrl, String keysetId) async {
    final all = await _load();
    final sets = all[sakoMintKey(mintUrl)];
    if (sets is! Map) return null;
    final id = sakoMatchKeysetId(sets.keys.cast<String>(), keysetId);
    if (id == null) return null;
    final raw = sets[id];
    if (raw is! Map) return null;
    return {
      for (final e in raw.entries)
        if (int.tryParse(e.key as String) != null && e.value is String)
          int.parse(e.key as String): e.value as String,
    };
  }

  @override
  Future<void> saveKeys(
    String mintUrl,
    String keysetId,
    SakoKeysetKeys keys,
  ) async {
    final all = await _load();
    final mk = sakoMintKey(mintUrl);
    final sets = Map<String, dynamic>.from((all[mk] as Map?) ?? const {});
    sets[keysetId] = {for (final e in keys.entries) '${e.key}': e.value};
    all[mk] = sets;
    await (await SharedPreferences.getInstance()).setString(
      key,
      jsonEncode(all),
    );
  }
}

/// Downloads a mint's keyset public keys (NUT-01, `GET /v1/keys`) and caches
/// the sat keysets, so tokens can be checked offline later (NUT-12).
///
/// Only call this for mints the user approved. Sends no token data.
class SakoMintKeysRefresher {
  SakoMintKeysRefresher(this._store, {http.Client? client})
    : _client = client ?? http.Client();

  final SakoMintKeysStore _store;
  final http.Client _client;

  /// Fetches and caches the active sat keysets of [mintUrl]. Returns how many
  /// keysets were stored; 0 when the mint is unreachable or answers oddly.
  Future<int> refresh(
    String mintUrl, {
    Duration timeout = const Duration(seconds: 10),
  }) async {
    try {
      final base = mintUrl.trim().replaceAll(RegExp(r'/+$'), '');
      final res = await _client
          .get(Uri.parse('$base/v1/keys'))
          .timeout(timeout);
      if (res.statusCode != 200) return 0;
      final body = jsonDecode(res.body);
      final sets = body is Map ? body['keysets'] : null;
      if (sets is! List) return 0;
      var stored = 0;
      for (final s in sets) {
        if (s is! Map || s['unit'] != 'sat' || s['id'] is! String) continue;
        final keys = s['keys'];
        if (keys is! Map) continue;
        final parsed = <int, String>{
          for (final e in keys.entries)
            if (int.tryParse('${e.key}') != null &&
                e.value is String &&
                RegExp(r'^0[23][0-9a-fA-F]{64}$').hasMatch(e.value as String))
              int.parse('${e.key}'): e.value as String,
        };
        if (parsed.isEmpty) continue;
        await _store.saveKeys(mintUrl, s['id'] as String, parsed);
        stored++;
      }
      return stored;
    } catch (_) {
      return 0;
    }
  }
}

/// Keeps the cached keys of every mint in the user's list fresh, including
/// mints added while the app is running (no restart needed).
///
/// [sync] is cheap to call often: a mint is only fetched when it has not been
/// fetched yet, or the last fetch is older than [maxAge], or the last fetch
/// stored nothing (unreachable) and [retryAfter] has passed.
class SakoMintKeySync {
  SakoMintKeySync(
    this._refresher, {
    DateTime Function()? now,
    this.maxAge = const Duration(hours: 6),
    this.retryAfter = const Duration(minutes: 1),
  }) : _now = now ?? DateTime.now;

  final SakoMintKeysRefresher _refresher;
  final DateTime Function() _now;
  final Duration maxAge;
  final Duration retryAfter;

  final Map<String, DateTime> _lastTry = {};
  final Map<String, bool> _lastOk = {};

  /// Fetches the keys of the mints in [mintUrls] that are due. Returns how
  /// many mints were fetched (not how many succeeded).
  Future<int> sync(Iterable<String> mintUrls) async {
    var fetched = 0;
    for (final url in mintUrls) {
      final k = sakoMintKey(url);
      final last = _lastTry[k];
      final ok = _lastOk[k] ?? false;
      final due =
          last == null || _now().difference(last) >= (ok ? maxAge : retryAfter);
      if (!due) continue;
      _lastTry[k] = _now();
      fetched++;
      _lastOk[k] = await _refresher.refresh(url) > 0;
    }
    return fetched;
  }

  /// Fetches the keys of one mint now, ignoring the schedule (used when a
  /// token from that mint could not be checked for lack of keys). Returns
  /// how many keysets were stored.
  Future<int> refreshNow(String mintUrl) async {
    final k = sakoMintKey(mintUrl);
    _lastTry[k] = _now();
    final n = await _refresher.refresh(mintUrl);
    _lastOk[k] = n > 0;
    return n;
  }
}
