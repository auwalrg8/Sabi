import 'package:sabi_wallet/features/cashu/application/ecash_service.dart';
import 'package:sabi_wallet/features/cashu/data/ecash_history_store.dart';
import 'package:sabi_wallet/features/cashu/data/fake_cashu_wallet.dart';
import 'package:sabi_wallet/features/cashu/data/lightning_payer.dart';

/// Lightning wallet stand-in. By default "paying" a fake mint invoice marks
/// the quote paid on [wallet].
class FakePayer implements LightningPayer {
  FakePayer(this.wallet);

  final FakeCashuWallet wallet;
  final List<String> paid = [];
  Object? failWith;
  bool markPaid = true;

  @override
  Future<void> payInvoice(String bolt11) async {
    if (failWith != null) throw failWith!;
    paid.add(bolt11);
    // FakeCashuWallet invoices look like `lnbcfake<amt>n1<quoteId>`.
    if (markPaid) wallet.simulatePayment(bolt11.split('n1').last);
  }

  @override
  Future<String> createInvoice(int amountSats, {String memo = ''}) async =>
      'lnbc${amountSats * 10}n1withdraw';
}

class EcashHarness {
  EcashHarness({int capSats = 100000, FakeCashuLedger? ledger})
    : wallet = FakeCashuWallet(ledger: ledger) {
    payer = FakePayer(wallet);
    service = EcashServiceImpl(
      wallet: wallet,
      payer: payer,
      historyStore: store,
      capSats: () async => cap,
      maxPolls: 3,
      sleep: (_) async {},
    );
    cap = capSats;
  }

  final FakeCashuWallet wallet;
  final InMemoryEcashHistoryStore store = InMemoryEcashHistoryStore();
  late final FakePayer payer;
  late final EcashServiceImpl service;
  late int cap;
}
