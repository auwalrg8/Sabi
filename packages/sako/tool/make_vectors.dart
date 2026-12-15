// Builds test/vectors/cdk_synthetic_tokens.json from the output of a
// throwaway Rust program that encoded SYNTHETIC proofs with CDK 0.18.7's
// `cashu` crate (TokenV4::to_string). See test/vectors/README.md.
//
// Usage: dart run tool/make_vectors.dart <cdk_output.json>
//
// Never feed this real tokens: the output is committed to git.
// ignore_for_file: avoid_print

import 'dart:convert';
import 'dart:io';

import 'package:sako/sako.dart';

void main(List<String> args) {
  if (args.length != 1) {
    stderr.writeln('usage: dart run tool/make_vectors.dart <cdk_output.json>');
    exit(64);
  }
  final input =
      (jsonDecode(File(args.single).readAsStringSync()) as List)
          .cast<Map<String, dynamic>>();
  final out = <Map<String, Object?>>[];
  for (final v in input) {
    final body = v['token_body'] as String;
    final token = 'cashuB$body';
    final name = v['name'] as String;
    Map<String, Object?> encode(SakoOptions o) {
      final m = SakoEncoder().encodeToken(token, options: o);
      return {
        'payload_type': m.payloadType.name,
        'payload_bytes': m.payloadBytes,
        'dleq_stripped': m.dleqStripped,
        'frames': m.frames,
        'chars': m.characterCount,
        'sms_segments': m.segmentCount,
      };
    }

    out.add({
      'name': name,
      'origin':
          name.startsWith('testmint_shaped')
              ? 'synthetic; test-mint-shaped (real test mint URL and keyset id, '
                  'random secrets and points, never issued by any mint)'
              : 'synthetic',
      'encoded_by': 'CDK 0.18.7 cashu crate, TokenV4::to_string',
      'proofs': v['proofs'],
      'has_dleq': v['dleq'],
      'p2pk_locked': v['p2pk'],
      'cashu_chars': v['cashuB_length'],
      // The token without its 6-character "cashuB" prefix (see README).
      'cashu_body': body,
      'expect': {
        'single': encode(const SakoOptions(transferId: 'TEST')),
        'single_with_dleq': encode(
          const SakoOptions(transferId: 'TEST', includeDleq: true),
        ),
        'parts': encode(
          const SakoOptions(mode: SakoMode.parts, transferId: 'TEST'),
        ),
        'parts_with_dleq': encode(
          const SakoOptions(
            mode: SakoMode.parts,
            transferId: 'TEST',
            includeDleq: true,
          ),
        ),
      },
    });
  }
  final file = File('test/vectors/cdk_synthetic_tokens.json');
  const enc = JsonEncoder.withIndent('  ');
  final json = enc.convert({'description': _description, 'vectors': out});
  file.writeAsStringSync('$json\n');
  print('wrote ${out.length} vectors to ${file.path}');
}

const String _description =
    'SYNTHETIC Cashu V4 tokens (random secrets, random valid secp256k1 '
    'points, random DLEQ scalars) encoded by CDK 0.18.7. No mint signed '
    'them; they are worth nothing. Lengths match the real test-mint '
    'tokens in docs/SAKO_SPEC.md Appendix A. Token strings are stored '
    'without the "cashuB" prefix so the repo secret scan keeps flagging '
    'real tokens. Expected Sako output uses transfer id TEST.';
