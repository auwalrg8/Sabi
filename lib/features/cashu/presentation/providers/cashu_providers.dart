import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sabi_wallet/features/cashu/application/ecash_service.dart';
import 'package:sabi_wallet/features/cashu/data/ecash_bootstrap.dart';

/// The ecash beta service: CDK via flutter_rust_bridge, test mint only.
/// Only read from the beta screen (behind `FeatureFlags.ecashBeta`), so the
/// native library and the ecash key are never touched when the flag is off.
/// Tests override this with a fake.
final ecashServiceProvider = FutureProvider<EcashService>(
  (ref) => createEcashService(),
);
