import 'dart:convert';

import 'package:sabi_wallet/features/shorguard/data/shorguard_service.dart';

/// In-memory [ShorguardService] for tests and widget previews. Records every
/// request; answers with [report] (or a report built from the request's
/// addresses) or throws [failure].
class FakeShorguardService implements ShorguardService {
  FakeShorguardService({
    this.report,
    this.failure,
    this.level = 'UNDETERMINED',
    this.version = '0.2.0',
  });

  /// Fixed report JSON to return. When null, one output per requested
  /// address is reported at [level].
  final String? report;

  /// When set, every call throws this.
  final ShorguardFailure? failure;

  /// Level given to every address when [report] is null.
  final String level;
  final String version;

  final List<String> requests = [];

  @override
  Future<String> classifyJson(String requestJson) async {
    requests.add(requestJson);
    if (failure != null) throw ShorguardException(failure!);
    if (report != null) return report!;
    final request = jsonDecode(requestJson) as Map<String, dynamic>;
    final addresses = [
      for (final a in (request['addresses'] as List? ?? const [])) '$a',
    ];
    return fakeReportJson(
      outputs: [
        for (final a in addresses)
          fakeOutput(address: a, level: level, outputType: 'p2wpkh'),
      ],
      version: version,
    );
  }

  @override
  Future<String> coreVersion() async {
    if (failure == ShorguardFailure.unavailable) {
      throw const ShorguardException(ShorguardFailure.unavailable);
    }
    return version;
  }
}

/// One output in report-0.1.0 shape.
Map<String, dynamic> fakeOutput({
  required String? address,
  required String level,
  String outputType = 'p2wpkh',
  List<String>? reasons,
  int? valueSat,
}) => {
  'outpoint': null,
  'script_pubkey': '',
  'address': address,
  'output_type': outputType,
  'level': level,
  'action_key': switch (level) {
    'EXPOSED_AT_REST' => 'MIGRATE',
    'EXPOSED_ON_SPEND' => 'SWEEP_WHEN_SPENDING',
    // The core fails closed: an unknown is treated as exposed.
    'UNDETERMINED' => 'MIGRATE',
    _ => 'NONE',
  },
  'reasons': reasons ?? (level == 'UNDETERMINED' ? ['incomplete_history'] : []),
  'flags': <String>[],
  'value_sat': valueSat,
};

/// A whole report in report-0.1.0 shape, with totals computed from
/// [outputs].
String fakeReportJson({
  required List<Map<String, dynamic>> outputs,
  String version = '0.2.0',
  String network = 'bitcoin',
}) {
  const levels = [
    'EXPOSED_AT_REST',
    'EXPOSED_ON_SPEND',
    'NOT_EXPOSED',
    'UNDETERMINED',
  ];
  return const JsonEncoder.withIndent('  ').convert({
    'schema_version': '0.1.0',
    'tool': {'name': 'shorguard', 'version': version},
    'rules': {
      'bip362_draft_version': '0.8.0',
      'bip362_status': 'draft, not published (bitcoin/bips PR #2294)',
    },
    'chain': {
      'network': network,
      'evaluated_height': null,
      'evaluated_block_hash': null,
    },
    'sources': [
      {'kind': 'none', 'description': 'no chain data supplied'},
    ],
    'counted': ['output scripts supplied in the request'],
    'not_counted': [
      'spend history, unless a source that provides it was used',
    ],
    'outputs': outputs,
    'summary': {
      'by_level': {
        for (final l in levels)
          l: {
            'count': outputs.where((o) => o['level'] == l).length,
            'value_sat': outputs
                .where((o) => o['level'] == l)
                .fold<int>(0, (s, o) => s + ((o['value_sat'] as int?) ?? 0)),
          },
      },
    },
    'disclaimer':
        'Quantum computers cannot break Bitcoin today. Levels describe '
        'confirmed on-chain public-key exposure only and are not a risk '
        'score.',
  });
}
