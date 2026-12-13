import 'package:sabi_wallet/features/cashu/application/ecash_service.dart';
import 'package:sabi_wallet/features/cashu/data/ecash_history_store.dart';
import 'package:sabi_wallet/features/cashu/data/fake_cashu_wallet.dart';
import 'package:sabi_wallet/features/cashu/data/lightning_payer.dart';
import 'package:sabi_wallet/features/cashu/data/ecash_seed_store.dart';
import 'package:sabi_wallet/features/cashu/domain/cashu_wallet.dart';
import 'package:sabi_wallet/features/cashu/domain/ecash_mint_info.dart';
import 'package:sabi_wallet/features/cashu/domain/ecash_mints.dart';

const testMintUrl = 'https://testnut.cashudevkit.org';

/// A real (not test) mint URL for the fakes. Nothing listens there.
const realMintUrl = 'https://mint.example.com';
const otherMintUrl = 'https://other-mint.example.com';

/// Opens [FakeCashuWallet]s per mint, sharing one ledger. Records the
/// allow-list each open was given.
class FakeWalletOpener implements EcashWalletOpener {
  FakeWalletOpener(this.ledger, {this.testMintAutoPay = 3});

  final FakeCashuLedger ledger;
  final int testMintAutoPay;
  final Map<String, FakeCashuWallet> wallets = {};
  final List<(String, List<String>)> opened = [];
  List<String> Function()? allowList;

  FakeCashuWallet walletFor(String url) => wallets.putIfAbsent(
    url,
    () => FakeCashuWallet(
      mintUrl: url,
      ledger: ledger,
      autoPayAfterChecks: url == testMintUrl ? testMintAutoPay : null,
      allowedMints: allowList,
    ),
  );

  @override
  Future<CashuWallet> open(String mintUrl, List<String> allowList) async {
    opened.add((mintUrl, allowList));
    if (!allowList.contains(mintUrl)) {
      throw const CashuException(CashuErrorCode.mintNotAllowed, 'not listed');
    }
    return walletFor(mintUrl);
  }
}

/// `/v1/info` stand-in: answers from [infos] by URL, or throws [error].
class FakeMintInfoFetcher implements EcashMintInfoFetcher {
  final Map<String, Object?> infos = {};
  Object? error;
  final List<String> calls = [];

  @override
  Future<Object?> fetchInfo(String mintUrl) async {
    calls.add(mintUrl);
    if (error != null) throw error!;
    if (!infos.containsKey(mintUrl)) {
      throw const EcashMintCheckException('Could not reach this mint.');
    }
    return infos[mintUrl];
  }
}

/// A NUT-06 info body for a sat/bolt11 mint.
Map<String, Object?> satMintInfo({
  String name = 'Example mint',
  List<String> units = const ['sat'],
  bool restore = true,
}) => {
  'name': name,
  'description': 'A mint for tests.',
  'version': 'Nutshell/0.16.0',
  'nuts': {
    '4': {
      'methods': [
        for (final u in units) {'method': 'bolt11', 'unit': u},
      ],
      'disabled': false,
    },
    '5': {
      'methods': [
        for (final u in units) {'method': 'bolt11', 'unit': u},
      ],
      'disabled': false,
    },
    '7': {'supported': true},
    if (restore) '9': {'supported': true},
    '12': {'supported': true},
  },
};

/// Lightning wallet stand-in. By default "paying" a fake mint invoice marks
/// the quote paid on [wallet].
class FakePayer implements LightningPayer {
  FakePayer(FakeCashuWallet wallet) : _target = (() => wallet);

  /// Pays invoices of whichever wallet [target] returns (the active mint's).
  FakePayer.forActive(FakeCashuWallet Function() target) : _target = target;

  final FakeCashuWallet Function() _target;
  FakeCashuWallet get wallet => _target();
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

/// Service over fakes. By default the active mint is a *real* mint
/// ([realMintUrl], `isTestMint == false`) next to the test mint; pass
/// [testMint] to make the FakeWallet test mint active, whose quotes turn
/// paid by themselves after [autoPayAfterChecks] checks. All wallets share
/// [ledger], so tokens move between harnesses and mints.
class EcashHarness {
  EcashHarness({
    int capSats = 100000,
    FakeCashuLedger? ledger,
    bool testMint = false,
    int autoPayAfterChecks = 3,
    int testMintMaxPolls = 30,
    List<String> extraMints = const [],
  }) : ledger = ledger ?? FakeCashuLedger() {
    opener = FakeWalletOpener(this.ledger, testMintAutoPay: autoPayAfterChecks);
    var mints = EcashMintList.initial();
    // Like a beta (v1) list: the test mint, then the real example mint.
    for (final url in [testMintUrl, if (!testMint) realMintUrl, ...extraMints]) {
      mints = mints.withMint(EcashMint(url: url, name: url));
    }
    mints = mints.withActive(testMint ? testMintUrl : realMintUrl);
    late final EcashServiceImpl s;
    opener.allowList = () => s.mintList.allowList;
    wallet = opener.walletFor(mints.activeUrl);
    payer = FakePayer.forActive(() => opener.walletFor(s.mintUrl));
    s = EcashServiceImpl(
      wallet: wallet,
      payer: payer,
      historyStore: store,
      capSats: () async => cap,
      mints: mints,
      opener: opener,
      mintStore: mintStore,
      infoFetcher: fetcher,
      maxPolls: 3,
      testMintMaxPolls: testMintMaxPolls,
      sleep: (d) async => sleeps.add(d),
    );
    service = s;
    cap = capSats;
  }

  final FakeCashuLedger ledger;
  late final FakeWalletOpener opener;
  late final FakeCashuWallet wallet;
  final InMemoryEcashHistoryStore store = InMemoryEcashHistoryStore();
  final InMemoryEcashMintStore mintStore = InMemoryEcashMintStore();
  final FakeMintInfoFetcher fetcher = FakeMintInfoFetcher();
  final List<Duration> sleeps = [];
  late final FakePayer payer;
  late final EcashServiceImpl service;
  late int cap;

  /// The fake wallet of [url] (opened on demand).
  FakeCashuWallet walletAt(String url) => opener.walletFor(url);
}
