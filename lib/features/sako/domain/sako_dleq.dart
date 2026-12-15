import 'dart:convert';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';
import 'package:sako/sako.dart';

/// Public keys of one keyset: amount to compressed point (hex).
typedef SakoKeysetKeys = Map<int, String>;

/// Where a mint's keyset public keys are cached (not secret).
abstract class SakoMintKeysStore {
  Future<SakoKeysetKeys?> keysFor(String mintUrl, String keysetId);
  Future<void> saveKeys(String mintUrl, String keysetId, SakoKeysetKeys keys);
}

/// Normalises a mint URL for use as a cache key.
String sakoMintKey(String mintUrl) =>
    mintUrl.trim().toLowerCase().replaceAll(RegExp(r'/+\$'), '');

/// Finds [wanted] among cached keyset ids. V4 tokens carry a short id (the
/// first 8 bytes) for version 01 keysets, so a prefix match is accepted;
/// the match must be unique.
String? sakoMatchKeysetId(Iterable<String> cachedIds, String wanted) {
  final w = wanted.toLowerCase();
  if (w.isEmpty) return null;
  final hits = cachedIds.where((id) => id.toLowerCase().startsWith(w)).toList();
  return hits.length == 1 ? hits.first : null;
}

class InMemorySakoMintKeysStore implements SakoMintKeysStore {
  final Map<String, Map<String, SakoKeysetKeys>> _m = {};

  @override
  Future<SakoKeysetKeys?> keysFor(String mintUrl, String keysetId) async {
    final sets = _m[sakoMintKey(mintUrl)];
    if (sets == null) return null;
    final id = sakoMatchKeysetId(sets.keys, keysetId);
    return id == null ? null : sets[id];
  }

  @override
  Future<void> saveKeys(
    String mintUrl,
    String keysetId,
    SakoKeysetKeys keys,
  ) async => (_m[sakoMintKey(mintUrl)] ??= {})[keysetId] = Map.of(keys);
}

/// Offline check of the DLEQ proofs (NUT-12) in a Cashu V4 token, using
/// mint keys cached while online.
///
/// Pure Dart (pointycastle, secp256k1). Chosen over regenerating the Rust
/// bridge: no native rebuild, and it is checked against vectors produced by
/// CDK 0.18.7 (test/sako/vectors/dleq_inprocess.json).
class SakoDleqVerifier {
  SakoDleqVerifier(this._keys);

  final SakoMintKeysStore _keys;

  static final ECDomainParameters _curve = ECCurve_secp256k1();

  /// Checks every proof of [token] against the cached keys of its mint.
  ///
  /// [mintKnown] is false when the mint is not in the wallet's list
  /// ([SakoDleqState.unknownMint]). A text that is not a readable V4 token
  /// is reported as [SakoDleqState.noDleqInToken] with no proofs: there is
  /// nothing to check, and the claim itself will refuse it.
  Future<SakoDleqResult> verifyToken(
    String token, {
    bool mintKnown = true,
  }) async {
    final view = parseCashuToken(token.trim());
    if (view == null || view.proofs.isEmpty) {
      return const SakoDleqResult(SakoDleqState.noDleqInToken);
    }
    final cache = <String, SakoKeysetKeys?>{};
    if (mintKnown) {
      for (final p in view.proofs) {
        if (p.dleq == null) continue;
        cache[p.keysetId] ??= await _keys.keysFor(view.mint, p.keysetId);
      }
    }
    return verifyProofs(view, cache, mintKnown: mintKnown);
  }

  /// Synchronous core: [keysets] maps keyset id to its keys.
  SakoDleqResult verifyProofs(
    CashuTokenView view,
    Map<String, SakoKeysetKeys?> keysets, {
    bool mintKnown = true,
  }) => classifySakoDleq(
    view,
    mintKnown: mintKnown,
    keysFor: (id) => keysets[id],
    verify: verifyProof,
  );

  /// NUT-12 verification of one proof against the mint key [keyHex] for its
  /// amount. False on any malformed input.
  bool verifyProof(CashuProofView proof, String keyHex) {
    final d = proof.dleq;
    if (d == null) return false;
    try {
      final g = _curve.G;
      final a = _decode(_hexToBytes(keyHex));
      final c = _decode(proof.c);
      final y = hashToCurve(Uint8List.fromList(utf8.encode(proof.secret)));
      final e = _bigInt(d.e);
      final s = _bigInt(d.s);
      final r = _bigInt(d.r);
      // Reconstruct what the mint saw: C' = C + r*A, B' = Y + r*G.
      final cPrime = _add(c, _mul(a, r));
      final bPrime = _add(y, _mul(g, r));
      // R1 = s*G - e*A, R2 = s*B' - e*C'.
      final r1 = _add(_mul(g, s), _neg(_mul(a, e)));
      final r2 = _add(_mul(bPrime, s), _neg(_mul(cPrime, e)));
      if (r1 == null || r2 == null || cPrime == null || bPrime == null) {
        return false;
      }
      final h = _hashE([r1, r2, a, cPrime]);
      return _eq(h, d.e);
    } catch (_) {
      return false;
    }
  }

  /// The NUT-07 "Y" of a proof [secret]: hash_to_curve of the secret text,
  /// as a compressed secp256k1 point in hex.
  static String yHex(String secret) => _toHex(
    hashToCurve(Uint8List.fromList(utf8.encode(secret))).getEncoded(true),
  );

  /// NUT-00 hash_to_curve.
  static ECPoint hashToCurve(Uint8List message) {
    final domain = utf8.encode('Secp256k1_HashToCurve_Cashu_');
    final msgHash = _sha256(Uint8List.fromList([...domain, ...message]));
    for (var counter = 0; counter < 0x10000; counter++) {
      final ctr = ByteData(4)..setUint32(0, counter, Endian.little);
      final h = _sha256(
        Uint8List.fromList([...msgHash, ...ctr.buffer.asUint8List()]),
      );
      try {
        return _decode(Uint8List.fromList([0x02, ...h]));
      } catch (_) {
        continue;
      }
    }
    throw StateError('hash_to_curve found no point');
  }

  static Uint8List _hashE(List<ECPoint> points) {
    final sb = StringBuffer();
    for (final p in points) {
      sb.write(_toHex(p.getEncoded(false)));
    }
    return _sha256(Uint8List.fromList(utf8.encode(sb.toString())));
  }

  static ECPoint _decode(Uint8List bytes) {
    final p = _curve.curve.decodePoint(bytes);
    if (p == null || p.isInfinity) throw ArgumentError('bad point');
    return p;
  }

  static ECPoint? _mul(ECPoint? p, BigInt k) => p == null ? null : p * k;

  static ECPoint? _add(ECPoint? a, ECPoint? b) =>
      a == null || b == null ? null : a + b;

  static ECPoint? _neg(ECPoint? p) => p == null ? null : -p;

  static Uint8List _sha256(Uint8List data) => SHA256Digest().process(data);

  static BigInt _bigInt(Uint8List b) => BigInt.parse(_toHex(b), radix: 16);

  static bool _eq(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    var x = 0;
    for (var i = 0; i < a.length; i++) {
      x |= a[i] ^ b[i];
    }
    return x == 0;
  }

  static String _toHex(List<int> bytes) =>
      bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  static Uint8List _hexToBytes(String hex) {
    final out = Uint8List(hex.length ~/ 2);
    for (var i = 0; i < out.length; i++) {
      out[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return out;
  }
}
