import 'package:breez_sdk_spark_flutter/breez_sdk_spark.dart';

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
}

/// Maps [error] to a message that is safe to show the user.
///
/// [mayStillBeProcessing] is returned for errors whose outcome is unknown
/// (the payment may still complete), so the caller never invites a retry.
String friendlyPaymentError(
  Object? error, {
  required String mayStillBeProcessing,
}) {
  if (error is SdkError) {
    final typed = _fromSdkError(error);
    if (typed != null) return typed;
  }

  final raw = error?.toString() ?? '';
  final s = raw.toLowerCase();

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
  SdkError_CrossChainAmountOutOfRange() => PaymentErrorMessages.invalidAmount,
  // Spark / generic errors carry free text: classify it by keywords.
  _ => null,
};

bool _looksLikeAmount(String s) =>
    s.contains('amount') ||
    s.contains('minimum') ||
    s.contains('maximum') ||
    s.contains('too small') ||
    s.contains('too large') ||
    s.contains('dust');
