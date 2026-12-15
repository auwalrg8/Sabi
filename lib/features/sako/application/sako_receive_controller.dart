import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sabi_wallet/core/services/sensitive_clipboard.dart';
import 'package:sabi_wallet/features/cashu/application/ecash_service.dart';
import 'package:sabi_wallet/features/cashu/domain/cashu_wallet.dart';
import 'package:sabi_wallet/features/sako/data/sako_spend_check.dart';
import 'package:sabi_wallet/features/sako/domain/sako_dleq.dart';
import 'package:sabi_wallet/features/sako/domain/sako_inbound.dart';
import 'package:sabi_wallet/features/sako/domain/sako_pending_claims.dart';
import 'package:sabi_wallet/features/sako/domain/sako_seen_tokens.dart';
import 'package:sako/sako.dart';

enum SakoClaimStatus {
  /// No complete token yet.
  none,

  /// Reading the token offline (amount and mint).
  inspecting,

  /// A token is ready: show amount, mint and the warnings, wait for Claim.
  ready,
  claiming,
  claimed,
  failed,

  /// Could not be claimed now; kept encrypted on this phone and claimed
  /// automatically when the mint is reachable (see [SakoPendingClaimer]).
  savedForLater,
}

/// A complete token the user can claim. Holds no token text.
class SakoClaimCandidate {
  const SakoClaimCandidate({
    required this.source,
    this.amountSats,
    this.mintUrl,
    this.mintAllowed = false,
    this.dleq,
    this.replay = SakoReplayState.fresh,
    this.spend,
    this.checkingSpend = false,
    this.spendCheckFailed = false,
  });

  final SakoInboundSource source;

  /// What the token claims, read offline (not verified with the mint).
  final int? amountSats;
  final String? mintUrl;

  /// False: the mint is not in the user's list; Claim will be refused by
  /// the existing ecash service (docs/SAKO_SPEC.md 6.1, points 8 and 9).
  final bool mintAllowed;

  /// Offline NUT-12 check, when the token carries DLEQ proofs and the mint's
  /// keys are cached. Null when no verifier is wired.
  final SakoDleqResult? dleq;

  /// Whether this phone has seen or claimed this ecash before.
  final SakoReplayState replay;

  /// What the mint said when asked (NUT-07), or null when not asked yet.
  /// Only the mint can say if ecash is spent; this is a snapshot, and
  /// whoever redeems first wins.
  final SakoSpendState? spend;

  /// True while the mint is being asked.
  final bool checkingSpend;

  /// True when the last ask could not reach the mint.
  final bool spendCheckFailed;

  /// Copy with the spend-check fields changed.
  SakoClaimCandidate withSpend({
    SakoSpendState? spend,
    bool? checkingSpend,
    bool? spendCheckFailed,
  }) => SakoClaimCandidate(
    source: source,
    amountSats: amountSats,
    mintUrl: mintUrl,
    mintAllowed: mintAllowed,
    dleq: dleq,
    replay: replay,
    spend: spend ?? this.spend,
    checkingSpend: checkingSpend ?? this.checkingSpend,
    spendCheckFailed: spendCheckFailed ?? this.spendCheckFailed,
  );
}

class SakoReceiveState {
  const SakoReceiveState({
    required this.enabled,
    this.pending = const [],
    this.lastResult,
    this.candidate,
    this.status = SakoClaimStatus.none,
    this.claimedSats,
    this.queued = 0,
    this.message,
    this.pendingClaims = const [],
    this.lastAutoClaim,
  });

  /// The Sako flag. False: nothing is read, stored or claimed.
  final bool enabled;

  /// Incomplete transfers ("Have 2 of 4, missing 3 and 4").
  final List<SakoTransferProgress> pending;

  /// What the last inbound text did (problems, duplicates, ...).
  final SakoInboundResult? lastResult;
  final SakoClaimCandidate? candidate;
  final SakoClaimStatus status;
  final int? claimedSats;

  /// Further complete tokens waiting after this one.
  final int queued;

  /// A user-facing message (never contains token data).
  final String? message;

  /// Tokens saved until online (no token text).
  final List<SakoPendingView> pendingClaims;

  /// What the last automatic claim run did.
  final SakoAutoClaimSummary? lastAutoClaim;

  SakoReceiveState copyWith({
    List<SakoTransferProgress>? pending,
    SakoInboundResult? lastResult,
    SakoClaimCandidate? candidate,
    bool clearCandidate = false,
    SakoClaimStatus? status,
    int? claimedSats,
    int? queued,
    String? message,
    List<SakoPendingView>? pendingClaims,
    SakoAutoClaimSummary? lastAutoClaim,
  }) => SakoReceiveState(
    enabled: enabled,
    pending: pending ?? this.pending,
    lastResult: lastResult ?? this.lastResult,
    candidate: clearCandidate ? null : candidate ?? this.candidate,
    status: status ?? this.status,
    claimedSats: claimedSats ?? this.claimedSats,
    queued: queued ?? this.queued,
    message: message,
    pendingClaims: pendingClaims ?? this.pendingClaims,
    lastAutoClaim: lastAutoClaim ?? this.lastAutoClaim,
  );
}

/// Receive ecash by SMS: every inbound text (link, share, clipboard/paste)
/// goes through the [SakoInboundRouter]; a complete token is inspected and
/// then claimed **only when the user taps Claim**, through the existing
/// `EcashService.redeemToken` (allow-list, cap and history included).
class SakoReceiveController extends StateNotifier<SakoReceiveState> {
  SakoReceiveController({
    required SakoInboundRouter router,
    required ClipboardPort clipboard,
    required Future<EcashService> Function() ecashService,
    SakoPendingClaimer? pendingClaims,
    SakoDleqVerifier? dleq,
    SakoSeenTokens? seen,
    SakoSpendCheck? spendCheck,
    Future<int> Function(String mintUrl)? ensureMintKeys,
  }) : _router = router,
       _clipboard = clipboard,
       _service = ecashService,
       _pending = pendingClaims,
       _dleq = dleq,
       _seen = seen,
       _spendCheck = spendCheck,
       _ensureKeys = ensureMintKeys,
       super(SakoReceiveState(enabled: router.enabled));

  final SakoInboundRouter _router;
  final ClipboardPort _clipboard;
  final Future<EcashService> Function() _service;
  final SakoPendingClaimer? _pending;
  final SakoDleqVerifier? _dleq;
  final SakoSeenTokens? _seen;
  final SakoSpendCheck? _spendCheck;

  /// Fetches and caches a mint's public keys (NUT-01). Called only for mints
  /// the user approved, when a token cannot be checked offline for lack of
  /// keys, and after a claim from a mint. Null: never fetches.
  final Future<int> Function(String mintUrl)? _ensureKeys;

  /// True when "Check with the mint" can be offered.
  bool get canCheckWithMint => _spendCheck != null;

  /// The token shown as [SakoReceiveState.candidate], and complete tokens
  /// waiting behind it. Bearer secrets, memory only.
  SakoReceivedToken? _current;
  final List<SakoReceivedToken> _queue = [];

  /// Loads the stored partial transfers.
  Future<void> refresh() async {
    if (!state.enabled) return;
    state = state.copyWith(
      pending: await _router.pending(),
      pendingClaims: await _pending?.list(),
      message: state.message,
    );
  }

  /// Feeds [text] from [source] (link, share, clipboard, paste field).
  Future<SakoInboundResult> receive(
    String text,
    SakoInboundSource source,
  ) async {
    final result = await _router.handle(text, source);
    if (!state.enabled) return result;
    if (result.isIgnored) {
      state = state.copyWith(lastResult: result, message: _ignored(result));
      return result;
    }
    // The same ecash pasted twice must not pile up behind itself: it is
    // already on screen or already waiting.
    var already = false;
    for (final t in result.completed) {
      final dup =
          _current?.value == t.value || _queue.any((q) => q.value == t.value);
      if (dup) {
        already = true;
      } else {
        _queue.add(t);
      }
    }
    state = state.copyWith(
      lastResult: result,
      pending: await _router.pending(),
      queued: _queue.length,
      message:
          result.problems.isNotEmpty
              ? result.problems.first.message
              : already
              ? 'That ecash is already on screen or waiting.'
              : null,
    );
    if (_current == null) await _showNext();
    return result;
  }

  /// Reads the clipboard once (on a user tap, never in the background).
  Future<SakoInboundResult?> pasteFromClipboard() async {
    if (!state.enabled) return null;
    final text = await _clipboard.getText();
    if (text == null || text.trim().isEmpty) {
      state = state.copyWith(message: 'The clipboard is empty.');
      return null;
    }
    return receive(text, SakoInboundSource.clipboard);
  }

  /// Claims the current token at its mint via the existing ecash service.
  /// Allowed when ready, or again after a failure that kept the token
  /// (offline, mint down).
  Future<void> claim() async {
    final token = _current;
    if (!state.enabled || token == null) return;
    if (state.status != SakoClaimStatus.ready &&
        state.status != SakoClaimStatus.failed) {
      return;
    }
    state = state.copyWith(status: SakoClaimStatus.claiming);
    try {
      final sats = await (await _service()).redeemToken(token.value);
      _current = null;
      await _seen?.markClaimed(token.value);
      // Its parts were deleted when it completed; make sure.
      if (token.transferKey != null) await _router.discard(token.transferKey!);
      await _pending?.remove(SakoPendingClaimer.idOf(token.value));
      // The card described the token before the claim (and may still say
      // "Could not ask the mint"). It is stale now: drop it and show only
      // the result.
      final mint = state.candidate?.mintUrl;
      state = state.copyWith(
        clearCandidate: true,
        pendingClaims: await _pending?.list(),
        status: SakoClaimStatus.claimed,
        claimedSats: sats,
        pending: await _router.pending(),
        queued: _queue.length,
      );
      _cacheKeysAfterClaim(mint);
    } catch (e) {
      // Already spent or invalid: nothing to retry. Anything else (offline,
      // mint down, unknown mint, over the cap) is saved, encrypted, and
      // claimed automatically later ("pending until online").
      final code = e is CashuException ? e.code : null;
      if (code == CashuErrorCode.tokenAlreadySpent ||
          code == CashuErrorCode.invalidToken) {
        final before = state.candidate?.replay == SakoReplayState.claimedBefore;
        _current = null;
        // Nothing left to claim or retry: drop the card (it would only
        // have a dead Claim button). Anything waiting behind it is offered
        // with "Show next", so the failure message stays readable.
        state = state.copyWith(
          clearCandidate: true,
          status: SakoClaimStatus.failed,
          message:
              before && code == CashuErrorCode.tokenAlreadySpent
                  ? 'You already claimed this ecash on this phone.'
                  : ecashErrorMessage(e),
        );
        return;
      }
      if (_pending != null) {
        await _saveForLater(
          token,
          note: ecashErrorMessage(e),
          mintMissing: code == CashuErrorCode.mintNotAllowed,
        );
        return;
      }
      state = state.copyWith(
        status: SakoClaimStatus.failed,
        message: ecashErrorMessage(e),
      );
    }
  }

  /// Asks the mint whether the current token is spent (NUT-07), without
  /// claiming it. Only for a mint the user approved. When the mint cannot
  /// be reached the answer is "unknown", never "unspent".
  Future<void> checkWithMint() async {
    final token = _current;
    final c = state.candidate;
    final check = _spendCheck;
    if (!state.enabled ||
        token == null ||
        c == null ||
        check == null ||
        !c.mintAllowed ||
        c.checkingSpend) {
      return;
    }
    state = state.copyWith(candidate: c.withSpend(checkingSpend: true));
    SakoSpendSummary? summary;
    try {
      summary = await check.check(token.value);
    } catch (_) {
      summary = null;
    }
    if (_current != token) return; // moved on while waiting
    final now = state.candidate;
    if (now == null) return;
    state = state.copyWith(
      candidate: now.withSpend(
        spend: summary?.overall ?? SakoSpendState.unknown,
        checkingSpend: false,
        spendCheckFailed: summary == null,
      ),
    );
  }

  /// Saves the current token on this phone (encrypted) to be claimed when
  /// online, instead of claiming now. No-op without a pending store.
  Future<void> keepForLater() async {
    final token = _current;
    if (!state.enabled || token == null || _pending == null) return;
    await _saveForLater(token, note: null);
  }

  Future<void> _saveForLater(
    SakoReceivedToken token, {
    String? note,
    bool mintMissing = false,
  }) async {
    final pending = _pending!;
    final c = state.candidate;
    await pending.add(
      token.value,
      amountSats: c?.amountSats,
      mintUrl: c?.mintUrl,
      note: note,
      status:
          mintMissing ? SakoPendingStatus.needsMint : SakoPendingStatus.waiting,
    );
    if (token.transferKey != null) await _router.discard(token.transferKey!);
    _current = null;
    state = state.copyWith(
      clearCandidate: true,
      status: SakoClaimStatus.savedForLater,
      pendingClaims: await pending.list(),
      pending: await _router.pending(),
      message:
          mintMissing
              ? 'Saved on this phone, but its mint is not in your list. Add '
                  'the mint and Sabi will claim it.'
              : 'Saved on this phone. Sabi will claim it when you are online.',
    );
  }

  /// Tries the saved tokens now ([force]) or the ones that are due. Called
  /// by the app timer and when the app comes back to the front.
  Future<SakoAutoClaimSummary?> retryPendingClaims({bool force = false}) async {
    final pending = _pending;
    if (!state.enabled || pending == null) return null;
    final summary = await pending.runOnce(force: force);
    if (summary.attempted == 0) return summary;
    state = state.copyWith(
      lastAutoClaim: summary,
      pendingClaims: await pending.list(),
      claimedSats: summary.claimed > 0 ? summary.claimedSats : null,
      message:
          summary.claimed > 0
              ? 'Claimed ${summary.claimedSats} sats from saved ecash.'
              : state.message,
    );
    return summary;
  }

  /// Deletes a saved token (the user gives up on it).
  Future<void> discardPendingClaim(String id) async {
    final pending = _pending;
    if (!state.enabled || pending == null) return;
    await pending.remove(id);
    state = state.copyWith(pendingClaims: await pending.list());
  }

  /// Moves on to the next complete token, or clears the claim area. An
  /// unclaimed current token is forgotten (the SMS still has it).
  Future<void> dismiss() async {
    if (!state.enabled) return;
    if (state.status == SakoClaimStatus.inspecting ||
        state.status == SakoClaimStatus.claiming) {
      return; // a call is in flight; wait for it to finish
    }
    _current = null;
    state = state.copyWith(
      clearCandidate: true,
      status: SakoClaimStatus.none,
      queued: _queue.length,
    );
    await _showNext();
  }

  /// After a claim, caches the mint's keys so the next token from it can be
  /// checked offline. Never blocks or fails the claim.
  void _cacheKeysAfterClaim(String? mintUrl) {
    final ensure = _ensureKeys;
    if (ensure == null || mintUrl == null) return;
    unawaited(ensure(mintUrl).then((_) {}, onError: (_) {}));
  }

  /// Deletes a partial transfer.
  Future<void> discardPending(String transferKey) async {
    if (!state.enabled) return;
    await _router.discard(transferKey);
    await refresh();
  }

  Future<void> _showNext() async {
    if (_queue.isEmpty) return;
    final token = _current = _queue.removeAt(0);
    state = state.copyWith(
      clearCandidate: true,
      status: SakoClaimStatus.inspecting,
      queued: _queue.length,
      message: state.message,
    );
    try {
      final info = await (await _service()).inspectToken(token.value);
      var verdict = await _dleq?.verifyToken(
        token.value,
        mintKnown: info.mintAllowed,
      );
      // Keys not cached yet (a mint added this session, or a new keyset):
      // fetch them now, once, and check again. Offline: stays "not checked".
      final ensure = _ensureKeys;
      if (verdict?.state == SakoDleqState.mintKeysNotCached &&
          info.mintAllowed &&
          ensure != null) {
        try {
          if (await ensure(info.mintUrl) > 0) {
            verdict = await _dleq?.verifyToken(
              token.value,
              mintKnown: info.mintAllowed,
            );
          }
        } catch (_) {
          // Keep the "not checked offline" verdict.
        }
      }
      if (verdict?.blocksClaim ?? false) {
        // The proofs do not verify against the mint's keys: not claimed.
        _current = null;
        state = state.copyWith(
          clearCandidate: true,
          status: SakoClaimStatus.failed,
          message:
              'This ecash failed the offline signature check and was not '
              'claimed. Ask the sender to send it again.',
        );
        return;
      }
      final replay = await _seen?.check(token.value) ?? SakoReplayState.fresh;
      await _seen?.markSeen(token.value);
      state = state.copyWith(
        candidate: SakoClaimCandidate(
          source: token.source,
          amountSats: info.amountSats,
          mintUrl: info.mintUrl,
          mintAllowed: info.mintAllowed,
          dleq: verdict,
          replay: replay,
        ),
        status: SakoClaimStatus.ready,
        message:
            info.mintAllowed
                ? state.message
                : 'Unknown mint: Sabi cannot confirm this is worth anything. '
                    'It will not be claimed unless you add the mint first.',
      );
    } catch (e) {
      _current = null;
      state = state.copyWith(
        clearCandidate: true,
        status: SakoClaimStatus.failed,
        message: ecashErrorMessage(e),
      );
    }
  }

  static String? _ignored(SakoInboundResult r) => switch (r.ignored) {
    SakoIgnoreReason.noSakoText => 'No ecash found in that text.',
    SakoIgnoreReason.tooLong => 'That text is too long.',
    SakoIgnoreReason.empty => 'Nothing to read.',
    _ => null,
  };
}
