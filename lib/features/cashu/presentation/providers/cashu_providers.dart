import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sabi_wallet/features/cashu/application/ecash_recovery.dart';
import 'package:sabi_wallet/features/cashu/application/ecash_service.dart';
import 'package:sabi_wallet/features/cashu/data/ecash_bootstrap.dart';
import 'package:sabi_wallet/features/cashu/data/ecash_seed_store.dart';

/// The ecash service: CDK via flutter_rust_bridge, over Sabi's built-in
/// mints plus any mint the user added. Read only when Ecash is shown (see
/// `ecashAvailableProvider`), so the native library and the ecash key are
/// not touched when the user hides Ecash. Tests override this with a fake.
final ecashServiceProvider = FutureProvider<EcashService>(
  (ref) => createEcashService(),
);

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
