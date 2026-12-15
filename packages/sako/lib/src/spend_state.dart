import 'dart:convert';

/// What a mint says about a proof (NUT-07, "check state").
enum SakoSpendState {
  /// The mint has not seen this proof spent. Whoever redeems first gets it.
  unspent,

  /// The mint has recorded this proof as spent. It can no longer be claimed.
  spent,

  /// The mint is in the middle of spending it (for example a melt in flight).
  pending,

  /// The mint did not say, or could not be asked (offline, error, a state
  /// this package does not know). Nothing is proven either way.
  unknown,
}

/// Summary of a NUT-07 answer for all the proofs of one token.
class SakoSpendSummary {
  /// Creates a summary from per-proof states.
  const SakoSpendSummary(this.states);

  /// One state per proof, in the order the proofs were asked about.
  final List<SakoSpendState> states;

  /// The state of the token as a whole, worst news first: any spent proof
  /// makes the token [SakoSpendState.spent] (it cannot be claimed in full),
  /// then pending, then unknown, and [SakoSpendState.unspent] only when
  /// every proof is unspent. An empty summary is unknown.
  SakoSpendState get overall {
    if (states.isEmpty) return SakoSpendState.unknown;
    if (states.contains(SakoSpendState.spent)) return SakoSpendState.spent;
    if (states.contains(SakoSpendState.pending)) return SakoSpendState.pending;
    if (states.contains(SakoSpendState.unknown)) return SakoSpendState.unknown;
    return SakoSpendState.unspent;
  }

  /// True when every proof is spent.
  bool get allSpent =>
      states.isNotEmpty && states.every((s) => s == SakoSpendState.spent);

  @override
  String toString() => 'SakoSpendSummary(${overall.name}, ${states.length})';
}

/// NUT-07 wire helpers. Pure: no network. A caller computes each proof's
/// Y (hash_to_curve of its secret, compressed hex) and does the POST.
abstract final class SakoNut07 {
  /// Request body for `POST <mint>/v1/checkstate`.
  static String requestBody(List<String> ys) => jsonEncode({'Ys': ys});

  /// Reads a `checkstate` response for the proofs whose Ys were [ys], in
  /// that order. A proof the mint did not answer for, or a state it does not
  /// recognise, is [SakoSpendState.unknown]. Throws [FormatException] when
  /// [body] is not a NUT-07 response at all.
  static SakoSpendSummary parseResponse(String body, List<String> ys) {
    final Object? decoded;
    try {
      decoded = jsonDecode(body);
    } on FormatException {
      throw const FormatException('checkstate response is not JSON');
    }
    if (decoded is! Map || decoded['states'] is! List) {
      throw const FormatException('checkstate response has no states');
    }
    final byY = <String, SakoSpendState>{};
    for (final item in (decoded['states'] as List)) {
      if (item is! Map) continue;
      final y = item['Y'];
      if (y is! String) continue;
      byY[y.toLowerCase()] = switch (item['state']) {
        'UNSPENT' => SakoSpendState.unspent,
        'SPENT' => SakoSpendState.spent,
        'PENDING' => SakoSpendState.pending,
        _ => SakoSpendState.unknown,
      };
    }
    return SakoSpendSummary([
      for (final y in ys) byY[y.toLowerCase()] ?? SakoSpendState.unknown,
    ]);
  }
}
