// Writes "<original> <sako output>" lines for every vector, for the CDK
// interop check in tool/cdk_vectors (src/bin/check.rs). The vectors are
// synthetic; still, write the file outside the repository.
//
//   dart run tool/interop_pairs.dart /tmp/pairs.txt
// ignore_for_file: avoid_print

import 'dart:convert';
import 'dart:io';

import 'package:sako/sako.dart';

void main(List<String> args) {
  if (args.length != 1) {
    stderr.writeln('usage: dart run tool/interop_pairs.dart <out.txt>');
    exit(64);
  }
  final doc =
      jsonDecode(
            File('test/vectors/cdk_synthetic_tokens.json').readAsStringSync(),
          )
          as Map<String, dynamic>;
  final vectors = (doc['vectors'] as List).cast<Map<String, dynamic>>();
  final out = StringBuffer();
  for (final v in vectors) {
    final original = 'cashuB${v['cashu_body']}';
    final msg = SakoEncoder().encodeToken(original);
    final back = SakoPayload.parse(msg.frames.join('\n')) as SakoToken;
    out.writeln('$original ${back.toCashuB()}');
  }
  File(args.single).writeAsStringSync(out.toString());
  print('wrote ${vectors.length} pairs');
}
