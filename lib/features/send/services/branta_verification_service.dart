/// Optional payee verification for the Send flow, backed by Branta.
///
/// Branta (https://developer.branta.pro/setup/send) looks up a scanned or
/// pasted destination and says whether a registered business published it.
/// The send side needs no Branta account and no API key.
///
/// Rules from the Branta send docs that this file enforces:
/// * `unknown` (and any SDK error) shows nothing.
/// * `incomplete` never blocks the send.
/// * A `match` only holds if the payment Sabi actually signs pays the
///   matched destination: see [checkPayeeBinding].
/// * For a shared-key brand, the brand is the payee; the parent platform is
///   at most a small badge and its logo is never used for the brand.
///
/// Never log a full destination here: use [LoggerService.mask].
library;

import 'dart:async';

import 'package:branta/branta.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';

// ---------------------------------------------------------------------------
// Sabi model
// ---------------------------------------------------------------------------

/// Outcome of a payee check, mirroring Branta's `VerifyStatus`.
enum PayeeStatus { match, unknown, tampered, incomplete }

/// Branta destination type identifiers Sabi can pay
/// (https://developer.branta.pro/destination-types).
abstract final class PayeeDestinationType {
  static final bitcoinAddress = DestinationType.bitcoinAddress.jsonValue;
  static final bolt11 = DestinationType.bolt11.jsonValue;
}

/// One destination the scan bound to, in plaintext.
@immutable
class PayeeDestination {
  const PayeeDestination({required this.type, required this.value});

  /// Branta destination type identifier, e.g. `bitcoin_address`, `bolt11`.
  final String type;
  final String value;
}

/// A payee check result in Sabi's terms.
@immutable
class PayeeVerification {
  const PayeeVerification({
    required this.status,
    this.name,
    this.logoUrl,
    this.logoLightUrl,
    this.parentName,
    this.verifyUrl,
    this.matched = const [],
  });

  /// "Show nothing": not in Branta, an error, a timeout or the toggle is off.
  const PayeeVerification.unknown()
    : status = PayeeStatus.unknown,
      name = null,
      logoUrl = null,
      logoLightUrl = null,
      parentName = null,
      verifyUrl = null,
      matched = const [];

  final PayeeStatus status;

  /// The payee's name (the brand, for a shared-key platform).
  final String? name;

  /// Branta-hosted logos as the SDK names them: [logoUrl] is the default
  /// logo, [logoLightUrl] the variant for light backgrounds.
  final String? logoUrl;
  final String? logoLightUrl;

  /// Publisher of a brand payment, shown at most as a small badge.
  final String? parentName;

  /// Branta's page for this lookup ("View details").
  final String? verifyUrl;

  /// What the scan bound to. Empty unless [status] is [PayeeStatus.match].
  final List<PayeeDestination> matched;

  bool get isMatch => status == PayeeStatus.match;

  /// Logo for the current theme, falling back to the other variant. Null
  /// means show a placeholder.
  String? logoFor(Brightness brightness) {
    final preferred = brightness == Brightness.dark ? logoUrl : logoLightUrl;
    final other = brightness == Brightness.dark ? logoLightUrl : logoUrl;
    return preferred ?? other;
  }

  /// This result with its card removed and the status set to tampered,
  /// for a binding mismatch.
  PayeeVerification asTampered() => PayeeVerification(
    status: PayeeStatus.tampered,
    verifyUrl: verifyUrl,
  );
}

// ---------------------------------------------------------------------------
// Mapping from the SDK
// ---------------------------------------------------------------------------

String? _nonEmpty(String? value) {
  final trimmed = value?.trim();
  return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
}

/// Maps a Branta [VerifyResult] onto [PayeeVerification].
///
/// On a match the card comes from `payments[0]`. Its `platform` and
/// `platformLogo*` fields describe the payee (the brand, for a shared-key
/// platform); `parentPlatform` is the publisher. When `platform` is empty
/// the payment's `brand` is used instead, with its own logos. The parent's
/// logo is never used for the payee.
PayeeVerification mapVerifyResult(VerifyResult result) {
  final verifyUrl = _nonEmpty(result.verifyUrl);
  switch (result.status) {
    case VerifyStatus.unknown:
      return const PayeeVerification.unknown();
    case VerifyStatus.tampered:
      return PayeeVerification(
        status: PayeeStatus.tampered,
        verifyUrl: verifyUrl,
      );
    case VerifyStatus.incomplete:
      return PayeeVerification(
        status: PayeeStatus.incomplete,
        verifyUrl: verifyUrl,
      );
    case VerifyStatus.match:
      break;
  }

  final matched = [
    for (final d in result.matchedDestinations)
      if (d.type != null && _nonEmpty(d.value) != null)
        PayeeDestination(type: d.type!.jsonValue, value: d.value.trim()),
  ];
  // A match with nothing payable bound cannot be checked against the
  // payment, so it shows nothing.
  if (result.payments.isEmpty || matched.isEmpty) {
    return const PayeeVerification.unknown();
  }

  final payment = result.payments.first;
  String? name = _nonEmpty(payment.platform);
  String? logo;
  String? logoLight;
  if (name != null) {
    logo = _nonEmpty(payment.platformLogoUrl);
    logoLight = _nonEmpty(payment.platformLogoLightUrl);
  } else {
    final brand = payment.brand;
    name = _nonEmpty(brand?.name);
    logo = _nonEmpty(brand?.logoUrl);
    logoLight = _nonEmpty(brand?.logoLightUrl);
  }

  final parent = _nonEmpty(payment.parentPlatform?.name);
  return PayeeVerification(
    status: PayeeStatus.match,
    name: name,
    logoUrl: logo,
    logoLightUrl: logoLight,
    parentName: (parent != null && parent != name) ? parent : null,
    verifyUrl: verifyUrl,
    matched: matched,
  );
}

// ---------------------------------------------------------------------------
// Binding check
// ---------------------------------------------------------------------------

/// Whether a payment may carry the verified card.
enum PayeeBinding {
  /// No match to bind (unknown, incomplete, tampered or no check).
  notApplicable,

  /// The destination being paid is the matched destination.
  bound,

  /// The destination changed after the lookup: drop the card, check again.
  stale,

  /// The destination being paid is not what Branta matched: treat as
  /// tampered.
  mismatch,
}

bool _isBech32Like(String value) => RegExp(
  r'^(bc|tb|bcrt)1',
  caseSensitive: false,
).hasMatch(value);

/// Compares two destinations of [type] the way the Branta SDK does: bolt11
/// and bech32 addresses ignore case, base58 addresses are exact.
bool payeeDestinationsEqual(String type, String a, String b) {
  final x = a.trim();
  final y = b.trim();
  if (type == PayeeDestinationType.bolt11) {
    return x.toLowerCase() == y.toLowerCase();
  }
  if (_isBech32Like(x) && _isBech32Like(y)) {
    return x.toLowerCase() == y.toLowerCase();
  }
  return x == y;
}

/// Binds a [verification] to the payment Sabi is about to sign.
///
/// [verifiedIdentifier] is the destination the lookup was made for;
/// [paidIdentifier] and [paidType] are what the payment actually pays.
/// Call it in the code that builds and signs the payment, right before
/// handing it to the wallet.
PayeeBinding checkPayeeBinding({
  required PayeeVerification? verification,
  required String? verifiedIdentifier,
  required String paidIdentifier,
  required String paidType,
}) {
  if (verification == null || !verification.isMatch) {
    return PayeeBinding.notApplicable;
  }
  if (verifiedIdentifier == null ||
      !payeeDestinationsEqual(paidType, verifiedIdentifier, paidIdentifier)) {
    return PayeeBinding.stale;
  }
  final bound = verification.matched.any(
    (d) =>
        d.type == paidType &&
        payeeDestinationsEqual(paidType, d.value, paidIdentifier),
  );
  return bound ? PayeeBinding.bound : PayeeBinding.mismatch;
}

// ---------------------------------------------------------------------------
// Verifiers
// ---------------------------------------------------------------------------

/// Checks who a destination belongs to.
abstract class PayeeVerifier {
  /// [input] is the scanned or pasted text, unchanged, so Branta parameters
  /// (`branta_id`, `branta_secret`) in a QR survive.
  Future<PayeeVerification> verify(String input);
}

/// Calls the Branta SDK: `BrantaService(environment: ...).verify(input)`.
class BrantaPayeeVerifier implements PayeeVerifier {
  BrantaPayeeVerifier({Future<VerifyResult> Function(String input)? lookup})
    : _lookup = lookup;

  final Future<VerifyResult> Function(String input)? _lookup;
  BrantaService? _service;

  /// `--dart-define=BRANTA_ENV=production|staging`. Empty when not set.
  static const _envOverride = String.fromEnvironment('BRANTA_ENV');

  /// Branta environment for lookups. No API key: the send side does not
  /// need one.
  static BrantaEnvironment get environment =>
      environmentFor(_envOverride, debug: kDebugMode);

  /// [override] is the `BRANTA_ENV` dart-define: `production` or `staging`
  /// (any case). Anything else, or nothing, falls back to staging in debug
  /// builds and production otherwise.
  @visibleForTesting
  static BrantaEnvironment environmentFor(
    String override, {
    required bool debug,
  }) {
    switch (override.trim().toLowerCase()) {
      case 'production':
        return BrantaEnvironment.production;
      case 'staging':
        return BrantaEnvironment.staging;
      default:
        return debug
            ? BrantaEnvironment.staging
            : BrantaEnvironment.production;
    }
  }

  @override
  Future<PayeeVerification> verify(String input) async {
    final lookup = _lookup;
    final result =
        lookup != null
            ? await lookup(input)
            : await (_service ??= BrantaService(environment: environment))
                .verify(input);
    return mapVerifyResult(result);
  }
}

/// Wraps a [PayeeVerifier] with Sabi's rules: a 3 second timeout, errors and
/// timeouts become unknown, and results are cached for 5 minutes by exact
/// input.
class BrantaVerificationService implements PayeeVerifier {
  BrantaVerificationService(
    this._inner, {
    this.timeout = const Duration(seconds: 3),
    this.cacheFor = const Duration(minutes: 5),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final PayeeVerifier _inner;
  final Duration timeout;
  final Duration cacheFor;
  final DateTime Function() _clock;
  final Map<String, ({DateTime at, PayeeVerification result})> _cache = {};

  @override
  Future<PayeeVerification> verify(String input) async {
    final now = _clock();
    final cached = _cache[input];
    if (cached != null && now.difference(cached.at) < cacheFor) {
      return cached.result;
    }

    PayeeVerification result;
    try {
      result = await _inner.verify(input).timeout(timeout);
    } on TimeoutException {
      LoggerService.debug('Payee check timed out for ${LoggerService.mask(input)}');
      return const PayeeVerification.unknown();
    } catch (e) {
      LoggerService.debug(
        'Payee check failed (${e.runtimeType}) for ${LoggerService.mask(input)}',
      );
      return const PayeeVerification.unknown();
    }

    LoggerService.debug(
      'Payee check ${result.status.name} for ${LoggerService.mask(input)}',
    );
    // An incomplete answer is worth retrying, so only settled answers are
    // cached.
    if (result.status != PayeeStatus.incomplete) {
      _cache[input] = (at: now, result: result);
    }
    return result;
  }
}

/// The verifier the Send screen uses. Only called when the user has turned
/// on "Verify who you're paying".
final payeeVerifierProvider = Provider<PayeeVerifier>(
  (ref) => BrantaVerificationService(BrantaPayeeVerifier()),
);

/// Destination type Sabi pays for a parsed recipient, or null when Branta
/// cannot check it.
///
/// TODO(branta): Lightning addresses and LNURL are not supported by Branta
/// yet; add them here when they are.
String? payeeTypeFor({required bool isBitcoinAddress, required String value}) {
  if (isBitcoinAddress) return PayeeDestinationType.bitcoinAddress;
  final lower = value.toLowerCase();
  if (lower.startsWith('lnbc') ||
      lower.startsWith('lntb') ||
      lower.startsWith('lnsb')) {
    return PayeeDestinationType.bolt11;
  }
  return null;
}
