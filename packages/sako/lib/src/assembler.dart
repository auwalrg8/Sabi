/// Reassembly of Sako frames into a payload.
library;

import 'base64url.dart';
import 'cbor.dart';
import 'errors.dart';
import 'frames.dart';
import 'payload.dart';

/// Progress of the transfer an assembler is collecting.
final class SakoProgress {
  /// Creates a progress snapshot.
  SakoProgress({
    required this.transferId,
    required this.total,
    required List<int> received,
  }) : received = List.unmodifiable(received);

  /// Transfer id being assembled: null before the first frame, `single` for
  /// a one-frame message, else the 4-character id.
  final String? transferId;

  /// Total parts, or 0 before the first frame.
  final int total;

  /// 1-based part numbers received so far, ascending.
  final List<int> received;

  /// Number of parts received.
  int get receivedCount => received.length;

  /// 1-based part numbers still missing, ascending.
  List<int> get missing => [
    for (var i = 1; i <= total; i++)
      if (!received.contains(i)) i,
  ];

  /// True when every part is present.
  bool get complete => total > 0 && received.length == total;

  @override
  String toString() =>
      'SakoProgress(${transferId ?? '-'}, $receivedCount/$total)';
}

/// Outcome of [SakoAssembler.add] for one piece of text.
final class SakoAddResult {
  /// Creates a result record.
  SakoAddResult({
    required this.accepted,
    required this.duplicates,
    required List<SakoException> errors,
    required this.progress,
  }) : errors = List.unmodifiable(errors);

  /// New parts stored from this text.
  final int accepted;

  /// Parts in this text that were already stored (identical copies).
  final int duplicates;

  /// Problems with individual frames in this text: [SakoChecksumError]
  /// (damaged part), [SakoWrongTransfer] (part of another message),
  /// [SakoConflictingFrame], [SakoFormatError] (including "no Sako frame
  /// found"). Valid frames in the same text are still accepted.
  final List<SakoException> errors;

  /// Progress after this text.
  final SakoProgress progress;
}

/// Collects Sako frames, in any order and with duplicates, from one or more
/// pieces of text (SMS bodies, pasted blocks, links) until a transfer is
/// complete.
///
/// The assembler follows **one** transfer: the first valid frame decides
/// which. Frames of other transfers are reported as [SakoWrongTransfer] and
/// not stored; call [reset] to start over. Damaged frames are reported and
/// skipped, so the part simply stays missing until a good copy arrives.
class SakoAssembler {
  /// Creates an empty assembler.
  SakoAssembler();

  static const String _single = 'single';

  String? _id;
  int _total = 0;
  final Map<int, String> _chunks = {};

  /// Current progress.
  SakoProgress get progress => SakoProgress(
    transferId: _id,
    total: _total,
    received: _chunks.keys.toList()..sort(),
  );

  /// True when every part of the transfer has arrived.
  bool get isComplete => progress.complete;

  /// Forgets all frames.
  void reset() {
    _id = null;
    _total = 0;
    _chunks.clear();
  }

  /// Adds every frame found in [text]. Never throws for bad input; problems
  /// are listed in [SakoAddResult.errors].
  SakoAddResult add(String text) {
    final scans = scanFrames(text);
    final errors = <SakoException>[];
    var accepted = 0;
    var duplicates = 0;
    if (scans.isEmpty) {
      errors.add(const SakoFormatError('no Sako frame found'));
    }
    for (final s in scans) {
      final f = s.frame;
      if (f == null) {
        errors.add(s.error!);
        continue;
      }
      final id = f.transferId ?? _single;
      if (_id == null) {
        _id = id;
        _total = f.total;
      }
      if (id != _id || f.total != _total) {
        errors.add(
          SakoWrongTransfer(
            expected: _id == _single ? _single : '$_id/$_total',
            found: id == _single ? _single : '$id/${f.total}',
          ),
        );
        continue;
      }
      final existing = _chunks[f.index];
      if (existing == null) {
        _chunks[f.index] = f.chunk;
        accepted++;
      } else if (existing == f.chunk) {
        duplicates++;
      } else if (id == _single) {
        // Two different one-frame messages: the second is another transfer.
        errors.add(const SakoWrongTransfer(expected: _single, found: _single));
      } else {
        errors.add(SakoConflictingFrame(f.index));
      }
    }
    return SakoAddResult(
      accepted: accepted,
      duplicates: duplicates,
      errors: errors,
      progress: progress,
    );
  }

  /// The reassembled payload text (base64url) once complete.
  ///
  /// Throws [SakoIncomplete] if parts are missing.
  String payloadText() {
    final p = progress;
    if (!p.complete) {
      throw SakoIncomplete(missing: p.missing, total: p.total);
    }
    return [for (var i = 1; i <= _total; i++) _chunks[i]!].join();
  }

  /// Decodes the complete transfer and resets the assembler.
  ///
  /// Throws [SakoIncomplete] if parts are missing, [SakoChecksumError] if
  /// the payload checksum fails (damaged or mixed-up parts; the assembler
  /// keeps its frames), or another [SakoException] for a bad payload.
  SakoPayload take() {
    final payload = decodePayloadText(payloadText());
    reset();
    return payload;
  }
}

final RegExp _tokenStart = RegExp(r'(?<![A-Za-z0-9_-])(cashu:)?cashu[AB]');
final RegExp _requestStart = RegExp(
  r'(?<![A-Za-z0-9_-])creq(A|b1)',
  caseSensitive: false,
);

bool _isTokenChar(int c) =>
    (c >= 0x30 && c <= 0x39) ||
    (c >= 0x41 && c <= 0x5A) ||
    (c >= 0x61 && c <= 0x7A) ||
    c == 0x2D ||
    c == 0x5F ||
    c == 0x2B ||
    c == 0x2F ||
    c == 0x3D ||
    c == 0x3A;

/// See [SakoPayload.parse].
SakoPayload parseAnyText(String text) {
  final clean = stripInvisible(text);
  final scans = scanFrames(clean);
  if (scans.isNotEmpty) {
    final asm = SakoAssembler()..add(clean);
    if (!asm.isComplete) {
      // Report the most useful problem: a damaged part beats "missing".
      final errs = [
        for (final s in scans)
          if (s.error != null) s.error!,
      ];
      final checksum = errs.whereType<SakoChecksumError>();
      if (checksum.isNotEmpty) throw checksum.first;
      if (asm.progress.total == 0 && errs.isNotEmpty) throw errs.first;
      final p = asm.progress;
      throw SakoIncomplete(missing: p.missing, total: p.total);
    }
    return asm.take();
  }
  final t = _tokenStart.firstMatch(clean);
  if (t != null) {
    final pieces = collectPieces(clean, t.start, clean.length, _isTokenChar);
    return SakoToken(
      _bestJoin(pieces, 'cashuB'),
      type: SakoPayloadType.rawToken,
    );
  }
  final r = _requestStart.firstMatch(clean);
  if (r != null) {
    final pieces = collectPieces(clean, r.start, clean.length, _isTokenChar);
    return SakoRequest(_bestJoin(pieces, 'creqA'));
  }
  throw const SakoFormatError('no Sako frame, Cashu token or request found');
}

/// A raw token may be wrapped over several lines, and may be followed by
/// more text. For base64url-CBOR strings (`cashuB`, `creqA`) the right end is
/// the longest join of pieces that decodes to exactly one CBOR item; for
/// anything else only the first piece is taken.
String _bestJoin(List<String> pieces, String cborPrefix) {
  for (var k = pieces.length; k > 1; k--) {
    final candidate = pieces.take(k).join();
    final body = candidate.replaceFirst('cashu:', '');
    if (!body.startsWith(cborPrefix)) break;
    final bytes = decodeBase64Url(body.substring(cborPrefix.length));
    if (bytes == null) continue;
    try {
      decodeCbor(bytes);
      return candidate;
    } on CborFormatException {
      continue;
    }
  }
  return pieces.first;
}
