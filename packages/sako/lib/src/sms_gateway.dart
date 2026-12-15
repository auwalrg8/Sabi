/// How a Sako text leaves the phone: the SMS gateway interface.
///
/// Pure Dart, no network, no files, no SMS permissions. The only adapter that
/// ships as the default is [SakoIntentGateway], which hands the text to the
/// phone's own SMS app and lets the person press Send (today's behaviour).
///
/// A Sako text is a bearer instrument: anyone who reads it can try to claim
/// the ecash. So a message never prints its body: [SakoOutgoingText.toString]
/// shows the length only.
library;

/// What kind of path a gateway uses.
enum SakoSmsGatewayKind {
  /// The phone's own SMS app, opened with an intent or `sms:` link. The
  /// person must press Send. Needs no permission and no credentials.
  intent,

  /// Another phone, run by the operator, that sends the text. Reached only
  /// through an operator-run server endpoint.
  phoneAsGateway,

  /// A paid SMS API (for example Africa's Talking or Termii), reached only
  /// through an operator-run server endpoint that holds the API credentials.
  httpApi,
}

/// One text to send.
class SakoOutgoingText {
  /// [to] is a phone number, or empty when the person picks the contact in
  /// their own SMS app (intent adapter only). [idempotencyKey] makes a retry
  /// safe on gateways that accept one: use the same key for the same part.
  const SakoOutgoingText({
    required this.to,
    required this.body,
    this.idempotencyKey,
  });

  /// A message for part [part] (1 based) of a transfer, with a stable key.
  factory SakoOutgoingText.forPart({
    required String to,
    required String body,
    required String transferId,
    required int part,
  }) =>
      SakoOutgoingText(to: to, body: body, idempotencyKey: '$transferId:$part');

  /// Recipient number, or empty for "the person chooses".
  final String to;

  /// The text. Treat it as a secret.
  final String body;

  /// Stable key for retries, or null.
  final String? idempotencyKey;

  @override
  String toString() =>
      'SakoOutgoingText(to: ${to.isEmpty ? 'none' : 'set'}, '
      'bodyLength: ${body.length}, key: ${idempotencyKey != null})';
}

/// What a gateway can honestly say about one send.
enum SakoSmsStatus {
  /// The SMS app is open with the text filled in. Nothing is sent until the
  /// person presses Send.
  handedToSmsApp,

  /// An operator server took the text for sending. Delivery is NOT promised.
  accepted,

  /// The gateway refused this message (bad number, too long, not allowed).
  /// Retrying the same message will not help.
  rejected,

  /// The gateway cannot be used right now (no SMS app, no network, server
  /// down, rate limited). Retrying later may work.
  unavailable,

  /// Something else went wrong. Treat the text as not sent.
  failed,
}

/// The result of [SakoSmsGateway.send]. No status here means "delivered":
/// SMS delivery is never confirmed by this package.
class SakoSmsSendResult {
  /// Creates a result. [reference] is the operator's id for the message, if
  /// it gave one. [detail] is a short note for logs, never the text.
  const SakoSmsSendResult(this.status, {this.reference, this.detail});

  /// What happened.
  final SakoSmsStatus status;

  /// An id from the operator server, or null.
  final String? reference;

  /// A short, non-secret note.
  final String? detail;

  /// True when the text is out of this phone's hands (app opened, or server
  /// accepted it). Still not "delivered".
  bool get isHandedOver =>
      status == SakoSmsStatus.handedToSmsApp ||
      status == SakoSmsStatus.accepted;

  /// True when trying again later could work.
  bool get isRetryable =>
      status == SakoSmsStatus.unavailable || status == SakoSmsStatus.failed;

  @override
  String toString() => 'SakoSmsSendResult($status, ref: $reference)';
}

/// A way to send a Sako text.
abstract interface class SakoSmsGateway {
  /// A short stable id, for settings and logs.
  String get id;

  /// Which path this gateway uses.
  SakoSmsGatewayKind get kind;

  /// True when the person must still press Send themselves.
  bool get needsPersonToPressSend;

  /// Whether this gateway looks usable now. Never throws.
  Future<bool> isAvailable();

  /// Sends [message]. Never throws for ordinary failures: they come back as
  /// a [SakoSmsSendResult].
  Future<SakoSmsSendResult> send(SakoOutgoingText message);
}

/// Opens the SMS app with [body] filled in for [to] (empty for none). True
/// when an app handled it.
typedef SakoSmsAppOpener = Future<bool> Function(String to, String body);

/// The default gateway: the phone's own SMS app through an intent or `sms:`
/// link. The host supplies [open]; this class adds no permission and no
/// network.
class SakoIntentGateway implements SakoSmsGateway {
  /// Creates the gateway around [open].
  const SakoIntentGateway({required SakoSmsAppOpener open}) : _open = open;

  final SakoSmsAppOpener _open;

  @override
  String get id => 'intent';

  @override
  SakoSmsGatewayKind get kind => SakoSmsGatewayKind.intent;

  @override
  bool get needsPersonToPressSend => true;

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<SakoSmsSendResult> send(SakoOutgoingText message) async {
    try {
      final ok = await _open(message.to, message.body);
      return ok
          ? const SakoSmsSendResult(SakoSmsStatus.handedToSmsApp)
          : const SakoSmsSendResult(
            SakoSmsStatus.unavailable,
            detail: 'no SMS app handled the link',
          );
    } on Object catch (e) {
      // Log only the type: the text is a bearer token.
      return SakoSmsSendResult(
        SakoSmsStatus.failed,
        detail: 'SMS app error: ${e.runtimeType}',
      );
    }
  }
}
