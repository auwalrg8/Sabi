import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sabi_wallet/features/sako/domain/sako_sent_tokens.dart';

/// What the "Sent by SMS" list shows. Holds no token text.
class SakoSentState {
  /// Creates the state.
  const SakoSentState({
    required this.enabled,
    this.items = const [],
    this.busy = false,
    this.checking = false,
    this.canCheck = false,
    this.lastReclaim,
  });

  /// The Sako flag. False: every action is a no-op.
  final bool enabled;

  /// Sent tokens, newest first.
  final List<SakoSentView> items;

  /// True while a reclaim is running.
  final bool busy;

  /// True while the mint is being asked about the list. It only shows
  /// progress: it never hides or disables "Take it back", because a token
  /// that is not known to be claimed can still be taken back.
  final bool checking;

  /// True when the mint can be asked at all.
  final bool canCheck;

  /// What the last "Take it back" did.
  final SakoReclaimResult? lastReclaim;

  /// Copy with some fields changed.
  SakoSentState copyWith({
    List<SakoSentView>? items,
    bool? busy,
    bool? checking,
    SakoReclaimResult? lastReclaim,
    bool clearReclaim = false,
  }) => SakoSentState(
    enabled: enabled,
    items: items ?? this.items,
    busy: busy ?? this.busy,
    checking: checking ?? this.checking,
    canCheck: canCheck,
    lastReclaim: clearReclaim ? null : lastReclaim ?? this.lastReclaim,
  );
}

/// Sender side of Sako: which sent tokens were claimed, and taking back the
/// ones that were not. Behind the Sako flag.
class SakoSentController extends StateNotifier<SakoSentState> {
  /// Creates the controller over [ledger].
  SakoSentController({required bool enabled, required SakoSentLedger ledger})
    : _ledger = ledger,
      super(SakoSentState(enabled: enabled, canCheck: ledger.canCheck));

  final SakoSentLedger _ledger;

  /// Loads the list without asking the mint.
  Future<void> load() async {
    if (!state.enabled) return;
    state = state.copyWith(items: await _ledger.list());
  }

  /// Asks the mint about every token still waiting, then reloads.
  Future<void> check() async {
    if (!state.enabled || state.checking) return;
    state = state.copyWith(checking: true);
    try {
      state = state.copyWith(items: await _ledger.refresh(), checking: false);
    } catch (_) {
      state = state.copyWith(items: await _ledger.list(), checking: false);
    }
  }

  /// Tries to take token [id] back. It is a race: if the receiver claimed
  /// first the result is [SakoReclaimOutcome.alreadyClaimed].
  Future<SakoReclaimResult?> reclaim(String id) async {
    if (!state.enabled || state.busy) return null;
    state = state.copyWith(busy: true, clearReclaim: true);
    final result = await _ledger.reclaim(id);
    state = state.copyWith(
      items: await _ledger.list(),
      busy: false,
      lastReclaim: result,
    );
    return result;
  }

  /// Removes a record from the list.
  Future<void> remove(String id) async {
    if (!state.enabled) return;
    await _ledger.remove(id);
    state = state.copyWith(items: await _ledger.list());
  }
}
