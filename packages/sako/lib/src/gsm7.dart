/// GSM 7-bit default alphabet helpers (3GPP TS 23.038).
library;

import 'errors.dart';

/// Which SMS character set a text needs.
enum SmsEncoding {
  /// GSM 7-bit default alphabet (plus extension table): 160 septets in one
  /// SMS, 153 per part of a concatenated SMS.
  gsm7,

  /// UCS-2/UTF-16, used as soon as one character is outside GSM-7: 70 code
  /// units in one SMS, 67 per part.
  ucs2,
}

/// How a text is sent as SMS: encoding, size and segment count.
final class SmsInfo {
  /// Creates the info record.
  const SmsInfo({
    required this.encoding,
    required this.units,
    required this.segments,
  });

  /// Encoding the phone will use.
  final SmsEncoding encoding;

  /// Size in septets (GSM-7) or UTF-16 code units (UCS-2).
  final int units;

  /// Number of SMS segments (0 for empty text).
  final int segments;

  /// Units that fit one stand-alone SMS in this encoding.
  int get singleLimit =>
      encoding == SmsEncoding.gsm7
          ? Gsm7.singleSmsSeptets
          : Gsm7.singleSmsUcs2Units;

  /// Units that fit one part of a concatenated SMS in this encoding.
  int get partLimit =>
      encoding == SmsEncoding.gsm7
          ? Gsm7.concatSmsSeptets
          : Gsm7.concatSmsUcs2Units;
}

/// GSM 7-bit alphabet checks and SMS segment counting.
///
/// Counting follows common handset behaviour: a stand-alone SMS holds 160
/// septets (70 UCS-2 units); a concatenated SMS spends 7 septets (3 UCS-2
/// units) of each part on its header, leaving 153 (67). An extension-table
/// character (2 septets) and a UTF-16 surrogate pair (2 units) are never
/// split across parts. Whether a given phone, SMS app or carrier behaves
/// exactly like this is **unverified** (field test, week 7).
abstract final class Gsm7 {
  /// Septets in one stand-alone GSM-7 SMS.
  static const int singleSmsSeptets = 160;

  /// Septets per part of a concatenated GSM-7 SMS.
  static const int concatSmsSeptets = 153;

  /// UTF-16 units in one stand-alone UCS-2 SMS.
  static const int singleSmsUcs2Units = 70;

  /// UTF-16 units per part of a concatenated UCS-2 SMS.
  static const int concatSmsUcs2Units = 67;

  /// The 128 characters of the basic table, in code order. Position 0x1B
  /// (escape to the extension table) is not a character and is a space
  /// placeholder here; it is excluded from [_basic].
  static const String basicTable =
      '@£\$¥èéùìòÇ\nØø\rÅåΔ_ΦΓΛΩΠΨΣΘΞ\u001BÆæßÉ'
      ' !"#¤%&\'()*+,-./0123456789:;<=>?'
      '¡ABCDEFGHIJKLMNOPQRSTUVWXYZÄÖÑÜ§'
      '¿abcdefghijklmnopqrstuvwxyzäöñüà';

  /// Characters of the extension table (each costs 2 septets: escape plus
  /// code): form feed, `^ { } \ [ ~ ] |` and the euro sign.
  static const String extensionTable = '\f^{}\\[~]|€';

  static final Set<int> _basic = {
    for (final r in basicTable.runes)
      if (r != 0x1B) r,
  };
  static final Set<int> _extension = extensionTable.runes.toSet();

  /// Septets needed for code point [rune]: 1 (basic), 2 (extension) or 0 if
  /// it is not in GSM-7.
  static int septetsFor(int rune) {
    if (_basic.contains(rune)) return 1;
    if (_extension.contains(rune)) return 2;
    return 0;
  }

  /// True if every character of [text] is in the GSM-7 basic or extension
  /// table, so the text is sent as GSM-7 and not UCS-2.
  static bool isSafe(String text) => firstUnsafeOffset(text) == null;

  /// True if every character of [text] is in the basic table (one septet
  /// each, so septet count == character count).
  static bool isBasic(String text) => text.runes.every(_basic.contains);

  /// True if [text] forces the UCS-2 fallback (70/67 per segment).
  static bool needsUcs2(String text) => !isSafe(text);

  /// UTF-16 offset of the first character outside GSM-7, or null.
  static int? firstUnsafeOffset(String text) {
    var offset = 0;
    for (final r in text.runes) {
      if (septetsFor(r) == 0) return offset;
      offset += r > 0xFFFF ? 2 : 1;
    }
    return null;
  }

  /// Throws [SakoNotGsmSafe] if [text] is not GSM-7.
  static void ensureSafe(String text) {
    final at = firstUnsafeOffset(text);
    if (at != null) throw SakoNotGsmSafe(at);
  }

  /// Septet count of [text] in GSM-7, or null if it is not GSM-7.
  static int? septetCount(String text) {
    var n = 0;
    for (final r in text.runes) {
      final s = septetsFor(r);
      if (s == 0) return null;
      n += s;
    }
    return n;
  }

  /// Encoding, size and number of SMS segments needed to send [text].
  static SmsInfo analyze(String text) {
    if (text.isEmpty) {
      return const SmsInfo(encoding: SmsEncoding.gsm7, units: 0, segments: 0);
    }
    final gsm = isSafe(text);
    final costs = <int>[
      for (final r in text.runes)
        if (gsm) septetsFor(r) else (r > 0xFFFF ? 2 : 1),
    ];
    final total = costs.fold<int>(0, (a, b) => a + b);
    final single = gsm ? singleSmsSeptets : singleSmsUcs2Units;
    final part = gsm ? concatSmsSeptets : concatSmsUcs2Units;
    var segments = 1;
    if (total > single) {
      var used = 0;
      for (final c in costs) {
        if (used + c > part) {
          segments++;
          used = 0;
        }
        used += c;
      }
    }
    return SmsInfo(
      encoding: gsm ? SmsEncoding.gsm7 : SmsEncoding.ucs2,
      units: total,
      segments: segments,
    );
  }

  /// Number of SMS segments needed to send [text] (0 for empty text).
  static int segments(String text) => analyze(text).segments;
}
