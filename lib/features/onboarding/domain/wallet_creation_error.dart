import 'package:sabi_wallet/core/services/logger_service.dart';

/// Thrown before the Breez SDK is touched when the key baked into the build
/// is unusable. The message is safe to show: it never contains the key.
class WalletKeyException implements Exception {
  WalletKeyException(this.reason);
  final String reason;

  @override
  String toString() => 'WalletKeyException: $reason';
}

/// What "Get started" shows when wallet creation throws.
class WalletCreationFailure {
  const WalletCreationFailure({
    required this.userMessage,
    required this.detail,
  });

  /// Plain text for the snackbar in release builds.
  final String userMessage;

  /// The real reason, redacted and capped. Shown only in debug builds.
  final String detail;

  static const _network =
      "We couldn't create your wallet. Check your internet "
      'connection and try again.';
  static const _key =
      'This build has no valid wallet key, so it cannot create a wallet. '
      'Please install the latest version.';
  static const _bridge =
      'The wallet engine did not start on this phone. Please reinstall the '
      'app or contact support.';

  static WalletCreationFailure from(Object error) {
    final raw = '${error.runtimeType}: $error';
    final capped = raw.length > 400 ? raw.substring(0, 400) : raw;
    final detail = LoggerService.redact(capped);
    final text = error.toString();
    if (error is WalletKeyException ||
        text.contains('No Breez API key available')) {
      return WalletCreationFailure(userMessage: _key, detail: detail);
    }
    if (text.contains('Rust bridge not initialized')) {
      return WalletCreationFailure(userMessage: _bridge, detail: detail);
    }
    return WalletCreationFailure(userMessage: _network, detail: detail);
  }
}
