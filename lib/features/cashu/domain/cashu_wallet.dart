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
}

/// A Cashu wallet bound to a single mint.
abstract class CashuWallet {
  /// URL of the mint this wallet uses.
  String get mintUrl;

  /// Spendable ecash balance in sats.
  Future<int> balance();

  /// Ask the mint for a Lightning invoice that, once paid, funds [amountSats].
  Future<MintQuote> mintQuote(int amountSats);

  /// Current state of a mint quote.
  Future<MintQuote> checkMintQuote(String quoteId);

  /// Mint ecash for a paid quote. Returns the amount minted.
  Future<int> mint(String quoteId);

  /// Create an encoded token (e.g. `cashuB...`) worth [amountSats] to give to
  /// someone else. The amount leaves this wallet's balance.
  Future<String> sendToken(int amountSats);

  /// Claim an encoded token into this wallet. Returns the amount received.
  Future<int> receiveToken(String token);

  /// Ask the mint what paying [bolt11Invoice] with ecash would cost.
  Future<MeltQuote> meltQuote(String bolt11Invoice);

  /// Pay the Lightning invoice behind [quoteId] with ecash.
  Future<MeltResult> melt(String quoteId);
}
