import 'package:breez_sdk_spark_flutter/breez_sdk_spark.dart';
import 'package:sabi_wallet/features/crosschain/domain/cross_chain_models.dart';
import 'package:sabi_wallet/l10n/app_localizations.dart';

/// Human-readable messages for payment errors.
///
/// The Breez SDK and our own services throw developer-facing errors such as
/// `SdkError.invalidInput(field0: ...)` or `Exception: Payment failed`. These
/// must never reach the user as-is: [friendlyPaymentError] turns any error
/// into one short sentence that says what to do next.
class PaymentErrorMessages {
  PaymentErrorMessages._();

  static const invalidDestination =
      'Enter a valid Lightning invoice or Bitcoin address.';
  static const invalidAmount =
      'That amount can\'t be sent. Check the amount and try again.';

  /// The SDK names the smallest amount it accepts (for a Bitcoin address,
  /// the dust limit, e.g. "below the minimum of 330 sats").
  static String belowMinimum(int sats) =>
      'That amount is too small. Send at least $sats sats to this address.';
  static const insufficientFunds =
      'Insufficient balance to complete this payment.';
  static const network =
      'Unable to connect to payment network. Please check your internet '
      'connection and try again.';
  static const busy =
      'Payment service is temporarily busy. Please wait a moment and try '
      'again.';
  static const expired =
      'This invoice has expired. Please request a new one from the recipient.';
  static const noRoute =
      'Could not find a payment route. The recipient may be offline or '
      'unreachable.';
  static const lnurl =
      'Couldn\'t reach the recipient\'s Lightning address. Check it and try '
      'again.';
  static const notReady =
      'Wallet is still loading. Please wait a moment and try again.';
  static const service =
      'Payment service encountered an error. Please try again in a few '
      'moments.';
  static const generic =
      'Payment failed. Please try again or contact support if the issue '
      'persists.';

  // USDT to and from other chains. The same texts, in English, Hausa and
  // Yoruba, are in the ARB files (crossChain* keys) for screens to show.
  static const crossChainAmountTooSmall =
      'That amount is below the minimum for this USDT route. Try a larger '
      'amount.';
  static const crossChainAmountTooLarge =
      'That amount is above the maximum for this USDT route. Try a smaller '
      'amount.';
  static const crossChainRouteUnavailable =
      "This network can't be used right now. Choose another network.";
  static const crossChainRouteTemporarilyUnavailable =
      'This network is busy right now. Try again in a few minutes or choose '
      'another network.';
  static const crossChainDisabled =
      "USDT transfers aren't available in this version of the app.";
  static const crossChainQuoteExpired =
      "The quote expired. We'll get a fresh one, please check it before you "
      'confirm.';
}

/// Why a cross-chain (USDT) request failed, as far as the user can act on it.
enum CrossChainErrorKind {
  amountTooSmall,
  amountTooLarge,

  /// The network or asset can't be used: pick another.
  routeUnavailable,

  /// The provider says the route should work again shortly.
  routeTemporarilyUnavailable,

  /// The app's SDK was started without cross-chain support.
  disabled,

  /// The quote lapsed before it was sent.
  quoteExpired,
}

/// Classifies SDK and service errors from the cross-chain flows; null for any
/// other error.
CrossChainErrorKind? crossChainErrorKind(Object? error) => switch (error) {
  SdkError_CrossChainAmountOutOfRange(:final tooSmall) =>
    tooSmall
        ? CrossChainErrorKind.amountTooSmall
        : CrossChainErrorKind.amountTooLarge,
  SdkError_CrossChainRouteUnavailable(:final temporary) =>
    temporary
        ? CrossChainErrorKind.routeTemporarilyUnavailable
        : CrossChainErrorKind.routeUnavailable,
  SdkError_CrossChainDisabled() => CrossChainErrorKind.disabled,
  CrossChainLimitException(:final result) =>
    result.status == CrossChainLimitStatus.tooLarge
        ? CrossChainErrorKind.amountTooLarge
        : CrossChainErrorKind.amountTooSmall,
  CrossChainQuoteExpiredException() => CrossChainErrorKind.quoteExpired,
  _ => null,
};

/// The English text for [kind] (see [PaymentErrorMessages]).
String crossChainErrorEnglish(CrossChainErrorKind kind) => switch (kind) {
  CrossChainErrorKind.amountTooSmall =>
    PaymentErrorMessages.crossChainAmountTooSmall,
  CrossChainErrorKind.amountTooLarge =>
    PaymentErrorMessages.crossChainAmountTooLarge,
  CrossChainErrorKind.routeUnavailable =>
    PaymentErrorMessages.crossChainRouteUnavailable,
  CrossChainErrorKind.routeTemporarilyUnavailable =>
    PaymentErrorMessages.crossChainRouteTemporarilyUnavailable,
  CrossChainErrorKind.disabled => PaymentErrorMessages.crossChainDisabled,
  CrossChainErrorKind.quoteExpired =>
    PaymentErrorMessages.crossChainQuoteExpired,
};

/// The text for [kind] in the user's language.
String crossChainErrorText(AppLocalizations l10n, CrossChainErrorKind kind) =>
    switch (kind) {
      CrossChainErrorKind.amountTooSmall => l10n.crossChainAmountTooSmall,
      CrossChainErrorKind.amountTooLarge => l10n.crossChainAmountTooLarge,
      CrossChainErrorKind.routeUnavailable => l10n.crossChainRouteUnavailable,
      CrossChainErrorKind.routeTemporarilyUnavailable =>
        l10n.crossChainRouteTemporarilyUnavailable,
      CrossChainErrorKind.disabled => l10n.crossChainDisabled,
      CrossChainErrorKind.quoteExpired => l10n.crossChainQuoteExpired,
    };

/// Maps [error] to a message that is safe to show the user.
///
/// [mayStillBeProcessing] is returned for errors whose outcome is unknown
/// (the payment may still complete), so the caller never invites a retry.
String friendlyPaymentError(
  Object? error, {
  required String mayStillBeProcessing,
}) {
  final crossChain = crossChainErrorKind(error);
  if (crossChain != null) return crossChainErrorEnglish(crossChain);
  if (error is CrossChainSendUnknownOutcomeException) {
    return mayStillBeProcessing;
  }
  if (error is CrossChainNotReadyException) {
    return PaymentErrorMessages.notReady;
  }

  final raw = error?.toString() ?? '';
  final s = raw.toLowerCase();

  final minimum = _minimumSats(s);
  if (minimum != null) return PaymentErrorMessages.belowMinimum(minimum);

  if (error is SdkError) {
    final typed = _fromSdkError(error);
    if (typed != null) return typed;
  }

  if (s.contains('may still be processing')) return mayStillBeProcessing;

  // Spark internal validation errors (signing/leaf issues).
  if (s.contains('signing jobs') ||
      s.contains('leaf id') ||
      s.contains('identical transfer')) {
    return PaymentErrorMessages.busy;
  }

  if (s.contains('connection error') ||
      s.contains('service connection') ||
      s.contains('timeout') ||
      s.contains('network')) {
    return PaymentErrorMessages.network;
  }

  if (s.contains('insufficient') ||
      s.contains('not enough') ||
      s.contains('balance')) {
    return PaymentErrorMessages.insufficientFunds;
  }

  if (s.contains('expired') || s.contains('expiry')) {
    return PaymentErrorMessages.expired;
  }

  // Unparseable / unsupported destination, including the string form of
  // SdkError.invalidInput when the error was wrapped or rethrown as text.
  if (s.contains('invalidinput') ||
      s.contains('invalid input') ||
      (s.contains('invalid') &&
          (s.contains('address') ||
              s.contains('invoice') ||
              s.contains('destination') ||
              s.contains('bolt11'))) ||
      s.contains('unsupported') ||
      s.contains('unrecognized') ||
      s.contains('could not parse') ||
      s.contains('failed to parse')) {
    return _looksLikeAmount(s)
        ? PaymentErrorMessages.invalidAmount
        : PaymentErrorMessages.invalidDestination;
  }

  if (s.contains('route') || s.contains('path')) {
    return PaymentErrorMessages.noRoute;
  }

  if (s.contains('lnurl')) return PaymentErrorMessages.lnurl;

  if (s.contains('not initialized')) return PaymentErrorMessages.notReady;

  if (s.contains('grpc') ||
      s.contains('internal') ||
      s.contains('service error')) {
    return PaymentErrorMessages.service;
  }

  return PaymentErrorMessages.generic;
}

String? _fromSdkError(SdkError e) => switch (e) {
  SdkError_InvalidInput(:final field0) =>
    _looksLikeAmount(field0.toLowerCase())
        ? PaymentErrorMessages.invalidAmount
        : PaymentErrorMessages.invalidDestination,
  SdkError_InsufficientFunds() => PaymentErrorMessages.insufficientFunds,
  SdkError_NetworkError() => PaymentErrorMessages.network,
  SdkError_LnurlError() => PaymentErrorMessages.lnurl,
  // Spark / generic errors carry free text: classify it by keywords.
  _ => null,
};

/// The amount in "minimum of 330 sats" (the SDK's wording), if any.
int? _minimumSats(String lower) {
  final match = RegExp(r'minimum of ([\d,]+) sats?').firstMatch(lower);
  return match == null
      ? null
      : int.tryParse(match.group(1)!.replaceAll(',', ''));
}

bool _looksLikeAmount(String s) =>
    s.contains('amount') ||
    s.contains('minimum') ||
    s.contains('maximum') ||
    s.contains('too small') ||
    s.contains('too large') ||
    s.contains('dust');
