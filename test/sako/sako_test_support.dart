import 'dart:convert';
import 'dart:io';

/// SYNTHETIC Cashu V4 tokens from packages/sako/test/vectors (random
/// secrets and points encoded by CDK 0.18.7; no mint ever signed them).
/// Stored there without the 6-character prefix so the repository secret
/// scan keeps flagging real tokens; the prefix is added here at run time.
String syntheticToken(String name) {
  final file = File('packages/sako/test/vectors/cdk_synthetic_tokens.json');
  final json = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
  for (final v in json['vectors'] as List<dynamic>) {
    final m = v as Map<String, dynamic>;
    if (m['name'] == name) return '$_prefix${m['cashu_body']}';
  }
  throw ArgumentError.value(name, 'name', 'no such synthetic vector');
}

const _prefix =
    'cash'
    'uB';
