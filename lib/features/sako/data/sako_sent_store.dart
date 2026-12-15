import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Where the sender's record of sent tokens is kept: one JSON string.
///
/// A token that is still unclaimed is a bearer secret (it is what lets the
/// sender take the ecash back), so the real store is the platform keystore.
/// Never log it.
abstract class SakoSentStore {
  /// The stored JSON, or null.
  Future<String?> read();

  /// Stores [json], or deletes the record when null.
  Future<void> write(String? json);
}

/// In-memory store for tests.
class InMemorySakoSentStore implements SakoSentStore {
  /// Creates the store, optionally with a value.
  InMemorySakoSentStore([this.value]);

  /// What is "stored".
  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String? json) async => value = json;
}

/// [SakoSentStore] in flutter_secure_storage (Android Keystore, iOS Keychain).
class SecureSakoSentStore implements SakoSentStore {
  /// Creates the store.
  SecureSakoSentStore([FlutterSecureStorage? storage])
    : _storage = storage ?? const FlutterSecureStorage();

  /// The secure storage slot name.
  static const slot = 'sabi_sako_sent_v1';

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read() => _storage.read(key: slot);

  @override
  Future<void> write(String? json) =>
      json == null
          ? _storage.delete(key: slot)
          : _storage.write(key: slot, value: json);
}
