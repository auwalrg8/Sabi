import 'package:sabi_wallet/features/cashu/application/ecash_service.dart';
import 'package:sabi_wallet/features/cashu/data/ecash_history_store.dart';
import 'package:sabi_wallet/features/cashu/data/fake_cashu_wallet.dart';
import 'package:sabi_wallet/features/cashu/data/lightning_payer.dart';
import 'package:sabi_wallet/features/cashu/domain/ecash_mint_profile.dart';

const testMintUrl = 'https://testnut.cashudevkit.org';

/// Lightning wallet stand-in. By default "paying" a fake mint invoice marks
/// the quote paid on [wallet].
class FakePayer implements LightningPayer {
  FakePayer(this.wallet);

  final FakeCashuWallet wallet;
  final List<String> paid = [];
  Object? failWith;
  bool markPaid = true;

  /// What [availableSats] reports; throws [balanceError] instead when set.
  int available = 1000000;
  Object? balanceError;
  int payInvoiceCalls = 0;
  int availableSatsCalls = 0;

  @override
  Future<int> availableSats() async {
    availableSatsCalls++;
    if (balanceError != null) throw balanceError!;
    return available;
  }

  @override
  Future<void> payInvoice(String bolt11) async {
    payInvoiceCalls++;
    if (failWith != null) throw failWith!;
    paid.add(bolt11);
    // FakeCashuWallet invoices look like `lnbcfake<amt>n1<quoteId>`.
    if (markPaid) wallet.simulatePayment(bolt11.split('n1').last);
  }

  @override
  Future<String> createInvoice(int amountSats, {String memo = ''}) async =>
      'lnbc${amountSats * 10}n1withdraw';
}

/// Service over fakes. By default the mint is a *real* mint
/// (`isTestMint == false`); pass [testMint] for the FakeWallet test mint,
/// whose quotes turn paid by themselves after [autoPayAfterChecks] checks.
class EcashHarness {
  EcashHarness({
    int capSats = 100000,
    FakeCashuLedger? ledger,
    bool testMint = false,
    int autoPayAfterChecks = 3,
    int testMintMaxPolls = 30,
  }) : wallet = FakeCashuWallet(
         mintUrl: testMint ? testMintUrl : 'https://fake-mint.invalid',
         autoPayAfterChecks: testMint ? autoPayAfterChecks : null,
         ledger: ledger,
       ) {
    payer = FakePayer(wallet);
    service = EcashServiceImpl(
      wallet: wallet,
      payer: payer,
      historyStore: store,
      capSats: () async => cap,
      mintProfile: EcashMintProfile(url: wallet.mintUrl, isTestMint: testMint),
      maxPolls: 3,
      testMintMaxPolls: testMintMaxPolls,
      sleep: (d) async => sleeps.add(d),
    );
    cap = capSats;
  }

  final FakeCashuWallet wallet;
  final InMemoryEcashHistoryStore store = InMemoryEcashHistoryStore();
  final List<Duration> sleeps = [];
  late final FakePayer payer;
  late final EcashServiceImpl service;
  late int cap;
}
