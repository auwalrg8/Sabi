import 'dart:convert';

import 'package:sabi_wallet/features/cashu/domain/cashu_wallet.dart';

/// In-memory [CashuWallet] for development, UI work and tests.
///
/// No network, no mint, no real money. Tokens look like
/// `cashuFake<base64>` and only this fake (sharing a [FakeCashuLedger])
/// accepts them. Mint quotes must be marked paid with [simulatePayment],
/// standing in for paying the Lightning invoice, or (like the FakeWallet
/// test mint) turn paid by themselves after [autoPayAfterChecks] checks.
class FakeCashuWallet implements CashuWallet {
  FakeCashuWallet({
    this.mintUrl = 'https://fake-mint.invalid',
    this.autoPayAfterChecks,
    this.allowedMints,
    FakeCashuLedger? ledger,
    DateTime Function()? clock,
  }) : _ledger = ledger ?? FakeCashuLedger(),
       _now = clock ?? DateTime.now;

  /// The allow-list used by [decodeToken] (like the Rust `decode_token`).
  /// Null: only this wallet's own mint is allowed.
  List<String> Function()? allowedMints;

  static const String tokenPrefix = 'cashuFake';

  /// Prefix of the Sako-shaped form of a fake token (see [toSakoShape]).
  static const String sakoShapePrefix = 'cashuB';

  /// The same fake token with a `cashuB` prefix, so it has the shape of a
  /// V4 token and can travel through the `sako` package (which only
  /// carries `cashuA`/`cashuB` strings; its body is base64url JSON, so Sako
  /// carries it raw). [decodeToken] and [receiveToken] accept both forms.
  /// Worth nothing outside a [FakeCashuLedger].
  static String toSakoShape(String token) {
    if (!token.startsWith(tokenPrefix)) {
      throw ArgumentError.value('<token>', 'token', 'not a fake token');
    }
    return sakoShapePrefix + token.substring(tokenPrefix.length);
  }

  @override
  final String mintUrl;

  /// When set, an unpaid mint quote becomes paid on this many-th
  /// [checkMintQuote] call (FakeWallet test mint behaviour).
  final int? autoPayAfterChecks;

  /// Number of [checkMintQuote] calls so far.
  int checkMintQuoteCalls = 0;

  /// Number of [mintQuote] calls so far.
  int mintQuoteCalls = 0;
  final Map<String, int> _checks = {};

  final FakeCashuLedger _ledger;
  final DateTime Function() _now;
  final Map<String, MintQuote> _mintQuotes = {};
  final Map<String, MeltQuote> _meltQuotes = {};
  int _balance = 0;
  int _counter = 0;

  String _nextId(String kind) => '$kind-${++_counter}';

  @override
  Future<int> balance() async {
    if (failBalance) {
      throw const CashuException(CashuErrorCode.network, 'balance unavailable');
    }
    return _balance;
  }

  /// Tests: make [balance] fail, as when the wallet can't be read.
  bool failBalance = false;

  /// Tests: ecash set aside by an unfinished operation (as after a crash
  /// mid-send). [recover] returns it to the balance.
  int reservedSats = 0;

  /// Ecash in melts the mint is still paying.
  int get pendingSats => _melts.values
      .where((m) => m.state == MeltState.pending)
      .fold(0, (sum, m) => sum + m.amount);

  /// Tests: the next [melt] stays pending at the mint (returns `paid: false`).
  bool nextMeltPending = false;

  /// Tests: the next [melt] is cut off after the ecash left the balance, as
  /// when the app loses its connection mid-melt (throws a network error).
  bool interruptNextMelt = false;

  /// Tests: what pending melts turn into on [recover] / [meltStatus].
  /// [MeltState.pending] keeps them waiting.
  MeltState pendingMeltsResolveTo = MeltState.pending;

  /// Tests: make [recover] fail, as when the mint can't be reached.
  bool failRecover = false;

  /// Number of [recover] calls so far.
  int recoverCalls = 0;

  final Map<String, ({MeltState state, int amount})> _melts = {};

  @override
  Future<CashuBalances> balances() async => CashuBalances(
    spendableSats: await balance(),
    pendingSats: pendingSats,
    reservedSats: reservedSats,
  );

  /// Sats a fresh wallet with this seed would find at the mint (tests set it).
  int restorableSats = 0;
  int restoreCalls = 0;

  @override
  Future<int> restore() async {
    restoreCalls++;
    _balance += restorableSats;
    final found = _balance;
    restorableSats = 0;
    return found;
  }

  /// Fee the fake mint takes on [moveAllTo].
  int moveFeeSats = 0;

  /// When true, [moveAllTo] throws a network error.
  bool failMove = false;

  @override
  Future<int> moveAllTo(CashuWallet target) async {
    if (failMove) {
      throw const CashuException(CashuErrorCode.network, 'mint unreachable');
    }
    if (target is! FakeCashuWallet || target.mintUrl != mintUrl) {
      throw ArgumentError.value(target, 'target', 'not the same fake mint');
    }
    if (_balance == 0) return 0;
    final moved = _balance - moveFeeSats;
    _balance = 0;
    target._balance += moved;
    return moved;
  }

  /// Fake Lightning address (one per fake mint URL).
  @override
  String lightningAddress() =>
      'npub1fake${mintUrl.hashCode.abs()}@npubx.cash';

  /// Sats paid to [lightningAddress] and not yet claimed. Tests set this.
  int lightningAddressInbox = 0;

  /// When true, [claimLightningAddress] throws a network error.
  bool failLightningAddressClaim = false;

  int lightningAddressClaims = 0;

  @override
  Future<int> claimLightningAddress() async {
    lightningAddressClaims++;
    if (failLightningAddressClaim) {
      throw const CashuException(
        CashuErrorCode.network,
        'npubx.cash unreachable',
      );
    }
    final sats = lightningAddressInbox;
    lightningAddressInbox = 0;
    _balance += sats;
    return sats;
  }

  @override
  Future<RecoveryReport> recover() async {
    recoverCalls++;
    if (failRecover) {
      throw const CashuException(CashuErrorCode.network, 'mint unreachable');
    }
    var report = RecoveryReport.empty;
    if (reservedSats > 0) {
      _balance += reservedSats;
      reservedSats = 0;
      report += const RecoveryReport(compensated: 1);
    }
    for (final id in _melts.keys.toList()) {
      if (_melts[id]!.state != MeltState.pending) continue;
      report += switch (_settleMelt(id)) {
        MeltState.paid => const RecoveryReport(recovered: 1),
        MeltState.pending => const RecoveryReport(skipped: 1),
        _ => const RecoveryReport(compensated: 1),
      };
    }
    return report;
  }

  @override
  Future<MeltStatus> meltStatus(String quoteId) async {
    final m = _melts[quoteId];
    if (m == null) {
      if (_meltQuotes.containsKey(quoteId)) {
        return MeltStatus(
          state: MeltState.unpaid,
          amountSats: _meltQuotes[quoteId]!.amountSats,
        );
      }
      throw const CashuException(
        CashuErrorCode.quoteNotFound,
        'Unknown melt quote',
      );
    }
    final state = m.state == MeltState.pending ? _settleMelt(quoteId) : m.state;
    return MeltStatus(state: state, amountSats: m.amount);
  }

  /// Moves a pending melt to [pendingMeltsResolveTo]; a failed or unpaid
  /// melt returns its ecash.
  MeltState _settleMelt(String id) {
    final m = _melts[id]!;
    final to = pendingMeltsResolveTo;
    if (to == MeltState.pending) return to;
    if (to != MeltState.paid) _balance += m.amount;
    _melts[id] = (state: to, amount: m.amount);
    return to;
  }

  @override
  Future<MintQuote> mintQuote(int amountSats) async {
    _requirePositive(amountSats);
    mintQuoteCalls++;
    final id = _nextId('mintq');
    final quote = MintQuote(
      id: id,
      request: 'lnbcfake${amountSats}n1$id',
      amountSats: amountSats,
      state: MintQuoteState.unpaid,
      expiry: _now().add(const Duration(minutes: 10)),
    );
    _mintQuotes[id] = quote;
    return quote;
  }

  /// Test/dev helper: pretend the quote's Lightning invoice was paid.
  void simulatePayment(String quoteId) {
    final quote = _requireMintQuote(quoteId);
    if (quote.state == MintQuoteState.unpaid) {
      _mintQuotes[quoteId] = quote.copyWith(state: MintQuoteState.paid);
    }
  }

  @override
  Future<MintQuote> checkMintQuote(String quoteId) async {
    checkMintQuoteCalls++;
    final quote = _requireMintQuote(quoteId);
    final n = _checks[quoteId] = (_checks[quoteId] ?? 0) + 1;
    if (autoPayAfterChecks != null && n >= autoPayAfterChecks!) {
      simulatePayment(quoteId);
      return _requireMintQuote(quoteId);
    }
    return quote;
  }

  @override
  Future<int> mint(String quoteId) async {
    final quote = _requireMintQuote(quoteId);
    switch (quote.state) {
      case MintQuoteState.unpaid:
        throw const CashuException(
          CashuErrorCode.quoteNotPaid,
          'Mint quote has not been paid',
        );
      case MintQuoteState.issued:
        throw const CashuException(
          CashuErrorCode.quoteAlreadyIssued,
          'Ecash for this quote was already minted',
        );
      case MintQuoteState.paid:
        _mintQuotes[quoteId] = quote.copyWith(state: MintQuoteState.issued);
        _balance += quote.amountSats;
        return quote.amountSats;
    }
  }

  @override
  Future<String> sendToken(int amountSats) async {
    _requirePositive(amountSats);
    _requireBalance(amountSats);
    final tokenId = _ledger.issue(amountSats, mintUrl);
    _balance -= amountSats;
    final payload = jsonEncode({'id': tokenId, 'amount': amountSats});
    return '$tokenPrefix${base64Url.encode(utf8.encode(payload))}';
  }

  /// The key each locked fake token was locked to, by token id (tests).
  final Map<String, String> lockedTo = {};

  @override
  Future<String> sendTokenLocked(
    int amountSats,
    String receiverPubkeyHex,
  ) async {
    if (!RegExp(r'^0[23][0-9a-fA-F]{64}$').hasMatch(receiverPubkeyHex)) {
      throw const CashuException(
        CashuErrorCode.invalidToken,
        'invalid receiver public key',
      );
    }
    final token = await sendToken(amountSats);
    lockedTo[_decodeTokenId(token)] = receiverPubkeyHex.toLowerCase();
    _ledger.lock(_decodeTokenId(token));
    return token;
  }

  @override
  Future<TokenInfo> decodeToken(String token) async {
    final payload = _decodePayload(token.trim());
    final tokenMint = _ledger.mintOf(payload.id) ?? mintUrl;
    return TokenInfo(
      amountSats: payload.amount,
      mintUrl: tokenMint,
      mintAllowed:
          allowedMints == null
              ? tokenMint == mintUrl
              : allowedMints!().any(
                (m) =>
                    m.toLowerCase().replaceAll(RegExp(r'/+$'), '') ==
                    tokenMint.toLowerCase().replaceAll(RegExp(r'/+$'), ''),
              ),
    );
  }

  @override
  Future<int> receiveToken(String token) async {
    final tokenId = _decodeTokenId(token.trim());
    if (_ledger.isLocked(tokenId)) {
      // Like a real mint without the receiver's signature: no fake wallet
      // holds a lock key (that part is undecided in Sabi).
      throw const CashuException(
        CashuErrorCode.invalidToken,
        'Locked to another key',
      );
    }
    final amount = _ledger.redeem(tokenId, mintUrl);
    _balance += amount;
    return amount;
  }

  @override
  Future<MeltQuote> meltQuote(String bolt11Invoice) async {
    final amount = parseBolt11AmountSats(bolt11Invoice);
    if (amount == null || amount <= 0) {
      throw const CashuException(
        CashuErrorCode.invalidInvoice,
        'Invoice must be a BOLT11 invoice with an amount',
      );
    }
    final id = _nextId('meltq');
    final quote = MeltQuote(
      id: id,
      request: bolt11Invoice,
      amountSats: amount,
      feeReserveSats: amount ~/ 100 < 1 ? 1 : amount ~/ 100,
      expiry: _now().add(const Duration(minutes: 10)),
    );
    _meltQuotes[id] = quote;
    return quote;
  }

  @override
  Future<MeltResult> melt(String quoteId) async {
    final quote = _meltQuotes.remove(quoteId);
    if (quote == null) {
      throw const CashuException(
        CashuErrorCode.quoteNotFound,
        'Unknown melt quote',
      );
    }
    final total = quote.amountSats + quote.feeReserveSats;
    _requireBalance(total);
    // The fake "routes" for free: the whole fee reserve is returned as change.
    _balance -= quote.amountSats;
    if (interruptNextMelt) {
      interruptNextMelt = false;
      _melts[quoteId] = (state: MeltState.pending, amount: quote.amountSats);
      throw const CashuException(CashuErrorCode.network, 'connection lost');
    }
    if (nextMeltPending) {
      nextMeltPending = false;
      _melts[quoteId] = (state: MeltState.pending, amount: quote.amountSats);
      return MeltResult(
        paid: false,
        amountSats: quote.amountSats,
        feePaidSats: 0,
      );
    }
    _melts[quoteId] = (state: MeltState.paid, amount: quote.amountSats);
    return MeltResult(paid: true, amountSats: quote.amountSats, feePaidSats: 0);
  }

  MintQuote _requireMintQuote(String quoteId) {
    final quote = _mintQuotes[quoteId];
    if (quote == null) {
      throw const CashuException(
        CashuErrorCode.quoteNotFound,
        'Unknown mint quote',
      );
    }
    return quote;
  }

  void _requirePositive(int amountSats) {
    if (amountSats <= 0) {
      throw const CashuException(
        CashuErrorCode.invalidAmount,
        'Amount must be greater than zero',
      );
    }
  }

  void _requireBalance(int amountSats) {
    if (amountSats > _balance) {
      throw const CashuException(
        CashuErrorCode.insufficientBalance,
        'Not enough ecash',
      );
    }
  }

  String _decodeTokenId(String token) => _decodePayload(token).id;

  ({String id, int amount}) _decodePayload(String token) {
    const invalid = CashuException(
      CashuErrorCode.invalidToken,
      'Not a valid ecash token',
    );
    final String body;
    if (token.startsWith(tokenPrefix)) {
      body = token.substring(tokenPrefix.length);
    } else if (token.startsWith(sakoShapePrefix)) {
      body = token.substring(sakoShapePrefix.length);
    } else {
      throw invalid;
    }
    try {
      final json = utf8.decode(base64Url.decode(body));
      final map = jsonDecode(json) as Map<String, dynamic>;
      return (id: map['id'] as String, amount: map['amount'] as int);
    } catch (_) {
      throw invalid;
    }
  }

  /// Amount in sats encoded in a BOLT11 human-readable part, e.g.
  /// `lnbc2500u1...` = 250,000 sats. Returns null if there is no amount.
  static int? parseBolt11AmountSats(String invoice) {
    final match = RegExp(
      r'^ln(?:bc|tb|bcrt|tbs)(\d+)([munp]?)1',
    ).firstMatch(invoice.trim().toLowerCase());
    if (match == null) return null;
    final value = BigInt.parse(match.group(1)!);
    // 1 BTC = 100,000,000 sats; multipliers are fractions of a BTC.
    final millisats = switch (match.group(2)) {
      'm' => value * BigInt.from(100000000),
      'u' => value * BigInt.from(100000),
      'n' => value * BigInt.from(100),
      'p' => value ~/ BigInt.from(10),
      _ => value * BigInt.from(100000000000),
    };
    return (millisats ~/ BigInt.from(1000)).toInt();
  }
}

/// Shared record of issued fake tokens, so tokens can move between
/// [FakeCashuWallet] instances (sender and receiver) and be spent only once.
class FakeCashuLedger {
  final Set<String> _locked = {};

  /// Marks a token as P2PK-locked (fake: nobody can redeem it).
  void lock(String tokenId) => _locked.add(tokenId);

  bool isLocked(String tokenId) => _locked.contains(tokenId);

  final Map<String, _FakeToken> _tokens = {};
  int _counter = 0;

  String issue(int amountSats, String mintUrl) {
    final id = 'tok-${++_counter}-${DateTime.now().microsecondsSinceEpoch}';
    _tokens[id] = _FakeToken(amountSats, mintUrl);
    return id;
  }

  /// Mint that issued [tokenId], or null if unknown.
  String? mintOf(String tokenId) => _tokens[tokenId]?.mintUrl;

  int redeem(String tokenId, String mintUrl) {
    final token = _tokens[tokenId];
    if (token == null || token.mintUrl != mintUrl) {
      throw const CashuException(
        CashuErrorCode.invalidToken,
        'Token is not from this mint',
      );
    }
    if (token.spent) {
      throw const CashuException(
        CashuErrorCode.tokenAlreadySpent,
        'Token has already been claimed',
      );
    }
    token.spent = true;
    return token.amountSats;
  }
}

class _FakeToken {
  _FakeToken(this.amountSats, this.mintUrl);

  final int amountSats;
  final String mintUrl;
  bool spent = false;
}
