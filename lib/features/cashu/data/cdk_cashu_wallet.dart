import 'package:sabi_wallet/features/cashu/bridge/generated/api/ecash.dart'
    as ffi;
import 'package:sabi_wallet/features/cashu/domain/cashu_wallet.dart';

/// Decodes a token offline, checking its mint against [allowedMints].
/// Defaults to the Rust `decode_token`; tests can pass their own.
typedef TokenDecoder =
    ffi.EcashTokenSummary Function(String token, List<String> allowedMints);

/// [CashuWallet] backed by CDK (`rust/sabi_cashu`) through
/// flutter_rust_bridge. Converts FFI types and maps every Rust error to a
/// [CashuException] via [mapEcashError].
///
/// [allowedMints] returns the user's current mint list; it is passed to the
/// Rust `decode_token` (the same list the wallet was opened with).
class CdkCashuWallet implements CashuWallet {
  CdkCashuWallet(
    this._wallet, {
    required List<String> Function() allowedMints,
    TokenDecoder? decoder,
  }) : _allowed = allowedMints,
       _decode =
           decoder ??
           ((t, allowed) => ffi.decodeToken(token: t, allowedMints: allowed));

  final ffi.EcashWallet _wallet;
  final List<String> Function() _allowed;
  final TokenDecoder _decode;

  /// The underlying FFI wallet (to open sibling wallets for other mints).
  ffi.EcashWallet get ffiWallet => _wallet;

  @override
  String get mintUrl => _wallet.mintUrl;

  @override
  Future<int> balance() =>
      _guard(() async => (await _wallet.balance()).toInt());

  @override
  Future<CashuBalances> balances() => _guard(() async {
    final b = await _wallet.balances();
    return CashuBalances(
      spendableSats: b.spendableSats.toInt(),
      pendingSats: b.pendingSats.toInt(),
      reservedSats: b.reservedSats.toInt(),
    );
  });

  @override
  Future<RecoveryReport> recover() => _guard(() async {
    final r = await _wallet.recover();
    return RecoveryReport(
      recovered: r.recovered,
      compensated: r.compensated,
      skipped: r.skipped,
      failed: r.failed,
    );
  });

  @override
  Future<MeltStatus> meltStatus(String quoteId) => _guard(() async {
    final s = await _wallet.meltStatus(quoteId: quoteId);
    return MeltStatus(
      state: switch (s.state) {
        ffi.EcashMeltState.unpaid => MeltState.unpaid,
        ffi.EcashMeltState.pending => MeltState.pending,
        ffi.EcashMeltState.paid => MeltState.paid,
        ffi.EcashMeltState.failed => MeltState.failed,
        ffi.EcashMeltState.unknown => MeltState.unknown,
      },
      amountSats: s.amountSats.toInt(),
      preimage: s.preimage,
    );
  });

  @override
  Future<MintQuote> mintQuote(int amountSats) => _guard(
    () async =>
        _mintQuote(await _wallet.mintQuote(amountSats: _sats(amountSats))),
  );

  @override
  Future<MintQuote> checkMintQuote(String quoteId) => _guard(
    () async => _mintQuote(await _wallet.checkMintQuote(quoteId: quoteId)),
  );

  @override
  Future<int> mint(String quoteId) =>
      _guard(() async => (await _wallet.mint(quoteId: quoteId)).toInt());

  @override
  Future<String> sendToken(int amountSats) =>
      _guard(() => _wallet.sendToken(amountSats: _sats(amountSats)));

  @override
  Future<String> sendTokenLocked(int amountSats, String receiverPubkeyHex) =>
      _guard(
        () => _wallet.sendTokenLocked(
          amountSats: _sats(amountSats),
          receiverPubkeyHex: receiverPubkeyHex,
        ),
      );

  @override
  Future<TokenInfo> decodeToken(String token) => _guard(() async {
    final s = _decode(token, _allowed());
    return TokenInfo(
      amountSats: s.amountSats.toInt(),
      mintUrl: s.mintUrl,
      mintAllowed: s.mintAllowed,
    );
  });

  @override
  Future<int> receiveToken(String token) =>
      _guard(() async => (await _wallet.receiveToken(token: token)).toInt());

  @override
  Future<MeltQuote> meltQuote(String bolt11Invoice) => _guard(() async {
    final q = await _wallet.meltQuote(bolt11Invoice: bolt11Invoice);
    return MeltQuote(
      id: q.id,
      request: q.request,
      amountSats: q.amountSats.toInt(),
      feeReserveSats: q.feeReserveSats.toInt(),
      expiry: _expiry(q.expiryUnix),
    );
  });

  @override
  Future<MeltResult> melt(String quoteId) => _guard(() async {
    final r = await _wallet.melt(quoteId: quoteId);
    return MeltResult(
      paid: r.paid,
      amountSats: r.amountSats.toInt(),
      feePaidSats: r.feePaidSats.toInt(),
      preimage: r.preimage,
    );
  });

  static BigInt _sats(int amountSats) {
    if (amountSats <= 0) {
      throw const CashuException(
        CashuErrorCode.invalidAmount,
        'Amount must be greater than zero',
      );
    }
    return BigInt.from(amountSats);
  }

  static DateTime _expiry(BigInt unix) =>
      unix == BigInt.zero
          ? DateTime.now().add(const Duration(minutes: 10))
          : DateTime.fromMillisecondsSinceEpoch(unix.toInt() * 1000);

  static MintQuote _mintQuote(ffi.EcashMintQuote q) => MintQuote(
    id: q.id,
    request: q.request,
    amountSats: q.amountSats.toInt(),
    state: switch (q.state) {
      ffi.EcashMintQuoteState.unpaid => MintQuoteState.unpaid,
      ffi.EcashMintQuoteState.paid => MintQuoteState.paid,
      ffi.EcashMintQuoteState.issued => MintQuoteState.issued,
    },
    expiry: _expiry(q.expiryUnix),
  );

  @override
  Future<int> restore() =>
      _guard(() async => (await _wallet.restore()).toInt());

  @override
  Future<int> moveAllTo(CashuWallet target) {
    if (target is! CdkCashuWallet) {
      throw ArgumentError.value(target, 'target', 'not a CDK wallet');
    }
    return _guard(
      () async => (await _wallet.moveAllTo(target: target._wallet)).toInt(),
    );
  }

  @override
  String lightningAddress() {
    try {
      return _wallet.lightningAddress();
    } on ffi.EcashError catch (e) {
      throw mapEcashError(e);
    }
  }

  @override
  Future<int> claimLightningAddress() =>
      _guard(() async => (await _wallet.claimLightningAddress()).toInt());

  static Future<T> _guard<T>(Future<T> Function() body) async {
    try {
      return await body();
    } on CashuException {
      rethrow;
    } on ffi.EcashError catch (e) {
      throw mapEcashError(e);
    }
  }
}

/// Maps a Rust [ffi.EcashError] (code = Dart [CashuErrorCode] name, or
/// `mintNotAllowed` / `network` / `internal`) to a [CashuException].
CashuException mapEcashError(ffi.EcashError e) {
  final code = switch (e.code) {
    'internal' => CashuErrorCode.unknown,
    final name =>
      CashuErrorCode.values.asNameMap()[name] ?? CashuErrorCode.unknown,
  };
  return CashuException(code, e.message);
}
