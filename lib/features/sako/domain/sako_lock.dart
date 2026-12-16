import 'package:sako/sako.dart';

/// Whether a Sako send is locked to the receiver (SABI_SAKO_BETA only).
enum SakoLock {
  /// P2PK-locked (NUT-10/NUT-11) to the key in the receiver's request.
  locked,

  /// A plain bearer token: whoever reads the texts can spend it.
  bearer,
}

/// What to send, decided from the receiver's optional NUT-18 payment
/// request (`creqA...`), as docs/SAKO_NUT_DRAFT.md section 4 says: if the
/// request carries a NUT-10 `P2PK` key, lock the token to it; if it has no
/// lock key, send a plain bearer token and tell the user.
///
/// Sabi does not make locked requests itself yet: where a receiver keeps
/// its lock key is undecided (docs/SAKO_SEALING.md section 6). Holds no
/// token data; the key is a public key, but nothing here logs it anyway.
class SakoLockPlan {
  const SakoLockPlan._({
    required this.lock,
    this.request,
    this.receiverKey,
    this.error,
  });

  /// No request given: plain bearer token, as before.
  static const SakoLockPlan none = SakoLockPlan._(lock: SakoLock.bearer);

  final SakoLock lock;

  /// The parsed request, or null when none was given.
  final SakoPaymentRequest? request;

  /// Compressed secp256k1 public key (66 hex) to lock to, for
  /// [SakoLock.locked].
  final String? receiverKey;

  /// Non-null: do not send. A user-facing reason.
  final String? error;

  bool get ok => error == null;

  /// Reads [text] (empty or null means no request).
  static SakoLockPlan fromRequest(String? text) {
    final s = text?.trim() ?? '';
    if (s.isEmpty) return none;
    final req = SakoPaymentRequest.tryParse(s);
    if (req == null) {
      return const SakoLockPlan._(lock: SakoLock.bearer, error: notARequest);
    }
    if (req.unit != null && req.unit != 'sat') {
      return const SakoLockPlan._(lock: SakoLock.bearer, error: wrongUnit);
    }
    final key = req.p2pkPubkey;
    if (key != null) {
      return SakoLockPlan._(
        lock: SakoLock.locked,
        request: req,
        receiverKey: key,
      );
    }
    if (req.lockKind != null) {
      // A lock Sabi can't make (another NUT-10 kind, or a P2PK key that is
      // not a plain compressed key). Never fall back to an unlocked token
      // when the receiver asked for a lock.
      return const SakoLockPlan._(
        lock: SakoLock.bearer,
        error: unsupportedLock,
      );
    }
    return SakoLockPlan._(lock: SakoLock.bearer, request: req);
  }

  /// The amount to send: [typed] when the request has no amount, the
  /// request's amount when nothing was typed. Check the result with
  /// [amountError].
  int resolveAmount(int typed) {
    final asked = request?.amount;
    if (asked == null || typed > 0) return typed;
    return asked;
  }

  /// A user-facing error when [typed] (already non-zero) does not match the
  /// request's amount, else null.
  String? amountError(int amount) {
    final asked = request?.amount;
    if (asked == null || asked == amount) return null;
    return 'This request asks for $asked sats. Clear the amount to use it.';
  }

  /// A user-facing error when the request lists mints and [mintUrl] is not
  /// one of them, else null.
  String? mintError(String mintUrl) {
    final mints = request?.mints ?? const <String>[];
    if (mints.isEmpty) return null;
    final want = _norm(mintUrl);
    if (mints.any((m) => _norm(m) == want)) return null;
    return 'The receiver only accepts ecash from ${mints.join(', ')}. '
        'Switch to one of those mints first.';
  }

  /// The phone number from the request's draft `sms` transport, if any.
  String? get smsTarget => request?.smsTransport?.target;

  static String _norm(String url) =>
      url.trim().toLowerCase().replaceAll(RegExp(r'/+$'), '');

  static const notARequest =
      'That is not a payment request. It should start with creqA.';
  static const wrongUnit = 'This request is not in sats.';
  static const unsupportedLock =
      'This request asks for a lock Sabi cannot make yet. Nothing was sent.';
}
