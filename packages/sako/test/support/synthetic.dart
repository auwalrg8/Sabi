// SYNTHETIC Cashu V4 tokens for tests. Secrets, signatures (C) and DLEQ
// values are random bytes from a seeded Random: no mint ever signed them, C
// is not guaranteed to be a valid curve point, and they are worth nothing.
// They have the exact NUT-00 V4 structure, so the codec cannot tell them
// from real tokens.

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:sako/src/base64url.dart';
import 'package:sako/src/cbor.dart';

/// Where proofs without DLEQ put (or do not put) the `d` key.
enum DleqLayout {
  /// Every proof has `d: {e, s, r}`.
  map,

  /// Every proof has `d: null` (what CDK writes when DLEQ is None).
  nullValue,

  /// No `d` key (cashu-ts style).
  absent,

  /// Some proofs have DLEQ, some not: not compactable.
  mixed,
}

/// What kind of secret each proof carries.
enum SecretKind {
  /// 64 lowercase hex characters (normal, compactable).
  hex,

  /// 64 uppercase hex characters (valid text, not compactable).
  upperHex,

  /// NUT-10 P2PK JSON secret (locked token, not compactable in v1).
  p2pk,
}

/// Parameters of one synthetic token.
class TokenSpec {
  TokenSpec({
    this.mint = 'https://mint.example.com',
    this.unit = 'sat',
    this.memo,
    this.memoAfterT = false,
    required this.groups,
    this.dleq = DleqLayout.nullValue,
    this.padded = true,
    this.uriPrefix = false,
    this.secrets = SecretKind.hex,
    this.extraProofField,
    this.amountOverride,
  });

  String mint;
  String unit;
  String? memo;
  bool memoAfterT;
  List<(Uint8List, List<int>)> groups;
  DleqLayout dleq;
  bool padded;
  bool uriPrefix;
  SecretKind secrets;

  /// e.g. 'w' (witness), 'si', 'pe': forces the raw fallback.
  String? extraProofField;

  /// Use this (non power of two) amount for the first proof.
  int? amountOverride;

  int get proofCount => groups.fold(0, (a, g) => a + g.$2.length);
}

Uint8List randomBytes(Random r, int n) =>
    Uint8List.fromList(List.generate(n, (_) => r.nextInt(256)));

String hexOf(List<int> b) =>
    b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

/// Splits [amount] into power-of-two proofs (largest first).
List<int> bitsOf(int amount) => [
  for (var i = 62; i >= 0; i--)
    if (amount & (1 << i) != 0) 1 << i,
];

/// Builds the token string for [spec] using random values from [r].
String buildToken(Random r, TokenSpec spec) {
  final lockKey = hexOf([0x02, ...randomBytes(r, 32)]);
  var proofNo = 0;
  final t = CborArray([
    for (final (id, amounts) in spec.groups)
      CborMap([
        MapEntry(CborText('i'), CborBytes(id)),
        MapEntry(
          CborText('p'),
          CborArray([
            for (final a in amounts) _proof(r, spec, a, proofNo++, lockKey),
          ]),
        ),
      ]),
  ]);
  final memo = spec.memo;
  final root = CborMap([
    MapEntry(CborText('m'), CborText(spec.mint)),
    MapEntry(CborText('u'), CborText(spec.unit)),
    if (memo != null && !spec.memoAfterT)
      MapEntry(CborText('d'), CborText(memo)),
    MapEntry(CborText('t'), t),
    if (memo != null && spec.memoAfterT)
      MapEntry(CborText('d'), CborText(memo)),
  ]);
  final s = 'cashuB${encodeBase64Url(encodeCbor(root), pad: spec.padded)}';
  return spec.uriPrefix ? 'cashu:$s' : s;
}

Cbor _proof(Random r, TokenSpec spec, int amount, int no, String lockKey) {
  final secret = switch (spec.secrets) {
    SecretKind.hex => hexOf(randomBytes(r, 32)),
    SecretKind.upperHex => hexOf(randomBytes(r, 32)).toUpperCase(),
    SecretKind.p2pk => jsonEncode([
      'P2PK',
      {'nonce': hexOf(randomBytes(r, 32)), 'data': lockKey, 'tags': <Object>[]},
    ]),
  };
  final withDleq = switch (spec.dleq) {
    DleqLayout.map => true,
    DleqLayout.mixed => no.isEven,
    _ => false,
  };
  return CborMap([
    MapEntry(
      CborText('a'),
      CborUint.int(
        no == 0 && spec.amountOverride != null ? spec.amountOverride! : amount,
      ),
    ),
    MapEntry(CborText('s'), CborText(secret)),
    MapEntry(
      CborText('c'),
      CborBytes(Uint8List.fromList([2 + r.nextInt(2), ...randomBytes(r, 32)])),
    ),
    if (spec.extraProofField case final f?)
      MapEntry(CborText(f), CborText('{"signatures":[]}')),
    if (withDleq)
      MapEntry(
        CborText('d'),
        CborMap([
          for (final k in const ['e', 's', 'r'])
            MapEntry(CborText(k), CborBytes(randomBytes(r, 32))),
        ]),
      )
    else if (spec.dleq == DleqLayout.nullValue || spec.dleq == DleqLayout.mixed)
      MapEntry(CborText('d'), CborSimple.nullValue),
  ]);
}

/// A random compactable spec: 1-3 keysets, 1-12 proofs, any layout.
TokenSpec randomCompactableSpec(Random r) {
  final groups = <(Uint8List, List<int>)>[];
  final g = 1 + (r.nextInt(10) == 0 ? r.nextInt(3) : 0);
  for (var i = 0; i < g; i++) {
    final idLen = r.nextBool() ? 8 : 33;
    final id = randomBytes(r, idLen)..[0] = idLen == 8 ? 0x00 : 0x01;
    groups.add((
      id,
      [
        for (var k = 0; k < 1 + r.nextInt(i == 0 ? 12 : 3); k++)
          1 << r.nextInt(40),
      ],
    ));
  }
  const mints = [
    'https://mint.example.com',
    'https://testnut.cashudevkit.org',
    'https://mint.minibits.cash/Bitcoin',
    'http://localhost:3338',
    'https://例え.jp',
  ];
  return TokenSpec(
    mint: mints[r.nextInt(mints.length)],
    memo:
        r.nextInt(4) == 0
            ? ['', 'Thank you', 'Na gode 🙏', 'x' * 200][r.nextInt(4)]
            : null,
    memoAfterT: r.nextBool(),
    groups: groups,
    dleq:
        [DleqLayout.map, DleqLayout.nullValue, DleqLayout.absent][r.nextInt(3)],
    padded: r.nextBool(),
    uriPrefix: r.nextInt(5) == 0,
  );
}

/// A one-keyset spec with [proofs] proofs (amounts 1, 2, 4, ...).
TokenSpec simpleSpec(
  int proofs, {
  String mint = 'https://mint.example.com',
  DleqLayout dleq = DleqLayout.nullValue,
  SecretKind secrets = SecretKind.hex,
}) => TokenSpec(
  mint: mint,
  groups: [
    (
      Uint8List.fromList([0x00, 0x16, 0x3d, 0x7a, 0x87, 0xff, 0xcd, 0x92]),
      [for (var i = 0; i < proofs; i++) 1 << i],
    ),
  ],
  dleq: dleq,
  secrets: secrets,
);
