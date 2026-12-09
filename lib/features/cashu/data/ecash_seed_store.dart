import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Where the ecash beta mnemonic lives.
///
/// The ecash wallet has its **own** 12-word mnemonic, generated for the beta
/// and never derived from (or equal to) the main Breez wallet mnemonic
/// (docs/SAKO_SPEC.md A4). Never log it.
abstract class EcashSeedStore {
  Future<String?> read();
  Future<void> write(String mnemonic);
}

/// [EcashSeedStore] in the platform keystore via flutter_secure_storage
/// (the same storage the app uses for its other secrets).
class SecureEcashSeedStore implements EcashSeedStore {
  SecureEcashSeedStore([FlutterSecureStorage? storage])
    : _storage = storage ?? const FlutterSecureStorage();

  static const key = 'sabi_ecash_beta_mnemonic_v1';

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read() => _storage.read(key: key);

  @override
  Future<void> write(String mnemonic) =>
      _storage.write(key: key, value: mnemonic);
}

/// Returns the stored mnemonic, or generates one with [generate], stores it
/// and returns it.
Future<String> loadOrCreateEcashMnemonic(
  EcashSeedStore store,
  String Function() generate,
) async {
  final existing = await store.read();
  if (existing != null && existing.trim().isNotEmpty) return existing;
  final fresh = generate();
  await store.write(fresh);
  // Read back so we never run with a seed that was not persisted.
  final stored = await store.read();
  if (stored != fresh) {
    throw StateError('Could not save the ecash wallet key');
  }
  return fresh;
}
