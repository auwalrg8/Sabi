import 'cashu_token.dart';

/// What the offline NUT-12 (DLEQ) check can say about a token.
///
/// The check proves only that the mint signed these proofs. It does not
/// prove they are unspent: only the mint can say that when the token is
/// claimed (see [SakoSpendState] for the spent-state side).
enum SakoDleqState {
  /// Every proof carries a DLEQ proof and each verified against the mint's
  /// cached keys. The mint signed these proofs.
  valid,

  /// At least one DLEQ proof does NOT verify against the mint's keys. The
  /// token is forged, damaged or from another keyset. Do not claim.
  invalid,

  /// The token carries no DLEQ proofs (the default: they are stripped to
  /// save SMS segments), or only some proofs do. Not a sign of fraud.
  noDleqInToken,

  /// The token has DLEQ proofs but the phone never cached the mint's keys
  /// for this keyset (it has not been online with this mint). Not a sign of
  /// fraud.
  mintKeysNotCached,

  /// The mint is not one this wallet knows, so there is nothing to check
  /// the proofs against and the claim itself will be refused.
  unknownMint,
}

/// The typed result of the offline check. Holds no token data.
class SakoDleqResult {
  /// Creates a result.
  const SakoDleqResult(
    this.state, {
    this.proofCount = 0,
    this.verifiedCount = 0,
  });

  /// Which of the five outcomes this is.
  final SakoDleqState state;

  /// Proofs in the token.
  final int proofCount;

  /// Proofs that verified before the check stopped.
  final int verifiedCount;

  /// True only for [SakoDleqState.valid].
  bool get isValid => state == SakoDleqState.valid;

  /// True for [SakoDleqState.invalid]: refuse to claim.
  bool get blocksClaim => state == SakoDleqState.invalid;

  /// True when the check could not run (nothing was proven either way).
  bool get isInconclusive => !isValid && !blocksClaim;

  /// What this result means, in plain words, never claiming more than it
  /// proves.
  String get meaning => switch (state) {
    SakoDleqState.valid =>
      'The mint signed these proofs (checked offline). This does not prove '
          'they are unspent; only the mint can say that when you claim.',
    SakoDleqState.invalid =>
      'These proofs do not match the mint\'s keys. Do not claim; ask the '
          'sender to send it again.',
    SakoDleqState.noDleqInToken =>
      'This text carries no signature proof, so it cannot be checked '
          'offline. It is only worth something once the mint accepts it.',
    SakoDleqState.mintKeysNotCached =>
      'Sabi has not saved this mint\'s keys yet, so the offline check could '
          'not run. Go online once with this mint to enable it.',
    SakoDleqState.unknownMint =>
      'This mint is not in your list, so Sabi cannot check this ecash.',
  };

  @override
  String toString() =>
      'SakoDleqResult(${state.name}, $verifiedCount/$proofCount)';
}

/// Keys of one keyset: amount to compressed public key (hex), or null when
/// they are not cached.
typedef SakoKeysLookup = Map<int, String>? Function(String keysetId);

/// Verifies one proof's DLEQ against the mint key for its amount (hex).
typedef SakoProofVerifier = bool Function(CashuProofView proof, String keyHex);

/// Pure classification of a token's DLEQ proofs. The crypto is passed in
/// ([verify]) so this package stays free of dependencies; the Sabi app
/// supplies a secp256k1 implementation.
///
/// Order of decisions: no proofs or an unknown mint first, then any proof
/// that is checkable and fails ([SakoDleqState.invalid] wins over
/// "inconclusive"), then missing DLEQ, then missing keys, else valid.
SakoDleqResult classifySakoDleq(
  CashuTokenView view, {
  required bool mintKnown,
  required SakoKeysLookup keysFor,
  required SakoProofVerifier verify,
}) {
  final proofs = view.proofs;
  if (proofs.isEmpty) return const SakoDleqResult(SakoDleqState.noDleqInToken);
  final total = proofs.length;
  if (!mintKnown) {
    return SakoDleqResult(SakoDleqState.unknownMint, proofCount: total);
  }
  var verified = 0;
  var missingDleq = false;
  var missingKeys = false;
  for (final p in proofs) {
    if (p.dleq == null) {
      missingDleq = true;
      continue;
    }
    final key = keysFor(p.keysetId)?[p.amount];
    if (key == null) {
      missingKeys = true;
      continue;
    }
    if (!verify(p, key)) {
      return SakoDleqResult(
        SakoDleqState.invalid,
        proofCount: total,
        verifiedCount: verified,
      );
    }
    verified++;
  }
  if (missingDleq) {
    return SakoDleqResult(
      SakoDleqState.noDleqInToken,
      proofCount: total,
      verifiedCount: verified,
    );
  }
  if (missingKeys) {
    return SakoDleqResult(
      SakoDleqState.mintKeysNotCached,
      proofCount: total,
      verifiedCount: verified,
    );
  }
  return SakoDleqResult(
    SakoDleqState.valid,
    proofCount: total,
    verifiedCount: verified,
  );
}
