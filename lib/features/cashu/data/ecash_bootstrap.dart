import 'dart:io';

import 'package:path_provider/path_provider.dart';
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
  final mnemonic = await loadOrCreateEcashMnemonic(
    SecureEcashSeedStore(),
    () => ffi.generateMnemonic(),
  );
  final dir = Directory(
    '${(await getApplicationSupportDirectory()).path}/ecash',
  );
  await dir.create(recursive: true);
  final ffi.EcashWallet wallet;
  try {
    wallet = await ffi.EcashWallet.open(
      dbPath: '${dir.path}/wallet.sqlite',
      mintUrl: ffi.defaultMintUrl(),
      mnemonic: mnemonic,
    );
  } on ffi.EcashError catch (e) {
    throw mapEcashError(e);
  }
  return EcashServiceImpl(
    wallet: CdkCashuWallet(wallet),
    payer: const BreezLightningPayer(),
    historyStore: FileEcashHistoryStore(File('${dir.path}/history.json')),
    capSats:
        () async => EcashLimits.capSats(await RateService.getBtcToNgnRate()),
  );
}
