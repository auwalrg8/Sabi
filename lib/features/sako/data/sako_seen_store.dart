import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:sabi_wallet/features/sako/domain/sako_seen_tokens.dart';

/// Keeps the seen/claimed fingerprints in shared_preferences. They are
/// hashes, not secrets (see [SakoSeenTokens]), so the platform keystore is
/// not needed.
class SharedPrefsSakoSeenStore implements SakoSeenStore {
  /// Creates the store.
  const SharedPrefsSakoSeenStore();

  /// The preferences slot name.
  static const slot = 'sako_seen_v1';

  @override
  Future<Map<String, SakoSeenEntry>> load() async {
    final raw = (await SharedPreferences.getInstance()).getString(slot);
    if (raw == null) return {};
    try {
      final d = jsonDecode(raw);
      if (d is! Map) return {};
      final out = <String, SakoSeenEntry>{};
      for (final e in d.entries) {
        final v = e.value;
        if (e.key is String &&
            v is List &&
            v.length == 3 &&
            v[0] is int &&
            v[1] is int &&
            v[2] is int) {
          out[e.key as String] = SakoSeenEntry(
            firstSeenMs: v[0] as int,
            updatedMs: v[1] as int,
            claimed: v[2] == 1,
          );
        }
      }
      return out;
    } catch (_) {
      return {};
    }
  }

  @override
  Future<void> save(Map<String, SakoSeenEntry> entries) async {
    await (await SharedPreferences.getInstance()).setString(
      slot,
      jsonEncode({
        for (final e in entries.entries)
          e.key: [
            e.value.firstSeenMs,
            e.value.updatedMs,
            e.value.claimed ? 1 : 0,
          ],
      }),
    );
  }
}
