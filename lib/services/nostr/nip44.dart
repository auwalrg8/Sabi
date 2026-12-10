import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:pointycastle/export.dart';

/// Thrown when NIP-44 input is invalid (bad key, bad payload, MAC mismatch,
/// bad padding). Messages never include key material or plaintext.
class Nip44Exception implements Exception {
  final String message;
  const Nip44Exception(this.message);
  @override
  String toString() => 'Nip44Exception: $message';
}

/// NIP-44 version 2 encryption (secp256k1 ECDH, HKDF-SHA256, ChaCha20,
/// HMAC-SHA256), implemented on pointycastle + crypto.
///
/// Spec: https://github.com/nostr-protocol/nips/blob/master/44.md. Tested
/// against the official vectors in `test/fixtures/nip44.vectors.json`.
class Nip44 {
  Nip44._();

  static const int version = 2;
  static const int minPlaintextSize = 1;
  static const int maxPlaintextSize = 65535;

  static final ECDomainParameters _secp256k1 = ECCurve_secp256k1();
  static final BigInt _p = BigInt.parse(
    'fffffffffffffffffffffffffffffffffffffffffffffffffffffffefffffc2f',
    radix: 16,
  );
  static final List<int> _salt = utf8.encode('nip44-v2');

  // --------------------------------------------------------------------------
  // Keys
  // --------------------------------------------------------------------------

  /// Conversation key between [privateKeyHex] and the x-only [publicKeyHex]:
  /// HKDF-extract(IKM = shared x coordinate, salt = "nip44-v2").
  /// Symmetric: conv(a, B) == conv(b, A).
  static Uint8List conversationKey(String privateKeyHex, String publicKeyHex) {
    final d = _parseScalar(privateKeyHex);
    final point = _liftX(publicKeyHex);
    final shared = point * d;
    if (shared == null || shared.isInfinity) {
      throw const Nip44Exception('invalid shared point');
    }
    final x = _bigIntTo32(shared.x!.toBigInteger()!);
    return _hmac(_salt, x);
  }

  /// Message keys for [nonce] (32 bytes): HKDF-expand(conversation key,
  /// info = nonce, 76) split into chacha key (32), chacha nonce (12) and
  /// HMAC key (32).
  static ({Uint8List chachaKey, Uint8List chachaNonce, Uint8List hmacKey})
  messageKeys(List<int> conversationKey, List<int> nonce) {
    if (conversationKey.length != 32) {
      throw const Nip44Exception('invalid conversation key length');
    }
    if (nonce.length != 32) {
      throw const Nip44Exception('invalid nonce length');
    }
    final okm = _hkdfExpand(conversationKey, nonce, 76);
    return (
      chachaKey: Uint8List.sublistView(okm, 0, 32),
      chachaNonce: Uint8List.sublistView(okm, 32, 44),
      hmacKey: Uint8List.sublistView(okm, 44, 76),
    );
  }

  // --------------------------------------------------------------------------
  // Padding
  // --------------------------------------------------------------------------

  /// Padded length for a plaintext of [unpaddedLen] bytes (NIP-44 scheme:
  /// min 32, then power-of-two based chunks).
  static int calcPaddedLen(int unpaddedLen) {
    if (unpaddedLen <= 0) {
      throw const Nip44Exception('expected positive integer');
    }
    if (unpaddedLen <= 32) return 32;
    final nextPower = 1 << ((unpaddedLen - 1).bitLength);
    final chunk = nextPower <= 256 ? 32 : nextPower ~/ 8;
    return chunk * (((unpaddedLen - 1) ~/ chunk) + 1);
  }

  /// u16 big-endian length prefix + UTF-8 plaintext + zero padding.
  static Uint8List pad(String plaintext) {
    final bytes = utf8.encode(plaintext);
    final len = bytes.length;
    if (len < minPlaintextSize || len > maxPlaintextSize) {
      throw const Nip44Exception('invalid plaintext length');
    }
    final out = Uint8List(2 + calcPaddedLen(len));
    out[0] = (len >> 8) & 0xff;
    out[1] = len & 0xff;
    out.setRange(2, 2 + len, bytes);
    return out;
  }

  static String unpad(Uint8List padded) {
    if (padded.length < 2) throw const Nip44Exception('invalid padding');
    final len = (padded[0] << 8) | padded[1];
    if (len < minPlaintextSize ||
        2 + len > padded.length ||
        padded.length != 2 + calcPaddedLen(len)) {
      throw const Nip44Exception('invalid padding');
    }
    try {
      return utf8.decode(Uint8List.sublistView(padded, 2, 2 + len));
    } on FormatException {
      throw const Nip44Exception('invalid utf-8');
    }
  }

  // --------------------------------------------------------------------------
  // Encrypt / decrypt
  // --------------------------------------------------------------------------

  /// Encrypts [plaintext] with [conversationKey]. [nonce] (32 bytes) is
  /// random unless given (only for test vectors). Returns the base64
  /// payload: version (2) || nonce || ciphertext || mac.
  static String encrypt(
    String plaintext,
    List<int> conversationKey, {
    List<int>? nonce,
  }) {
    final n = nonce ?? randomBytes(32);
    final keys = messageKeys(conversationKey, n);
    final ciphertext = _chacha20(keys.chachaKey, keys.chachaNonce, pad(plaintext));
    final mac = _hmacAad(keys.hmacKey, n, ciphertext);
    final out =
        BytesBuilder(copy: false)
          ..addByte(version)
          ..add(n)
          ..add(ciphertext)
          ..add(mac);
    return base64.encode(out.toBytes());
  }

  /// Decrypts a base64 [payload] with [conversationKey]. Throws
  /// [Nip44Exception] on any invalid input; the MAC is checked (in constant
  /// time) before decrypting.
  static String decrypt(String payload, List<int> conversationKey) {
    final parts = _decodePayload(payload);
    final keys = messageKeys(conversationKey, parts.nonce);
    final expected = _hmacAad(keys.hmacKey, parts.nonce, parts.ciphertext);
    if (!constantTimeEquals(expected, parts.mac)) {
      throw const Nip44Exception('invalid MAC');
    }
    final padded = _chacha20(keys.chachaKey, keys.chachaNonce, parts.ciphertext);
    return unpad(padded);
  }

  /// Compares two byte lists without an early exit on the first difference.
  static bool constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }

  static final Random _random = Random.secure();

  static Uint8List randomBytes(int n) {
    final out = Uint8List(n);
    for (var i = 0; i < n; i++) {
      out[i] = _random.nextInt(256);
    }
    return out;
  }

  // --------------------------------------------------------------------------
  // Internals
  // --------------------------------------------------------------------------

  static final RegExp _base64 = RegExp(r'^[A-Za-z0-9+/]*={0,2}$');

  static ({Uint8List nonce, Uint8List ciphertext, Uint8List mac})
  _decodePayload(String payload) {
    final plen = payload.length;
    if (plen == 0 || payload[0] == '#') {
      throw const Nip44Exception('unknown version');
    }
    if (plen < 132 || plen > 87472) {
      throw const Nip44Exception('invalid payload size');
    }
    if (!_base64.hasMatch(payload)) {
      throw const Nip44Exception('invalid base64');
    }
    final Uint8List data;
    try {
      data = base64.decode(payload);
    } on FormatException {
      throw const Nip44Exception('invalid base64');
    }
    final dlen = data.length;
    if (dlen < 99 || dlen > 65603) {
      throw const Nip44Exception('invalid data size');
    }
    if (data[0] != version) {
      throw const Nip44Exception('unknown version');
    }
    return (
      nonce: Uint8List.sublistView(data, 1, 33),
      ciphertext: Uint8List.sublistView(data, 33, dlen - 32),
      mac: Uint8List.sublistView(data, dlen - 32, dlen),
    );
  }

  static BigInt _parseScalar(String hex) {
    if (!_isHex32(hex)) throw const Nip44Exception('invalid private key');
    final d = BigInt.parse(hex, radix: 16);
    if (d == BigInt.zero || d >= _secp256k1.n) {
      throw const Nip44Exception('invalid private key');
    }
    return d;
  }

  /// BIP-340 lift_x: the curve point with even y for the x-only key.
  static ECPoint _liftX(String hex) {
    if (!_isHex32(hex)) throw const Nip44Exception('invalid public key');
    final x = BigInt.parse(hex, radix: 16);
    if (x >= _p) throw const Nip44Exception('invalid public key');
    final c = (x.modPow(BigInt.from(3), _p) + BigInt.from(7)) % _p;
    final y = c.modPow((_p + BigInt.one) >> 2, _p);
    if (y.modPow(BigInt.two, _p) != c) {
      throw const Nip44Exception('invalid public key');
    }
    final evenY = y.isEven ? y : _p - y;
    return _secp256k1.curve.createPoint(x, evenY);
  }

  static bool _isHex32(String s) =>
      s.length == 64 && RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(s);

  static Uint8List _bigIntTo32(BigInt v) {
    final out = Uint8List(32);
    var n = v;
    for (var i = 31; i >= 0; i--) {
      out[i] = (n & BigInt.from(0xff)).toInt();
      n = n >> 8;
    }
    return out;
  }

  static Uint8List _hmac(List<int> key, List<int> data) =>
      Uint8List.fromList(crypto.Hmac(crypto.sha256, key).convert(data).bytes);

  static Uint8List _hmacAad(List<int> key, List<int> aad, List<int> message) {
    if (aad.length != 32) {
      throw const Nip44Exception('AAD associated data must be 32 bytes');
    }
    return _hmac(key, [...aad, ...message]);
  }

  /// RFC 5869 HKDF-Expand with SHA-256.
  static Uint8List _hkdfExpand(List<int> prk, List<int> info, int length) {
    final out = BytesBuilder(copy: false);
    var t = <int>[];
    for (var i = 1; out.length < length; i++) {
      t = _hmac(prk, [...t, ...info, i]);
      out.add(t);
    }
    return Uint8List.sublistView(out.toBytes(), 0, length);
  }

  /// IETF ChaCha20 (RFC 8439, 12-byte nonce, initial counter 0).
  static Uint8List _chacha20(
    Uint8List key,
    Uint8List nonce,
    Uint8List input,
  ) {
    final engine =
        ChaCha7539Engine()
          ..init(true, ParametersWithIV<KeyParameter>(KeyParameter(key), nonce));
    return engine.process(input);
  }
}
