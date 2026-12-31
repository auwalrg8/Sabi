import 'dart:async';

import 'package:sabi_wallet/core/widgets/sabi/sabi_payment.dart' show sabiSats;
import 'package:sabi_wallet/features/cashu/application/lightning_failure.dart';
import 'package:sabi_wallet/features/cashu/data/ecash_history_store.dart';
import 'package:sabi_wallet/features/cashu/data/ecash_seed_store.dart'
    show EcashMintStore;
import 'package:sabi_wallet/features/cashu/data/lightning_payer.dart';
import 'package:sabi_wallet/features/cashu/domain/cashu_wallet.dart';
import 'package:sabi_wallet/features/cashu/domain/ecash_history.dart';
import 'package:sabi_wallet/features/cashu/domain/ecash_limits.dart';
import 'package:sabi_wallet/features/cashu/domain/ecash_mint_info.dart';
import 'package:sabi_wallet/features/cashu/domain/ecash_mint_profile.dart';
import 'package:sabi_wallet/features/cashu/domain/ecash_mint_url.dart';
import 'package:sabi_wallet/features/cashu/domain/ecash_mints.dart';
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
///
/// Several mints: the user's list ([mintList]) holds Sabi's built-in mints
/// and any mint the user added. One of them is the *default* (active): Add,
/// Send and Withdraw use it. Receive claims a token at whichever listed mint issued
/// it. The beta cap applies to the total over all mints.
abstract class EcashService {
  /// URL of the active mint.
  String get mintUrl;

  /// What kind of mint the active one is (test mint: free sats, no real
  /// payments). Derived from its URL.
  EcashMintProfile get mintProfile;

  /// The user's mints (the allow-list) and which one is active.
  EcashMintList get mintList;

  /// Balance at the active mint.
  Future<int> balance();

  /// Balance summed over all mints in [mintList]; what the cap applies to.
  Future<int> totalBalance();

  /// Balance per mint, in [mintList] order. `sats` is null when that mint's
  /// wallet could not be read.
  Future<List<EcashMintBalance>> mintBalances();

  /// Ecash over all mints that is not spendable yet because an operation
  /// has not finished (a melt still being paid, or one interrupted when the
  /// app closed). [recoverIncomplete] settles it.
  Future<int> unsettledBalance();

  /// Finish or roll back operations interrupted by a crash or a lost
  /// connection, at every mint in [mintList], then update pending melt
  /// activity. CDK requires this after opening the wallets. Needs the
  /// mints, so call it in the background (after opening, and when the
  /// connection comes back); concurrent calls share one run. Never throws:
  /// a mint that can't be reached is retried by the next call.
  Future<RecoveryReport> recoverIncomplete();

  /// Make [url] (already in [mintList]) the active mint.
  Future<void> setActiveMint(String url);

  /// Check a mint URL typed by the user: validate it ([EcashMintUrl]) and
  /// fetch `/v1/info`. Throws [EcashMintCheckException] with a message for
  /// the user if the URL is bad, the mint can't be reached or is already
  /// listed. A mint Sabi can't use is returned with
  /// [EcashMintInfo.unsupportedReason] set.
  Future<EcashMintInfo> checkMint(String input);

  /// Add a checked mint to the list (and optionally make it active).
  /// Refuses mints whose [EcashMintInfo.isSupported] is false.
  Future<void> addMint(EcashMintInfo info, {bool makeActive = false});

  /// Remove a mint. Refused while it holds ecash (spendable, or still being
  /// settled), and for the default mint
  /// (make another mint the default first). When its balance can't be read,
  /// [confirmed] must be true.
  Future<void> removeMint(String url, {bool confirmed = false});

  /// The mint's `/v1/info` (NUT-06), for the mint picker and detail
  /// screen. Cached per session; [refresh] fetches again. Throws
  /// [EcashMintCheckException] when the mint can't be reached.
  Future<EcashMintInfo> mintInfo(String url, {bool refresh = false});

  /// Beta balance cap in sats (from [EcashLimits.betaCapNgn]), over all
  /// mints.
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

  /// Sako beta: a token P2PK-locked to the receiver's key (from their
  /// payment request). Recorded in ecash activity like [createToken].
  Future<String> createLockedToken(int amountSats, String receiverPubkeyHex);

  /// Read a token offline (amount, mint) without claiming it.
  /// `mintAllowed` is whether its mint is in [mintList].
  Future<TokenInfo> inspectToken(String token);

  /// Claim a token at its (listed) mint. Returns sats received.
  Future<int> redeemToken(String token);

  /// Quote for paying [bolt11] with ecash.
  Future<MeltQuote> meltQuote(String bolt11);

  /// An invoice from the main Lightning wallet, to withdraw ecash into.
  /// Refused on a test mint: test sats can't become real bitcoin.
  Future<String> withdrawInvoice(int amountSats);

  /// Pay a melt quote with ecash.
  Future<MeltResult> melt(MeltQuote quote);

  /// The Lightning address people can pay, `<npub>@npubx.cash`, or null
  /// when the list has no real (non-test) mint to receive at. Payments land
  /// as ecash at [lightningAddressMintUrl]: custodial, like all ecash.
  String? get lightningAddress;

  /// Mint the payments are issued at: the default mint (Minibits) when it is
  /// in the list, otherwise the first real mint. Null when there is none.
  String? get lightningAddressMintUrl;

  /// Fires after anything that can change the balance or the history
  /// (mint, send, receive, withdraw, move, restore, Lightning address
  /// claim), including work that finished in the background. Screens and
  /// balance providers re-read when it fires.
  Stream<void> get changes;

  /// Recover this seed's ecash at every mint in the list (NUT-09), after the
  /// key was set from the recovery phrase. A mint added later is restored
  /// when it is added (see [addMint]). Records what was found in
  /// history. Returns the sats found. Throws when a mint can't be reached
  /// (nothing is lost; call again).
  Future<int> restoreAll();

  /// Move the ecash of the old (random) ecash words, opened by [legacy], into
  /// this wallet at every mint in the list, after claiming what was paid to
  /// the old Lightning address. Records the move in history. [legacyEmpty]
  /// is true when the old wallet holds nothing more at any mint.
  Future<({int moved, bool legacyEmpty})> moveFrom(EcashWalletOpener legacy);

  /// Claim the ecash paid to [lightningAddress] and record it in history.
  /// Returns the sats added (0 when nothing was waiting, or when there is
  /// no address). Concurrent calls share one run. Throws when npubx.cash or
  /// the mint cannot be reached; call again later.
  Future<int> claimLightningAddress();
}

/// A mint and its balance, for the mint list.
class EcashMintBalance {
  const EcashMintBalance({
    required this.mint,
    required this.sats,
    required this.active,
    this.unsettledSats = 0,
  });

  final EcashMint mint;

  /// Spendable sats. Null when the balance could not be read.
  final int? sats;
  final bool active;

  /// Sats not spendable yet: in an operation that has not finished.
  final int unsettledSats;
}

/// Opens the wallet for a mint. All mints share the one ecash key and one
/// database; [allowList] is the user's mint list, passed to the Rust
/// allow-list check.
abstract class EcashWalletOpener {
  Future<CashuWallet> open(String mintUrl, List<String> allowList);
}

class EcashServiceImpl implements EcashService {
  /// [wallet] is the already-open wallet of the active mint in [mints]
  /// (default: a list with [wallet]'s mint, active). Other mints are opened
  /// on demand with [opener]. The list is saved to [mintStore] when it
  /// changes; [infoFetcher] fetches `/v1/info` when the user adds a mint.
  EcashServiceImpl({
    required CashuWallet wallet,
    required LightningPayer payer,
    required EcashHistoryStore historyStore,
    required Future<int> Function() capSats,
    EcashMintList? mints,
    EcashWalletOpener? opener,
    EcashMintStore? mintStore,
    EcashMintInfoFetcher? infoFetcher,
    this.pollInterval = const Duration(seconds: 2),
    this.maxPolls = 30,
    this.testMintPollInterval = const Duration(seconds: 1),
    this.testMintMaxPolls = 30,
    DateTime Function()? clock,
    Future<void> Function(Duration)? sleep,
  }) : _mints = mints ?? _listFor(wallet.mintUrl),
       _opener = opener,
       _mintStore = mintStore,
       _fetcher = infoFetcher,
       _payer = payer,
       _store = historyStore,
       _capSats = capSats,
       _now = clock ?? DateTime.now,
       _sleep = sleep ?? Future<void>.delayed {
    if (!_mints.contains(wallet.mintUrl)) {
      throw ArgumentError.value(wallet.mintUrl, 'wallet', 'not in the list');
    }
    _wallets[_key(wallet.mintUrl)] = wallet;
    if (_key(_mints.activeUrl) != _key(wallet.mintUrl)) {
      _mints = _mints.withActive(wallet.mintUrl);
    }
  }

  static EcashMintList _listFor(String url) {
    final initial = EcashMintList.initial();
    if (initial.contains(url)) return initial.withActive(url);
    return initial.withMint(EcashMint(url: url, name: url), makeActive: true);
  }

  EcashMintList _mints;
  final EcashWalletOpener? _opener;
  final EcashMintStore? _mintStore;
  final EcashMintInfoFetcher? _fetcher;
  final Map<String, CashuWallet> _wallets = {};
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

  static String _key(String url) => EcashMintProfile.normalizeUrl(url);

  CashuWallet get _wallet => _wallets[_key(_mints.activeUrl)]!;

  @override
  EcashMintList get mintList => _mints;

  @override
  EcashMintProfile get mintProfile => EcashMintProfile.forUrl(mintUrl);

  bool get _isTestMint => mintProfile.isTestMint;

  @override
  String get mintUrl => _mints.activeUrl;

  /// The wallet for [url] (must be in the list), opened on first use.
  Future<CashuWallet> _walletFor(String url) async {
    final mint = _mints.find(url);
    if (mint == null) {
      throw CashuException(
        CashuErrorCode.mintNotAllowed,
        'Mint not in the list: $url',
      );
    }
    final key = _key(mint.url);
    final open = _wallets[key];
    if (open != null) return open;
    final opener = _opener;
    if (opener == null) {
      throw CashuException(
        CashuErrorCode.mintNotAllowed,
        'No wallet for mint ${mint.url}',
      );
    }
    return _wallets[key] = await opener.open(mint.url, _mints.allowList);
  }

  Future<void> _saveMints() async => _mintStore?.write(_mints.encode());

  @override
  Future<int> balance() => _wallet.balance();

  @override
  Future<int> totalBalance() async {
    var total = 0;
    for (final m in _mints.mints) {
      total += await (await _walletFor(m.url)).balance();
    }
    return total;
  }

  @override
  Future<List<EcashMintBalance>> mintBalances() async {
    final out = <EcashMintBalance>[];
    for (final m in _mints.mints) {
      final b = await _tryBalances(m.url);
      out.add(
        EcashMintBalance(
          mint: m,
          sats: b?.spendableSats,
          active: _key(m.url) == _key(_mints.activeUrl),
          unsettledSats: b?.unsettledSats ?? 0,
        ),
      );
    }
    return out;
  }

  Future<CashuBalances?> _tryBalances(String url) async {
    try {
      return await (await _walletFor(url)).balances();
    } catch (_) {
      return null;
    }
  }

  @override
  Future<int> unsettledBalance() async {
    var total = 0;
    for (final m in _mints.mints) {
      total += (await _tryBalances(m.url))?.unsettledSats ?? 0;
    }
    return total;
  }

  Future<RecoveryReport>? _recovering;

  final _changes = StreamController<void>.broadcast();

  @override
  Stream<void> get changes => _changes.stream;

  @override
  Future<int> restoreAll() async {
    var found = 0;
    Object? error;
    for (final m in _mints.mints) {
      try {
        found += await _restoreAt(m);
      } catch (e) {
        error ??= e;
      }
    }
    if (error != null) throw error;
    return found;
  }

  /// NUT-09 restore of this seed's ecash at [m]; records what was found.
  Future<int> _restoreAt(EcashMint m) async {
    final wallet = await _walletFor(m.url);
    final before = await wallet.balance();
    final after = await _locked(m.url, wallet.restore);
    final added = after - before;
    if (added > 0) {
      await _upsert(
        EcashHistoryEntry(
          id: _newId(),
          type: EcashTxType.receive,
          amountSats: added,
          time: _now(),
          status: EcashTxStatus.completed,
          testMint: m.profile.isTestMint,
          mintUrl: m.url,
          note: 'Recovered with your recovery phrase',
        ),
      );
    }
    return added;
  }

  @override
  Future<({int moved, bool legacyEmpty})> moveFrom(
    EcashWalletOpener legacy,
  ) async {
    var moved = 0;
    var empty = true;
    final allow = _mints.allowList;
    // Payments still arriving at the old Lightning address: claim them into
    // the old wallet first, so they move too.
    final lnMint = lightningAddressMintUrl;
    if (lnMint != null) {
      try {
        await (await legacy.open(lnMint, allow)).claimLightningAddress();
      } catch (_) {
        // npubx.cash unreachable: next start tries again.
      }
    }
    for (final m in _mints.mints) {
      try {
        final from = await legacy.open(m.url, allow);
        final to = await _walletFor(m.url);
        final sats = await _locked(m.url, () => from.moveAllTo(to));
        if (sats > 0) {
          moved += sats;
          await _upsert(
            EcashHistoryEntry(
              id: _newId(),
              type: EcashTxType.receive,
              amountSats: sats,
              time: _now(),
              status: EcashTxStatus.completed,
              testMint: m.profile.isTestMint,
              mintUrl: m.url,
              note: 'Moved from your old Ecash words',
            ),
          );
        }
        final left = await from.balances();
        if (left.spendableSats + left.pendingSats + left.reservedSats > 0) {
          empty = false;
        }
      } catch (_) {
        empty = false; // Mint unreachable: try again next start.
      }
    }
    return (moved: moved, legacyEmpty: empty);
  }

  @override
  String? get lightningAddressMintUrl {
    final preferred = _mints.find(EcashMintList.defaultMintUrl);
    if (preferred != null) return preferred.url;
    for (final m in _mints.mints) {
      if (!m.profile.isTestMint) return m.url;
    }
    return null;
  }

  @override
  String? get lightningAddress {
    final url = lightningAddressMintUrl;
    if (url == null) return null;
    // The address comes from the shared ecash key, so any open wallet gives
    // the same one; prefer the receiving mint's wallet when it is open.
    final wallet = _wallets[_key(url)] ?? _wallet;
    try {
      return wallet.lightningAddress();
    } catch (_) {
      return null;
    }
  }

  Future<int>? _claiming;

  @override
  Future<int> claimLightningAddress() =>
      _claiming ??= _claimLightningAddress().whenComplete(
        () => _claiming = null,
      );

  Future<int> _claimLightningAddress() async {
    final url = lightningAddressMintUrl;
    if (url == null) return 0;
    final mint = _mints.find(url)!;
    final wallet = await _walletFor(url);
    final sats = await _locked(url, wallet.claimLightningAddress);
    if (sats > 0) {
      await _upsert(
        EcashHistoryEntry(
          id: _newId(),
          type: EcashTxType.receive,
          amountSats: sats,
          time: _now(),
          status: EcashTxStatus.completed,
          testMint: mint.profile.isTestMint,
          mintUrl: mint.url,
          note: 'Received to your Lightning address',
        ),
      );
    }
    return sats;
  }

  @override
  Future<RecoveryReport> recoverIncomplete() =>
      _recovering ??= _recoverAll().whenComplete(() => _recovering = null);

  Future<RecoveryReport> _recoverAll() async {
    var report = RecoveryReport.empty;
    for (final m in _mints.mints) {
      try {
        final wallet = await _walletFor(m.url);
        report += await _locked(m.url, wallet.recover);
      } catch (_) {
        // Mint unreachable or wallet unreadable: the next call retries.
      }
    }
    await _settlePendingMelts();
    return report;
  }

  /// Update melt activity left pending (mint still paying, or interrupted)
  /// from the melt quote's state.
  Future<void> _settlePendingMelts() async {
    final pending = (await _store.load()).where(
      (e) =>
          e.type == EcashTxType.melt &&
          e.status == EcashTxStatus.pending &&
          e.quoteId != null,
    );
    for (final entry in pending) {
      final url = entry.mintUrl ?? EcashMintList.testMintUrl;
      if (!_mints.contains(url)) continue;
      try {
        final wallet = await _walletFor(url);
        final status = await _locked(
          url,
          () => wallet.meltStatus(entry.quoteId!),
        );
        switch (status.state) {
          case MeltState.paid:
            await _upsert(
              entry.copyWith(
                status: EcashTxStatus.completed,
                note:
                    entry.testMint == true
                        ? 'Test mint: no real sats moved'
                        : '',
              ),
            );
          case MeltState.failed:
          case MeltState.unpaid:
            await _upsert(
              entry.copyWith(
                status: EcashTxStatus.failed,
                note: 'Not paid. Your ecash was returned.',
              ),
            );
          case MeltState.pending:
          case MeltState.unknown:
            break; // Still open at the mint: check again next time.
        }
      } catch (_) {
        // Offline or the mint is down: try again next time.
      }
    }
  }

  /// Runs [body] after any other locked call for the same mint, so
  /// recovery never overlaps a send, receive, mint or melt there.
  Future<T> _locked<T>(String url, Future<T> Function() body) {
    final key = _key(url);
    final previous = _locks[key] ?? Future<void>.value();
    final run = previous.then((_) => body());
    _locks[key] = run.then<void>((_) {}, onError: (_) {});
    return run;
  }

  final Map<String, Future<void>> _locks = {};

  @override
  Future<void> setActiveMint(String url) async {
    await _walletFor(url);
    _mints = _mints.withActive(url);
    await _saveMints();
  }

  @override
  Future<EcashMintInfo> checkMint(String input) async {
    final parsed = EcashMintUrl.parse(input);
    if (!parsed.isValid) throw EcashMintCheckException(parsed.error!);
    final url = parsed.url!;
    if (_mints.contains(url)) {
      throw const EcashMintCheckException('This mint is already in your list.');
    }
    final fetcher = _fetcher;
    if (fetcher == null) {
      throw const EcashMintCheckException('Adding mints is not available.');
    }
    return EcashMintInfo.parse(url, await fetcher.fetchInfo(url));
  }

  @override
  Future<void> addMint(EcashMintInfo info, {bool makeActive = false}) async {
    final parsed = EcashMintUrl.parse(info.url);
    if (!parsed.isValid) throw EcashMintCheckException(parsed.error!);
    final reason = info.unsupportedReason;
    if (reason != null) throw EcashMintCheckException(reason);
    final before = _mints;
    _mints = _mints.withMint(
      EcashMint(url: parsed.url!, name: info.name, addedAt: _now()),
      makeActive: makeActive,
    );
    try {
      await _walletFor(parsed.url!);
    } catch (_) {
      _mints = before;
      rethrow;
    }
    await _saveMints();
    // The key may already hold ecash at this mint (a wallet restored from
    // the recovery phrase, or one used on another phone): bring it back.
    // Quick when there is none; in the background so adding stays fast.
    final added = _mints.find(parsed.url!);
    if (added != null) {
      unawaited(_restoreAt(added).then((_) {}, onError: (_) {}));
    }
  }

  @override
  Future<void> removeMint(String url, {bool confirmed = false}) async {
    final mint = _mints.find(url);
    if (mint == null) return;
    if (_mints.isDefault(mint.url)) {
      throw const EcashUserException(
        CashuErrorCode.mintNotAllowed,
        'This is your default mint. Set another mint as default first.',
      );
    }
    final balances = await _tryBalances(mint.url);
    final sats = balances?.spendableSats;
    final unsettled = balances?.unsettledSats ?? 0;
    if (unsettled > 0) {
      throw EcashUserException(
        CashuErrorCode.insufficientBalance,
        '${sabiSats(unsettled)} at ${mint.host} is still being settled with '
        'the mint. Try again once it shows in your balance or activity.',
      );
    }
    if (sats != null && sats > 0) {
      throw EcashUserException(
        CashuErrorCode.insufficientBalance,
        'You still have ${sabiSats(sats)} at ${mint.host}. Move it out '
        'before removing this mint.',
      );
    }
    if (sats == null && !confirmed) {
      throw EcashUserException(
        CashuErrorCode.insufficientBalance,
        'Could not read the balance at ${mint.host}. Confirm to remove it '
        'anyway.',
      );
    }
    _mints = _mints.withoutMint(mint.url);
    _wallets.remove(_key(mint.url));
    await _saveMints();
  }

  final Map<String, EcashMintInfo> _infos = {};

  @override
  Future<EcashMintInfo> mintInfo(String url, {bool refresh = false}) async {
    final key = _key(url);
    final cached = _infos[key];
    if (cached != null && !refresh) return cached;
    final fetcher = _fetcher;
    if (fetcher == null) {
      throw const EcashMintCheckException('Mint details are not available.');
    }
    final mint = _mints.find(url);
    final info = EcashMintInfo.parse(
      mint?.url ?? url,
      await fetcher.fetchInfo(mint?.url ?? url),
    );
    return _infos[key] = info;
  }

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
    // The whole flow stays on the mint that was active when it started.
    final wallet = _wallet;
    final url = mintUrl;
    await _requireUnderCap(amountSats);
    if (_isTestMint) return _mintFree(wallet, url, amountSats, onStage);
    await _requireMainWalletFunds(amountSats);

    onStage?.call(EcashMintStage.requestingInvoice);
    final quote = await wallet.mintQuote(amountSats);
    var entry = EcashHistoryEntry(
      id: _newId(),
      type: EcashTxType.mint,
      amountSats: amountSats,
      time: _now(),
      status: EcashTxStatus.pending,
      quoteId: quote.id,
      note: 'Paying the mint',
      testMint: false,
      mintUrl: url,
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
    final paid = await _waitUntilPaid(wallet, quote.id, pollInterval, maxPolls);
    if (!paid) {
      throw const EcashUserException(
        CashuErrorCode.network,
        'You paid the mint, but it has not confirmed yet. Your ecash will be '
        'minted automatically next time you open this screen.',
      );
    }

    onStage?.call(EcashMintStage.minting);
    return _finishMint(entry, quote.id, quote.amountSats, wallet: wallet);
  }

  /// Test mint: ask for a quote and wait for the mint to mark it paid by
  /// itself. Nothing is paid from the main wallet.
  Future<int> _mintFree(
    CashuWallet wallet,
    String url,
    int amountSats,
    void Function(EcashMintStage stage)? onStage,
  ) async {
    onStage?.call(EcashMintStage.requestingInvoice);
    final quote = await wallet.mintQuote(amountSats);
    final entry = EcashHistoryEntry(
      id: _newId(),
      type: EcashTxType.mint,
      amountSats: amountSats,
      time: _now(),
      status: EcashTxStatus.pending,
      quoteId: quote.id,
      note: 'Waiting for the test mint',
      testMint: true,
      mintUrl: url,
    );
    await _upsert(entry);

    onStage?.call(EcashMintStage.waitingForMint);
    final paid = await _waitUntilPaid(
      wallet,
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
    return _finishMint(entry, quote.id, quote.amountSats, wallet: wallet);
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
      // Entries from before several mints were supported are test-mint ones.
      final url = entry.mintUrl ?? EcashMintList.testMintUrl;
      // A removed mint is skipped; re-adding it resumes the entry.
      if (!_mints.contains(url)) continue;
      try {
        final wallet = await _walletFor(url);
        final quote = await wallet.checkMintQuote(entry.quoteId!);
        switch (quote.state) {
          case MintQuoteState.paid:
            total += await _finishMint(
              entry,
              quote.id,
              quote.amountSats,
              wallet: wallet,
            );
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
    final wallet = _wallet;
    final token = await _locked(
      wallet.mintUrl,
      () => wallet.sendToken(amountSats),
    );
    return _recordSend(token, amountSats);
  }

  @override
  Future<String> createLockedToken(
    int amountSats,
    String receiverPubkeyHex,
  ) async {
    _requirePositive(amountSats);
    final wallet = _wallet;
    final token = await _locked(
      wallet.mintUrl,
      () => wallet.sendTokenLocked(amountSats, receiverPubkeyHex),
    );
    return _recordSend(token, amountSats, note: "Locked to the receiver's key");
  }

  Future<String> _recordSend(
    String token,
    int amountSats, {
    String? note,
  }) async {
    await _upsert(
      EcashHistoryEntry(
        id: _newId(),
        type: EcashTxType.send,
        amountSats: amountSats,
        time: _now(),
        status: EcashTxStatus.completed,
        testMint: _isTestMint,
        mintUrl: mintUrl,
        note: note,
      ),
    );
    return token;
  }

  @override
  Future<TokenInfo> inspectToken(String token) => _decode(token.trim());

  /// Decode offline; the token's mint counts as allowed only if the wallet
  /// (Rust, same list) and [mintList] both say so.
  Future<TokenInfo> _decode(String token) async {
    final info = await _wallet.decodeToken(token);
    final listed = _mints.contains(info.mintUrl);
    if (info.mintAllowed == listed) return info;
    return TokenInfo(
      amountSats: info.amountSats,
      mintUrl: info.mintUrl,
      mintAllowed: false,
    );
  }

  @override
  Future<int> redeemToken(String token) async {
    final trimmed = token.trim();
    final info = await _decode(trimmed);
    if (!info.mintAllowed) {
      throw EcashUserException(
        CashuErrorCode.mintNotAllowed,
        'This token is from a mint that is not in your list '
        '(${info.mintUrl}). It was not claimed. Add the mint first if you '
        'trust it.',
      );
    }
    await _requireUnderCap(info.amountSats);
    final mint = _mints.find(info.mintUrl)!;
    final wallet = await _walletFor(mint.url);
    final received = await _locked(
      mint.url,
      () => wallet.receiveToken(trimmed),
    );
    await _upsert(
      EcashHistoryEntry(
        id: _newId(),
        type: EcashTxType.receive,
        amountSats: received,
        feeSats: info.amountSats > received ? info.amountSats - received : 0,
        time: _now(),
        status: EcashTxStatus.completed,
        testMint: mint.profile.isTestMint,
        mintUrl: mint.url,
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
    final wallet = _wallet;
    final url = mintUrl;
    final testMint = _isTestMint;
    // Recorded before paying, with the quote id, so a melt cut off by a
    // crash or lost connection still shows and is settled by
    // [recoverIncomplete].
    final entry = EcashHistoryEntry(
      id: _newId(),
      type: EcashTxType.melt,
      amountSats: quote.amountSats,
      time: _now(),
      status: EcashTxStatus.pending,
      quoteId: quote.id,
      note: 'Paying the invoice',
      testMint: testMint,
      mintUrl: url,
    );
    await _upsert(entry);
    try {
      final result = await _locked(url, () => wallet.melt(quote.id));
      await _upsert(
        entry.copyWith(
          amountSats: result.amountSats,
          feeSats: result.feePaidSats,
          status: result.paid ? EcashTxStatus.completed : EcashTxStatus.pending,
          note:
              result.paid
                  ? (testMint ? 'Test mint: no real sats moved' : '')
                  : 'Mint is still paying the invoice',
        ),
      );
      return result;
    } on CashuException catch (e) {
      if (e.code == CashuErrorCode.network ||
          e.code == CashuErrorCode.unknown) {
        // The mint may or may not have paid: say so instead of guessing.
        await _upsert(
          entry.copyWith(note: 'Outcome unknown, checking with the mint'),
        );
      } else {
        // Refused before anything was paid (e.g. not enough ecash).
        await _remove(entry.id);
      }
      rethrow;
    } catch (_) {
      await _upsert(
        entry.copyWith(note: 'Outcome unknown, checking with the mint'),
      );
      rethrow;
    }
  }

  Future<int> _finishMint(
    EcashHistoryEntry entry,
    String quoteId,
    int amountSats, {
    CashuWallet? wallet,
  }) async {
    int minted;
    try {
      final w = wallet ?? _wallet;
      minted = await _locked(w.mintUrl, () => w.mint(quoteId));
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
    CashuWallet wallet,
    String quoteId,
    Duration interval,
    int maxPolls,
  ) async {
    for (var i = 0; i < maxPolls; i++) {
      try {
        final q = await wallet.checkMintQuote(quoteId);
        if (q.state != MintQuoteState.unpaid) return true;
      } on CashuException catch (e) {
        if (e.code != CashuErrorCode.network) rethrow;
      }
      if (i < maxPolls - 1) await _sleep(interval);
    }
    return false;
  }

  /// The cap is on the total over **all** mints, not per mint.
  Future<void> _requireUnderCap(int addSats) async {
    final cap = await _capSats();
    final current = await totalBalance();
    if (current + addSats > cap) {
      final room = cap > current ? cap - current : 0;
      throw EcashUserException(
        CashuErrorCode.balanceCapExceeded,
        'Beta limit: your ecash across all mints can be at most '
        '${sabiSats(cap)} (about ${EcashLimits.betaCapNgnLabel}). '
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

  Future<void> _remove(String id) async {
    final list = await _store.load();
    list.removeWhere((e) => e.id == id);
    await _store.save(list);
    _changes.add(null);
  }

  Future<void> _upsert(EcashHistoryEntry entry) async {
    final list = await _store.load();
    final i = list.indexWhere((e) => e.id == entry.id);
    if (i >= 0) {
      list[i] = entry;
    } else {
      list.insert(0, entry);
    }
    await _store.save(list);
    _changes.add(null);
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
  if (error is EcashMintCheckException) return error.message;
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
    CashuErrorCode.mintNotAllowed => 'This mint is not in your mint list.',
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
