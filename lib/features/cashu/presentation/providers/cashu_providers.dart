import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sabi_wallet/features/cashu/application/ecash_recovery.dart';
import 'package:sabi_wallet/features/cashu/application/ecash_service.dart';
import 'package:sabi_wallet/features/cashu/application/one_recovery_phrase.dart';
import 'package:sabi_wallet/features/cashu/data/ecash_bootstrap.dart';
import 'package:sabi_wallet/features/cashu/data/ecash_seed_store.dart';
import 'package:sabi_wallet/features/profile/presentation/providers/settings_provider.dart';
import 'package:sabi_wallet/services/nostr/nostr_profile_service.dart';

/// The ecash service: CDK via flutter_rust_bridge, over Sabi's built-in
/// mints plus any mint the user added. Read only when Ecash is shown (see
/// `ecashAvailableProvider`), so the native library and the ecash key are
/// not touched when the user hides Ecash. Tests override this with a fake.
///
/// CDK requires recovering operations interrupted by a crash or a lost
/// connection after the wallets open (issue #121). That needs the mints, so
/// it runs in the background here, and again whenever the connection comes
/// back. It never throws.
final ecashServiceProvider = FutureProvider<EcashService>((ref) async {
  final service = await createEcashService();
  unawaited(service.recoverIncomplete());
  unawaited(claimLightningAddressQuietly(service));
  final address = service.lightningAddress;
  if (address != null && ref.read(settingsNotifierProvider).showEcash) {
    // Put the address on the Nostr profile (replacing a dead
    // @sabiwallet.xyz one), so zaps reach it.
    unawaited(NostrProfileService().adoptLightningAddress(address));
  }
  final sub = Connectivity().onConnectivityChanged.listen((results) {
    final online =
        results.isNotEmpty && !results.contains(ConnectivityResult.none);
    if (online) {
      unawaited(service.recoverIncomplete());
      unawaited(claimLightningAddressQuietly(service));
    }
  }, onError: (_) {});
  ref.onDispose(sub.cancel);
  return service;
});

/// Backup/restore of the ecash recovery words. Depends on the service so the
/// key exists before it is read. Tests override this.
final ecashRecoveryProvider = FutureProvider<EcashRecovery>((ref) async {
  final service = await ref.watch(ecashServiceProvider.future);
  return createEcashRecovery(() => service.mintList.allowList);
});

/// The one-time ecash note flag. Tests override this.
final ecashIntroStoreProvider = Provider<EcashIntroStore>(
  (ref) => SecureEcashIntroStore(),
);

/// One recovery phrase (docs/ONE_RECOVERY_PHRASE.md): derivation of the
/// ecash words and Nostr identity from the main phrase, and the move of
/// older wallets onto it.
final oneRecoveryPhraseProvider = FutureProvider<OneRecoveryPhrase>(
  (ref) => createOneRecoveryPhrase(),
);

/// Where this wallet stands on one recovery phrase. Invalidate after a
/// switch or an identity change.
final oneRecoveryPhraseStatusProvider = FutureProvider<OneRecoveryPhraseStatus>(
  (ref) async => (await ref.watch(oneRecoveryPhraseProvider.future)).status(),
);

/// Claims payments to the Lightning address, ignoring failures (offline,
/// npubx.cash down): the next start, reconnect or Receive screen retries.
Future<int> claimLightningAddressQuietly(EcashService service) async {
  try {
    return await service.claimLightningAddress();
  } catch (_) {
    return 0;
  }
}
