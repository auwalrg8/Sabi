import 'dart:convert';

/// The four public-key exposure levels of draft BIP-362.
enum ExposureLevel {
  exposedAtRest('EXPOSED_AT_REST'),
  exposedOnSpend('EXPOSED_ON_SPEND'),
  notExposed('NOT_EXPOSED'),
  undetermined('UNDETERMINED');

  const ExposureLevel(this.wire);

  /// The value in the report JSON.
  final String wire;

  static ExposureLevel fromWire(String? value) => ExposureLevel.values
      .firstWhere((l) => l.wire == value, orElse: () => undetermined);

  String get label => switch (this) {
    exposedAtRest => 'Exposed at rest',
    exposedOnSpend => 'Exposed on spend',
    notExposed => 'Not exposed',
    undetermined => 'Undetermined',
  };

  /// What the level means, in plain English.
  String get meaning => switch (this) {
    exposedAtRest =>
      'The public key for this output is already visible on-chain. A future '
          'quantum computer could work on it at any time, without waiting '
          'for you to spend.',
    exposedOnSpend =>
      'The public key stays hidden until you spend. Spending reveals it '
          'briefly while the transaction waits to confirm.',
    notExposed =>
      'No public key for this output is visible on-chain from what was '
          'checked.',
    undetermined =>
      'There wasn\'t enough information to tell. An address alone doesn\'t '
          'show whether its key was revealed by an earlier spend, so it is '
          'treated as exposed to be safe.',
  };
}

/// What draft BIP-362 Appendix A suggests doing.
enum ExposureAction {
  migrate('MIGRATE'),
  sweepWhenSpending('SWEEP_WHEN_SPENDING'),
  none('NONE');

  const ExposureAction(this.wire);

  final String wire;

  static ExposureAction fromWire(String? value) => ExposureAction.values
      .firstWhere((a) => a.wire == value, orElse: () => none);

  String get advice => switch (this) {
    migrate =>
      'Once an output type that doesn\'t reveal its key at rest is available '
          'and you trust it, plan to move these funds there. Until then, '
          'avoid adding more. There is no rush today.',
    sweepWhenSpending =>
      'Stop giving out this address. When you spend, spend everything sent '
          'to it in one transaction, and don\'t send change or new funds back '
          'to it.',
    none => 'Nothing to do.',
  };
}

/// One classified output.
class ExposureOutput {
  const ExposureOutput({
    required this.address,
    required this.outputType,
    required this.level,
    required this.action,
    required this.reasons,
    required this.valueSat,
    this.txid,
    this.vout,
  });

  factory ExposureOutput.fromJson(Map<String, dynamic> json) {
    final outpoint = json['outpoint'];
    return ExposureOutput(
      address: json['address'] as String?,
      outputType: (json['output_type'] as String?) ?? 'unknown',
      level: ExposureLevel.fromWire(json['level'] as String?),
      action: ExposureAction.fromWire(json['action_key'] as String?),
      reasons: [
        for (final r in (json['reasons'] as List? ?? const [])) r.toString(),
      ],
      valueSat: (json['value_sat'] as num?)?.toInt(),
      txid: outpoint is Map ? outpoint['txid'] as String? : null,
      vout: outpoint is Map ? (outpoint['vout'] as num?)?.toInt() : null,
    );
  }

  final String? address;
  final String outputType;
  final ExposureLevel level;
  final ExposureAction action;
  final List<String> reasons;
  final int? valueSat;
  final String? txid;
  final int? vout;

  /// Human name of the script type.
  String get typeLabel => outputTypeLabel(outputType);

  /// Plain-English lines for each reason code.
  List<String> get reasonTexts => [for (final r in reasons) reasonText(r)];
}

/// Totals for one level.
class ExposureTotal {
  const ExposureTotal({required this.count, required this.valueSat});

  final int count;
  final int valueSat;
}

/// A parsed Shorguard report (schema 0.1.0).
class ExposureReport {
  const ExposureReport({
    required this.schemaVersion,
    required this.toolVersion,
    required this.bip362DraftVersion,
    required this.network,
    required this.counted,
    required this.notCounted,
    required this.outputs,
    required this.byLevel,
    required this.disclaimer,
    required this.rawJson,
  });

  /// Parses the JSON `classifyJson` returned. Throws [FormatException] if it
  /// isn't a report.
  factory ExposureReport.parse(String reportJson) {
    final Object? decoded;
    try {
      decoded = jsonDecode(reportJson);
    } on FormatException {
      throw const FormatException('Shorguard returned invalid JSON');
    }
    if (decoded is! Map<String, dynamic> || decoded['outputs'] is! List) {
      throw const FormatException('Shorguard returned an unexpected report');
    }
    List<String> strings(Object? v) => [
      for (final s in (v as List? ?? const [])) s.toString(),
    ];
    final byLevelJson =
        ((decoded['summary'] as Map?)?['by_level'] as Map?) ?? const {};
    return ExposureReport(
      schemaVersion: decoded['schema_version'] as String? ?? '',
      toolVersion: (decoded['tool'] as Map?)?['version'] as String? ?? '',
      bip362DraftVersion:
          (decoded['rules'] as Map?)?['bip362_draft_version'] as String? ?? '',
      network: (decoded['chain'] as Map?)?['network'] as String? ?? 'bitcoin',
      counted: strings(decoded['counted']),
      notCounted: strings(decoded['not_counted']),
      outputs: [
        for (final o in decoded['outputs'] as List)
          ExposureOutput.fromJson(Map<String, dynamic>.from(o as Map)),
      ],
      byLevel: {
        for (final level in ExposureLevel.values)
          level: ExposureTotal(
            count: ((byLevelJson[level.wire] as Map?)?['count'] as num?)
                    ?.toInt() ??
                0,
            valueSat:
                ((byLevelJson[level.wire] as Map?)?['value_sat'] as num?)
                    ?.toInt() ??
                0,
          ),
      },
      disclaimer: decoded['disclaimer'] as String? ?? '',
      rawJson: reportJson,
    );
  }

  final String schemaVersion;
  final String toolVersion;
  final String bip362DraftVersion;
  final String network;

  /// What the check looked at.
  final List<String> counted;

  /// What it did not look at (for example, chain history it wasn't given).
  final List<String> notCounted;
  final List<ExposureOutput> outputs;
  final Map<ExposureLevel, ExposureTotal> byLevel;
  final String disclaimer;

  /// The report exactly as Shorguard returned it, for "Copy JSON report".
  /// Shorguard never writes descriptors or xpubs into it.
  final String rawJson;
}

String outputTypeLabel(String type) => switch (type) {
  'p2pk' => 'Pay to public key (P2PK)',
  'p2ms' => 'Bare multisig (P2MS)',
  'p2pkh' => 'Legacy (P2PKH)',
  'p2sh' => 'Script hash (P2SH)',
  'p2wpkh' => 'Native SegWit (P2WPKH)',
  'p2wsh' => 'SegWit script (P2WSH)',
  'p2tr' => 'Taproot (P2TR)',
  'p2mr' => 'Pay to Merkle root (P2MR)',
  'op_return' => 'Data (OP_RETURN)',
  _ => 'Unknown script',
};

String reasonText(String code) => switch (code) {
  'structural_public_key' =>
    'The output script itself contains a public key, as P2PK, bare multisig '
        'and Taproot outputs do.',
  'own_spend' =>
    'A confirmed spend from this exact script revealed its key or script.',
  'derived_disclosure' =>
    'A key or script revealed by another output matches this one.',
  'aggregate_spend_count' =>
    'This exact script has confirmed spends, which revealed its key.',
  'incomplete_history' =>
    'Spend history wasn\'t available, so an earlier reveal can\'t be ruled '
        'out.',
  'unrecognized_type' => 'The script type isn\'t one Shorguard recognizes.',
  'published_key_index' => 'A list of published public keys was consulted.',
  'invalid_public_key' =>
    'The script should hold a public key, but none of them is valid, so '
        'exposure can\'t be established.',
  'complete_history_not_disclosed' =>
    'Every confirmed transaction was checked and none revealed the key. '
        'Off-chain disclosure can\'t be ruled out.',
  _ => code,
};
