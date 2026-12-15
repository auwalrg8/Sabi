import 'package:shared_preferences/shared_preferences.dart';

/// Where partial Sako transfers are kept between app runs: one JSON string.
///
/// Holds **incomplete** transfers only (some, not all, parts of a token).
/// A complete transfer is the token itself, a bearer secret, so the router
/// removes it from here the moment it completes; it is never written.
abstract class SakoTransferStore {
  Future<String?> read();
  Future<void> write(String? json);
}

class InMemorySakoTransferStore implements SakoTransferStore {
  InMemorySakoTransferStore([this.value]);

  String? value;
  int writes = 0;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String? json) async {
    writes++;
    value = json;
  }
}

/// shared_preferences (plain app storage, not the keystore). Partial frames
/// are not secret enough to need secure storage (docs/SAKO_SPEC.md 6.1 and
/// the week 3 brief); they expire and are cleared on claim.
class SharedPrefsSakoTransferStore implements SakoTransferStore {
  const SharedPrefsSakoTransferStore();

  static const key = 'sako_partial_transfers_v1';

  @override
  Future<String?> read() async =>
      (await SharedPreferences.getInstance()).getString(key);

  @override
  Future<void> write(String? json) async {
    final prefs = await SharedPreferences.getInstance();
    if (json == null) {
      await prefs.remove(key);
    } else {
      await prefs.setString(key, json);
    }
  }
}
