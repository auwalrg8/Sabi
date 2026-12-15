import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/features/sako/domain/sako_dleq.dart';
import 'package:sako/sako.dart';

/// Vectors: test/sako/vectors/dleq_inprocess.json, made by CDK 0.18.7 with
/// `SAKO_DLEQ_VECTORS_OUT=... cargo test --features unlisted-mints --test
/// in_process_mint` (in-process mint, worthless tokens).
void main() {
  final vectors =
      jsonDecode(
            File('test/sako/vectors/dleq_inprocess.json').readAsStringSync(),
          )
          as Map<String, dynamic>;
  final mint = vectors['mint'] as String;
  final keysets = (vectors['keys_response']['keysets'] as List).cast<Map>();
  final keysetId = keysets.first['id'] as String;
  final keys = <int, String>{
    for (final e in (keysets.first['keys'] as Map).entries)
      int.parse(e.key as String): e.value as String,
  };
  final cases = (vectors['cases'] as List).cast<Map<String, dynamic>>();

  Future<SakoDleqVerifier> verifier({bool cached = true}) async {
    final store = InMemorySakoMintKeysStore();
    if (cached) await store.saveKeys(mint, keysetId, keys);
    return SakoDleqVerifier(store);
  }

  String tokenOf(Map<String, dynamic> c) =>
      'cashu'
      'B${c['token_without_prefix']}';

  test('CDK-made tokens verify offline with cached keys', () async {
    final v = await verifier();
    for (final c in cases) {
      final verdict = await v.verifyToken(tokenOf(c));
      expect(verdict.state, SakoDleqState.valid, reason: c['name'] as String);
      expect(verdict.verifiedCount, verdict.proofCount);
      expect(verdict.proofCount, greaterThan(0));
    }
  });

  test('the 777 sat vector has several proofs, all checked', () async {
    final c = cases.firstWhere((c) => c['amount'] == 777);
    final verdict = await (await verifier()).verifyToken(tokenOf(c));
    expect(verdict.proofCount, greaterThan(2));
  });

  test('without cached keys it is unverifiable, not invalid', () async {
    final v = await verifier(cached: false);
    final verdict = await v.verifyToken(tokenOf(cases.first));
    expect(verdict.state, SakoDleqState.mintKeysNotCached);
    expect(verdict.blocksClaim, isFalse);
  });

  test('a token without DLEQ (stripped) has no DLEQ in token', () async {
    final stripped = CashuTokens.stripDleq(tokenOf(cases[1]));
    final verdict = await (await verifier()).verifyToken(stripped);
    expect(verdict.state, SakoDleqState.noDleqInToken);
    expect(verdict.blocksClaim, isFalse);
  });

  test('garbage has nothing to check', () async {
    final verdict = await (await verifier()).verifyToken('not a token');
    expect(verdict.state, SakoDleqState.noDleqInToken);
    expect(verdict.proofCount, 0);
  });

  CashuProofView tampered(
    CashuProofView p, {
    Uint8List? e,
    Uint8List? s,
    Uint8List? r,
    int? amount,
    String? secret,
  }) => CashuProofView(
    keysetId: p.keysetId,
    amount: amount ?? p.amount,
    secret: secret ?? p.secret,
    c: p.c,
    dleq: CashuDleqView(
      e: e ?? p.dleq!.e,
      s: s ?? p.dleq!.s,
      r: r ?? p.dleq!.r,
    ),
  );

  Uint8List flip(Uint8List b) => Uint8List.fromList(b)..[5] ^= 0x01;

  test('a tampered proof is invalid', () async {
    final v = await verifier();
    final view = parseCashuToken(tokenOf(cases[1]))!;
    final p = view.proofs.first;
    final k = keys[p.amount]!;
    expect(v.verifyProof(p, k), isTrue);
    expect(v.verifyProof(tampered(p, e: flip(p.dleq!.e)), k), isFalse);
    expect(v.verifyProof(tampered(p, s: flip(p.dleq!.s)), k), isFalse);
    expect(v.verifyProof(tampered(p, r: flip(p.dleq!.r)), k), isFalse);
    expect(v.verifyProof(tampered(p, secret: '${p.secret}0'), k), isFalse);
    // The wrong amount's key does not verify either.
    final other = keys.entries.firstWhere((e) => e.key != p.amount).value;
    expect(v.verifyProof(p, other), isFalse);

    final bad = CashuTokenView(
      mint: view.mint,
      unit: view.unit,
      proofs: [tampered(p, e: flip(p.dleq!.e)), ...view.proofs.skip(1)],
    );
    final verdict = v.verifyProofs(bad, {p.keysetId: keys});
    expect(verdict.state, SakoDleqState.invalid);
    expect(verdict.blocksClaim, isTrue);
  });

  test('a wrong keyset (other mint keys) does not verify', () async {
    final view = parseCashuToken(tokenOf(cases.first))!;
    final wrong = <int, String>{for (final e in keys.entries) e.key: keys[1]!}
      ..[view.proofs.first.amount] =
          keys.entries
              .firstWhere((e) => e.key != view.proofs.first.amount)
              .value;
    final verdict = (await verifier()).verifyProofs(view, {
      view.proofs.first.keysetId: wrong,
    });
    expect(verdict.state, SakoDleqState.invalid);
    expect(verdict.blocksClaim, isTrue);
  });

  test('an unknown mint is reported before any key is used', () async {
    final v = await verifier();
    final verdict = await v.verifyToken(tokenOf(cases.first), mintKnown: false);
    expect(verdict.state, SakoDleqState.unknownMint);
    expect(verdict.blocksClaim, isFalse);
  });

  test('a keyset the phone never cached is mintKeysNotCached', () async {
    final store = InMemorySakoMintKeysStore();
    await store.saveKeys(mint, 'ffffffffffffffff', keys); // another keyset
    final verdict = await SakoDleqVerifier(
      store,
    ).verifyToken(tokenOf(cases.first));
    expect(verdict.state, SakoDleqState.mintKeysNotCached);
  });

  test('one proof stripped of its DLEQ means noDleqInToken', () async {
    final view =
        parseCashuToken(tokenOf(cases.firstWhere((c) => c['amount'] == 777)))!;
    expect(view.proofs.length, greaterThan(2));
    final p = view.proofs.first;
    final partial = CashuTokenView(
      mint: view.mint,
      unit: view.unit,
      proofs: [
        CashuProofView(
          keysetId: p.keysetId,
          amount: p.amount,
          secret: p.secret,
          c: p.c,
        ),
        ...view.proofs.skip(1),
      ],
    );
    final verdict = (await verifier()).verifyProofs(partial, {
      p.keysetId: keys,
    });
    expect(verdict.state, SakoDleqState.noDleqInToken);
  });

  test('a tampered proof is invalid even when another has no DLEQ', () async {
    final view =
        parseCashuToken(tokenOf(cases.firstWhere((c) => c['amount'] == 777)))!;
    final a = view.proofs.first;
    final b = view.proofs[1];
    final mixed = CashuTokenView(
      mint: view.mint,
      unit: view.unit,
      proofs: [
        tampered(a, e: flip(a.dleq!.e)),
        CashuProofView(
          keysetId: b.keysetId,
          amount: b.amount,
          secret: b.secret,
          c: b.c,
        ),
      ],
    );
    final verdict = (await verifier()).verifyProofs(mixed, {a.keysetId: keys});
    expect(verdict.state, SakoDleqState.invalid);
  });

  test('hash_to_curve matches the NUT-00 vector', () {
    // NUT-00: hash_to_curve of 32 zero bytes (hex 00..00) as raw bytes.
    final y = SakoDleqVerifier.hashToCurve(Uint8List(32));
    final hex =
        y
            .getEncoded(true)
            .map((b) => b.toRadixString(16).padLeft(2, '0'))
            .join();
    expect(
      hex,
      '024cce997d3b518f739663b757deaec95bcd9473c30a14ac2fd04023a739d1a725',
    );
  });
}
