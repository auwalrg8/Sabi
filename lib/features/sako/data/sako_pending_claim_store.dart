import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Where tokens waiting to be claimed are kept: one JSON string.
///
/// A completed token is a bearer secret, so the real store is the platform
/// keystore (flutter_secure_storage), like the ecash seed. Never log it.
abstract class SakoPendingClaimStore {
  Future<String?> read();
  Future<void> write(String? json);
}

class InMemorySakoPendingClaimStore implements SakoPendingClaimStore {
  InMemorySakoPendingClaimStore([this.value]);

  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String? json) async => value = json;
}

class SecureSakoPendingClaimStore implements SakoPendingClaimStore {
  SecureSakoPendingClaimStore([FlutterSecureStorage? storage])
    : _storage = storage ?? const FlutterSecureStorage();

  static const key = 'sabi_sako_pending_claims_v1';

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read() => _storage.read(key: key);

  @override
  Future<void> write(String? json) =>
      json == null
          ? _storage.delete(key: key)
          : _storage.write(key: key, value: json);
}
