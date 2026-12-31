/// Cashu ecash wallet abstraction.
///
/// The shape follows the Cashu Development Kit (CDK) wallet flow so that the
/// phase-2 implementation (CDK via flutter_rust_bridge, see
/// docs/CASHU_PLAN.md) can implement it directly:
///
///   mint:  [mintQuote] -> pay the Lightning request -> [mint]
///   melt:  [meltQuote] -> [melt]
///   p2p:   [sendToken] / [receiveToken]
///
/// All amounts are in satoshis.
library;

/// State of a mint quote (NUT-04).
enum MintQuoteState { unpaid, paid, issued }

/// A request to mint ecash: pay [request] (a BOLT11 invoice) to fund it.
class MintQuote {
  final String id;
  final String request;
  final int amountSats;
  final MintQuoteState state;
  final DateTime expiry;

  const MintQuote({
    required this.id,
    required this.request,
    required this.amountSats,
    required this.state,
    required this.expiry,
  });

  MintQuote copyWith({MintQuoteState? state}) => MintQuote(
    id: id,
    request: request,
    amountSats: amountSats,
    state: state ?? this.state,
    expiry: expiry,
  );
}

/// A quote for paying a Lightning invoice with ecash (NUT-05).
class MeltQuote {
  final String id;
  final String request;
  final int amountSats;

  /// Maximum Lightning fee the mint may charge; unused reserve is returned.
  final int feeReserveSats;
  final DateTime expiry;

  const MeltQuote({
    required this.id,
    required this.request,
    required this.amountSats,
    required this.feeReserveSats,
    required this.expiry,
  });
}

/// Outcome of a melt (paying a Lightning invoice with ecash).
class MeltResult {
  final bool paid;
  final int amountSats;
  final int feePaidSats;
  final String? preimage;

  const MeltResult({
    required this.paid,
    required this.amountSats,
    required this.feePaidSats,
    this.preimage,
  });
}

/// Spendable, pending and reserved ecash at one mint, in sats.
///
/// Pending and reserved ecash is not spendable: it belongs to an operation
/// that has not finished (a melt the mint is still paying, a send or receive
/// interrupted when the app was closed). [CashuWallet.recover] settles it.
class CashuBalances {
  final int spendableSats;
  final int pendingSats;
  final int reservedSats;

  const CashuBalances({
    required this.spendableSats,
    this.pendingSats = 0,
    this.reservedSats = 0,
  });

  /// Not spendable yet, but still this wallet's unless the unfinished
  /// operation completes.
  int get unsettledSats => pendingSats + reservedSats;
}

/// What [CashuWallet.recover] did with interrupted operations.
class RecoveryReport {
  /// Finished after the interruption.
  final int recovered;

  /// Rolled back: the ecash is spendable again.
  final int compensated;

  /// Still waiting (mint unreachable, payment pending): retry later.
  final int skipped;

  /// Could not be recovered.
  final int failed;

  const RecoveryReport({
    this.recovered = 0,
    this.compensated = 0,
    this.skipped = 0,
    this.failed = 0,
  });

  static const empty = RecoveryReport();

  bool get isEmpty =>
      recovered == 0 && compensated == 0 && skipped == 0 && failed == 0;

  RecoveryReport operator +(RecoveryReport o) => RecoveryReport(
    recovered: recovered + o.recovered,
    compensated: compensated + o.compensated,
    skipped: skipped + o.skipped,
    failed: failed + o.failed,
  );
}

/// State of a melt quote (NUT-05).
enum MeltState { unpaid, pending, paid, failed, unknown }

/// Status of a melt quote, from [CashuWallet.meltStatus].
class MeltStatus {
  final MeltState state;
  final int amountSats;
  final String? preimage;

  const MeltStatus({
    required this.state,
    required this.amountSats,
    this.preimage,
  });
}

/// What an encoded token claims, read offline (the mint is not contacted and
/// the proofs are not verified).
class TokenInfo {
  final int amountSats;
  final String mintUrl;

  /// False when the token's mint is not on the allow-list. Such tokens must
  /// not be claimed automatically (docs/SAKO_SPEC.md D6).
  final bool mintAllowed;

  const TokenInfo({
    required this.amountSats,
    required this.mintUrl,
    required this.mintAllowed,
  });
}

/// Errors raised by a [CashuWallet].
class CashuException implements Exception {
  final CashuErrorCode code;
  final String message;

  const CashuException(this.code, this.message);

  @override
  String toString() => 'CashuException(${code.name}): $message';
}

enum CashuErrorCode {
  invalidAmount,
  insufficientBalance,
  quoteNotFound,
  quoteNotPaid,
  quoteAlreadyIssued,
  invalidToken,
  tokenAlreadySpent,
  invalidInvoice,

  /// The mint is not on the allow-list (only the test mint during the beta).
  mintNotAllowed,

  /// The mint could not be reached (no connection, timeout, HTTP 5xx).
  network,

  /// Minting or receiving would push the ecash balance over the beta cap.
  balanceCapExceeded,

  /// The Lightning payment that funds a mint quote failed or is still
  /// pending.
  lightningPaymentFailed,

  /// Anything unexpected (storage, bad mint response, bug).
  unknown,
}

/// A Cashu wallet bound to a single mint.
abstract class CashuWallet {
  /// URL of the mint this wallet uses.
  String get mintUrl;

  /// Spendable ecash balance in sats.
  Future<int> balance();

  /// Spendable, pending and reserved ecash. Local only.
  Future<CashuBalances> balances();

  /// Finish or roll back operations interrupted by a crash or a lost
  /// connection, so their ecash is not left stuck. Needs the mint; run it in
  /// the background and not alongside another operation on this wallet.
  Future<RecoveryReport> recover();

  /// State of a melt quote this wallet created. Settles an interrupted melt
  /// for it first when it can. Throws [CashuErrorCode.quoteNotFound] for an
  /// unknown quote.
  Future<MeltStatus> meltStatus(String quoteId);

  /// Ask the mint for a Lightning invoice that, once paid, funds [amountSats].
  Future<MintQuote> mintQuote(int amountSats);

  /// Current state of a mint quote.
  Future<MintQuote> checkMintQuote(String quoteId);

  /// Mint ecash for a paid quote. Returns the amount minted.
  Future<int> mint(String quoteId);

  /// Create an encoded token (e.g. `cashuB...`) worth [amountSats] to give to
  /// someone else. The amount leaves this wallet's balance.
  Future<String> sendToken(int amountSats);

  /// Sako beta: like [sendToken], but the token is P2PK-locked (NUT-11) to
  /// [receiverPubkeyHex] (compressed secp256k1, 66 hex), so only the holder
  /// of the matching secret key can spend it. No refund key or locktime:
  /// the sender cannot take it back.
  Future<String> sendTokenLocked(int amountSats, String receiverPubkeyHex);

  /// Read an encoded token offline: claimed amount and issuing mint.
  /// Throws [CashuErrorCode.invalidToken] if it cannot be parsed.
  Future<TokenInfo> decodeToken(String token);

  /// Claim an encoded token into this wallet. Returns the amount received.
  Future<int> receiveToken(String token);

  /// Ask the mint what paying [bolt11Invoice] with ecash would cost.
  Future<MeltQuote> meltQuote(String bolt11Invoice);

  /// Pay the Lightning invoice behind [quoteId] with ecash.
  ///
  /// Waits a short while (15 s in the CDK wallet) for the payment to settle.
  /// If the mint is still routing it after that, returns `paid: false` and
  /// the ecash stays pending until [meltStatus] or [recover] settles it.
  Future<MeltResult> melt(String quoteId);

  /// Recover this seed's ecash at this mint (NUT-09 over NUT-13). Returns the
  /// unspent sats found, including any already held.
  Future<int> restore();

  /// Move all spendable ecash here into [target], a wallet for the same mint
  /// with another seed (old ecash words to the recovery-phrase ones). One
  /// swap; returns the sats [target] received after the mint's fee.
  Future<int> moveAllTo(CashuWallet target);

  /// The wallet's Lightning address, `<npub>@npubx.cash`.
  ///
  /// The npub is derived from the ecash recovery words, so it is the same on
  /// every mint and comes back after a restore. It is not the user's Nostr
  /// profile key. Does not contact anything.
  String lightningAddress();

  /// Mint the ecash paid to [lightningAddress] into this wallet. Returns the
  /// sats added (0 when nothing was waiting).
  ///
  /// npubx.cash and the mint hold payments until they are claimed
  /// (custodial). The first call also points npubx.cash at this wallet's
  /// mint for future payments. Throws [CashuErrorCode.network] when
  /// npubx.cash or the mint cannot be reached.
  Future<int> claimLightningAddress();
}
