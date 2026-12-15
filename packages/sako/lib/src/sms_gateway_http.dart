/// Optional gateway skeletons that talk to an operator-run server.
///
/// IMPORTANT: nothing here holds a provider credential. The phone talks to a
/// server the operator runs; that server holds any Africa's Talking, Termii
/// or gateway-phone credentials and calls the provider. The app never sees
/// them and this package has no field to put one in. How the app proves to the
/// operator server that it may call it (a session, a short lived token,
/// network rules) is the host's business and lives in the injected
/// [SakoGatewayTransport].
///
/// Provider details (coverage in Nigeria, prices, sender-id rules, terms,
/// rate limits) are UNVERIFIED. These are skeletons, tested against mocks
/// only, and not wired into the app. See docs/SAKO_OFFLINE_HARDENING.md.
library;

import 'dart:convert';

import 'sms_gateway.dart';

/// A request the host's transport should make. No credentials in here.
class SakoGatewayRequest {
  /// Creates a request.
  const SakoGatewayRequest({
    required this.method,
    required this.url,
    this.jsonBody,
    this.idempotencyKey,
    this.timeout = const Duration(seconds: 15),
  });

  /// "GET" or "POST".
  final String method;

  /// Full URL on the operator server.
  final Uri url;

  /// A JSON string, or null. Holds the text to send: a secret.
  final String? jsonBody;

  /// Sent as the Idempotency-Key header by the host's transport.
  final String? idempotencyKey;

  /// How long to wait.
  final Duration timeout;

  @override
  String toString() => 'SakoGatewayRequest($method $url)';
}

/// What the operator server answered.
class SakoGatewayResponse {
  /// Creates a response.
  const SakoGatewayResponse(this.status, [this.body = '']);

  /// HTTP status code.
  final int status;

  /// Response body text.
  final String body;
}

/// Makes one request to the operator server and returns the answer. Throws on
/// no network or timeout; the gateway turns that into
/// [SakoSmsStatus.unavailable].
typedef SakoGatewayTransport =
    Future<SakoGatewayResponse> Function(SakoGatewayRequest request);

/// Which upstream the operator server should use. Labels only. UNVERIFIED:
/// whether each works for Nigerian numbers, and at what cost, is not checked.
enum SakoUpstream {
  /// A spare phone run by the operator that sends SMS.
  gatewayPhone('phone', SakoSmsGatewayKind.phoneAsGateway),

  /// Africa's Talking (unverified).
  africasTalking('africastalking', SakoSmsGatewayKind.httpApi),

  /// Termii (unverified).
  termii('termii', SakoSmsGatewayKind.httpApi),

  /// Whatever the operator has set up.
  other('other', SakoSmsGatewayKind.httpApi);

  const SakoUpstream(this.label, this.kind);

  /// The value sent to the operator server in the provider field.
  final String label;

  /// The kind of gateway this is.
  final SakoSmsGatewayKind kind;
}

/// Sends through an operator-run server. The contract (see the docs):
///
/// * `POST {base}/v1/sms` with JSON
///   `{"provider":"termii","to":"+234...","body":"..."}` and an
///   idempotency key. Answers 200 or 202 with
///   `{"accepted":true,"ref":"..."}`; 400, 401, 403 or 422 when it
///   refuses the message; 408, 429 or 5xx when it cannot take it now.
/// * `GET {base}/v1/health` answers 200 when ready.
///
/// "accepted" means the operator server took the text, not that it was
/// delivered.
class SakoHttpSmsGateway implements SakoSmsGateway {
  /// Creates a gateway for [base]. The base must be https, or http on a
  /// loopback host for local testing.
  SakoHttpSmsGateway({
    required this.base,
    required SakoGatewayTransport transport,
    this.upstream = SakoUpstream.other,
    this.maxBodyChars = 1600,
  }) : _transport = transport {
    final local =
        base.host == 'localhost' ||
        base.host == '127.0.0.1' ||
        base.host == '::1';
    if (base.scheme != 'https' && !(base.scheme == 'http' && local)) {
      throw ArgumentError.value(
        base.scheme,
        'base',
        'the operator server must be https (http only on localhost)',
      );
    }
    if (base.userInfo.isNotEmpty || base.hasQuery) {
      throw ArgumentError.value(
        'userinfo or query',
        'base',
        'put no credentials in the URL',
      );
    }
  }

  /// The operator server's base URL.
  final Uri base;

  /// Which upstream the operator server should use.
  final SakoUpstream upstream;

  /// Longest body accepted before asking the server (all frames are far
  /// shorter; this only stops silly input).
  final int maxBodyChars;

  final SakoGatewayTransport _transport;

  @override
  String get id => 'http-${upstream.label}';

  @override
  SakoSmsGatewayKind get kind => upstream.kind;

  @override
  bool get needsPersonToPressSend => false;

  Uri _at(String path) {
    final p =
        base.path.endsWith('/')
            ? base.path.substring(0, base.path.length - 1)
            : base.path;
    return base.replace(path: '$p$path');
  }

  @override
  Future<bool> isAvailable() async {
    try {
      final r = await _transport(
        SakoGatewayRequest(
          method: 'GET',
          url: _at('/v1/health'),
          timeout: const Duration(seconds: 5),
        ),
      );
      return r.status == 200;
    } on Object {
      return false;
    }
  }

  static final RegExp _number = RegExp(r'^\+[1-9][0-9]{6,14}$');

  @override
  Future<SakoSmsSendResult> send(SakoOutgoingText message) async {
    if (!_number.hasMatch(message.to)) {
      return const SakoSmsSendResult(
        SakoSmsStatus.rejected,
        detail: 'recipient must be a full number such as +234...',
      );
    }
    if (message.body.isEmpty || message.body.length > maxBodyChars) {
      return const SakoSmsSendResult(
        SakoSmsStatus.rejected,
        detail: 'empty or too long',
      );
    }
    final key = message.idempotencyKey;
    if (key == null || key.isEmpty) {
      return const SakoSmsSendResult(
        SakoSmsStatus.rejected,
        detail: 'an idempotency key is required',
      );
    }
    final SakoGatewayResponse r;
    try {
      r = await _transport(
        SakoGatewayRequest(
          method: 'POST',
          url: _at('/v1/sms'),
          idempotencyKey: key,
          jsonBody: jsonEncode({
            'provider': upstream.label,
            'to': message.to,
            'body': message.body,
          }),
        ),
      );
    } on Object catch (e) {
      return SakoSmsSendResult(
        SakoSmsStatus.unavailable,
        detail: 'no answer: ${e.runtimeType}',
      );
    }
    final s = r.status;
    if (s == 200 || s == 202) {
      final ref = _refOf(r.body);
      if (ref == null) {
        return const SakoSmsSendResult(
          SakoSmsStatus.failed,
          detail: 'the server answered without accepted:true',
        );
      }
      return SakoSmsSendResult(
        SakoSmsStatus.accepted,
        reference: ref.isEmpty ? null : ref,
      );
    }
    if (s == 400 || s == 401 || s == 403 || s == 422) {
      return SakoSmsSendResult(SakoSmsStatus.rejected, detail: 'HTTP $s');
    }
    if (s == 408 || s == 429 || s >= 500) {
      return SakoSmsSendResult(SakoSmsStatus.unavailable, detail: 'HTTP $s');
    }
    return SakoSmsSendResult(SakoSmsStatus.failed, detail: 'HTTP $s');
  }

  /// The "ref" when the body says accepted:true (empty string if no ref), or
  /// null when it does not.
  static String? _refOf(String body) {
    try {
      final j = jsonDecode(body);
      if (j is Map && j['accepted'] == true) {
        final ref = j['ref'];
        return ref is String ? ref : '';
      }
    } on FormatException {
      // fall through
    }
    return null;
  }
}
