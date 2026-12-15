/// The Sako binary payload (spec section 4.3) and the decoded payload types.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'assembler.dart';
import 'base64url.dart';
import 'cashu_token.dart';
import 'checksum.dart';
import 'errors.dart';

/// Payload format version written in the high nibble of the first byte.
const int sakoPayloadVersion = 1;

/// The kind of data inside a Sako payload (low nibble of the first byte).
enum SakoPayloadType {
  /// A `cashuB` token in the lossless compact binary form.
  compactToken(0),

  /// A Cashu token the compact form cannot represent exactly (fallback):
  /// the CBOR bytes of a `cashuB` token, or any other token string as UTF-8.
  /// Either way the receiver gets the identical string back.
  rawToken(1),

  /// A NUT-18 payment request carried verbatim as UTF-8 (`creqA…`/`creqb1…`).
  request(2),

  /// Reserved: an encrypted inner payload (not implemented in 0.1).
  sealed(3);

  const SakoPayloadType(this.code);

  /// The 4-bit type code on the wire.
  final int code;
}

/// A decoded Sako payload.
sealed class SakoPayload {
  const SakoPayload();

  /// Decodes a complete payload from pasted text or a link: Sako frames
  /// (all parts must be present), a raw `cashuA`/`cashuB` token (optionally
  /// `cashu:`-prefixed) or a payment request (`creqA…`, `creqb1…`).
  ///
  /// Throws a [SakoException] subtype on failure: [SakoIncomplete] if parts
  /// are missing, [SakoChecksumError] for damaged or mixed parts,
  /// [SakoFormatError] if nothing usable is found.
  static SakoPayload parse(String text) => parseAnyText(text);

  /// Which payload type this was carried as.
  SakoPayloadType get type;
}

/// A Cashu token received through Sako.
final class SakoToken extends SakoPayload {
  /// Wraps a token string. [type] says how it travelled.
  const SakoToken(this._token, {required this.type});

  final String _token;

  @override
  final SakoPayloadType type;

  /// The token exactly as encoded by the sender (after optional DLEQ
  /// stripping), including a `cashu:` prefix if the sender's string had one.
  String get token => _token;

  /// The standard token string without any `cashu:` URI prefix, ready for
  /// a wallet's `receive`.
  String toCashuB() =>
      _token.startsWith('cashu:') ? _token.substring(6) : _token;

  /// Does not reveal the token (bearer secret).
  @override
  String toString() => 'SakoToken(${type.name}, ${_token.length} chars)';
}

/// A NUT-18 payment request received through Sako.
final class SakoRequest extends SakoPayload {
  /// Wraps a payment request string.
  const SakoRequest(this.request);

  /// The request string exactly as sent (`creqA…` or `creqb1…`).
  final String request;

  @override
  SakoPayloadType get type => SakoPayloadType.request;

  @override
  String toString() => 'SakoRequest(${request.length} chars)';
}

/// Builds the binary payload for a token string (compact if exact, else raw).
Uint8List encodeTokenPayload(String token) {
  final compact = compactEncodeToken(token);
  if (compact != null) return _wrap(SakoPayloadType.compactToken, compact);
  return _wrap(SakoPayloadType.rawToken, rawEncodeToken(token));
}

/// Builds the binary payload for a payment request string.
Uint8List encodeRequestPayload(String request) =>
    _wrap(SakoPayloadType.request, utf8.encode(request));

/// The payload type stored in [payload]'s first byte.
SakoPayloadType payloadTypeOf(Uint8List payload) =>
    SakoPayloadType.values.firstWhere((t) => t.code == (payload[0] & 0x0F));

Uint8List _wrap(SakoPayloadType type, List<int> body) {
  final b =
      BytesBuilder(copy: false)
        ..addByte((sakoPayloadVersion << 4) | type.code)
        ..add(body);
  final withoutCrc = b.takeBytes();
  final crc = crc32(withoutCrc);
  return Uint8List.fromList([
    ...withoutCrc,
    (crc >> 24) & 0xFF,
    (crc >> 16) & 0xFF,
    (crc >> 8) & 0xFF,
    crc & 0xFF,
  ]);
}

final RegExp _tokenText = RegExp(r'^(cashu:)?cashu[AB][A-Za-z0-9_+/=-]+$');
final RegExp _requestText = RegExp(r'^creq(A|b1)', caseSensitive: false);

/// Decodes a binary payload (version check, CRC-32 check, type dispatch).
SakoPayload decodePayload(Uint8List payload) {
  if (payload.length < 6) throw const SakoFormatError('payload too short');
  final version = payload[0] >> 4;
  if (version != sakoPayloadVersion) throw SakoUnsupportedVersion(version);
  final n = payload.length;
  final stored =
      (payload[n - 4] << 24) |
      (payload[n - 3] << 16) |
      (payload[n - 2] << 8) |
      payload[n - 1];
  if (crc32(payload, 0, n - 4) != stored) throw const SakoChecksumError();
  final body = Uint8List.sublistView(payload, 1, n - 4);
  final type = payload[0] & 0x0F;
  switch (type) {
    case 0:
      final token = compactDecodeToken(body);
      if (token == null) {
        throw const SakoFormatError('malformed compact token');
      }
      return SakoToken(token, type: SakoPayloadType.compactToken);
    case 1:
      final token = rawDecodeToken(body);
      if (token == null || !_tokenText.hasMatch(token)) {
        throw const SakoFormatError('raw payload is not a Cashu token');
      }
      return SakoToken(token, type: SakoPayloadType.rawToken);
    case 2:
      final req = _utf8OrNull(body);
      if (req == null || !_requestText.hasMatch(req)) {
        throw const SakoFormatError('payload is not a payment request');
      }
      return SakoRequest(req);
    default:
      throw SakoUnsupportedPayload(type);
  }
}

/// Decodes base64url payload text, then the payload.
SakoPayload decodePayloadText(String base64Text) {
  final bytes = decodeBase64Url(base64Text);
  if (bytes == null) throw const SakoFormatError('payload is not base64url');
  return decodePayload(bytes);
}

String? _utf8OrNull(List<int> bytes) {
  try {
    return const Utf8Decoder().convert(bytes);
  } on FormatException {
    return null;
  }
}
