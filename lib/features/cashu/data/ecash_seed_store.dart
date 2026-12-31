import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Where the ecash mnemonic lives.
///
/// New wallets derive it one-way from the main wallet phrase (BIP-85, see
/// docs/ONE_RECOVERY_PHRASE.md), so the main phrase is the only backup.
/// Wallets made before that have a random phrase until they move to the
/// derived one ([EcashLegacyStore]). It is never the main phrase itself.
/// Never log it.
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

  /// True after the key was set from the recovery phrase (new key, restore
  /// or move): the next start runs a NUT-09 restore at every mint, then
  /// clears it.
  Future<bool> readNeedsRestore();
  Future<void> writeNeedsRestore(bool value);
}

class SecureEcashWalletStateStore implements EcashWalletStateStore {
  SecureEcashWalletStateStore([FlutterSecureStorage? storage])
    : _storage = storage ?? const FlutterSecureStorage();

  static const backedUpAtKey = 'sabi_ecash_beta_backed_up_at_v1';
  static const walletIdKey = 'sabi_ecash_beta_wallet_id_v1';
  static const needsRestoreKey = 'sabi_ecash_needs_restore_v1';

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

  @override
  Future<bool> readNeedsRestore() async =>
      await _storage.read(key: needsRestoreKey) == 'true';

  @override
  Future<void> writeNeedsRestore(bool value) =>
      value
          ? _storage.write(key: needsRestoreKey, value: 'true')
          : _storage.delete(key: needsRestoreKey);
}

/// The random ecash phrase of a wallet made before one recovery phrase,
/// kept after it switched to the derived phrase until its ecash has moved
/// (and its old Lightning address has had time to stop receiving).
class EcashLegacySeed {
  const EcashLegacySeed({
    required this.mnemonic,
    required this.walletId,
    required this.movedAt,
  });

  final String mnemonic;

  /// Wallet id of the old files (see [ecashWalletFileNames]).
  final String? walletId;

  /// When the switch happened.
  final DateTime movedAt;
}

abstract class EcashLegacyStore {
  Future<EcashLegacySeed?> read();
  Future<void> write(EcashLegacySeed seed);
  Future<void> clear();
}

class SecureEcashLegacyStore implements EcashLegacyStore {
  SecureEcashLegacyStore([FlutterSecureStorage? storage])
    : _storage = storage ?? const FlutterSecureStorage();

  static const mnemonicSlot = 'sabi_ecash_legacy_mnemonic_v1';
  static const walletIdSlot = 'sabi_ecash_legacy_wallet_id_v1';
  static const movedAtSlot = 'sabi_ecash_legacy_moved_at_v1';

  final FlutterSecureStorage _storage;

  @override
  Future<EcashLegacySeed?> read() async {
    final m = await _storage.read(key: mnemonicSlot);
    if (m == null || m.trim().isEmpty) return null;
    final at = DateTime.tryParse(await _storage.read(key: movedAtSlot) ?? '');
    return EcashLegacySeed(
      mnemonic: m,
      walletId: await _storage.read(key: walletIdSlot),
      movedAt: at ?? DateTime.now().toUtc(),
    );
  }

  @override
  Future<void> write(EcashLegacySeed seed) async {
    // Id and time first: the mnemonic's presence is what marks a legacy seed.
    if (seed.walletId == null) {
      await _storage.delete(key: walletIdSlot);
    } else {
      await _storage.write(key: walletIdSlot, value: seed.walletId);
    }
    await _storage.write(
      key: movedAtSlot,
      value: seed.movedAt.toUtc().toIso8601String(),
    );
    await _storage.write(key: mnemonicSlot, value: seed.mnemonic);
    if (await _storage.read(key: mnemonicSlot) != seed.mnemonic) {
      throw StateError('Could not save the old ecash key');
    }
  }

  @override
  Future<void> clear() async {
    await _storage.delete(key: mnemonicSlot);
    await _storage.delete(key: walletIdSlot);
    await _storage.delete(key: movedAtSlot);
  }
}

class InMemoryEcashLegacyStore implements EcashLegacyStore {
  EcashLegacySeed? value;

  @override
  Future<EcashLegacySeed?> read() async => value;

  @override
  Future<void> write(EcashLegacySeed seed) async => value = seed;

  @override
  Future<void> clear() async => value = null;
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

  bool needsRestore = false;

  @override
  Future<bool> readNeedsRestore() async => needsRestore;

  @override
  Future<void> writeNeedsRestore(bool value) async => needsRestore = value;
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
