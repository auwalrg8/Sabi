import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';
// Prefixed: Cashu (sabi_cashu_ffi) and Breez each generate their own
// `RustLib` with flutter_rust_bridge.
import 'package:shorguard/shorguard.dart' as shorguard;

/// Why Shorguard did not produce a report.
enum ShorguardFailure {
  /// The request contained a private key. Shorguard refuses those.
  privateKeyRefused,

  /// Shorguard could not decode the input (bad address, descriptor, hex…).
  invalidInput,

  /// The native library failed to load or crashed.
  unavailable,
}

/// A Shorguard error with a message that is safe to show and log. It never
/// carries the raw error text, which may quote part of the input.
class ShorguardException implements Exception {
  const ShorguardException(this.failure);

  final ShorguardFailure failure;

  String get message => switch (failure) {
    ShorguardFailure.privateKeyRefused =>
      'Private keys are never accepted. Use an address, xpub or public '
          'descriptor instead.',
    ShorguardFailure.invalidInput =>
      'Shorguard couldn\'t read that. Check the address, xpub, descriptor or '
          'transaction and try again.',
    ShorguardFailure.unavailable =>
      'The exposure check isn\'t available on this device right now.',
  };

  @override
  String toString() => 'ShorguardException(${failure.name})';
}

/// Offline public-key exposure classification. Implementations make no
/// network requests and must only ever be given public data.
abstract class ShorguardService {
  /// Classifies a `ReportRequest` JSON string and returns the report JSON.
  ///
  /// Throws [ShorguardException].
  Future<String> classifyJson(String requestJson);

  /// Version of the Shorguard core.
  Future<String> coreVersion();
}

/// Maps a raw Shorguard error to a [ShorguardFailure] without keeping its
/// text.
ShorguardFailure classifyShorguardError(Object error) {
  final text = error.toString().toLowerCase();
  if (text.contains('private key')) return ShorguardFailure.privateKeyRefused;
  if (text.contains('invalid input') ||
      text.contains('request:') ||
      text.contains('not for network') ||
      text.contains('could not be parsed')) {
    return ShorguardFailure.invalidInput;
  }
  return ShorguardFailure.unavailable;
}

/// The real implementation, backed by the shorguard Rust core.
class NativeShorguardService implements ShorguardService {
  NativeShorguardService();

  static Future<void>? _init;

  /// Loads the native library once, on first use. A failed load is retried
  /// on the next call.
  static Future<void> _ensureInit() {
    return _init ??= shorguard.RustLib.init().catchError((Object e) {
      _init = null;
      throw e;
    });
  }

  @override
  Future<String> classifyJson(String requestJson) async {
    try {
      await _ensureInit();
      return await shorguard.classifyJson(requestJson: requestJson);
    } catch (e) {
      final failure = classifyShorguardError(e);
      // Only the category and type: the message may quote the input.
      LoggerService.warn(
        'Shorguard check failed: ${failure.name} (${e.runtimeType})',
      );
      throw ShorguardException(failure);
    }
  }

  @override
  Future<String> coreVersion() async {
    try {
      await _ensureInit();
      return await shorguard.coreVersion();
    } catch (e) {
      LoggerService.warn('Shorguard unavailable (${e.runtimeType})');
      throw const ShorguardException(ShorguardFailure.unavailable);
    }
  }
}

/// The Shorguard implementation in use. Override in tests.
final shorguardServiceProvider = Provider<ShorguardService>(
  (ref) => NativeShorguardService(),
);
