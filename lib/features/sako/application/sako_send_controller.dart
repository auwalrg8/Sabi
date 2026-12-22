import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sabi_wallet/core/services/sensitive_clipboard.dart';
import 'package:sabi_wallet/features/cashu/application/ecash_service.dart';
import 'package:sabi_wallet/features/sako/data/sako_outbound.dart';
import 'package:sabi_wallet/features/sako/domain/sako_lock.dart';
import 'package:sabi_wallet/features/sako/domain/sako_send_flow.dart';
import 'package:sabi_wallet/features/sako/domain/sako_sent_tokens.dart';
import 'package:sabi_wallet/features/sako/domain/sms_uri.dart';
import 'package:sako/sako.dart';

/// Short notices for the send UI (week 5 turns them into styled copy).
enum SakoSendNotice {
  /// No app opened the `sms:` link: offer copy or share.
  noSmsApp,
  copied,
  shared,
}

/// What the send UI shows. Holds no token text: the parts live inside
/// [flow] and are only read when opening, copying or sharing.
class SakoSendState {
  const SakoSendState({
    required this.enabled,
    this.flow,
    this.recipient,
    this.mode = SakoMode.single,
    this.segmentCount = 0,
    this.characterCount = 0,
    this.amountSats,
    this.busy = false,
    this.error,
    this.notice,
    this.lock,
  });

  /// The Sako flag. False: every action is a no-op.
  final bool enabled;

  /// Null until a transfer is prepared.
  final SakoSendFlow? flow;

  /// Normalised recipient, or null to let the user pick in the SMS app.
  final String? recipient;
  final SakoMode mode;

  /// GSM-7 SMS segments the whole transfer uses. One long text can span
  /// several segments (the phone joins them back), so this is not the number
  /// of texts; that is `flow.total`.
  final int segmentCount;
  final int characterCount;

  /// Amount, when the controller created the token itself.
  final int? amountSats;
  final bool busy;

  /// A user-facing error (never contains token data).
  final String? error;
  final SakoSendNotice? notice;

  /// Whether the prepared token is locked to the receiver's key. Null when
  /// it was not made here (e.g. [SakoSendController.prepare] with an
  /// existing token).
  final SakoLock? lock;

  SakoSendState copyWith({
    SakoSendFlow? flow,
    String? error,
    SakoSendNotice? notice,
    bool? busy,
  }) => SakoSendState(
    enabled: enabled,
    flow: flow ?? this.flow,
    recipient: recipient,
    mode: mode,
    segmentCount: segmentCount,
    characterCount: characterCount,
    amountSats: amountSats,
    busy: busy ?? false,
    error: error,
    notice: notice,
    lock: lock,
  );

  @override
  String toString() =>
      'SakoSendState(enabled: $enabled, flow: $flow, mode: ${mode.name}, '
      'segments: $segmentCount, lock: ${lock?.name}, '
      'error: ${error != null})';
}

/// Send ecash by SMS: prepare a transfer from a token, then walk the user
/// through one SMS app launch per part, with copy and share fallbacks.
///
/// The week 5 screens bind to this. Nothing here logs token or frame text.
class SakoSendController extends StateNotifier<SakoSendState> {
  SakoSendController({
    required bool enabled,
    required SmsComposer composer,
    required SakoShareSheet shareSheet,
    required SensitiveClipboard clipboard,
    required Future<EcashService> Function() ecashService,
    SakoEncoder? encoder,
    Future<int?> Function()? sendLimitSats,
    SakoSentLedger? sentLedger,
    SakoSmsGateway? gateway,
    this.maxFrameChars = SakoOptions.defaultMaxFrameChars,
  }) : _gateway = gateway ?? sakoIntentGatewayFor(composer),
       _share = shareSheet,
       _clipboard = clipboard,
       _service = ecashService,
       _encoder = encoder ?? SakoEncoder(),
       _limit = sendLimitSats,
       _sent = sentLedger,
       super(SakoSendState(enabled: enabled));

  /// How a part leaves the phone. The default opens the SMS app (the person
  /// presses Send). Other gateways are not wired into the screens yet.
  final SakoSmsGateway _gateway;
  final SakoShareSheet _share;
  final SensitiveClipboard _clipboard;
  final Future<EcashService> Function() _service;
  final SakoEncoder _encoder;

  /// The largest send in sats (beta limit), or null for no limit. See
  /// `SakoLimits` in lib/config/sako_limits.dart.
  final Future<int?> Function()? _limit;

  /// Remembers what was sent so its status can be checked (and the token
  /// taken back) later. Null: nothing is remembered.
  final SakoSentLedger? _sent;

  /// Characters per part in parts mode (40..160; default 153). The week 7
  /// field test may change it.
  final int maxFrameChars;

  /// Prepares a transfer for an existing [token] (e.g. one the ecash Send
  /// screen made). [mode] [SakoMode.parts] gives several short texts.
  /// Throws nothing; a bad [recipient] sets [SakoSendState.error].
  void prepare(
    String token, {
    String? recipient,
    SakoMode mode = SakoMode.single,
    bool includeDleq = false,
  }) {
    if (!state.enabled) return;
    final String? number;
    try {
      number = SmsUri.normalizeRecipient(recipient);
    } on SmsRecipientException {
      state = SakoSendState(enabled: true, error: _badNumber);
      return;
    }
    _prepared(token, number, mode, null, includeDleq);
  }

  /// Creates a token for [amountSats] with the existing ecash service
  /// (`EcashService.createToken`; the amount leaves the balance and shows
  /// in ecash activity), then prepares it. The recipient is checked first,
  /// so a typo never creates a token.
  ///
  /// [paymentRequest] is the receiver's optional NUT-18 request
  /// (`creqA...`). If it carries a NUT-10 P2PK key, the token is locked
  /// to that key (NUT-11); if not, a plain bearer token is sent and
  /// [SakoSendState.lock] says so. Its amount, mints and draft `sms`
  /// transport are respected. See docs/SAKO_NUT_DRAFT.md section 4.
  Future<void> createAndPrepare(
    int amountSats, {
    String? recipient,
    SakoMode mode = SakoMode.single,
    bool includeDleq = false,
    String? paymentRequest,
  }) async {
    if (!state.enabled || state.busy) return;
    final plan = SakoLockPlan.fromRequest(paymentRequest);
    if (!plan.ok) {
      state = SakoSendState(enabled: true, error: plan.error);
      return;
    }
    final typed = recipient?.trim() ?? '';
    final String? number;
    try {
      number = SmsUri.normalizeRecipient(
        typed.isEmpty ? plan.smsTarget : recipient,
      );
    } on SmsRecipientException {
      state = SakoSendState(enabled: true, error: _badNumber);
      return;
    }
    amountSats = plan.resolveAmount(amountSats);
    final amountError = plan.amountError(amountSats);
    if (amountError != null) {
      state = SakoSendState(enabled: true, error: amountError);
      return;
    }
    if (amountSats <= 0) {
      state = SakoSendState(enabled: true, error: 'Enter an amount.');
      return;
    }
    final limit = await _limit?.call();
    if (limit != null && amountSats > limit) {
      state = SakoSendState(
        enabled: true,
        error: 'That is over the beta limit of $limit sats.',
      );
      return;
    }
    state = SakoSendState(enabled: true, busy: true, mode: mode);
    final String token;
    try {
      final service = await _service();
      final mintError = plan.mintError(service.mintUrl);
      if (mintError != null) {
        state = SakoSendState(enabled: true, error: mintError);
        return;
      }
      final key = plan.receiverKey;
      token =
          key != null
              ? await service.createLockedToken(amountSats, key)
              : await service.createToken(amountSats);
    } catch (e) {
      state = SakoSendState(enabled: true, error: ecashErrorMessage(e));
      return;
    }
    _prepared(token, number, mode, amountSats, includeDleq, lock: plan.lock);
  }

  void _prepared(
    String token,
    String? number,
    SakoMode mode,
    int? sats,
    bool includeDleq, {
    SakoLock? lock,
  }) {
    // Remember it for the sender status screen. Never blocks sending.
    final ledger = _sent;
    if (ledger != null) {
      unawaited(ledger.record(token).then((_) {}, onError: (_) {}));
    }
    final frames = _encode(token, mode, includeDleq);
    final flow = SakoSendFlow.start(frames);
    state = SakoSendState(
      enabled: true,
      flow: flow,
      recipient: number,
      mode: frames.length > 1 ? SakoMode.parts : SakoMode.single,
      segmentCount: frames.fold(0, (a, f) => a + Gsm7.segments(f)),
      characterCount: frames.fold(0, (a, f) => a + f.length),
      amountSats: sats,
      lock: lock,
    );
  }

  /// Never loses a token: parts that don't fit fall back to one long
  /// message, and a string Sako can't carry is sent as it is (any Cashu
  /// wallet, and Sabi's paste field, read a plain token).
  List<String> _encode(String token, SakoMode mode, bool includeDleq) {
    try {
      return _encoder
          .encodeToken(
            token,
            options: SakoOptions(
              mode: mode,
              includeDleq: includeDleq,
              maxFrameChars: maxFrameChars,
            ),
          )
          .frames;
    } on SakoTooLarge {
      return _encoder
          .encodeToken(token, options: SakoOptions(includeDleq: includeDleq))
          .frames;
    } on SakoException {
      return [token.trim()];
    }
  }

  /// Opens the SMS app with the current part pre-filled.
  Future<void> openCurrentPart() async {
    final flow = state.flow;
    if (!state.enabled || flow == null || flow.phase != SakoSendPhase.ready) {
      return;
    }
    final result = await _gateway.send(
      SakoOutgoingText(to: state.recipient ?? '', body: flow.currentText),
    );
    if (result.status == SakoSmsStatus.handedToSmsApp) {
      state = state.copyWith(flow: flow.opened());
    } else {
      state = state.copyWith(notice: SakoSendNotice.noSmsApp);
    }
  }

  /// "I pressed send".
  void confirmSent() =>
      _step((f) => f.confirmSent(), SakoSendPhase.awaitingConfirmation);

  /// "It didn't send": the same part is ready again.
  void notSent() =>
      _step((f) => f.notSent(), SakoSendPhase.awaitingConfirmation);

  /// Send part [partNumber] again (the receiver says it never arrived).
  void resend(int partNumber) {
    final flow = state.flow;
    if (!state.enabled || flow == null) return;
    if (partNumber < 1 || partNumber > flow.total) return;
    if (flow.phase != SakoSendPhase.ready &&
        flow.phase != SakoSendPhase.finished) {
      return;
    }
    state = state.copyWith(flow: flow.resend(partNumber));
  }

  /// Stop. The token stays valid: anyone holding the parts already sent can
  /// still claim it (revoke is week 5).
  void cancel() {
    final flow = state.flow;
    if (!state.enabled || flow == null || flow.isDone) return;
    state = state.copyWith(flow: flow.cancel());
  }

  /// Forgets the transfer (and the token text) entirely.
  void reset() => state = SakoSendState(enabled: state.enabled);

  Future<void> copyPart(int partNumber) =>
      _withText((f) => f.textOf(partNumber), _copy, partNumber);

  Future<void> copyAll() => _withText((f) => f.wholeBlock, _copy, null);

  Future<void> sharePart(int partNumber) =>
      _withText((f) => f.textOf(partNumber), _shareText, partNumber);

  Future<void> shareAll() => _withText((f) => f.wholeBlock, _shareText, null);

  Future<void> _copy(String text) async {
    // Marked sensitive (hidden from Android 13+ clipboard previews) and
    // cleared after 60 s unless something else was copied.
    await _clipboard.copy(text);
    state = state.copyWith(notice: SakoSendNotice.copied);
  }

  Future<void> _shareText(String text) async {
    await _share.shareText(text);
    state = state.copyWith(notice: SakoSendNotice.shared);
  }

  Future<void> _withText(
    String Function(SakoSendFlow) pick,
    Future<void> Function(String) action,
    int? partNumber,
  ) async {
    final flow = state.flow;
    if (!state.enabled || flow == null) return;
    if (partNumber != null && (partNumber < 1 || partNumber > flow.total)) {
      return;
    }
    await action(pick(flow));
  }

  void _step(SakoSendFlow Function(SakoSendFlow) t, SakoSendPhase need) {
    final flow = state.flow;
    if (!state.enabled || flow == null || flow.phase != need) return;
    state = state.copyWith(flow: t(flow));
  }

  static const _badNumber =
      'That does not look like a phone number. Use digits, with + and the '
      'country code if you like.';
}
