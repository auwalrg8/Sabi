import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sabi_wallet/core/services/sensitive_clipboard.dart';
import 'package:sabi_wallet/features/cashu/application/ecash_service.dart';
import 'package:sabi_wallet/features/cashu/domain/cashu_wallet.dart';
import 'package:sabi_wallet/features/sako/domain/sako_inbound.dart';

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
}

/// A complete token the user can claim. Holds no token text.
class SakoClaimCandidate {
  const SakoClaimCandidate({
    required this.source,
    this.amountSats,
    this.mintUrl,
    this.mintAllowed = false,
  });

  final SakoInboundSource source;

  /// What the token claims, read offline (not verified with the mint).
  final int? amountSats;
  final String? mintUrl;

  /// False: the mint is not in the user's list; Claim will be refused by
  /// the existing ecash service (docs/SAKO_SPEC.md 6.1, points 8 and 9).
  final bool mintAllowed;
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

  SakoReceiveState copyWith({
    List<SakoTransferProgress>? pending,
    SakoInboundResult? lastResult,
    SakoClaimCandidate? candidate,
    bool clearCandidate = false,
    SakoClaimStatus? status,
    int? claimedSats,
    int? queued,
    String? message,
  }) => SakoReceiveState(
    enabled: enabled,
    pending: pending ?? this.pending,
    lastResult: lastResult ?? this.lastResult,
    candidate: clearCandidate ? null : candidate ?? this.candidate,
    status: status ?? this.status,
    claimedSats: claimedSats ?? this.claimedSats,
    queued: queued ?? this.queued,
    message: message,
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
  }) : _router = router,
       _clipboard = clipboard,
       _service = ecashService,
       super(SakoReceiveState(enabled: router.enabled));

  final SakoInboundRouter _router;
  final ClipboardPort _clipboard;
  final Future<EcashService> Function() _service;

  /// The token shown as [SakoReceiveState.candidate], and complete tokens
  /// waiting behind it. Bearer secrets, memory only.
  SakoReceivedToken? _current;
  final List<SakoReceivedToken> _queue = [];

  /// Loads the stored partial transfers.
  Future<void> refresh() async {
    if (!state.enabled) return;
    state = state.copyWith(
      pending: await _router.pending(),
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
    _queue.addAll(result.completed);
    state = state.copyWith(
      lastResult: result,
      pending: await _router.pending(),
      queued: _queue.length,
      message: result.problems.isEmpty ? null : result.problems.first.message,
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
      // Its parts were deleted when it completed; make sure.
      if (token.transferKey != null) await _router.discard(token.transferKey!);
      state = state.copyWith(
        status: SakoClaimStatus.claimed,
        claimedSats: sats,
        pending: await _router.pending(),
      );
    } catch (e) {
      // Already spent: nothing left to retry. Anything else (offline, mint
      // down, unknown mint, over the cap): keep it in memory so the user
      // can retry; "pending until online" storage is week 4.
      if (e is CashuException && e.code == CashuErrorCode.tokenAlreadySpent) {
        _current = null;
      }
      state = state.copyWith(
        status: SakoClaimStatus.failed,
        message: ecashErrorMessage(e),
      );
    }
  }

  /// Moves on to the next complete token, or clears the claim area. An
  /// unclaimed current token is forgotten (the SMS still has it).
  Future<void> dismiss() async {
    if (!state.enabled) return;
    _current = null;
    state = state.copyWith(clearCandidate: true, status: SakoClaimStatus.none);
    await _showNext();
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
      state = state.copyWith(
        candidate: SakoClaimCandidate(
          source: token.source,
          amountSats: info.amountSats,
          mintUrl: info.mintUrl,
          mintAllowed: info.mintAllowed,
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
