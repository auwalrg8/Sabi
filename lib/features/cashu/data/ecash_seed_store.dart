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

/// Non-secret state that belongs to the ecash key: when its recovery words
/// were last confirmed as written down, and which on-device wallet files
/// belong to it. Kept next to the key (not in the activity history).
abstract class EcashWalletStateStore {
  /// When the user last confirmed the recovery words; null = not backed up.
  Future<DateTime?> readBackedUpAt();
  Future<void> writeBackedUpAt(DateTime? at);

  /// Suffix of the wallet's database and activity files; null = the files
  /// created before restore existed (`wallet.sqlite`, `history.json`).
  Future<String?> readWalletId();
  Future<void> writeWalletId(String? id);
}

class SecureEcashWalletStateStore implements EcashWalletStateStore {
  SecureEcashWalletStateStore([FlutterSecureStorage? storage])
    : _storage = storage ?? const FlutterSecureStorage();

  static const backedUpAtKey = 'sabi_ecash_beta_backed_up_at_v1';
  static const walletIdKey = 'sabi_ecash_beta_wallet_id_v1';

  final FlutterSecureStorage _storage;

  @override
  Future<DateTime?> readBackedUpAt() async {
    final v = await _storage.read(key: backedUpAtKey);
    return v == null ? null : DateTime.tryParse(v);
  }

  @override
  Future<void> writeBackedUpAt(DateTime? at) =>
      at == null
          ? _storage.delete(key: backedUpAtKey)
          : _storage.write(
            key: backedUpAtKey,
            value: at.toUtc().toIso8601String(),
          );

  @override
  Future<String?> readWalletId() => _storage.read(key: walletIdKey);

  @override
  Future<void> writeWalletId(String? id) =>
      id == null
          ? _storage.delete(key: walletIdKey)
          : _storage.write(key: walletIdKey, value: id);
}

/// In-memory stores for tests.
class InMemoryEcashSeedStore implements EcashSeedStore {
  InMemoryEcashSeedStore([this.value]);

  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String mnemonic) async => value = mnemonic;
}

class InMemoryEcashWalletStateStore implements EcashWalletStateStore {
  DateTime? backedUpAt;
  String? walletId;

  @override
  Future<DateTime?> readBackedUpAt() async => backedUpAt;

  @override
  Future<void> writeBackedUpAt(DateTime? at) async => backedUpAt = at;

  @override
  Future<String?> readWalletId() async => walletId;

  @override
  Future<void> writeWalletId(String? id) async => walletId = id;
}

/// File names of the ecash wallet with id [walletId] (see
/// [EcashWalletStateStore.readWalletId]).
({String db, String history}) ecashWalletFileNames(String? walletId) =>
    walletId == null
        ? (db: 'wallet.sqlite', history: 'history.json')
        : (db: 'wallet-$walletId.sqlite', history: 'history-$walletId.json');

/// Where the user's mint list (user-added mints and the active mint) is
/// kept: secure storage, next to the key. Holds no secrets, but keeping it
/// out of plain prefs stops other apps/backups from swapping a mint in.
abstract class EcashMintStore {
  Future<String?> read();
  Future<void> write(String json);
}

class SecureEcashMintStore implements EcashMintStore {
  SecureEcashMintStore([FlutterSecureStorage? storage])
    : _storage = storage ?? const FlutterSecureStorage();

  static const key = 'sabi_ecash_beta_mints_v1';

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read() => _storage.read(key: key);

  @override
  Future<void> write(String json) => _storage.write(key: key, value: json);
}

class InMemoryEcashMintStore implements EcashMintStore {
  InMemoryEcashMintStore([this.value]);

  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String json) async => value = json;
}

/// Whether the user has seen the one-time "how ecash works" note.
abstract class EcashIntroStore {
  Future<bool> seen();
  Future<void> markSeen();
}

class SecureEcashIntroStore implements EcashIntroStore {
  SecureEcashIntroStore([FlutterSecureStorage? storage])
    : _storage = storage ?? const FlutterSecureStorage();

  static const key = 'sabi_ecash_intro_seen';

  final FlutterSecureStorage _storage;

  @override
  Future<bool> seen() async => await _storage.read(key: key) == 'true';

  @override
  Future<void> markSeen() => _storage.write(key: key, value: 'true');
}

class InMemoryEcashIntroStore implements EcashIntroStore {
  InMemoryEcashIntroStore({this.value = false});

  bool value;

  @override
  Future<bool> seen() async => value;

  @override
  Future<void> markSeen() async => value = true;
}
