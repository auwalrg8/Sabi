/// Phone / WhatsApp number helpers for the marketplace.
///
/// Numbers are semi-public contact data: never log them (not even
/// redacted by the logger, which does not know about phone numbers).
class PhoneNumber {
  PhoneNumber._();

  static const String nigeriaCode = '234';

  /// Nigerian national significant number length (after dropping the
  /// trunk `0`), e.g. `803 123 4567`.
  static const int nigeriaNationalLength = 10;

  static final RegExp _separators = RegExp(r'[\s\-.()]');
  static final RegExp _digits = RegExp(r'^[0-9]+$');

  /// Normalises [raw] to E.164 (`+<country><number>`), or returns null when
  /// it is not a usable number.
  ///
  /// Nigerian numbers are accepted in the usual local forms: `0803 123 4567`,
  /// `803 123 4567`, `2348031234567`, `+234 803 123 4567`,
  /// `+234 (0) 803-123-4567`, `00234…`. Spaces, dashes, dots and brackets
  /// are ignored. Other countries must be written in international form
  /// (`+<country code>…` or `00…`), 8-15 digits in total, not starting with 0
  /// (E.164). Without a `+`/`00` prefix, only Nigerian numbers are accepted.
  static String? normalise(String? raw) {
    if (raw == null) return null;
    var s = raw.trim().replaceAll(_separators, '');
    if (s.isEmpty || s.length > 24) return null;

    var international = false;
    if (s.startsWith('+')) {
      international = true;
      s = s.substring(1);
    } else if (s.startsWith('00')) {
      international = true;
      s = s.substring(2);
    }
    if (s.isEmpty || !_digits.hasMatch(s)) return null;

    if (international) {
      if (s.startsWith(nigeriaCode)) return _nigeria(s.substring(3));
      if (s.startsWith('0')) return null; // country codes never start with 0
      if (s.length < 8 || s.length > 15) return null;
      return '+$s';
    }

    // No international prefix: Nigerian formats only.
    if (s.length == 13 || s.length == 14) {
      if (s.startsWith(nigeriaCode)) return _nigeria(s.substring(3));
      return null;
    }
    return _nigeria(s);
  }

  /// [national] = digits after `234` (or the local form); drops one trunk
  /// `0` and requires exactly 10 digits.
  static String? _nigeria(String national) {
    var n = national;
    if (n.length == nigeriaNationalLength + 1 && n.startsWith('0')) {
      n = n.substring(1);
    }
    if (n.length != nigeriaNationalLength || n.startsWith('0')) return null;
    return '+$nigeriaCode$n';
  }

  /// True if [raw] can be normalised.
  static bool isValid(String? raw) => normalise(raw) != null;

  /// Readable form: `+234 803 123 4567` for Nigerian numbers, otherwise the
  /// E.164 string unchanged. Returns [raw] as-is when it is not valid.
  static String display(String raw) {
    final e164 = normalise(raw);
    if (e164 == null) return raw;
    if (e164.startsWith('+$nigeriaCode') && e164.length == 14) {
      final n = e164.substring(4);
      return '+$nigeriaCode ${n.substring(0, 3)} ${n.substring(3, 6)} '
          '${n.substring(6)}';
    }
    return e164;
  }

  /// `https://wa.me/<digits>` with an optional prefilled [message]
  /// (`?text=` encoded with [Uri.encodeComponent]). Null for invalid numbers.
  static Uri? whatsAppUri(String raw, {String? message}) {
    final e164 = normalise(raw);
    if (e164 == null) return null;
    final digits = e164.substring(1);
    final text = message?.trim() ?? '';
    return Uri.parse(
      text.isEmpty
          ? 'https://wa.me/$digits'
          : 'https://wa.me/$digits?text=${Uri.encodeComponent(text)}',
    );
  }

  /// `tel:+<digits>` for the dialer. Null for invalid numbers.
  static Uri? telUri(String raw) {
    final e164 = normalise(raw);
    return e164 == null ? null : Uri.parse('tel:$e164');
  }

  /// Prefix of a chat message that shares a number privately over NIP-17.
  static const String sharePrefix = 'My phone / WhatsApp:';

  /// Text of the chat message that shares [e164].
  static String shareMessage(String e164) => '$sharePrefix $e164';

  static final RegExp _shared = RegExp(
    r'My phone / WhatsApp:\s*(\+[0-9][0-9 \-]{6,20}[0-9])',
    caseSensitive: false,
  );

  /// The number in a chat message produced by [shareMessage] (also when the
  /// sender added other text around it), or null.
  static String? parseShared(String content) {
    final m = _shared.firstMatch(content);
    return m == null ? null : normalise(m.group(1));
  }

  // ---------------------------------------------------------------------
  // Numbers typed in free text (chat messages)
  // ---------------------------------------------------------------------

  /// Candidate phone numbers in free text, most specific first:
  /// 1. Nigerian international: `+234 803 123 4567`, `2348031234567`,
  ///    `00234…`, `+234 (0) 803…`, `+234 0803…`;
  /// 2. Nigerian local mobile: `0803 123 4567`, `08031234567`,
  ///    `0803-123-4567` (070/080/081/090/091 prefixes);
  /// 3. any other `+<country code>` number (validated by [normalise]).
  /// Not preceded by a letter, digit, `+`, `-`, `#`, `/` or a decimal/
  /// thousands separator, and not followed by a letter, digit, `,` or `/`
  /// (a trailing `.` / `-` is fine unless a digit follows).
  static final RegExp _inText = RegExp(
    r'(?<![\w+\-#/]|\d[.,])'
    r'('
    // (One optional separator - space, dash or dot - before each digit.)
    r'(?:\+|00)?234[ \-.]?(?:\(0\)[ \-.]?|0)?[789][01]\d(?:[ \-.]?\d){7}'
    r'|'
    r'0[789][01]\d(?:[ \-.]?\d){7}'
    r'|'
    r'\+[1-9]\d{0,2}(?:[ \-.]?\(?\d{1,4}\)?){2,6}'
    r')'
    r'(?![\w,/]|[.\-]\d)',
  );

  static final RegExp _amountAfter = RegExp(
    r'^\s*(?:sats?|satoshis?|btc|ngn|naira|usd|k)\b',
    caseSensitive: false,
  );
  static final RegExp _currencyBefore = RegExp(
    r'(?:[₦$€£]|\bngn|\bn|\busd)\s*$',
    caseSensitive: false,
  );

  /// Phone numbers typed anywhere in [text] (chat messages), in order.
  /// Each match has its position in [text] and the E.164 number.
  ///
  /// Conservative to avoid false positives: amounts (with separators, a
  /// currency sign before or `sats`/`naira`/... after), order numbers and
  /// other long digit runs (> 15 digits, or digits glued to letters) are not
  /// matched. Bare local numbers must look like Nigerian mobile numbers;
  /// other countries need a `+`.
  static List<PhoneMatch> findAll(String text) {
    final out = <PhoneMatch>[];
    for (final m in _inText.allMatches(text)) {
      final raw = m.group(1)!;
      final digits = raw.replaceAll(RegExp(r'\D'), '');
      if (digits.length < 8 || digits.length > 15) continue;
      if (_amountAfter.hasMatch(text.substring(m.end))) continue;
      if (_currencyBefore.hasMatch(text.substring(0, m.start))) continue;
      final e164 = normalise(raw);
      if (e164 == null) continue;
      out.add(PhoneMatch(start: m.start, end: m.end, e164: e164));
    }
    return out;
  }
}

/// A phone number found in text by [PhoneNumber.findAll].
class PhoneMatch {
  final int start;
  final int end;
  final String e164;
  const PhoneMatch({required this.start, required this.end, required this.e164});

  @override
  String toString() => 'PhoneMatch($start-$end)';
}
