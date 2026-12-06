import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sabi_wallet/features/cashu/data/fake_cashu_wallet.dart';
import 'package:sabi_wallet/features/cashu/domain/cashu_wallet.dart';

/// The ecash wallet used by the beta screen.
///
/// Phase 1: always the in-memory fake. Phase 2 swaps in the CDK-backed
/// implementation here (see docs/CASHU_PLAN.md).
final cashuWalletProvider = Provider<CashuWallet>((ref) => FakeCashuWallet());
