import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:path_provider/path_provider.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';
import 'package:sabi_wallet/core/services/secure_storage_service.dart';
import 'package:sabi_wallet/features/cashu/application/ecash_recovery.dart';
import 'package:sabi_wallet/features/cashu/application/one_recovery_phrase.dart';
import 'package:sabi_wallet/features/nostr/services/nostr_service.dart';
import 'package:sabi_wallet/services/breez_spark_service.dart';
import 'package:sabi_wallet/services/nostr/nostr_profile_service.dart';
import 'package:sabi_wallet/features/cashu/application/ecash_service.dart';
import 'package:sabi_wallet/features/cashu/bridge/generated/api/ecash.dart'
    as ffi;
import 'package:sabi_wallet/features/cashu/bridge/generated/frb_generated.dart';
import 'package:sabi_wallet/features/cashu/data/cdk_cashu_wallet.dart';
import 'package:sabi_wallet/features/cashu/data/http_mint_info_fetcher.dart';
import 'package:sabi_wallet/features/cashu/data/ecash_history_store.dart';
import 'package:sabi_wallet/features/cashu/data/ecash_seed_store.dart';
import 'package:sabi_wallet/features/cashu/data/lightning_payer.dart';
import 'package:sabi_wallet/features/cashu/domain/cashu_wallet.dart';
import 'package:sabi_wallet/features/cashu/domain/ecash_limits.dart';
import 'package:sabi_wallet/features/cashu/domain/ecash_mint_profile.dart';
import 'package:sabi_wallet/features/cashu/domain/ecash_mints.dart';
import 'package:sabi_wallet/services/rate_service.dart';

Future<void>? _rustInit;

/// Loads the native `sabi_cashu_ffi` library once.
Future<void> initEcashRust() => _rustInit ??= RustLib.init();

/// The main wallet phrase, from secure storage or the encrypted Hive box
/// (older create paths only wrote the latter). Null before a wallet exists.
/// A secret: never log it.
Future<String?> readMainMnemonic() async {
  try {
    final s = await SecureStorageService().getMnemonic();
    if (s != null && s.trim().isNotEmpty) return s;
  } catch (_) {}
  try {
    final h = await BreezSparkService.getMnemonic();
    if (h != null && h.trim().isNotEmpty) return h;
  } catch (_) {
    // Hive box not open yet.
  }
  return null;
}

/// New ecash wallet id: `<ms>-<8 hex>`.
String newEcashWalletId() => CdkEcashWalletRestorer._newId();

/// [OneRecoveryPhrase] over secure storage, the Rust derivation and the
/// Nostr key store.
Future<OneRecoveryPhrase> createOneRecoveryPhrase() async {
  await initEcashRust();
  final dir = await ecashDataDir();
  return OneRecoveryPhrase(
    readMainPhrase: readMainMnemonic,
    deriveEcash: (main) => ffi.deriveEcashMnemonic(mainMnemonic: main),
    deriveNostrHex: (ecash) => ffi.deriveNostrSecretHex(ecashMnemonic: ecash),
    seeds: SecureEcashSeedStore(),
    state: SecureEcashWalletStateStore(),
    legacy: SecureEcashLegacyStore(),
    readNostrHex: NostrProfileService.readStoredPrivateKey,
    importNostrHex: NostrService.importHexKey,
    newWalletId: newEcashWalletId,
    copyHistory: (from, to) async {
      final src = File('${dir.path}/${ecashWalletFileNames(from).history}');
      if (await src.exists()) {
        await src.copy('${dir.path}/${ecashWalletFileNames(to).history}');
      }
    },
  );
}

/// Creates the Nostr identity from the recovery phrase when the phone has
/// none (docs/ONE_RECOVERY_PHRASE.md). Keeps an existing one. Returns true
/// when it created one; never throws.
Future<bool> ensureDerivedNostrIdentity() async {
  try {
    return await (await createOneRecoveryPhrase()).ensureNostrIdentity();
  } catch (e) {
    return false;
  }
}

/// Opens the real (CDK) ecash wallet for every mint in the user's list.
///
/// The wallet key is a 12-word mnemonic in secure storage
/// ([SecureEcashSeedStore]). A new key is derived from the main wallet
/// phrase (BIP-85, docs/ONE_RECOVERY_PHRASE.md); wallets made before that
/// keep their random key until they switch. Never the main phrase itself,
/// never logged. Data lives in
/// `<app support>/ecash/` (one CDK SQLite file shared by all mints +
/// activity JSON). The mint list (test mint + user-added mints, active
/// mint) is in secure storage ([SecureEcashMintStore]) and is the
/// allow-list passed to Rust.
Future<EcashService> createEcashService() async {
  await initEcashRust();
  final seeds = SecureEcashSeedStore();
  final state = SecureEcashWalletStateStore();
  final mintStore = SecureEcashMintStore();
  final hadKey = (await seeds.read())?.trim().isNotEmpty ?? false;
  final main = hadKey ? null : await readMainMnemonic();
  final derived =
      main == null ? null : ffi.deriveEcashMnemonic(mainMnemonic: main);
  final mnemonic = await loadOrCreateEcashMnemonic(
    seeds,
    () => derived ?? ffi.generateMnemonic(),
  );
  if (!hadKey) {
    // A derived key is covered by the main recovery phrase, and may hold
    // ecash from before (restored wallet): look for it. A random key has
    // never been backed up, whatever an old flag says.
    await state.writeBackedUpAt(derived != null ? DateTime.now() : null);
    if (derived != null) await state.writeNeedsRestore(true);
  }
  final dir = await ecashDataDir();
  final files = ecashWalletFileNames(await state.readWalletId());
  final stored = await mintStore.read();
  final mints = EcashMintList.decode(stored);
  // Save the built-in list (and any beta list moved to Minibits) right
  // away, so the next start reads the same list.
  if (stored != mints.encode()) await mintStore.write(mints.encode());
  late final EcashServiceImpl service;
  // The root wallet is opened at the default mint; other mints are siblings
  // sharing its key and database. Opening does not contact any mint.
  final opener = await CdkEcashWalletOpener.create(
    dbPath: '${dir.path}/${files.db}',
    mnemonic: mnemonic,
    rootUrl: mints.activeUrl,
    allowList: mints.allowList,
    currentAllowList: () => service.mintList.allowList,
  );
  service = _service(opener.root, mints, opener, mintStore, dir, files.history);
  unawaited(_settleSeedChanges(service, state, dir));
  return service;
}

/// After the key changed: move ecash from old random words (kept in
/// [SecureEcashLegacyStore]) and restore the recovery-phrase key's ecash at
/// every mint. Runs at every start until done; never throws.
Future<void> _settleSeedChanges(
  EcashServiceImpl service,
  EcashWalletStateStore state,
  Directory dir,
) async {
  final legacyStore = SecureEcashLegacyStore();
  try {
    final legacy = await legacyStore.read();
    if (legacy != null) {
      final opener = await CdkEcashWalletOpener.create(
        dbPath: '${dir.path}/${ecashWalletFileNames(legacy.walletId).db}',
        mnemonic: legacy.mnemonic,
        rootUrl: service.mintList.activeUrl,
        allowList: service.mintList.allowList,
        currentAllowList: () => service.mintList.allowList,
      );
      final result = await service.moveFrom(opener);
      final phrase = await createOneRecoveryPhrase();
      if (phrase.canForgetLegacy(legacy, legacyEmpty: result.legacyEmpty)) {
        await legacyStore.clear();
        await CdkEcashWalletRestorer(dir).deleteWallet(legacy.walletId);
      }
    }
  } catch (e) {
    // Offline or a mint is down: the next start tries again.
    LoggerService.warn('Ecash move from old words: ${e.runtimeType}');
  }
  try {
    if (await state.readNeedsRestore()) {
      await service.restoreAll();
      await state.writeNeedsRestore(false);
    }
  } catch (e) {
    // Try again next start.
    LoggerService.warn('Ecash restore: ${e.runtimeType}');
  }
}

EcashServiceImpl _service(
  CashuWallet wallet,
  EcashMintList mints,
  EcashWalletOpener opener,
  EcashMintStore mintStore,
  Directory dir,
  String historyFile,
) => EcashServiceImpl(
  wallet: wallet,
  mints: mints,
  opener: opener,
  mintStore: mintStore,
  infoFetcher: HttpEcashMintInfoFetcher(),
  payer: const BreezLightningPayer(),
  historyStore: FileEcashHistoryStore(File('${dir.path}/$historyFile')),
  capSats: () async => EcashLimits.capSats(await RateService.getBtcToNgnRate()),
);

/// [EcashWalletOpener] over CDK. [root] is the wallet of the mint that was
/// the default at start-up; other mints are siblings from
/// `EcashWallet.forMint`, sharing its key and SQLite database. Every wallet decodes tokens against the
/// user's current list.
class CdkEcashWalletOpener implements EcashWalletOpener {
  /// Over an already-open test-mint FFI wallet (tests pass a fake).
  CdkEcashWalletOpener.withRoot(
    this._root,
    this._currentAllowList, {
    String rootUrl = EcashMintList.defaultMintUrl,
  }) : _rootUrl = rootUrl,
       root = CdkCashuWallet(_root, allowedMints: _currentAllowList);

  static Future<CdkEcashWalletOpener> create({
    required String dbPath,
    required String mnemonic,
    required String rootUrl,
    required List<String> allowList,
    required List<String> Function() currentAllowList,
  }) async {
    try {
      final root = await ffi.EcashWallet.open(
        dbPath: dbPath,
        mintUrl: rootUrl,
        mnemonic: mnemonic,
        allowedMints: allowList,
      );
      return CdkEcashWalletOpener.withRoot(
        root,
        currentAllowList,
        rootUrl: rootUrl,
      );
    } on ffi.EcashError catch (e) {
      throw mapEcashError(e);
    }
  }

  final ffi.EcashWallet _root;
  final List<String> Function() _currentAllowList;
  final String _rootUrl;

  /// The wallet of the start-up default mint.
  final CdkCashuWallet root;

  @override
  Future<CashuWallet> open(String mintUrl, List<String> allowList) async {
    if (EcashMintProfile.normalizeUrl(mintUrl) ==
        EcashMintProfile.normalizeUrl(_rootUrl)) {
      return root;
    }
    try {
      return CdkCashuWallet(
        _root.forMint(mintUrl: mintUrl, allowedMints: allowList),
        allowedMints: _currentAllowList,
      );
    } on ffi.EcashError catch (e) {
      throw mapEcashError(e);
    }
  }
}

/// `<app support>/ecash/`: CDK SQLite databases and activity JSON.
Future<Directory> ecashDataDir() async {
  final dir = Directory(
    '${(await getApplicationSupportDirectory()).path}/ecash',
  );
  await dir.create(recursive: true);
  return dir;
}

/// Backup/restore of the ecash recovery words over secure storage and CDK.
/// Restores are made at every mint in [mintUrls] (the user's list).
Future<EcashRecovery> createEcashRecovery(
  List<String> Function() mintUrls,
) async {
  await initEcashRust();
  return EcashRecovery(
    seedStore: SecureEcashSeedStore(),
    stateStore: SecureEcashWalletStateStore(),
    restorer: CdkEcashWalletRestorer(await ecashDataDir()),
    mintUrls: mintUrls,
  );
}

/// [EcashWalletRestorer] over CDK: opens a wallet for the words in new
/// files under [dir] and runs NUT-09 restore at each mint (one SQLite file,
/// one CDK wallet per mint).
class CdkEcashWalletRestorer implements EcashWalletRestorer {
  CdkEcashWalletRestorer(this.dir);

  final Directory dir;

  static String _newId() {
    final r = Random.secure();
    final rand =
        List.generate(
          4,
          (_) => r.nextInt(256),
        ).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${DateTime.now().toUtc().millisecondsSinceEpoch}-$rand';
  }

  @override
  Future<EcashRestoredWallet> restoreInto({
    required String mnemonic,
    required List<String> mintUrls,
  }) async {
    if (mintUrls.isEmpty) throw ArgumentError.value(mintUrls, 'mintUrls');
    final id = _newId();
    ffi.EcashWallet? wallet;
    final siblings = <ffi.EcashWallet>[];
    try {
      wallet = await ffi.EcashWallet.open(
        dbPath: '${dir.path}/${ecashWalletFileNames(id).db}',
        mintUrl: mintUrls.first,
        mnemonic: mnemonic,
        allowedMints: mintUrls,
      );
      var sats = (await wallet.restore()).toInt();
      for (final url in mintUrls.skip(1)) {
        final w = wallet.forMint(mintUrl: url, allowedMints: mintUrls);
        siblings.add(w);
        sats += (await w.restore()).toInt();
      }
      return EcashRestoredWallet(walletId: id, sats: sats);
    } on ffi.EcashError catch (e) {
      await deleteWallet(id);
      throw mapEcashError(e);
    } catch (_) {
      await deleteWallet(id);
      rethrow;
    } finally {
      for (final w in siblings) {
        w.dispose();
      }
      wallet?.dispose();
    }
  }

  @override
  Future<void> deleteWallet(String? walletId) async {
    final files = ecashWalletFileNames(walletId);
    for (final name in [
      files.db,
      '${files.db}-wal',
      '${files.db}-shm',
      '${files.db}-journal',
      files.history,
    ]) {
      try {
        final f = File('${dir.path}/$name');
        if (await f.exists()) await f.delete();
      } catch (_) {
        // Best effort: a leftover file is harmless.
      }
    }
  }
}
