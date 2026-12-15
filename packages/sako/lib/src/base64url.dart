/// Strict base64url (RFC 4648 section 5) helpers.
///
/// `dart:convert` also accepts the standard `+` and `/` alphabet and
/// non-canonical trailing bits; Sako needs exact, canonical text, so input is
/// validated here first.
library;

import 'dart:convert';
import 'dart:typed_data';

/// The 64 base64url characters, in value order.
const String base64UrlAlphabet =
    'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';

final RegExp _unpadded = RegExp(r'^[A-Za-z0-9_-]*$');

/// Encodes [bytes] as base64url, without `=` padding unless [pad] is true.
String encodeBase64Url(List<int> bytes, {bool pad = false}) {
  final s = base64Url.encode(bytes);
  return pad ? s : s.replaceAll('=', '');
}

/// Decodes canonical base64url [text]. Padding is optional but, if present,
/// must be correct. Returns null if the text is not canonical base64url
/// (wrong characters, impossible length, or non-zero trailing bits).
Uint8List? decodeBase64Url(String text) {
  var body = text;
  var padCount = 0;
  while (body.endsWith('=')) {
    body = body.substring(0, body.length - 1);
    padCount++;
  }
  if (!_unpadded.hasMatch(body)) return null;
  final rem = body.length % 4;
  if (rem == 1) return null;
  final needed = rem == 0 ? 0 : 4 - rem;
  if (padCount != 0 && padCount != needed) return null;
  final Uint8List bytes;
  try {
    bytes = base64Url.decode(body + '=' * needed);
  } on FormatException {
    return null;
  }
  // Reject non-canonical trailing bits so that text <-> bytes is a bijection.
  if (encodeBase64Url(bytes) != body) return null;
  return bytes;
}

/// Writes the low 18 bits of [value] as 3 base64url characters (big-endian).
String encode18Bits(int value) {
  return String.fromCharCodes([
    base64UrlAlphabet.codeUnitAt((value >> 12) & 63),
    base64UrlAlphabet.codeUnitAt((value >> 6) & 63),
    base64UrlAlphabet.codeUnitAt(value & 63),
  ]);
}
