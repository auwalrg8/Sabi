import 'package:sabi_wallet/core/widgets/sabi/sabi_payment.dart' show sabiSats;
import 'package:sabi_wallet/features/cashu/application/lightning_failure.dart';
import 'package:sabi_wallet/features/cashu/data/ecash_history_store.dart';
import 'package:sabi_wallet/features/cashu/data/lightning_payer.dart';
import 'package:sabi_wallet/features/cashu/domain/cashu_wallet.dart';
import 'package:sabi_wallet/features/cashu/domain/ecash_history.dart';
import 'package:sabi_wallet/features/cashu/domain/ecash_limits.dart';
import 'package:sabi_wallet/features/cashu/domain/ecash_mint_profile.dart';
import 'package:sabi_wallet/services/breez_spark_service.dart'
    show PaymentPendingException;

/// Progress of [EcashService.mintFromLightning], for the UI.
enum EcashMintStage {
  requestingInvoice,
  payingInvoice,
  waitingForMint,
  minting,
}

/// What the ecash beta screen needs. The UI depends only on this interface,
/// so widget tests can swap in a fake.
abstract class EcashService {
  String get mintUrl;

  /// What kind of mint this is (test mint: free sats, no real payments).
  EcashMintProfile get mintProfile;

  Future<int> balance();

  /// Beta balance cap in sats (from [EcashLimits.betaCapNgn]).
  Future<int> capSats();

  /// Activity, newest first.
  Future<List<EcashHistoryEntry>> history();

  /// Mint [amountSats] of ecash. On a real mint this pays the mint's invoice
  /// from the main Lightning wallet; on a test mint
  /// ([EcashMintProfile.isTestMint]) nothing is paid: the mint marks the
  /// quote paid by itself. Returns the sats minted.
  Future<int> mintFromLightning(
    int amountSats, {
    void Function(EcashMintStage stage)? onStage,
  });

  /// Finish mints whose Lightning payment went through but which were not
  /// minted yet (app closed, mint slow). Returns sats minted.
  Future<int> resumePendingMints();

  /// Create a token worth [amountSats] (bearer money: show it once, never log).
  Future<String> createToken(int amountSats);

  /// Read a token offline (amount, mint) without claiming it.
  Future<TokenInfo> inspectToken(String token);

  /// Claim a token into the wallet. Returns sats received.
  Future<int> redeemToken(String token);

  /// Quote for paying [bolt11] with ecash.
  Future<MeltQuote> meltQuote(String bolt11);

  /// An invoice from the main Lightning wallet, to withdraw ecash into.
  /// Refused on a test mint: test sats can't become real bitcoin.
  Future<String> withdrawInvoice(int amountSats);

  /// Pay a melt quote with ecash.
  Future<MeltResult> melt(MeltQuote quote);
}

class EcashServiceImpl implements EcashService {
  EcashServiceImpl({
    required CashuWallet wallet,
    required LightningPayer payer,
    required EcashHistoryStore historyStore,
    required Future<int> Function() capSats,
    EcashMintProfile? mintProfile,
    this.pollInterval = const Duration(seconds: 2),
    this.maxPolls = 30,
    this.testMintPollInterval = const Duration(seconds: 1),
    this.testMintMaxPolls = 30,
    DateTime Function()? clock,
    Future<void> Function(Duration)? sleep,
  }) : mintProfile = mintProfile ?? EcashMintProfile.forUrl(wallet.mintUrl),
       _wallet = wallet,
       _payer = payer,
       _store = historyStore,
       _capSats = capSats,
       _now = clock ?? DateTime.now,
       _sleep = sleep ?? Future<void>.delayed;

  final CashuWallet _wallet;
  final LightningPayer _payer;
  final EcashHistoryStore _store;
  final Future<int> Function() _capSats;
  final DateTime Function() _now;
  final Future<void> Function(Duration) _sleep;
  final Duration pollInterval;
  final int maxPolls;

  /// How often / how many times to check a test-mint quote (it turns PAID by
  /// itself after a few seconds).
  final Duration testMintPollInterval;
  final int testMintMaxPolls;
  int _ids = 0;

  @override
  final EcashMintProfile mintProfile;

  bool get _isTestMint => mintProfile.isTestMint;

  @override
  String get mintUrl => _wallet.mintUrl;

  @override
  Future<int> balance() => _wallet.balance();

  @override
  Future<int> capSats() => _capSats();

  @override
  Future<List<EcashHistoryEntry>> history() => _store.load();

  @override
  Future<int> mintFromLightning(
    int amountSats, {
    void Function(EcashMintStage stage)? onStage,
  }) async {
    _requirePositive(amountSats);
    await _requireUnderCap(amountSats);
    if (_isTestMint) return _mintFree(amountSats, onStage);
    await _requireMainWalletFunds(amountSats);

    onStage?.call(EcashMintStage.requestingInvoice);
    final quote = await _wallet.mintQuote(amountSats);
    var entry = EcashHistoryEntry(
      id: _newId(),
      type: EcashTxType.mint,
      amountSats: amountSats,
      time: _now(),
      status: EcashTxStatus.pending,
      quoteId: quote.id,
      note: 'Paying the mint',
      testMint: false,
    );
    await _upsert(entry);

    onStage?.call(EcashMintStage.payingInvoice);
    try {
      await _payer.payInvoice(quote.request);
    } on PaymentPendingException {
      await _upsert(entry.copyWith(note: 'Lightning payment pending'));
      throw const EcashUserException(
        CashuErrorCode.lightningPaymentFailed,
        'Your Lightning payment is still pending. The ecash will be added '
        'once it completes; check back in a few minutes.',
      );
    } catch (e) {
      // The mint quote stays unpaid; the entry is closed as failed so it is
      // not resumed. Only the redacted reason is kept (never the invoice).
      final reason = lightningFailureReason(e);
      await _upsert(
        entry.copyWith(
          status: EcashTxStatus.failed,
          note: 'Lightning payment failed: $reason',
        ),
      );
      throw EcashUserException(
        CashuErrorCode.lightningPaymentFailed,
        'The Lightning payment to the mint failed ($reason), so no ecash was '
        'minted and nothing left your main wallet.',
      );
    }

    onStage?.call(EcashMintStage.waitingForMint);
    entry = entry.copyWith(note: 'Paid, waiting for the mint');
    await _upsert(entry);
    final paid = await _waitUntilPaid(quote.id, pollInterval, maxPolls);
    if (!paid) {
      throw const EcashUserException(
        CashuErrorCode.network,
        'You paid the mint, but it has not confirmed yet. Your ecash will be '
        'minted automatically next time you open this screen.',
      );
    }

    onStage?.call(EcashMintStage.minting);
    return _finishMint(entry, quote.id, quote.amountSats);
  }

  /// Test mint: ask for a quote and wait for the mint to mark it paid by
  /// itself. Nothing is paid from the main wallet.
  Future<int> _mintFree(
    int amountSats,
    void Function(EcashMintStage stage)? onStage,
  ) async {
    onStage?.call(EcashMintStage.requestingInvoice);
    final quote = await _wallet.mintQuote(amountSats);
    final entry = EcashHistoryEntry(
      id: _newId(),
      type: EcashTxType.mint,
      amountSats: amountSats,
      time: _now(),
      status: EcashTxStatus.pending,
      quoteId: quote.id,
      note: 'Waiting for the test mint',
      testMint: true,
    );
    await _upsert(entry);

    onStage?.call(EcashMintStage.waitingForMint);
    final paid = await _waitUntilPaid(
      quote.id,
      testMintPollInterval,
      testMintMaxPolls,
    );
    if (!paid) {
      throw const EcashUserException(
        CashuErrorCode.network,
        'The test mint has not released the sats yet. They will be added '
        'automatically next time you open this screen.',
      );
    }

    onStage?.call(EcashMintStage.minting);
    return _finishMint(entry, quote.id, quote.amountSats);
  }

  /// Real mint: refuse before asking for a quote if the main wallet cannot
  /// cover the amount plus a routing fee reserve.
  Future<void> _requireMainWalletFunds(int amountSats) async {
    final int available;
    try {
      available = await _payer.availableSats();
    } catch (_) {
      // Balance unknown: let the payment itself report what went wrong.
      return;
    }
    final needed = amountSats + EcashLimits.lightningFeeReserveSats(amountSats);
    if (available < needed) {
      throw EcashUserException(
        CashuErrorCode.insufficientBalance,
        'You have ${sabiSats(available)} in your main wallet. Adding '
        '${sabiSats(amountSats)} needs about ${sabiSats(needed)} including '
        'the Lightning fee. Enter a smaller amount.',
      );
    }
  }

  @override
  Future<int> resumePendingMints() async {
    var total = 0;
    final pending = (await _store.load()).where(
      (e) =>
          e.type == EcashTxType.mint &&
          e.status == EcashTxStatus.pending &&
          e.quoteId != null,
    );
    for (final entry in pending) {
      try {
        final quote = await _wallet.checkMintQuote(entry.quoteId!);
        switch (quote.state) {
          case MintQuoteState.paid:
            total += await _finishMint(entry, quote.id, quote.amountSats);
          case MintQuoteState.issued:
            await _upsert(
              entry.copyWith(status: EcashTxStatus.completed, note: ''),
            );
          case MintQuoteState.unpaid:
            if (quote.expiry.isBefore(_now())) {
              await _upsert(
                entry.copyWith(
                  status: EcashTxStatus.failed,
                  note: 'Invoice expired unpaid',
                ),
              );
            }
        }
      } on CashuException catch (e) {
        if (e.code == CashuErrorCode.quoteNotFound) {
          await _upsert(
            entry.copyWith(
              status: EcashTxStatus.failed,
              note: 'Mint no longer knows this quote',
            ),
          );
        }
        // Anything else (offline, mint down): try again next time.
      }
    }
    return total;
  }

  @override
  Future<String> createToken(int amountSats) async {
    _requirePositive(amountSats);
    final token = await _wallet.sendToken(amountSats);
    await _upsert(
      EcashHistoryEntry(
        id: _newId(),
        type: EcashTxType.send,
        amountSats: amountSats,
        time: _now(),
        status: EcashTxStatus.completed,
        testMint: _isTestMint,
      ),
    );
    return token;
  }

  @override
  Future<TokenInfo> inspectToken(String token) =>
      _wallet.decodeToken(token.trim());

  @override
  Future<int> redeemToken(String token) async {
    final trimmed = token.trim();
    final info = await _wallet.decodeToken(trimmed);
    if (!info.mintAllowed) {
      throw EcashUserException(
        CashuErrorCode.mintNotAllowed,
        'This token is from a mint Sabi does not support '
        '(${info.mintUrl}). Its value is unknown, so it was not claimed.',
      );
    }
    await _requireUnderCap(info.amountSats);
    final received = await _wallet.receiveToken(trimmed);
    await _upsert(
      EcashHistoryEntry(
        id: _newId(),
        type: EcashTxType.receive,
        amountSats: received,
        feeSats: info.amountSats > received ? info.amountSats - received : 0,
        time: _now(),
        status: EcashTxStatus.completed,
        testMint: _isTestMint,
      ),
    );
    return received;
  }

  @override
  Future<MeltQuote> meltQuote(String bolt11) {
    var invoice = bolt11.trim();
    if (invoice.toLowerCase().startsWith('lightning:')) {
      invoice = invoice.substring('lightning:'.length);
    }
    return _wallet.meltQuote(invoice);
  }

  @override
  Future<String> withdrawInvoice(int amountSats) {
    _requirePositive(amountSats);
    if (_isTestMint) {
      throw const EcashUserException(
        CashuErrorCode.mintNotAllowed,
        "Test sats can't be withdrawn to real Bitcoin.",
      );
    }
    return _payer.createInvoice(amountSats, memo: 'Sabi ecash withdrawal');
  }

  @override
  Future<MeltResult> melt(MeltQuote quote) async {
    try {
      final result = await _wallet.melt(quote.id);
      await _upsert(
        EcashHistoryEntry(
          id: _newId(),
          type: EcashTxType.melt,
          amountSats: result.amountSats,
          feeSats: result.feePaidSats,
          time: _now(),
          status: result.paid ? EcashTxStatus.completed : EcashTxStatus.pending,
          note:
              result.paid
                  ? (_isTestMint ? 'Test mint: no real sats moved' : null)
                  : 'Mint is still paying the invoice',
          testMint: _isTestMint,
        ),
      );
      return result;
    } on CashuException catch (e) {
      if (e.code == CashuErrorCode.network ||
          e.code == CashuErrorCode.unknown) {
        // The mint may or may not have paid: say so instead of guessing.
        await _upsert(
          EcashHistoryEntry(
            id: _newId(),
            type: EcashTxType.melt,
            amountSats: quote.amountSats,
            time: _now(),
            status: EcashTxStatus.pending,
            note: 'Outcome unknown, check your balances',
            testMint: _isTestMint,
          ),
        );
      }
      rethrow;
    }
  }

  Future<int> _finishMint(
    EcashHistoryEntry entry,
    String quoteId,
    int amountSats,
  ) async {
    int minted;
    try {
      minted = await _wallet.mint(quoteId);
    } on CashuException catch (e) {
      if (e.code != CashuErrorCode.quoteAlreadyIssued) rethrow;
      minted = amountSats;
    }
    await _upsert(
      entry.copyWith(
        status: EcashTxStatus.completed,
        amountSats: minted,
        note: '',
      ),
    );
    return minted;
  }

  Future<bool> _waitUntilPaid(
    String quoteId,
    Duration interval,
    int maxPolls,
  ) async {
    for (var i = 0; i < maxPolls; i++) {
      try {
        final q = await _wallet.checkMintQuote(quoteId);
        if (q.state != MintQuoteState.unpaid) return true;
      } on CashuException catch (e) {
        if (e.code != CashuErrorCode.network) rethrow;
      }
      if (i < maxPolls - 1) await _sleep(interval);
    }
    return false;
  }

  Future<void> _requireUnderCap(int addSats) async {
    final cap = await _capSats();
    final current = await _wallet.balance();
    if (current + addSats > cap) {
      final room = cap > current ? cap - current : 0;
      throw EcashUserException(
        CashuErrorCode.balanceCapExceeded,
        'Beta limit: your ecash balance can be at most ${sabiSats(cap)} '
        '(about ${EcashLimits.betaCapNgnLabel}). '
        '${room > 0 ? 'You can add up to ${sabiSats(room)} now.' : 'Spend or withdraw some ecash first.'}',
      );
    }
  }

  void _requirePositive(int amountSats) {
    if (amountSats <= 0) {
      throw const CashuException(
        CashuErrorCode.invalidAmount,
        'Enter an amount greater than zero',
      );
    }
  }

  String _newId() => '${_now().microsecondsSinceEpoch}-${_ids++}';

  Future<void> _upsert(EcashHistoryEntry entry) async {
    final list = await _store.load();
    final i = list.indexWhere((e) => e.id == entry.id);
    if (i >= 0) {
      list[i] = entry;
    } else {
      list.insert(0, entry);
    }
    await _store.save(list);
  }
}

/// A [CashuException] raised by [EcashServiceImpl] whose message is already
/// written for the user.
class EcashUserException extends CashuException {
  const EcashUserException(super.code, super.message);
}

/// A short message for the user. Never includes tokens or keys.
String ecashErrorMessage(Object error) {
  if (error is EcashUserException) return error.message;
  if (error is! CashuException) {
    return 'Something went wrong. Please try again.';
  }
  return switch (error.code) {
    CashuErrorCode.invalidAmount => 'Enter a valid amount.',
    CashuErrorCode.insufficientBalance =>
      'Not enough ecash for this (including fees).',
    CashuErrorCode.quoteNotFound =>
      'The mint does not recognise this request. Please start again.',
    CashuErrorCode.quoteNotPaid =>
      'The mint has not received the Lightning payment yet.',
    CashuErrorCode.quoteAlreadyIssued => 'This ecash was already minted.',
    CashuErrorCode.invalidToken =>
      'That is not a valid ecash token for this wallet.',
    CashuErrorCode.tokenAlreadySpent =>
      'This token was already claimed (by you or someone else).',
    CashuErrorCode.invalidInvoice =>
      'That is not a valid Lightning invoice with an amount.',
    CashuErrorCode.mintNotAllowed =>
      'This mint is not supported. The beta only works with the test mint.',
    CashuErrorCode.network =>
      'Could not reach the mint. Check your connection and try again.',
    CashuErrorCode.balanceCapExceeded =>
      'This would take your ecash over the beta limit.',
    CashuErrorCode.lightningPaymentFailed =>
      'The Lightning payment did not go through.',
    CashuErrorCode.unknown =>
      'Something went wrong with the mint. Please try again.',
  };
}
