import 'dart:io';
import 'dart:math';

import 'package:path_provider/path_provider.dart';
import 'package:sabi_wallet/features/cashu/application/ecash_recovery.dart';
import 'package:sabi_wallet/features/cashu/application/ecash_service.dart';
import 'package:sabi_wallet/features/cashu/bridge/generated/api/ecash.dart'
    as ffi;
import 'package:sabi_wallet/features/cashu/bridge/generated/frb_generated.dart';
import 'package:sabi_wallet/features/cashu/data/cdk_cashu_wallet.dart';
import 'package:sabi_wallet/features/cashu/data/ecash_history_store.dart';
import 'package:sabi_wallet/features/cashu/data/ecash_seed_store.dart';
import 'package:sabi_wallet/features/cashu/data/lightning_payer.dart';
import 'package:sabi_wallet/features/cashu/domain/ecash_limits.dart';
import 'package:sabi_wallet/services/rate_service.dart';

Future<void>? _rustInit;

/// Loads the native `sabi_cashu_ffi` library once.
Future<void> initEcashRust() => _rustInit ??= RustLib.init();

/// Opens the real (CDK) ecash wallet against the allow-listed test mint.
///
/// The wallet key is a separate 12-word mnemonic generated on first use and
/// kept in secure storage ([SecureEcashSeedStore]); it is never the main
/// wallet's mnemonic and is never logged. Data lives in
/// `<app support>/ecash/` (CDK SQLite + activity JSON).
Future<EcashService> createEcashService() async {
  await initEcashRust();
  final seeds = SecureEcashSeedStore();
  final state = SecureEcashWalletStateStore();
  final hadKey = (await seeds.read())?.trim().isNotEmpty ?? false;
  final mnemonic = await loadOrCreateEcashMnemonic(
    seeds,
    () => ffi.generateMnemonic(),
  );
  // A fresh key has never been backed up, whatever an old flag says.
  if (!hadKey) await state.writeBackedUpAt(null);
  final dir = await ecashDataDir();
  final files = ecashWalletFileNames(await state.readWalletId());
  final ffi.EcashWallet wallet;
  try {
    wallet = await ffi.EcashWallet.open(
      dbPath: '${dir.path}/${files.db}',
      mintUrl: ffi.defaultMintUrl(),
      mnemonic: mnemonic,
    );
  } on ffi.EcashError catch (e) {
    throw mapEcashError(e);
  }
  return EcashServiceImpl(
    wallet: CdkCashuWallet(wallet),
    payer: const BreezLightningPayer(),
    historyStore: FileEcashHistoryStore(File('${dir.path}/${files.history}')),
    capSats:
        () async => EcashLimits.capSats(await RateService.getBtcToNgnRate()),
  );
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
Future<EcashRecovery> createEcashRecovery() async {
  await initEcashRust();
  return EcashRecovery(
    seedStore: SecureEcashSeedStore(),
    stateStore: SecureEcashWalletStateStore(),
    restorer: CdkEcashWalletRestorer(await ecashDataDir()),
    mintUrl: ffi.defaultMintUrl(),
  );
}

/// [EcashWalletRestorer] over CDK: opens a wallet for the words in new
/// files under [dir] and runs NUT-09 restore against the mint.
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
    required String mintUrl,
  }) async {
    final id = _newId();
    ffi.EcashWallet? wallet;
    try {
      wallet = await ffi.EcashWallet.open(
        dbPath: '${dir.path}/${ecashWalletFileNames(id).db}',
        mintUrl: mintUrl,
        mnemonic: mnemonic,
      );
      final sats = (await wallet.restore()).toInt();
      return EcashRestoredWallet(walletId: id, sats: sats);
    } on ffi.EcashError catch (e) {
      await deleteWallet(id);
      throw mapEcashError(e);
    } catch (_) {
      await deleteWallet(id);
      rethrow;
    } finally {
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
