import 'package:flutter/foundation.dart';

/// Severity levels understood by [LoggerService].
enum LogLevel { debug, info, warn, error, critical }

/// The app's single logger. Do not call `print`/`debugPrint` directly.
///
/// * Debug and profile builds output every level.
/// * Release builds (`kReleaseMode`) output only warn, error and critical.
///   Error objects show only as their runtime type, stack traces are dropped,
///   and messages are capped in length.
/// * Every message goes through [redact] in every build mode, so seed phrases,
///   keys, nsecs, invoices and email/Lightning addresses never reach the
///   console in full.
class LoggerService {
  LoggerService._();

  static const String _tag = '[Sabi]';

  /// Longest message (after redaction) a release build will output.
  static const int _releaseMaxLength = 300;

  /// Log debug messages (debug/profile builds only).
  static void debug(String message, {String? tag}) =>
      _log(LogLevel.debug, message, tag: tag);

  /// Log informational messages (debug/profile builds only).
  static void info(String message, {String? tag}) =>
      _log(LogLevel.info, message, tag: tag);

  /// Log warnings (recoverable problems).
  static void warn(
    String message, {
    String? tag,
    Object? error,
    StackTrace? stackTrace,
  }) => _log(
    LogLevel.warn,
    message,
    tag: tag,
    error: error,
    stackTrace: stackTrace,
  );

  /// Log errors, with an optional error object and stack trace.
  static void error(
    String message, {
    String? tag,
    Object? error,
    StackTrace? stackTrace,
  }) => _log(
    LogLevel.error,
    message,
    tag: tag,
    error: error,
    stackTrace: stackTrace,
  );

  /// Log critical failures (e.g. the wallet SDK failing to load).
  static void critical(
    String message, {
    String? tag,
    Object? error,
    StackTrace? stackTrace,
  }) => _log(
    LogLevel.critical,
    message,
    tag: tag,
    error: error,
    stackTrace: stackTrace,
  );

  /// Shortens an identifier (pubkey, token, invoice, address, phone number…)
  /// to at most its first [keep] characters, for logging only.
  static String mask(Object? value, {int keep = 6}) {
    if (value == null) return 'null';
    final s = value.toString();
    if (s.isEmpty) return '""';
    if (s.length <= keep) return '${'*' * s.length} (${s.length})';
    return '${s.substring(0, keep)}… (${s.length})';
  }

  /// Whether [level] is printed in the current build mode.
  @visibleForTesting
  static bool isEnabled(LogLevel level, {bool releaseMode = kReleaseMode}) =>
      !releaseMode || level.index >= LogLevel.warn.index;

  // ---------------------------------------------------------------------------
  // Redaction
  // ---------------------------------------------------------------------------

  /// 12+ consecutive lowercase words of 3-8 letters (BIP-39 mnemonics).
  static final RegExp _seedPhrase = RegExp(
    r'\b[a-z]{3,8}(?:[ \t,]+[a-z]{3,8}){11,}\b',
  );

  /// Nostr secret keys (always fully masked).
  static final RegExp _nsec = RegExp(
    r'\b(?:nsec|ncryptsec)1[02-9ac-hj-np-z]+',
    caseSensitive: false,
  );

  /// Other Nostr bech32 identifiers (npub, nprofile, …).
  static final RegExp _nostrBech32 = RegExp(
    r'\b(npub|nprofile|nevent|naddr|nrelay)1[02-9ac-hj-np-z]{6,}',
    caseSensitive: false,
  );

  /// BOLT11 invoices and LNURLs.
  static final RegExp _lightning = RegExp(
    r'\b(?:lightning:)?(?:ln(?:bc|tb|bcrt|tbs|sb)|lnurl)[0-9a-z]{20,}',
    caseSensitive: false,
  );

  /// Long hex strings: private keys, preimages, pubkeys, hashes.
  static final RegExp _longHex = RegExp(r'\b[0-9a-fA-F]{64,}\b');

  /// Email and Lightning addresses (user@domain).
  static final RegExp _email = RegExp(
    r'\b([A-Za-z0-9._%+-])[A-Za-z0-9._%+-]*@([A-Za-z0-9.-]+\.[A-Za-z]{2,})\b',
  );

  /// Masks secrets and identifiers that look like seed phrases, keys,
  /// invoices or addresses. Applied to every logged message.
  static String redact(String input) {
    var out = input;
    out = out.replaceAll(_nsec, '[nsec redacted]');
    out = out.replaceAllMapped(
      _nostrBech32,
      (m) => '${m.group(1)!.toLowerCase()}1…[redacted]',
    );
    out = out.replaceAllMapped(_lightning, (m) {
      final v = m.group(0)!;
      return '${v.substring(0, v.length < 10 ? v.length : 10)}…[invoice redacted]';
    });
    out = out.replaceAll(_longHex, '[hex redacted]');
    out = out.replaceAllMapped(_email, (m) => '${m.group(1)}***@${m.group(2)}');
    out = out.replaceAll(_seedPhrase, '[seed phrase redacted]');
    return out;
  }

  // ---------------------------------------------------------------------------
  // Output
  // ---------------------------------------------------------------------------

  static void _log(
    LogLevel level,
    String message, {
    String? tag,
    Object? error,
    StackTrace? stackTrace,
  }) {
    if (!isEnabled(level)) return;
    final prefix = '${tag ?? _tag} [${level.name.toUpperCase()}]';
    final text = redact(message);

    if (kReleaseMode) {
      var line =
          text.length > _releaseMaxLength
              ? '${text.substring(0, _releaseMaxLength)}…'
              : text;
      if (error != null) line = '$line (${error.runtimeType})';
      debugPrint('$prefix $line');
      return;
    }

    debugPrint('$prefix $text');
    if (error != null) {
      debugPrint('$prefix Error details: ${redact(error.toString())}');
    }
    if (stackTrace != null) {
      debugPrint('$prefix Stack trace:\n$stackTrace');
    }
  }
}
