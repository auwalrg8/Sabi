/// `sms:` URIs that open the phone's own SMS app with a pre-filled text.
///
/// Sako never sends an SMS itself and never asks for an SMS permission
/// (docs/SAKO_SPEC.md 8.1). The user presses Send in their SMS app.
library;

import 'dart:convert';

/// Which `sms:` dialect to build. Android and iOS disagree on the separator
/// before `body`.
enum SmsUriFlavor {
  /// `sms:<number>?body=<text>`, or `sms:?body=<text>` without a number
  /// (RFC 5724 style; Google Messages and most Android SMS apps).
  android,

  /// `sms:<number>&body=<text>`, or `sms:&body=<text>` without a number
  /// (what iOS Messages has accepted since iOS 8). Unverified on a device
  /// here; see docs/SAKO_TEST_MATRIX.md.
  ios,
}

/// Thrown for a recipient that is not a plausible phone number.
class SmsRecipientException implements Exception {
  const SmsRecipientException(this.message);

  final String message;

  @override
  String toString() => 'SmsRecipientException: $message';
}

/// Builds `sms:` URIs. Pure; no platform calls.
abstract final class SmsUri {
  /// Separators people type inside numbers; removed before checking.
  static final RegExp _separators = RegExp(r'[\s\-(). ]');

  /// An optional leading `+`, then 3 to 15 digits (E.164 allows 15).
  static final RegExp _number = RegExp(r'^\+?[0-9]{3,15}$');

  /// The recipient as it goes into the URI, or null for none. Strips spaces,
  /// dashes, dots and brackets; anything else that is not a digit (or a
  /// leading `+`) is rejected. Does not rewrite local numbers (`080…`) to
  /// E.164; the send screen does that in week 5.
  ///
  /// Throws [SmsRecipientException] for anything else (letters, `;`, `,`,
  /// `?`, `&`, a second `+`), so a crafted "number" cannot inject URI
  /// parameters.
  static String? normalizeRecipient(String? recipient) {
    if (recipient == null) return null;
    final cleaned = recipient.trim().replaceAll(_separators, '');
    if (cleaned.isEmpty) return null;
    if (!_number.hasMatch(cleaned)) {
      throw const SmsRecipientException('Not a phone number');
    }
    return cleaned;
  }

  /// The `sms:` URI string for [body], addressed to [recipient] if given.
  ///
  /// The body is percent-encoded byte by byte (UTF-8): only the RFC 3986
  /// unreserved characters `A-Z a-z 0-9 - . _ ~` stay as they are, which
  /// covers every character of a Sako frame. Everything else is encoded,
  /// including space (`%20`, never `+`), line breaks (`%0A`, `%0D`), `+`,
  /// `&`, `#`, `?`, `=` and `%`, so no SMS app can mistake part of the text
  /// for another parameter or a fragment.
  static String build({
    String? recipient,
    required String body,
    required SmsUriFlavor flavor,
  }) {
    final number = normalizeRecipient(recipient) ?? '';
    final sep = switch (flavor) {
      SmsUriFlavor.android => '?',
      SmsUriFlavor.ios => '&',
    };
    return 'sms:$number${sep}body=${encodeBody(body)}';
  }

  /// [build] as a [Uri] for `url_launcher`. `Uri.parse` keeps the string
  /// exactly as built (checked by tests).
  static Uri buildUri({
    String? recipient,
    required String body,
    required SmsUriFlavor flavor,
  }) => Uri.parse(build(recipient: recipient, body: body, flavor: flavor));

  /// Strict RFC 3986 percent-encoding of [text] as UTF-8.
  static String encodeBody(String text) {
    final out = StringBuffer();
    for (final b in utf8.encode(text)) {
      if (_isUnreserved(b)) {
        out.writeCharCode(b);
      } else {
        out
          ..write('%')
          ..write(b.toRadixString(16).toUpperCase().padLeft(2, '0'));
      }
    }
    return out.toString();
  }

  static bool _isUnreserved(int b) =>
      (b >= 0x30 && b <= 0x39) || // 0-9
      (b >= 0x41 && b <= 0x5A) || // A-Z
      (b >= 0x61 && b <= 0x7A) || // a-z
      b == 0x2D || // -
      b == 0x2E || // .
      b == 0x5F || // _
      b == 0x7E; // ~
}
