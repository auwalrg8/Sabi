import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sabi_wallet/features/cashu/application/ecash_recovery.dart';
import 'package:sabi_wallet/features/cashu/application/ecash_service.dart';
import 'package:sabi_wallet/features/cashu/data/ecash_bootstrap.dart';

/// The ecash beta service: CDK via flutter_rust_bridge; the test mint plus
/// any mint the user added.
/// Only read from the beta screen (behind `FeatureFlags.ecashBeta`), so the
/// native library and the ecash key are never touched when the flag is off.
/// Tests override this with a fake.
final ecashServiceProvider = FutureProvider<EcashService>(
  (ref) => createEcashService(),
);

/// Backup/restore of the ecash recovery words. Depends on the service so the
/// key exists before it is read. Tests override this.
final ecashRecoveryProvider = FutureProvider<EcashRecovery>((ref) async {
  final service = await ref.watch(ecashServiceProvider.future);
  return createEcashRecovery(() => service.mintList.allowList);
});
