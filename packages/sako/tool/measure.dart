// Prints the size tables used in README.md and docs/SAKO_SEALING.md.
//
//   dart run tool/measure.dart
//
// Real-shaped rows come from test/vectors/cdk_synthetic_tokens.json (tokens
// encoded by CDK 0.18.7 from synthetic proofs; their lengths equal the real
// test-mint tokens in docs/SAKO_SPEC.md Appendix A). Sweep rows are
// synthetic tokens built here. Sealing rows are COMPUTED from layouts, not
// implemented. Prints sizes only, never tokens.
// ignore_for_file: avoid_print

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:sako/sako.dart';

import '../test/support/synthetic.dart';

int b64(int bytes) => (bytes * 4 + 2) ~/ 3; // unpadded base64 length
int singleChars(int payloadBytes) => 10 + b64(payloadBytes);
int segs(int chars) => Gsm7.segments('A' * chars);

/// NIP-44 v2 padded length (from the NIP-44 text, calc_padded_len).
int nip44Padded(int len) {
  if (len <= 32) return 32;
  final nextPower = 1 << (len - 1).bitLength;
  final chunk = nextPower <= 256 ? 32 : nextPower ~/ 8;
  return chunk * ((len - 1) ~/ chunk + 1);
}

/// Bytes of a NIP-44 v2 sealed Sako payload around an inner payload of
/// [inner] bytes: plaintext must be UTF-8, so the inner payload goes in as
/// base64url text; + 2-byte length prefix and padding; + version (1) +
/// nonce (32) + MAC (32); + the sender's ephemeral x-only key (32), which
/// NIP-44 does not carry itself; + Sako header (1) and CRC-32 (4).
int nip44Sealed(int inner) {
  final plain = b64(inner);
  return 1 + 32 + 2 + nip44Padded(plain) + 32 + 32 + 5;
}

/// Bytes of a lean AEAD envelope (ECDH with an ephemeral key; nonce derived
/// from the shared secret, so not sent): ephemeral compressed key (33) +
/// ciphertext (= inner) + 16-byte Poly1305 tag + Sako header and CRC (5).
/// The inner payload's own header and CRC (5) are dropped.
int leanSealed(int inner) => 33 + (inner - 5) + 16 + 5;

/// Bytes of a passphrase envelope: KDF parameter byte (1) + random salt
/// (16) + ciphertext (= inner without its own header/CRC) + 16-byte AEAD tag
/// (nonce derived from the KDF output, so not sent) + Sako header and CRC.
int passphraseSealed(int inner) => 1 + 16 + (inner - 5) + 16 + 5;

void row(List<Object> cells) => print('| ${cells.join(' | ')} |');

void main() {
  final vectors =
      ((jsonDecode(
                    File(
                      'test/vectors/cdk_synthetic_tokens.json',
                    ).readAsStringSync(),
                  )
                  as Map<String, dynamic>)['vectors']
              as List<dynamic>)
          .cast<Map<String, dynamic>>();

  print('## A. Test-mint-shaped tokens (CDK-encoded, lengths = Appendix A)\n');
  row([
    'Sats',
    'Proofs',
    '`cashuB` chars',
    'SMS',
    'Sako single chars',
    'SMS',
    'Sako parts (153)',
    'Sako + DLEQ chars',
    'SMS',
    'parts',
  ]);
  row(List.filled(10, '---:'));
  for (final v in vectors.where(
    (v) =>
        (v['name'] as String).startsWith('testmint_shaped_') &&
        !(v['name'] as String).contains('p2pk') &&
        v['has_dleq'] == true,
  )) {
    final name = v['name'] as String;
    final sats = RegExp(r'_(\d+)sat').firstMatch(name)![1]!;
    final cashu = v['cashu_chars'] as int;
    final e = v['expect'] as Map<String, dynamic>;
    final s = e['single'] as Map<String, dynamic>;
    final p = e['parts'] as Map<String, dynamic>;
    final sd = e['single_with_dleq'] as Map<String, dynamic>;
    final pd = e['parts_with_dleq'] as Map<String, dynamic>;
    final noDleq =
        vectors.firstWhere(
              (x) => x['name'] == name.replaceFirst('_dleq', ''),
            )['cashu_chars']
            as int;
    row([
      sats + (name.contains('8proofs') ? ' (8 proofs)' : ''),
      v['proofs'] as Object,
      '$noDleq / $cashu with DLEQ',
      '${segs(noDleq)} / ${segs(cashu)}',
      s['chars'] as Object,
      s['sms_segments'] as Object,
      (p['frames'] as List).length,
      sd['chars'] as Object,
      sd['sms_segments'] as Object,
      (pd['frames'] as List).length,
    ]);
  }

  print('\n## B. Synthetic sweep, test mint URL, 8-byte keyset id\n');
  row([
    'Proofs',
    'Sako bytes',
    'single chars',
    'SMS',
    'parts',
    '+DLEQ bytes',
    'single chars',
    'SMS',
    'parts',
  ]);
  row(List.filled(9, '---:'));
  final r = Random(1);
  for (final n in [1, 2, 3, 4, 5, 6, 8, 10, 12, 16]) {
    final out = <Object>[n];
    for (final dleq in [false, true]) {
      final t = buildToken(
        r,
        simpleSpec(
          n,
          mint: 'https://testnut.cashudevkit.org',
          dleq: dleq ? DleqLayout.map : DleqLayout.nullValue,
        ),
      );
      final o = SakoOptions(includeDleq: dleq, transferId: 'TEST');
      final m = SakoEncoder().encodeToken(t, options: o);
      final p = SakoEncoder().encodeToken(
        t,
        options: SakoOptions(
          includeDleq: dleq,
          mode: SakoMode.parts,
          transferId: 'TEST',
        ),
      );
      out.addAll([
        m.payloadBytes,
        m.characterCount,
        m.segmentCount,
        p.frames.length,
      ]);
    }
    row(out);
  }

  print('\n## C. Sealing / locking cost (1 SMS = 160, parts of 153)\n');
  row([
    'Proofs',
    'Plain (compact)',
    'P2PK raw, measured CDK',
    'P2PK compact (est.)',
    'Passphrase envelope (computed)',
    'NIP-44 sealed (computed)',
    'Lean AEAD sealed (computed)',
  ]);
  row(List.filled(7, '---:'));
  for (final n in [1, 2, 3, 6, 8]) {
    final plain = vectors.firstWhere(
      (v) =>
          v['name'] ==
          {
            1: 'testmint_shaped_1sat',
            2: 'testmint_shaped_10sat',
            3: 'testmint_shaped_100sat',
            6: 'testmint_shaped_1000sat',
            8: 'testmint_shaped_5000sat_8proofs',
          }[n],
    );
    final pl = (plain['expect'] as Map)['single'] as Map;
    final plainBytes = pl['payload_bytes'] as int;
    final p2pk = vectors.firstWhere(
      (v) => v['name'] == 'testmint_shaped_p2pk_${n}proofs',
    );
    final pk = (p2pk['expect'] as Map)['single'] as Map;
    // Compact P2PK (not implemented): lock key stored once (33 B) + 1 tag
    // byte; each proof's 32-byte nonce takes the place of the secret.
    final p2pkCompact = plainBytes + 34;
    String cell(int bytes) =>
        '${singleChars(bytes)} ch / ${segs(singleChars(bytes))} SMS';
    row([
      n,
      cell(plainBytes),
      '${pk['chars']} ch / ${pk['sms_segments']} SMS',
      cell(p2pkCompact),
      cell(passphraseSealed(plainBytes)),
      cell(nip44Sealed(plainBytes)),
      cell(leanSealed(plainBytes)),
    ]);
  }
}
