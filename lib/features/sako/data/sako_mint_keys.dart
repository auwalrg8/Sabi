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

/// Decides when to fetch each approved mint's keys again.
///
/// A mint whose keys were cached is refreshed at most every [every]. A mint
/// with no cached keys yet (new, or unreachable so far) is retried after
/// [retryUncached], so the offline check works soon after it is added.
class SakoMintKeysSchedule {
  /// Creates a schedule over [refresher].
  SakoMintKeysSchedule(
    this._refresher, {
    DateTime Function()? now,
    this.every = const Duration(hours: 6),
    this.retryUncached = const Duration(minutes: 5),
  }) : _now = now ?? DateTime.now;

  final SakoMintKeysRefresher _refresher;
  final DateTime Function() _now;

  /// How often cached mints are refreshed.
  final Duration every;

  /// How often a mint with no cached keys is retried.
  final Duration retryUncached;

  final Map<String, DateTime> _triedAt = {};
  final Set<String> _cached = {};

  /// True when keys of [mintUrl] were stored during this run of the app.
  bool isCached(String mintUrl) => _cached.contains(sakoMintKey(mintUrl));

  /// Refreshes the mints in [mintUrls] (all approved) that are due.
  Future<void> run(Iterable<String> mintUrls) async {
    for (final url in mintUrls) {
      final k = sakoMintKey(url);
      final tried = _triedAt[k];
      final wait = _cached.contains(k) ? every : retryUncached;
      if (tried != null && _now().difference(tried) <= wait) continue;
      await refreshNow(url);
    }
  }

  /// Fetches the keys of [mintUrl] now, e.g. right after the user added it.
  /// Returns how many keysets were stored (0 when offline). Never throws.
  Future<int> refreshNow(String mintUrl) async {
    final k = sakoMintKey(mintUrl);
    _triedAt[k] = _now();
    final stored = await _refresher.refresh(mintUrl);
    if (stored > 0) _cached.add(k);
    return stored;
  }
}
