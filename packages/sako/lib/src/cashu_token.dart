/// Cashu V4 (`cashuB`) token handling: DLEQ stripping and the lossless
/// compact binary form (Sako payload type 0).
///
/// Tokens are bearer secrets. Nothing here logs, prints or puts token
/// contents into exception messages.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'base64url.dart';
import 'cbor.dart';

/// Utilities for standard Cashu token strings.
abstract final class CashuTokens {
  static final RegExp _shape = RegExp(r'^(cashu:)?cashu[AB][A-Za-z0-9_+/=-]+$');

  /// True if [token] looks like a Cashu token string (`cashuA…`/`cashuB…`,
  /// optionally with the `cashu:` URI prefix). Does not validate contents.
  static bool looksLikeToken(String token) => _shape.hasMatch(token);

  /// True if [token] is a V4 token with at least one DLEQ proof (`d` map) on
  /// a proof. False for anything that cannot be parsed.
  static bool hasDleq(String token) {
    final parsed = _ParsedToken.tryParse(token);
    if (parsed == null) return false;
    for (final p in parsed.proofMaps()) {
      if (p['d'] is CborMap) return true;
    }
    return false;
  }

  /// Returns [token] with every proof's DLEQ (`d`) entry removed, or [token]
  /// unchanged if it has no DLEQ or cannot be rewritten exactly.
  ///
  /// The rest of the token is kept byte for byte: same key order, same
  /// base64 padding, same `cashu:` prefix. The result is what NUT-00 calls a
  /// proof without the optional `d` field; it spends exactly like the
  /// original but can no longer be checked offline (NUT-12).
  static String stripDleq(String token) {
    final parsed = _ParsedToken.tryParse(token);
    if (parsed == null) return token;
    var hadDleq = false;
    for (final p in parsed.proofMaps()) {
      if (p['d'] is CborMap) hadDleq = true;
    }
    if (!hadDleq) return token;
    for (final p in parsed.proofMaps()) {
      p.entries.removeWhere((e) {
        final k = e.key;
        return k is CborText && k.text == 'd';
      });
    }
    return parsed.rebuild();
  }
}

/// A `cashuB` string decoded to a CBOR tree that re-encodes to exactly the
/// same bytes.
class _ParsedToken {
  _ParsedToken(this.uriPrefix, this.padded, this.root);

  final bool uriPrefix;
  final bool padded;
  final Cbor root;

  static _ParsedToken? tryParse(String token) {
    var s = token;
    final uri = s.startsWith('cashu:');
    if (uri) s = s.substring(6);
    if (!s.startsWith('cashuB')) return null;
    final body = s.substring(6);
    final bytes = decodeBase64Url(body);
    if (bytes == null) return null;
    final padded = body.endsWith('=');
    final Cbor root;
    try {
      root = decodeCbor(bytes);
    } on CborFormatException {
      return null;
    }
    if (!_bytesEqual(encodeCbor(root), bytes)) return null;
    return _ParsedToken(uri, padded, root);
  }

  /// Proof maps under `t[*].p[*]`, if the token has that shape.
  Iterable<CborMap> proofMaps() sync* {
    final r = root;
    if (r is! CborMap) return;
    final t = r['t'];
    if (t is! CborArray) return;
    for (final g in t.items) {
      if (g is! CborMap) continue;
      final p = g['p'];
      if (p is! CborArray) continue;
      for (final proof in p.items) {
        if (proof is CborMap) yield proof;
      }
    }
  }

  String rebuild() => _tokenString(encodeCbor(root), padded, uriPrefix);
}

String _tokenString(Uint8List cbor, bool padded, bool uriPrefix) {
  final s = 'cashuB${encodeBase64Url(cbor, pad: padded)}';
  return uriPrefix ? 'cashu:$s' : s;
}

bool _bytesEqual(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

// ---------------------------------------------------------------------------
// Compact form (payload type 0). Layout, after the payload header byte:
//
//   u8      flags
//             bit0  every proof carries a DLEQ proof (d = {e, s, r})
//             bit1  memo present
//             bit2  original base64 used '=' padding (CDK does, cashu-ts not)
//             bit3  proofs without DLEQ carry "d": null (CDK layout)
//             bit4  memo key placed after "t" (cashu-ts layout), else before
//             bit5  original string had the "cashu:" URI prefix
//             bit6  mint URL started with "https://" (prefix not stored)
//             bit7  reserved, must be 0 (a later version may add a unit byte)
//   u8 + .. mint URL length and UTF-8 bytes
//   u8 + .. memo length and UTF-8 bytes            (only if bit1)
//   varint  keyset group count (>= 1)
//   per group:
//     u8 + .. keyset id length and bytes
//     varint  proof count (>= 1)
//     per proof: u8 log2(amount) | 32 B secret | 33 B C | [32 B e|s|r]
//
// The unit is always "sat" (anything else stays raw). Varints are unsigned
// LEB128. The checksum is added by the payload layer.
// ---------------------------------------------------------------------------

const int _fDleq = 0x01;
const int _fMemo = 0x02;
const int _fPadded = 0x04;
const int _fDleqNull = 0x08;
const int _fMemoAfterT = 0x10;
const int _fUri = 0x20;
const int _fHttps = 0x40;
const int _fReserved = 0x80;

final RegExp _hex64 = RegExp(r'^[0-9a-f]{64}$');

class _Proof {
  _Proof(this.log2Amount, this.secret, this.c, this.dleq);
  final int log2Amount;
  final Uint8List secret;
  final Uint8List c;
  final List<Uint8List>? dleq;
}

class _Group {
  _Group(this.id, this.proofs);
  final Uint8List id;
  final List<_Proof> proofs;
}

class _Compact {
  _Compact({
    required this.flags,
    required this.mint,
    required this.memo,
    required this.groups,
  });
  final int flags;
  final String mint; // without "https://" when _fHttps is set
  final String? memo;
  final List<_Group> groups;
}

/// Compact-encodes [token] (exact string). Returns null when the token is
/// not exactly representable, in which case the caller must send it raw.
Uint8List? compactEncodeToken(String token) {
  final parsed = _ParsedToken.tryParse(token);
  if (parsed == null) return null;
  final model = _modelFrom(parsed);
  if (model == null) return null;
  final out = _writeCompact(model);
  // Belt and braces: only use the compact form if it rebuilds the exact
  // input string.
  final back = compactDecodeToken(out);
  if (back != token) return null;
  return out;
}

/// Rebuilds the exact token string from compact [bytes] (the body after the
/// payload header byte, without checksum). Returns null if malformed.
String? compactDecodeToken(Uint8List bytes) {
  final model = _readCompact(bytes);
  if (model == null) return null;
  return _tokenString(
    encodeCbor(_cborFrom(model)),
    model.flags & _fPadded != 0,
    model.flags & _fUri != 0,
  );
}

_Compact? _modelFrom(_ParsedToken parsed) {
  final root = parsed.root;
  if (root is! CborMap) return null;
  final keys = root.textKeys;
  if (keys == null) return null;
  var flags = 0;
  final String keyOrder = keys.join(',');
  if (keyOrder == 'm,u,d,t') {
    flags |= _fMemo;
  } else if (keyOrder == 'm,u,t,d') {
    flags |= _fMemo | _fMemoAfterT;
  } else if (keyOrder != 'm,u,t') {
    return null;
  }
  final m = root['m'];
  final u = root['u'];
  final t = root['t'];
  if (m is! CborText || u is! CborText || u.text != 'sat') return null;
  if (t is! CborArray || t.items.isEmpty) return null;

  var mint = m.text;
  if (mint.startsWith('https://')) {
    flags |= _fHttps;
    mint = mint.substring(8);
  }
  if (utf8.encode(mint).length > 255) return null;

  String? memo;
  if (flags & _fMemo != 0) {
    final d = root['d'];
    if (d is! CborText || utf8.encode(d.text).length > 255) return null;
    memo = d.text;
  }

  // DLEQ layout must be uniform: all maps, all null, or all absent.
  String? dleqMode;
  final groups = <_Group>[];
  for (final g in t.items) {
    if (g is! CborMap || g.textKeys?.join(',') != 'i,p') return null;
    final id = g['i'];
    final p = g['p'];
    if (id is! CborBytes || id.bytes.isEmpty || id.bytes.length > 255) {
      return null;
    }
    if (p is! CborArray || p.items.isEmpty) return null;
    final proofs = <_Proof>[];
    for (final pm in p.items) {
      if (pm is! CborMap) return null;
      final pk = pm.textKeys?.join(',');
      final String mode;
      if (pk == 'a,s,c') {
        mode = 'absent';
      } else if (pk == 'a,s,c,d') {
        final d = pm['d'];
        mode = d is CborSimple && d.isNull ? 'null' : 'map';
      } else {
        return null; // witness, spend-info, NUT-28 "pe", unknown fields
      }
      if (dleqMode != null && dleqMode != mode) return null;
      dleqMode = mode;

      final a = pm['a'];
      final s = pm['s'];
      final c = pm['c'];
      if (a is! CborUint || s is! CborText || c is! CborBytes) return null;
      final v = a.value;
      if (v == BigInt.zero || (v & (v - BigInt.one)) != BigInt.zero) {
        return null; // not a power of two
      }
      if (!_hex64.hasMatch(s.text)) return null; // NUT-10 secrets go raw
      if (c.bytes.length != 33) return null;

      List<Uint8List>? dleq;
      if (mode == 'map') {
        final d = pm['d'];
        if (d is! CborMap || d.textKeys?.join(',') != 'e,s,r') return null;
        dleq = [];
        for (final k in const ['e', 's', 'r']) {
          final x = d[k];
          if (x is! CborBytes || x.bytes.length != 32) return null;
          dleq.add(x.bytes);
        }
      }
      proofs.add(_Proof(v.bitLength - 1, _hexToBytes(s.text), c.bytes, dleq));
    }
    groups.add(_Group(id.bytes, proofs));
  }
  if (dleqMode == 'map') flags |= _fDleq;
  if (dleqMode == 'null') flags |= _fDleqNull;
  if (parsed.padded) flags |= _fPadded;
  if (parsed.uriPrefix) flags |= _fUri;
  return _Compact(flags: flags, mint: mint, memo: memo, groups: groups);
}

Cbor _cborFrom(_Compact m) {
  final memo = m.memo;
  final t = CborArray([
    for (final g in m.groups)
      CborMap([
        MapEntry(CborText('i'), CborBytes(g.id)),
        MapEntry(
          CborText('p'),
          CborArray([
            for (final p in g.proofs)
              CborMap([
                MapEntry(CborText('a'), CborUint(BigInt.one << p.log2Amount)),
                MapEntry(CborText('s'), CborText(_bytesToHex(p.secret))),
                MapEntry(CborText('c'), CborBytes(p.c)),
                if (p.dleq case final d?)
                  MapEntry(
                    CborText('d'),
                    CborMap([
                      MapEntry(CborText('e'), CborBytes(d[0])),
                      MapEntry(CborText('s'), CborBytes(d[1])),
                      MapEntry(CborText('r'), CborBytes(d[2])),
                    ]),
                  )
                else if (m.flags & _fDleqNull != 0)
                  MapEntry(CborText('d'), CborSimple.nullValue),
              ]),
          ]),
        ),
      ]),
  ]);
  final https = m.flags & _fHttps != 0;
  final afterT = m.flags & _fMemoAfterT != 0;
  return CborMap([
    MapEntry(CborText('m'), CborText(https ? 'https://${m.mint}' : m.mint)),
    MapEntry(CborText('u'), CborText('sat')),
    if (memo != null && !afterT) MapEntry(CborText('d'), CborText(memo)),
    MapEntry(CborText('t'), t),
    if (memo != null && afterT) MapEntry(CborText('d'), CborText(memo)),
  ]);
}

Uint8List _writeCompact(_Compact m) {
  final b = BytesBuilder(copy: false);
  b.addByte(m.flags);
  final mint = utf8.encode(m.mint);
  b
    ..addByte(mint.length)
    ..add(mint);
  if (m.memo case final memo?) {
    final raw = utf8.encode(memo);
    b
      ..addByte(raw.length)
      ..add(raw);
  }
  _writeVarint(b, m.groups.length);
  for (final g in m.groups) {
    b
      ..addByte(g.id.length)
      ..add(g.id);
    _writeVarint(b, g.proofs.length);
    for (final p in g.proofs) {
      b
        ..addByte(p.log2Amount)
        ..add(p.secret)
        ..add(p.c);
      if (p.dleq case final d?) {
        for (final x in d) {
          b.add(x);
        }
      }
    }
  }
  return b.takeBytes();
}

_Compact? _readCompact(Uint8List bytes) {
  final r = _ByteReader(bytes);
  try {
    final flags = r.u8();
    if (flags & _fReserved != 0) return null;
    final hasMemo = flags & _fMemo != 0;
    final hasDleq = flags & _fDleq != 0;
    // Reject flag combinations the encoder never produces, so every token
    // has exactly one compact form.
    if (!hasMemo && flags & _fMemoAfterT != 0) return null;
    if (hasDleq && flags & _fDleqNull != 0) return null;

    final mint = r.utf8String(r.u8());
    final memo = hasMemo ? r.utf8String(r.u8()) : null;
    final groupCount = r.varint();
    if (groupCount < 1 || groupCount > r.remaining) return null;
    final perProof = 66 + (hasDleq ? 96 : 0);
    final groups = <_Group>[];
    for (var gi = 0; gi < groupCount; gi++) {
      final idLen = r.u8();
      if (idLen == 0) return null;
      final id = r.take(idLen);
      final n = r.varint();
      if (n < 1 || n * perProof > r.remaining) return null;
      final proofs = <_Proof>[];
      for (var i = 0; i < n; i++) {
        final log2 = r.u8();
        if (log2 > 63) return null;
        final secret = r.take(32);
        final c = r.take(33);
        final dleq = hasDleq ? [r.take(32), r.take(32), r.take(32)] : null;
        proofs.add(_Proof(log2, secret, c, dleq));
      }
      groups.add(_Group(id, proofs));
    }
    if (r.remaining != 0) return null;
    return _Compact(flags: flags, mint: mint, memo: memo, groups: groups);
  } on RangeError {
    return null;
  } on FormatException {
    return null;
  }
}

void _writeVarint(BytesBuilder b, int v) {
  var x = v;
  while (x >= 0x80) {
    b.addByte((x & 0x7F) | 0x80);
    x >>= 7;
  }
  b.addByte(x);
}

class _ByteReader {
  _ByteReader(this.bytes);
  final Uint8List bytes;
  int pos = 0;

  int get remaining => bytes.length - pos;

  int u8() {
    if (pos >= bytes.length) throw RangeError('truncated');
    return bytes[pos++];
  }

  Uint8List take(int n) {
    if (n > remaining) throw RangeError('truncated');
    final out = Uint8List.fromList(Uint8List.sublistView(bytes, pos, pos + n));
    pos += n;
    return out;
  }

  String utf8String(int n) => const Utf8Decoder().convert(take(n));

  int varint() {
    var result = 0;
    var shift = 0;
    while (true) {
      final b = u8();
      result |= (b & 0x7F) << shift;
      if (b & 0x80 == 0) {
        // Reject non-minimal encodings (trailing zero groups).
        if (shift > 0 && b == 0) throw const FormatException('varint');
        return result;
      }
      shift += 7;
      if (shift > 28) throw const FormatException('varint too long');
    }
  }
}

Uint8List _hexToBytes(String hex) {
  final out = Uint8List(hex.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    out[i] = int.parse(hex.substring(2 * i, 2 * i + 2), radix: 16);
  }
  return out;
}

String _bytesToHex(List<int> bytes) {
  final sb = StringBuffer();
  for (final b in bytes) {
    sb.write(b.toRadixString(16).padLeft(2, '0'));
  }
  return sb.toString();
}

// ---------------------------------------------------------------------------
// Raw form (payload type 1). Layout, after the payload header byte:
//
//   u8      form flags
//             bit0  binary: the rest is the CBOR (base64url-decoded) body of
//                   a cashuB token; else the rest is the whole token string
//                   as UTF-8 and bits 1-2 are 0
//             bit1  original base64 used '=' padding
//             bit2  original string had the "cashu:" URI prefix
//             bits 3-7 reserved, must be 0
//   ..      CBOR bytes or UTF-8 string
//
// Binary saves the 4/3 cost of base64-encoding text that is already base64;
// it does not need to understand the CBOR, so it also carries locked
// (NUT-10/11) and future tokens. It is only used when it rebuilds the exact
// input string.
// ---------------------------------------------------------------------------

const int _rBinary = 0x01;
const int _rPadded = 0x02;
const int _rUri = 0x04;

/// Raw-encodes [token]; always succeeds (binary when exact, else UTF-8).
Uint8List rawEncodeToken(String token) {
  var s = token;
  final uri = s.startsWith('cashu:');
  if (uri) s = s.substring(6);
  if (s.startsWith('cashuB')) {
    final body = s.substring(6);
    final cbor = decodeBase64Url(body);
    if (cbor != null && cbor.isNotEmpty) {
      final flags =
          _rBinary | (body.endsWith('=') ? _rPadded : 0) | (uri ? _rUri : 0);
      final out = Uint8List.fromList([flags, ...cbor]);
      if (rawDecodeToken(out) == token) return out;
    }
  }
  return Uint8List.fromList([0, ...utf8.encode(token)]);
}

/// Rebuilds the token string from a raw body, or null if malformed.
String? rawDecodeToken(Uint8List body) {
  if (body.length < 2) return null;
  final flags = body[0];
  final rest = Uint8List.sublistView(body, 1);
  if (flags & ~(_rBinary | _rPadded | _rUri) != 0) return null;
  if (flags & _rBinary == 0) {
    if (flags != 0) return null;
    try {
      return const Utf8Decoder().convert(rest);
    } on FormatException {
      return null;
    }
  }
  return _tokenString(
    Uint8List.fromList(rest),
    flags & _rPadded != 0,
    flags & _rUri != 0,
  );
}

/// One proof of a parsed V4 token. Holds secrets: never log or print it.
final class CashuProofView {
  /// Creates a proof view.
  const CashuProofView({
    required this.keysetId,
    required this.amount,
    required this.secret,
    required this.c,
    this.dleq,
  });

  /// Keyset id, lowercase hex.
  final String keysetId;

  /// Amount in the token's unit.
  final int amount;

  /// The proof secret exactly as in the token (text).
  final String secret;

  /// The unblinded signature C (33 byte compressed point).
  final Uint8List c;

  /// The NUT-12 DLEQ proof, if the sender included it.
  final CashuDleqView? dleq;
}

/// A NUT-12 DLEQ proof (`e`, `s`, `r`, 32 bytes each).
final class CashuDleqView {
  /// Creates a DLEQ view.
  const CashuDleqView({required this.e, required this.s, required this.r});

  /// Challenge.
  final Uint8List e;

  /// Response.
  final Uint8List s;

  /// Blinding factor.
  final Uint8List r;
}

/// A parsed V4 token: mint, unit and proofs. Holds secrets.
final class CashuTokenView {
  /// Creates a token view.
  const CashuTokenView({
    required this.mint,
    required this.unit,
    required this.proofs,
  });

  /// Mint URL as written in the token.
  final String mint;

  /// Unit, e.g. `sat`.
  final String unit;

  /// All proofs, in token order.
  final List<CashuProofView> proofs;
}

/// Parses a `cashuB` token into its proofs, or returns null if it is not a
/// well-formed V4 token. Tokens are bearer secrets; nothing is logged.
CashuTokenView? parseCashuToken(String token) {
  final parsed = _ParsedToken.tryParse(token);
  if (parsed == null) return null;
  final root = parsed.root;
  if (root is! CborMap) return null;
  final m = root['m'];
  final u = root['u'];
  final t = root['t'];
  if (m is! CborText || t is! CborArray) return null;
  final proofs = <CashuProofView>[];
  for (final g in t.items) {
    if (g is! CborMap) return null;
    final id = g['i'];
    final p = g['p'];
    if (id is! CborBytes || p is! CborArray) return null;
    for (final pm in p.items) {
      if (pm is! CborMap) return null;
      final a = pm['a'];
      final s = pm['s'];
      final c = pm['c'];
      if (a is! CborUint || s is! CborText || c is! CborBytes) return null;
      CashuDleqView? dleq;
      final d = pm['d'];
      if (d is CborMap) {
        final e = d['e'];
        final ds = d['s'];
        final r = d['r'];
        if (e is CborBytes && ds is CborBytes && r is CborBytes) {
          dleq = CashuDleqView(e: e.bytes, s: ds.bytes, r: r.bytes);
        }
      }
      proofs.add(
        CashuProofView(
          keysetId: _bytesToHex(id.bytes),
          amount: a.value.toInt(),
          secret: s.text,
          c: c.bytes,
          dleq: dleq,
        ),
      );
    }
  }
  return CashuTokenView(
    mint: m.text,
    unit: u is CborText ? u.text : 'sat',
    proofs: proofs,
  );
}
