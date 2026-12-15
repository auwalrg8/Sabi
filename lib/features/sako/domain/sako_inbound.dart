/// One place where Sako text comes in: a link, a share, the clipboard or
/// the paste field. Collects parts of any number of transfers, persists the
/// partial ones, and yields complete tokens for the existing ecash receive
/// flow (`EcashService.redeemToken`).
///
/// Nothing here logs. A complete token is a bearer secret: it is only held
/// in memory ([SakoReceivedToken]) and never written to storage.
library;

import 'dart:async';
import 'dart:convert';

import 'package:sabi_wallet/features/sako/data/sako_transfer_store.dart';
import 'package:sako/sako.dart';

/// How long an incomplete transfer is kept, from its first part. After that
/// its parts are deleted and a late part starts a new transfer.
const Duration sakoPartialTransferTtl = Duration(days: 3);

/// At most this many incomplete transfers are kept; the oldest go first.
const int sakoMaxPartialTransfers = 20;

/// Longer inbound text is ignored (a whole pasted SMS thread is far less;
/// 99 parts of 153 characters is about 15,000).
const int sakoMaxInboundChars = 64 * 1024;

/// Where an inbound text came from.
enum SakoInboundSource {
  /// A tapped link: the `sako:` scheme or the (pending) https App Link.
  link,

  /// Android share sheet (ACTION_SEND text/plain).
  share,

  /// The clipboard or the in-app paste field.
  clipboard,
}

/// Why an inbound text was ignored as a whole.
enum SakoIgnoreReason {
  /// The Sako flag is off: nothing is read, stored or claimed.
  disabled,
  empty,
  tooLong,

  /// No Sako frame and no Cashu token in the text.
  noSakoText,
}

enum SakoProblemKind {
  /// A part failed its checksum (changed in transit or retyped wrongly).
  damagedPart,

  /// Two different texts claim to be the same part of the same transfer.
  conflictingPart,

  /// All parts arrived but they do not fit together (mixed-up transfers or
  /// damage the part checksums missed). The transfer is dropped.
  damagedMessage,

  /// A newer Sako version or payload type (e.g. sealed) this app can't read.
  unsupported,

  /// A NUT-18 payment request, not a token. Not handled before week 4.
  paymentRequest,
}

/// A problem with part of an inbound text. Never holds token data.
class SakoInboundProblem {
  const SakoInboundProblem(this.kind, {this.part, this.transferKey});

  final SakoProblemKind kind;

  /// 1-based part number, when known.
  final int? part;

  /// `<id>/<total>` of the transfer, when known.
  final String? transferKey;

  /// Draft English copy for the UI (week 5 localises).
  String get message => switch (kind) {
    SakoProblemKind.damagedPart =>
      part == null
          ? 'A part was damaged. Ask the sender to send it again.'
          : 'Part $part was damaged. Ask the sender to send it again.',
    SakoProblemKind.conflictingPart =>
      'Two different versions of part $part arrived. Ask the sender to send '
          'it again.',
    SakoProblemKind.damagedMessage =>
      'The parts do not fit together. Ask the sender to send the whole '
          'message again.',
    SakoProblemKind.unsupported =>
      'This message needs a newer version of Sabi.',
    SakoProblemKind.paymentRequest =>
      'This is a payment request, not ecash. Sabi cannot pay requests by '
          'text message yet.',
  };

  @override
  String toString() =>
      'SakoInboundProblem(${kind.name}, part: $part, transfer: $transferKey)';
}

/// Progress of one multi-part transfer.
class SakoTransferProgress {
  SakoTransferProgress({
    required this.transferId,
    required this.total,
    required List<int> received,
    required this.firstSeen,
    required this.expiresAt,
  }) : received = List.unmodifiable(received);

  final String transferId;
  final int total;

  /// 1-based part numbers held, ascending.
  final List<int> received;
  final DateTime firstSeen;
  final DateTime expiresAt;

  /// `<id>/<total>`: the key this transfer is stored and discarded under.
  String get key => sakoTransferKey(transferId, total);

  List<int> get missing => [
    for (var i = 1; i <= total; i++)
      if (!received.contains(i)) i,
  ];

  bool get complete => received.length == total;

  /// Draft copy: "Have 2 of 4, missing 3 and 4".
  String get label {
    if (complete) return 'Have all $total parts';
    final m = missing;
    final list =
        m.length == 1
            ? '${m.single}'
            : '${m.sublist(0, m.length - 1).join(', ')} and ${m.last}';
    return 'Have ${received.length} of $total, missing $list';
  }

  @override
  String toString() => 'SakoTransferProgress($key, $label)';
}

String sakoTransferKey(String id, int total) => '$id/$total';

/// A complete token, ready for `EcashService.redeemToken`. A bearer
/// secret: [toString] hides it; never log [value].
class SakoReceivedToken {
  SakoReceivedToken(this.value, {required this.source, this.transferKey});

  final String value;
  final SakoInboundSource source;

  /// The multi-part transfer it came from, or null (one frame, raw token).
  final String? transferKey;

  @override
  String toString() =>
      'SakoReceivedToken(${source.name}, ${value.length} chars)';
}

/// What one inbound text did.
class SakoInboundResult {
  SakoInboundResult({
    this.ignored,
    this.accepted = 0,
    this.duplicates = 0,
    List<SakoTransferProgress> transfers = const [],
    List<SakoInboundProblem> problems = const [],
    List<SakoReceivedToken> completed = const [],
  }) : transfers = List.unmodifiable(transfers),
       problems = List.unmodifiable(problems),
       completed = List.unmodifiable(completed);

  /// Set when the text was ignored as a whole; everything else is empty.
  final SakoIgnoreReason? ignored;

  /// New parts stored (or one-frame messages and raw tokens read).
  final int accepted;

  /// Parts that were already held.
  final int duplicates;

  /// Multi-part transfers this text added to, after adding (completed ones
  /// have `complete == true` and are no longer stored).
  final List<SakoTransferProgress> transfers;
  final List<SakoInboundProblem> problems;

  /// Tokens completed by this text, in order.
  final List<SakoReceivedToken> completed;

  bool get isIgnored => ignored != null;

  @override
  String toString() =>
      'SakoInboundResult(ignored: ${ignored?.name}, accepted: $accepted, '
      'duplicates: $duplicates, transfers: $transfers, problems: $problems, '
      'completed: ${completed.length})';
}

/// The inbound router. All three sources go through [handle].
class SakoInboundRouter {
  SakoInboundRouter({
    required SakoTransferStore store,
    required this.enabled,
    DateTime Function()? clock,
    this.ttl = sakoPartialTransferTtl,
    this.maxTransfers = sakoMaxPartialTransfers,
    this.maxInputChars = sakoMaxInboundChars,
  }) : _store = store,
       _now = clock ?? DateTime.now;

  /// The Sako flag. When false, [handle] returns `ignored: disabled` and no
  /// method touches the store.
  final bool enabled;
  final Duration ttl;
  final int maxTransfers;
  final int maxInputChars;
  final SakoTransferStore _store;
  final DateTime Function() _now;

  Map<String, _Partial>? _transfers;
  Future<void> _queue = Future.value();

  /// Reads [text] from [source]. Never throws for bad input.
  Future<SakoInboundResult> handle(String text, SakoInboundSource source) {
    if (!enabled) {
      return Future.value(
        SakoInboundResult(ignored: SakoIgnoreReason.disabled),
      );
    }
    return _serial(() => _handle(text, source));
  }

  /// Incomplete transfers, oldest first (expired ones are dropped first).
  Future<List<SakoTransferProgress>> pending() async {
    if (!enabled) return const [];
    return _serial(() async {
      final t = await _load();
      final list =
          t.values.toList()..sort((a, b) => a.firstSeen.compareTo(b.firstSeen));
      return [for (final p in list) _progress(p)];
    });
  }

  /// Deletes the parts of one transfer (the user gave up on it, or it was
  /// claimed).
  Future<void> discard(String transferKey) async {
    if (!enabled) return;
    await _serial(() async {
      final t = await _load();
      if (t.remove(transferKey) != null) await _save();
    });
  }

  /// Deletes every stored part.
  Future<void> clearAll() async {
    if (!enabled) return;
    await _serial(() async {
      (await _load()).clear();
      await _save();
    });
  }

  Future<T> _serial<T>(Future<T> Function() action) {
    final result = _queue.then((_) => action());
    _queue = result.then((_) {}, onError: (_) {});
    return result;
  }

  Future<SakoInboundResult> _handle(
    String text,
    SakoInboundSource source,
  ) async {
    if (text.trim().isEmpty) {
      return SakoInboundResult(ignored: SakoIgnoreReason.empty);
    }
    if (text.length > maxInputChars) {
      return SakoInboundResult(ignored: SakoIgnoreReason.tooLong);
    }
    final transfers = await _load();
    final now = _now();
    final scan = findSakoFrames(text);
    final problems = <SakoInboundProblem>[
      for (final e in scan.errors)
        SakoInboundProblem(
          SakoProblemKind.damagedPart,
          part: e is SakoChecksumError ? e.frameIndex : null,
        ),
    ];
    final completed = <SakoReceivedToken>[];

    if (scan.frames.isEmpty) {
      // No frame: maybe a plain cashuA/cashuB token (any app can share one).
      if (problems.isEmpty) {
        try {
          switch (SakoPayload.parse(text)) {
            case SakoToken(:final token):
              return SakoInboundResult(
                accepted: 1,
                completed: [SakoReceivedToken(token, source: source)],
              );
            case SakoRequest():
              return SakoInboundResult(
                problems: const [
                  SakoInboundProblem(SakoProblemKind.paymentRequest),
                ],
              );
          }
        } on SakoException catch (e) {
          if (e is SakoUnsupportedVersion || e is SakoUnsupportedPayload) {
            problems.add(const SakoInboundProblem(SakoProblemKind.unsupported));
          }
        } catch (_) {
          // Not Sako text; never let odd input escape as an exception.
        }
      }
      if (problems.isEmpty) {
        return SakoInboundResult(ignored: SakoIgnoreReason.noSakoText);
      }
      return SakoInboundResult(problems: problems);
    }

    var accepted = 0;
    var duplicates = 0;
    var changed = false;
    final seenSingles = <String>{};
    final touched = <String>[];
    final progressOut = <String, SakoTransferProgress>{};

    for (final f in scan.frames) {
      final id = f.transferId;
      if (id == null) {
        final frameText = f.text;
        if (!seenSingles.add(frameText)) {
          duplicates++;
          continue;
        }
        accepted++;
        _finish([frameText], null, source, completed, problems);
        continue;
      }
      final key = sakoTransferKey(id, f.total);
      final p = transfers[key] ??= _Partial(id, f.total, now, now, {});
      if (!touched.contains(key)) touched.add(key);
      final existing = p.frames[f.index];
      final frameText = f.text;
      if (existing == null) {
        p.frames[f.index] = frameText;
        p.lastSeen = now;
        accepted++;
        changed = true;
      } else if (existing == frameText) {
        duplicates++;
      } else {
        problems.add(
          SakoInboundProblem(
            SakoProblemKind.conflictingPart,
            part: f.index,
            transferKey: key,
          ),
        );
      }
    }

    for (final key in touched) {
      final p = transfers[key]!;
      if (p.frames.length == p.total) {
        progressOut[key] = _progress(p);
        transfers.remove(key);
        changed = true;
        _finish(
          [for (var i = 1; i <= p.total; i++) p.frames[i]!],
          key,
          source,
          completed,
          problems,
        );
      } else if (p.frames.isEmpty) {
        transfers.remove(key);
      } else {
        progressOut[key] = _progress(p);
      }
    }

    if (transfers.length > maxTransfers) {
      final oldest =
          transfers.values.toList()
            ..sort((a, b) => a.firstSeen.compareTo(b.firstSeen));
      for (final p in oldest.take(transfers.length - maxTransfers)) {
        transfers.remove(sakoTransferKey(p.id, p.total));
        progressOut.remove(sakoTransferKey(p.id, p.total));
      }
      changed = true;
    }
    if (changed) await _save();

    return SakoInboundResult(
      accepted: accepted,
      duplicates: duplicates,
      transfers: [
        for (final key in touched)
          if (progressOut[key] != null) progressOut[key]!,
      ],
      problems: problems,
      completed: completed,
    );
  }

  /// Decodes a complete set of frames into [completed], or a problem.
  void _finish(
    List<String> frames,
    String? key,
    SakoInboundSource source,
    List<SakoReceivedToken> completed,
    List<SakoInboundProblem> problems,
  ) {
    final asm = SakoAssembler();
    for (final f in frames) {
      asm.add(f);
    }
    try {
      switch (asm.take()) {
        case SakoToken(:final token):
          completed.add(
            SakoReceivedToken(token, source: source, transferKey: key),
          );
        case SakoRequest():
          problems.add(
            SakoInboundProblem(
              SakoProblemKind.paymentRequest,
              transferKey: key,
            ),
          );
      }
    } on SakoUnsupportedVersion {
      problems.add(
        SakoInboundProblem(SakoProblemKind.unsupported, transferKey: key),
      );
    } on SakoUnsupportedPayload {
      problems.add(
        SakoInboundProblem(SakoProblemKind.unsupported, transferKey: key),
      );
    } catch (_) {
      // SakoChecksumError (payload CRC) or anything else: the parts do not
      // decode. Never let odd input escape as an exception.
      problems.add(
        SakoInboundProblem(SakoProblemKind.damagedMessage, transferKey: key),
      );
    }
  }

  SakoTransferProgress _progress(_Partial p) => SakoTransferProgress(
    transferId: p.id,
    total: p.total,
    received: p.frames.keys.toList()..sort(),
    firstSeen: p.firstSeen,
    expiresAt: p.firstSeen.add(ttl),
  );

  Future<Map<String, _Partial>> _load() async {
    var t = _transfers;
    if (t == null) {
      t = _decode(await _store.read());
      _transfers = t;
    }
    final now = _now();
    final before = t.length;
    t.removeWhere((_, p) => !now.isBefore(p.firstSeen.add(ttl)));
    if (t.length != before) await _save();
    return t;
  }

  Future<void> _save() async {
    final t = _transfers ?? const {};
    if (t.isEmpty) {
      await _store.write(null);
      return;
    }
    await _store.write(
      jsonEncode({
        'v': 1,
        'transfers': [
          for (final p in t.values)
            {
              'id': p.id,
              'n': p.total,
              'first': p.firstSeen.millisecondsSinceEpoch,
              'last': p.lastSeen.millisecondsSinceEpoch,
              'frames': {for (final e in p.frames.entries) '${e.key}': e.value},
            },
        ],
      }),
    );
  }

  /// Reads the stored JSON. Anything unreadable is dropped (frames only;
  /// the sender still has the texts). Each stored frame is checked again.
  static Map<String, _Partial> _decode(String? json) {
    final out = <String, _Partial>{};
    if (json == null) return out;
    try {
      final root = jsonDecode(json) as Map<String, dynamic>;
      if (root['v'] != 1) return out;
      for (final raw in root['transfers'] as List<dynamic>) {
        final m = raw as Map<String, dynamic>;
        final id = m['id'] as String;
        final total = m['n'] as int;
        final frames = <int, String>{};
        for (final e in (m['frames'] as Map<String, dynamic>).entries) {
          final text = e.value as String;
          final scan = findSakoFrames(text);
          if (scan.frames.length != 1) continue;
          final f = scan.frames.single;
          if (f.transferId != id || f.total != total) continue;
          if ('${f.index}' != e.key) continue;
          frames[f.index] = f.text;
        }
        if (frames.isEmpty) continue;
        out[sakoTransferKey(id, total)] = _Partial(
          id,
          total,
          DateTime.fromMillisecondsSinceEpoch(m['first'] as int),
          DateTime.fromMillisecondsSinceEpoch(m['last'] as int),
          frames,
        );
      }
    } catch (_) {
      // Corrupt store: start empty rather than block receiving.
      return {};
    }
    return out;
  }
}

class _Partial {
  _Partial(this.id, this.total, this.firstSeen, this.lastSeen, this.frames);

  final String id;
  final int total;
  final DateTime firstSeen;
  DateTime lastSeen;
  final Map<int, String> frames;
}
