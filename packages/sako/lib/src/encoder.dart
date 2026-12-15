/// Turning a token or payment request into SMS-ready Sako text.
library;

import 'dart:math';
import 'dart:typed_data';

import 'base64url.dart';
import 'cashu_token.dart';
import 'errors.dart';
import 'frames.dart';
import 'gsm7.dart';
import 'payload.dart';

/// How the encoded text is meant to be sent.
enum SakoMode {
  /// One message holding one frame of any length (spec "Mode T"; also the
  /// form used in a link, "Mode L"). The phone splits it into concatenated
  /// SMS segments. Preferred default.
  single,

  /// Separate texts of at most [SakoOptions.maxFrameChars] characters each
  /// (spec "Mode P"), for phones or SMS apps that break long messages.
  parts,
}

/// Encoding options.
final class SakoOptions {
  /// Creates options. Defaults: one message, DLEQ stripped, 153 characters
  /// per part.
  const SakoOptions({
    this.mode = SakoMode.single,
    this.includeDleq = false,
    this.maxFrameChars = defaultMaxFrameChars,
    this.transferId,
  });

  /// Default maximum characters per part in [SakoMode.parts]: 153, the
  /// payload of one segment of a concatenated GSM-7 SMS. A part sent on its
  /// own could hold 160; the 7 spare characters are a safety margin for SMS
  /// apps that add text (unverified, see the week 7 field test).
  static const int defaultMaxFrameChars = 153;

  /// Smallest accepted [maxFrameChars].
  static const int minFrameChars = 40;

  /// Single long message or separate parts.
  final SakoMode mode;

  /// Keep the mint's DLEQ proofs (NUT-12) in the token. Off by default: each
  /// DLEQ adds 96 bytes (128 characters) per proof in the compact form, and
  /// is only useful to a receiver who already cached the mint's keys.
  final bool includeDleq;

  /// Maximum characters per frame in [SakoMode.parts] (40..160).
  final int maxFrameChars;

  /// Fixed 4-character base64url transfer id (for tests); random if null.
  final String? transferId;
}

/// SMS-ready Sako text for one token or payment request.
final class SakoMessage {
  /// Creates a message record (normally made by [SakoEncoder]).
  SakoMessage({
    required this.payloadType,
    required this.payloadBytes,
    required List<String> frames,
    required this.transferId,
    required this.dleqStripped,
  }) : frames = List.unmodifiable(frames);

  /// How the payload is encoded (compact, raw, request).
  final SakoPayloadType payloadType;

  /// Size of the binary payload in bytes (including header and checksum).
  final int payloadBytes;

  /// Text to send: one message per element, in order.
  final List<String> frames;

  /// The transfer id of a multi-part message, or null for one frame.
  final String? transferId;

  /// True if DLEQ proofs were removed from the token before encoding.
  final bool dleqStripped;

  /// Total characters over all frames (all GSM-7 basic, one septet each).
  int get characterCount => frames.fold(0, (a, f) => a + f.length);

  /// SMS segments needed to send every frame (each frame is its own
  /// message).
  int get segmentCount => frames.fold(0, (a, f) => a + Gsm7.segments(f));

  /// A link carrying the one-frame message in its fragment (spec "Mode L"):
  /// `<base>#SAKO1.…`. The fragment is not sent to the web server.
  ///
  /// Throws [StateError] if the message has more than one frame.
  String linkFor(Uri base) {
    if (frames.length != 1) {
      throw StateError('a link carries a one-frame message only');
    }
    return '${base.removeFragment()}#${frames.single}';
  }

  /// Does not reveal the frames (they carry a bearer token).
  @override
  String toString() =>
      'SakoMessage(${payloadType.name}, ${frames.length} frame(s), '
      '$characterCount chars, $segmentCount SMS)';
}

/// Encodes Cashu tokens and payment requests as Sako text.
class SakoEncoder {
  /// Creates an encoder. [random] picks transfer ids (default
  /// [Random.secure]); pass a seeded [Random] for reproducible output.
  SakoEncoder({Random? random}) : _random = random ?? Random.secure();

  final Random _random;

  static final RegExp _idPattern = RegExp(r'^[A-Za-z0-9_-]{4}$');

  /// Encodes a Cashu token string (`cashuB…`, optionally `cashu:`-prefixed;
  /// `cashuA…` is carried raw). Surrounding whitespace is ignored.
  ///
  /// The receiver gets back exactly the encoded token string: the input
  /// itself, or, when DLEQ is stripped (the default), exactly
  /// [CashuTokens.stripDleq] of the input.
  ///
  /// Throws [SakoFormatError] if [token] is not a Cashu token string,
  /// [SakoTooLarge] if it needs more than 99 parts, [ArgumentError] for bad
  /// [options].
  SakoMessage encodeToken(
    String token, {
    SakoOptions options = const SakoOptions(),
  }) {
    final input = token.trim();
    if (!CashuTokens.looksLikeToken(input)) {
      throw const SakoFormatError('not a Cashu token string');
    }
    final toSend = options.includeDleq ? input : CashuTokens.stripDleq(input);
    final payload = encodeTokenPayload(toSend);
    return _frame(payload, options, dleqStripped: toSend != input);
  }

  /// Encodes a NUT-18 payment request (`creqA…` or `creqb1…`) verbatim.
  ///
  /// Throws [SakoFormatError] if [request] does not look like one.
  SakoMessage encodeRequest(
    String request, {
    SakoOptions options = const SakoOptions(),
  }) {
    final input = request.trim();
    if (!RegExp(
      r'^creq(A|b1)[A-Za-z0-9_+/=-]+$',
      caseSensitive: false,
    ).hasMatch(input)) {
      throw const SakoFormatError('not a payment request string');
    }
    return _frame(encodeRequestPayload(input), options, dleqStripped: false);
  }

  SakoMessage _frame(
    Uint8List payload,
    SakoOptions options, {
    required bool dleqStripped,
  }) {
    final max = options.maxFrameChars;
    if (max < SakoOptions.minFrameChars || max > Gsm7.singleSmsSeptets) {
      throw ArgumentError.value(max, 'maxFrameChars', 'must be 40..160');
    }
    final id = options.transferId ?? _randomId();
    if (!_idPattern.hasMatch(id)) {
      throw ArgumentError.value(id, 'transferId', 'must be 4 base64url chars');
    }
    final text = encodeBase64Url(payload);
    final frames = switch (options.mode) {
      SakoMode.single => [
        buildFrame(transferId: null, index: 1, total: 1, chunk: text),
      ],
      SakoMode.parts => splitIntoFrames(text, maxChars: max, transferId: id),
    };
    return SakoMessage(
      payloadType: payloadTypeOf(payload),
      payloadBytes: payload.length,
      frames: frames,
      transferId: frames.length > 1 ? id : null,
      dleqStripped: dleqStripped,
    );
  }

  String _randomId() =>
      encode18Bits(_random.nextInt(1 << 18)) +
      base64UrlAlphabet[_random.nextInt(64)];
}
