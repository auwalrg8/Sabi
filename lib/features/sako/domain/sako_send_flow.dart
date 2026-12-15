/// The step-by-step "Send part 2 of 4" flow, without any UI or platform.
///
/// One SMS app launch per part: the app opens the SMS app with part i
/// pre-filled, the user presses Send there, comes back and confirms. Sabi
/// cannot see whether a text was really sent (no SMS permission), so every
/// "sent" here means "the user said they pressed Send".
library;

/// Where a part is.
enum SakoPartStatus {
  /// Not opened in the SMS app yet.
  notSent,

  /// Opened in the SMS app; waiting for the user to say whether they sent it.
  opened,

  /// The user said they pressed Send.
  sent,
}

/// Where the whole flow is.
enum SakoSendPhase {
  /// Ready to open part [SakoSendFlow.partNumber].
  ready,

  /// The SMS app was opened for the current part; waiting for "I pressed
  /// send" or "It didn't send".
  awaitingConfirmation,

  /// Every part is marked sent.
  finished,

  /// The user stopped. The token is still valid and spendable by anyone who
  /// got the parts already sent (revoke is week 5).
  cancelled,
}

/// Immutable state of a send. Every transition returns a new flow and
/// throws [StateError] when it does not apply in the current phase.
class SakoSendFlow {
  SakoSendFlow._(this._frames, this.statuses, this.current, this.phase);

  /// A new flow over [frames] (one SMS app launch each). Throws
  /// [ArgumentError] for an empty list.
  factory SakoSendFlow.start(List<String> frames) {
    if (frames.isEmpty) {
      throw ArgumentError.value(frames.length, 'frames', 'no parts to send');
    }
    return SakoSendFlow._(
      List.unmodifiable(frames),
      List.unmodifiable(List.filled(frames.length, SakoPartStatus.notSent)),
      0,
      SakoSendPhase.ready,
    );
  }

  final List<String> _frames;

  /// Status of every part, in order.
  final List<SakoPartStatus> statuses;

  /// 0-based index of the part being sent (the last part once finished).
  final int current;

  final SakoSendPhase phase;

  /// Number of parts (SMS app launches).
  int get total => _frames.length;

  /// 1-based number of the current part.
  int get partNumber => current + 1;

  /// Text of the current part, to pre-fill in the SMS app. A bearer secret:
  /// never log it.
  String get currentText => _frames[current];

  /// Text of part [partNumber] (1-based). A bearer secret: never log it.
  String textOf(int partNumber) => _frames[_indexOf(partNumber)];

  /// All parts, one per line: the "whole block" for copy or share.
  String get wholeBlock => _frames.join('\n');

  /// Parts the user has marked sent.
  int get sentCount => statuses.where((s) => s == SakoPartStatus.sent).length;

  bool get isDone =>
      phase == SakoSendPhase.finished || phase == SakoSendPhase.cancelled;

  /// Draft button copy (English; week 5 localises): "Send message" for one
  /// part, "Send part 2 of 4" for several, "Done" / "Stopped" at the end.
  String get stepLabel => switch (phase) {
    SakoSendPhase.finished => 'Done: all $total sent',
    SakoSendPhase.cancelled => 'Stopped',
    _ => total == 1 ? 'Send message' : 'Send part $partNumber of $total',
  };

  /// The SMS app was opened for the current part.
  SakoSendFlow opened() {
    _require(SakoSendPhase.ready, 'opened');
    return _with(
      SakoPartStatus.opened,
      current,
      SakoSendPhase.awaitingConfirmation,
    );
  }

  /// The user says they pressed Send. Moves to the next part not yet sent,
  /// or finishes.
  SakoSendFlow confirmSent() {
    _require(SakoSendPhase.awaitingConfirmation, 'confirmSent');
    final statuses = List.of(this.statuses)..[current] = SakoPartStatus.sent;
    final next = _nextUnsent(statuses, current);
    return SakoSendFlow._(
      _frames,
      List.unmodifiable(statuses),
      next ?? current,
      next == null ? SakoSendPhase.finished : SakoSendPhase.ready,
    );
  }

  /// The user came back without sending (or the SMS app failed): the same
  /// part is ready to open again.
  SakoSendFlow notSent() {
    _require(SakoSendPhase.awaitingConfirmation, 'notSent');
    return _with(SakoPartStatus.notSent, current, SakoSendPhase.ready);
  }

  /// Send part [partNumber] (1-based) again, e.g. the receiver says "part 3
  /// never arrived". Allowed while ready or after finishing; earlier parts
  /// keep their status.
  SakoSendFlow resend(int partNumber) {
    if (phase != SakoSendPhase.ready && phase != SakoSendPhase.finished) {
      throw StateError('resend is not allowed while ${phase.name}');
    }
    final i = _indexOf(partNumber);
    return SakoSendFlow._(_frames, statuses, i, SakoSendPhase.ready);
  }

  /// Stop the flow.
  SakoSendFlow cancel() {
    if (isDone) throw StateError('cancel is not allowed while ${phase.name}');
    return SakoSendFlow._(_frames, statuses, current, SakoSendPhase.cancelled);
  }

  SakoSendFlow _with(SakoPartStatus s, int index, SakoSendPhase phase) {
    final statuses = List.of(this.statuses)..[index] = s;
    return SakoSendFlow._(_frames, List.unmodifiable(statuses), index, phase);
  }

  int _indexOf(int partNumber) {
    if (partNumber < 1 || partNumber > total) {
      throw RangeError.range(partNumber, 1, total, 'partNumber');
    }
    return partNumber - 1;
  }

  void _require(SakoSendPhase p, String action) {
    if (phase != p) {
      throw StateError('$action is not allowed while ${phase.name}');
    }
  }

  /// First part after [from] (wrapping round) that is not sent, or null.
  static int? _nextUnsent(List<SakoPartStatus> s, int from) {
    for (var k = 1; k <= s.length; k++) {
      final i = (from + k) % s.length;
      if (s[i] != SakoPartStatus.sent) return i;
    }
    return null;
  }

  /// Never shows the parts (they carry a bearer token).
  @override
  String toString() =>
      'SakoSendFlow(${phase.name}, part $partNumber of $total, '
      '$sentCount sent)';
}
