import 'package:sabi_wallet/features/cashu/application/ecash_recovery.dart';
import 'package:sabi_wallet/features/cashu/data/ecash_seed_store.dart';

/// Public BIP-39 test vectors (not anyone's wallet).
const vectorA =
    'abandon abandon abandon abandon abandon abandon abandon abandon abandon '
    'abandon abandon about';
const vectorB =
    'legal winner thank year wave sausage worth useful legal winner thank '
    'yellow';

const testMint = 'https://testnut.cashudevkit.org';

class FakeRestorer implements EcashWalletRestorer {
  final List<(String, String)> calls = [];
  final List<String?> deleted = [];
  int sats = 0;
  Object? failWith;

  @override
  Future<EcashRestoredWallet> restoreInto({
    required String mnemonic,
    required String mintUrl,
  }) async {
    calls.add((mnemonic, mintUrl));
    if (failWith != null) throw failWith!;
    return EcashRestoredWallet(
      walletId: 'restored-${calls.length}',
      sats: sats,
    );
  }

  @override
  Future<void> deleteWallet(String? walletId) async => deleted.add(walletId);
}

class RecoveryHarness {
  RecoveryHarness({String? seed}) : seeds = InMemoryEcashSeedStore(seed) {
    recovery = EcashRecovery(
      seedStore: seeds,
      stateStore: state,
      restorer: restorer,
      mintUrl: testMint,
      clock: () => now,
    );
  }

  final InMemoryEcashSeedStore seeds;
  final InMemoryEcashWalletStateStore state = InMemoryEcashWalletStateStore();
  final FakeRestorer restorer = FakeRestorer();
  final DateTime now = DateTime.utc(2026, 12, 9, 12);
  late final EcashRecovery recovery;
}
