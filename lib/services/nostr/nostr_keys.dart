import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:pointycastle/export.dart';

/// The app's single place for Nostr key math (secp256k1, BIP-340).
///
/// Why not nostr_dart / bip340: `bip340.getPublicKey` returns
/// `x.toRadixString(16)` without left-padding, so for about 1 in 16 keys
/// (x < 2^252) the pubkey is 63 hex chars (or shorter). Its `sign` / `verify`
/// also hash unpadded big-endian integers (`P.x`, `t`, `R.x`, `s`), so
/// signatures made by, or checked against, such keys are wrong. Everything
/// here works on fixed 32-byte values and is tested against the official
/// BIP-340 vectors (`test/fixtures/bip340-test-vectors.csv`).
///
/// Never log the private key or anything derived from it except the pubkey.
class NostrKeys {
  NostrKeys._();

  static final RegExp _hex = RegExp(r'^[0-9a-fA-F]+$');
  static final Random _secure = Random.secure();

  /// Lowercase 64-char private key hex. Accepts shorter hex (left-padded
  /// with zeros, as produced by integer-to-hex conversions). Throws
  /// [ArgumentError] when it is not a valid secp256k1 secret (0 < d < n).
  static String normalizePrivateKey(String hex) {
    final h = hex.trim();
    if (h.isEmpty || h.length > 64 || !_hex.hasMatch(h)) {
      throw ArgumentError('Invalid private key');
    }
    final d = BigInt.parse(h, radix: 16);
    if (d == BigInt.zero || d >= Bip340.n) {
      throw ArgumentError('Invalid private key');
    }
    return h.toLowerCase().padLeft(64, '0');
  }

  static bool isValidPrivateKey(String? hex) {
    if (hex == null) return false;
    try {
      normalizePrivateKey(hex);
      return true;
    } on ArgumentError {
      return false;
    }
  }

  /// x-only public key (BIP-340): the 32-byte big-endian x coordinate of
  /// d·G as 64 lowercase hex chars (always left-padded).
  /// Throws [ArgumentError] for an invalid private key.
  static String publicKey(String privateKeyHex) {
    final d = BigInt.parse(normalizePrivateKey(privateKeyHex), radix: 16);
    final p = (Bip340.curve.G * d)!;
    return toHex(Bip340.bigTo32(p.x!.toBigInteger()!));
  }

  /// True for a 64-char hex x coordinate that is on the curve.
  static bool isValidPublicKey(String? hex) {
    if (hex == null || hex.length != 64 || !_hex.hasMatch(hex)) return false;
    return Bip340.liftX(BigInt.parse(hex, radix: 16)) != null;
  }

  /// A fresh random private key (64 hex chars, 0 < d < n).
  static String generatePrivateKey([Random? random]) {
    final r = random ?? _secure;
    while (true) {
      final bytes = Uint8List(32);
      for (var i = 0; i < 32; i++) {
        bytes[i] = r.nextInt(256);
      }
      final d = Bip340.bigFrom(bytes);
      if (d > BigInt.zero && d < Bip340.n) return toHex(bytes);
    }
  }

  /// Schnorr signature (128 hex) of a 32-byte message id (64 hex) with
  /// fresh random aux data. Verified before it is returned; throws
  /// [StateError] if that ever fails and [ArgumentError] for a bad key.
  static String signId(String privateKeyHex, String idHex, {Random? random}) {
    final aux = Uint8List(32);
    final r = random ?? _secure;
    for (var i = 0; i < 32; i++) {
      aux[i] = r.nextInt(256);
    }
    final sk = fromHex(normalizePrivateKey(privateKeyHex));
    final msg = fromHex(idHex);
    if (msg.length != 32) throw ArgumentError('Invalid message id');
    return toHex(Bip340.sign(sk, msg, aux));
  }

  /// True if [sigHex] is a valid BIP-340 signature of [idHex] by [pubkeyHex].
  static bool verifyId(String pubkeyHex, String idHex, String sigHex) {
    if (pubkeyHex.length != 64 || idHex.length != 64 || sigHex.length != 128) {
      return false;
    }
    if (!_hex.hasMatch(pubkeyHex) ||
        !_hex.hasMatch(idHex) ||
        !_hex.hasMatch(sigHex)) {
      return false;
    }
    return Bip340.verify(fromHex(pubkeyHex), fromHex(idHex), fromHex(sigHex));
  }

  /// NIP-01 event id: sha256 of `[0, pubkey, created_at, kind, tags,
  /// content]` serialized as JSON.
  static String eventId({
    required String pubkey,
    required int createdAt,
    required int kind,
    required List<dynamic> tags,
    required String content,
  }) =>
      crypto.sha256
          .convert(
            utf8.encode(jsonEncode([0, pubkey, createdAt, kind, tags, content])),
          )
          .toString();

  /// True if the event JSON's id matches its content and its signature is
  /// valid for its pubkey. Never throws.
  static bool verifyEvent(Map<String, dynamic> event) {
    try {
      final pubkey = event['pubkey'] as String;
      final id = event['id'] as String;
      final sig = event['sig'] as String;
      final computed = eventId(
        pubkey: pubkey,
        createdAt: event['created_at'] as int,
        kind: event['kind'] as int,
        tags: event['tags'] as List,
        content: event['content'] as String,
      );
      if (computed != id) return false;
      return verifyId(pubkey, id, sig);
    } catch (_) {
      return false;
    }
  }

  static String toHex(List<int> bytes) {
    final sb = StringBuffer();
    for (final b in bytes) {
      sb.write(b.toRadixString(16).padLeft(2, '0'));
    }
    return sb.toString();
  }

  /// Throws [FormatException] for odd length or non-hex input.
  static Uint8List fromHex(String hex) {
    if (hex.length.isOdd || (hex.isNotEmpty && !_hex.hasMatch(hex))) {
      throw const FormatException('Invalid hex');
    }
    final out = Uint8List(hex.length ~/ 2);
    for (var i = 0; i < out.length; i++) {
      out[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return out;
  }
}

/// BIP-340 Schnorr signatures over secp256k1 (pointycastle for the curve
/// arithmetic). Byte-level API, following the reference implementation in
/// https://github.com/bitcoin/bips/blob/master/bip-0340/reference.py.
class Bip340 {
  Bip340._();

  static final ECDomainParameters curve = ECCurve_secp256k1();
  static final BigInt n = curve.n;
  static final BigInt p = BigInt.parse(
    'fffffffffffffffffffffffffffffffffffffffffffffffffffffffefffffc2f',
    radix: 16,
  );

  static final Map<String, List<int>> _tagHashes = {};

  static Uint8List taggedHash(String tag, List<int> msg) {
    final t = _tagHashes[tag] ??= crypto.sha256.convert(utf8.encode(tag)).bytes;
    return Uint8List.fromList(
      crypto.sha256.convert([...t, ...t, ...msg]).bytes,
    );
  }

  static Uint8List bigTo32(BigInt v) {
    final out = Uint8List(32);
    var x = v;
    for (var i = 31; i >= 0; i--) {
      out[i] = (x & BigInt.from(0xff)).toInt();
      x = x >> 8;
    }
    return out;
  }

  static BigInt bigFrom(List<int> bytes) {
    var r = BigInt.zero;
    for (final b in bytes) {
      r = (r << 8) | BigInt.from(b);
    }
    return r;
  }

  static bool _hasEvenY(ECPoint pt) => pt.y!.toBigInteger()!.isEven;

  /// The point with x coordinate [x] and even y, or null if none exists.
  static ECPoint? liftX(BigInt x) {
    if (x >= p) return null;
    final c = (x.modPow(BigInt.from(3), p) + BigInt.from(7)) % p;
    final y = c.modPow((p + BigInt.one) >> 2, p);
    if (y.modPow(BigInt.two, p) != c) return null;
    return curve.curve.createPoint(x, y.isEven ? y : p - y);
  }

  /// Signs [msg] (any length; Nostr uses 32-byte event ids) with the 32-byte
  /// secret key [sk] and 32 bytes of [aux] randomness. Throws
  /// [ArgumentError] for an invalid key and [StateError] if the produced
  /// signature does not verify.
  static Uint8List sign(List<int> sk, List<int> msg, List<int> aux) {
    if (sk.length != 32) throw ArgumentError('Invalid secret key');
    if (aux.length != 32) throw ArgumentError('aux must be 32 bytes');
    final d0 = bigFrom(sk);
    if (d0 == BigInt.zero || d0 >= n) {
      throw ArgumentError('Invalid secret key');
    }
    final pt = (curve.G * d0)!;
    final d = _hasEvenY(pt) ? d0 : n - d0;
    final px = bigTo32(pt.x!.toBigInteger()!);
    final dBytes = bigTo32(d);
    final auxHash = taggedHash('BIP0340/aux', aux);
    final t = Uint8List(32);
    for (var i = 0; i < 32; i++) {
      t[i] = dBytes[i] ^ auxHash[i];
    }
    final k0 = bigFrom(taggedHash('BIP0340/nonce', [...t, ...px, ...msg])) % n;
    if (k0 == BigInt.zero) throw StateError('Failure: k is zero');
    final r = (curve.G * k0)!;
    final k = _hasEvenY(r) ? k0 : n - k0;
    final rx = bigTo32(r.x!.toBigInteger()!);
    final e =
        bigFrom(taggedHash('BIP0340/challenge', [...rx, ...px, ...msg])) % n;
    final sig = Uint8List(64)
      ..setRange(0, 32, rx)
      ..setRange(32, 64, bigTo32((k + e * d) % n));
    if (!verify(px, msg, sig)) {
      throw StateError('Produced signature does not verify');
    }
    return sig;
  }

  /// Verifies a 64-byte BIP-340 [sig] of [msg] by the 32-byte x-only [pk].
  static bool verify(List<int> pk, List<int> msg, List<int> sig) {
    if (pk.length != 32 || sig.length != 64) return false;
    final pt = liftX(bigFrom(pk));
    if (pt == null) return false;
    final r = bigFrom(sig.sublist(0, 32));
    final s = bigFrom(sig.sublist(32, 64));
    if (r >= p || s >= n) return false;
    final e =
        bigFrom(
          taggedHash('BIP0340/challenge', [...sig.sublist(0, 32), ...pk, ...msg]),
        ) %
        n;
    // R = s·G − e·P
    final sG = curve.G * s;
    final eP = pt * e;
    final ECPoint? rPoint;
    if (sG == null || sG.isInfinity) {
      rPoint = eP == null ? null : -eP;
    } else if (eP == null || eP.isInfinity) {
      rPoint = sG;
    } else {
      rPoint = sG + (-eP);
    }
    if (rPoint == null || rPoint.isInfinity) return false;
    if (!_hasEvenY(rPoint)) return false;
    return rPoint.x!.toBigInteger()! == r;
  }
}
