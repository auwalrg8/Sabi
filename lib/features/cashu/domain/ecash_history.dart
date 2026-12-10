/// Ecash beta activity log. Holds no secrets: never put token strings here
/// (tokens are bearer money).
library;

enum EcashTxType { mint, send, receive, melt }

enum EcashTxStatus { pending, completed, failed }

class EcashHistoryEntry {
  final String id;
  final EcashTxType type;
  final int amountSats;
  final int feeSats;
  final DateTime time;
  final EcashTxStatus status;

  /// Mint quote id for a pending mint, so it can be finished later.
  final String? quoteId;

  /// Short user-facing note (e.g. why it failed).
  final String? note;

  /// Whether this happened on a test mint (free test sats, no real
  /// Lightning payment). Null for entries written before this was recorded.
  final bool? testMint;

  /// Mint this happened at. Null for entries written before several mints
  /// were supported (those were all on the test mint).
  final String? mintUrl;

  const EcashHistoryEntry({
    required this.id,
    required this.type,
    required this.amountSats,
    required this.time,
    required this.status,
    this.feeSats = 0,
    this.quoteId,
    this.note,
    this.testMint,
    this.mintUrl,
  });

  EcashHistoryEntry copyWith({
    EcashTxStatus? status,
    int? amountSats,
    int? feeSats,
    String? note,
  }) => EcashHistoryEntry(
    id: id,
    type: type,
    amountSats: amountSats ?? this.amountSats,
    feeSats: feeSats ?? this.feeSats,
    time: time,
    status: status ?? this.status,
    quoteId: quoteId,
    note: note ?? this.note,
    testMint: testMint,
    mintUrl: mintUrl,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'type': type.name,
    'amountSats': amountSats,
    'feeSats': feeSats,
    'time': time.millisecondsSinceEpoch,
    'status': status.name,
    if (quoteId != null) 'quoteId': quoteId,
    if (note != null) 'note': note,
    if (testMint != null) 'testMint': testMint,
    if (mintUrl != null) 'mintUrl': mintUrl,
  };

  static EcashHistoryEntry fromJson(Map<String, Object?> j) =>
      EcashHistoryEntry(
        id: j['id'] as String,
        type: EcashTxType.values.byName(j['type'] as String),
        amountSats: j['amountSats'] as int,
        feeSats: (j['feeSats'] as int?) ?? 0,
        time: DateTime.fromMillisecondsSinceEpoch(j['time'] as int),
        status: EcashTxStatus.values.byName(j['status'] as String),
        quoteId: j['quoteId'] as String?,
        note: j['note'] as String?,
        testMint: j['testMint'] as bool?,
        mintUrl: j['mintUrl'] as String?,
      );
}
