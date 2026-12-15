/// Sako text frames (spec section 4.4, as decided in week 2).
///
/// ```
/// one-frame message:   SAKO1.<payload>.<fcs>
/// part i of n (n>=2):  SAKO1.<id>.<i>.<n>.<chunk>.<fcs>
/// ```
///
/// * `SAKO1`: magic and frame-format version (accepted in any letter case).
/// * `<id>`: 4 random base64url characters (24 bits) tying parts together.
///   Not secret, not an identifier of the sender.
/// * `<i>`/`<n>`: 1-based part number and part count in decimal without
///   leading zeros, `2 <= n <= 99`.
/// * `<payload>`/`<chunk>`: the base64url (unpadded) payload text, or a
///   slice of it. Concatenating the chunks of parts 1..n gives the payload.
/// * `<fcs>`: CRC-16/CCITT-FALSE of the ASCII text before the last `.`
///   (with the magic written as `SAKO1`), as 3 base64url characters.
///
/// Every character is in the GSM-7 basic table (one septet each).
library;

import 'dart:convert';

import 'base64url.dart';
import 'checksum.dart';
import 'errors.dart';

/// Magic and frame-format version at the start of every frame.
const String frameMagic = 'SAKO1';

/// Maximum number of parts in one transfer (part numbers have 1-2 digits).
const int maxFrames = 99;

/// Overhead of a one-frame message: `SAKO1.` + `.` + 3-char checksum.
const int singleFrameOverhead = 10;

/// One parsed, checksum-verified frame.
final class SakoFrame {
  /// Creates a frame record. [transferId] is null for a one-frame message.
  const SakoFrame({
    required this.transferId,
    required this.index,
    required this.total,
    required this.chunk,
  });

  /// 4-character transfer id, or null for a one-frame message.
  final String? transferId;

  /// 1-based part number.
  final int index;

  /// Total number of parts (1 for a one-frame message).
  final int total;

  /// The payload text slice carried by this frame.
  final String chunk;

  /// The canonical frame text (what the sender typed into the SMS).
  String get text => buildFrame(
    transferId: transferId,
    index: index,
    total: total,
    chunk: chunk,
  );

  /// Does not reveal the chunk (part of a bearer token).
  @override
  String toString() =>
      'SakoFrame(${transferId ?? 'single'}, $index/$total, '
      '${chunk.length} chars)';
}

/// Builds frame text. For `total == 1` [transferId] must be null.
String buildFrame({
  required String? transferId,
  required int index,
  required int total,
  required String chunk,
}) {
  final core =
      total == 1
          ? '$frameMagic.$chunk'
          : '$frameMagic.$transferId.$index.$total.$chunk';
  return '$core.${frameChecksum(core)}';
}

/// The 3-character frame checksum of [core] (frame text before the last `.`).
String frameChecksum(String core) =>
    encode18Bits(crc16CcittFalse(ascii.encode(core)));

/// Splits base64url [payloadText] into frames of at most [maxChars]
/// characters each (one-frame format if it fits). Throws [SakoTooLarge].
List<String> splitIntoFrames(
  String payloadText, {
  required int maxChars,
  required String transferId,
}) {
  if (payloadText.length + singleFrameOverhead <= maxChars) {
    return [
      buildFrame(transferId: null, index: 1, total: 1, chunk: payloadText),
    ];
  }
  for (var digits = 1; digits <= 2; digits++) {
    // SAKO1. + id(4) + . + i + . + n + . + chunk + . + fcs(3)
    final chunkSize = maxChars - (17 + 2 * digits);
    final n = (payloadText.length + chunkSize - 1) ~/ chunkSize;
    if (n.toString().length > digits) continue;
    return [
      for (var i = 0; i < n; i++)
        buildFrame(
          transferId: transferId,
          index: i + 1,
          total: n,
          chunk: payloadText.substring(
            i * chunkSize,
            (i + 1) * chunkSize > payloadText.length
                ? payloadText.length
                : (i + 1) * chunkSize,
          ),
        ),
    ];
  }
  final chunkSize = maxChars - 21;
  throw SakoTooLarge(
    frames: (payloadText.length + chunkSize - 1) ~/ chunkSize,
    max: maxFrames,
  );
}

// ---------------------------------------------------------------------------
// Extraction from pasted text
// ---------------------------------------------------------------------------

/// `SAKO1.` in any case, not glued to a preceding base64url character (so a
/// payload chunk ending in "sako1" before a `.` is not mistaken for a frame
/// start).
final RegExp _frameStart = RegExp(
  r'(?<![A-Za-z0-9_-])sako1\.',
  caseSensitive: false,
);

final RegExp _b64 = RegExp(r'^[A-Za-z0-9_-]+$');
final RegExp _decimal = RegExp(r'^[1-9][0-9]?$');
final RegExp _transferId = RegExp(r'^[A-Za-z0-9_-]{4}$');

/// Characters dropped before matching: zero-width spaces/joiners, BOM, soft
/// hyphen and word joiner (some apps insert these when wrapping).
final RegExp _invisible = RegExp('[­​-‍⁠﻿]');

bool _isSpace(int c) =>
    c == 0x20 ||
    c == 0x09 ||
    c == 0x0A ||
    c == 0x0D ||
    c == 0x0B ||
    c == 0x0C ||
    c == 0xA0 ||
    c == 0x2028 ||
    c == 0x2029 ||
    c == 0x3000 ||
    (c >= 0x2000 && c <= 0x200A) ||
    c == 0x202F ||
    c == 0x205F;

bool _isFrameChar(int c) =>
    (c >= 0x30 && c <= 0x39) ||
    (c >= 0x41 && c <= 0x5A) ||
    (c >= 0x61 && c <= 0x7A) ||
    c == 0x2D ||
    c == 0x5F ||
    c == 0x2E;

/// Collects the run of [allowed] characters starting at [start] in [text],
/// skipping whitespace (line wraps) and `>` quote markers at line starts,
/// and stopping at any other character or at [end].
String collectRun(
  String text,
  int start,
  int end,
  bool Function(int c) allowed,
) => collectPieces(text, start, end, allowed).join();

/// Like [collectRun], but returns the whitespace-separated pieces, so a
/// caller can decide where a token really ends.
List<String> collectPieces(
  String text,
  int start,
  int end,
  bool Function(int c) allowed,
) {
  final pieces = <String>[];
  final sb = StringBuffer();
  var lineStart = false;
  void cut() {
    if (sb.isNotEmpty) pieces.add(sb.toString());
    sb.clear();
  }

  for (var i = start; i < end; i++) {
    final c = text.codeUnitAt(i);
    if (c == 0x0A || c == 0x0D) {
      lineStart = true;
      cut();
      continue;
    }
    if (_isSpace(c)) {
      cut();
      continue;
    }
    if (lineStart && c == 0x3E) continue; // "> " e-mail style quoting
    lineStart = false;
    if (!allowed(c)) break;
    sb.writeCharCode(c);
  }
  cut();
  return pieces;
}

/// A frame found in text: either a verified [frame] or an [error].
final class FrameScan {
  /// Creates a scan result; exactly one of [frame] and [error] is set.
  const FrameScan({this.frame, this.error});

  /// The verified frame.
  final SakoFrame? frame;

  /// Why the candidate was rejected.
  final SakoException? error;
}

/// Removes characters some apps insert invisibly.
String stripInvisible(String text) => text.replaceAll(_invisible, '');

/// Finds every `SAKO1.` frame in [text] (a pasted block, an SMS body or a
/// link) and verifies each one's checksum.
List<FrameScan> scanFrames(String text) {
  final clean = stripInvisible(text);
  final starts = _frameStart.allMatches(clean).map((m) => m.start).toList();
  return [
    for (var k = 0; k < starts.length; k++)
      _parseCandidate(
        collectRun(
          clean,
          starts[k],
          k + 1 < starts.length ? starts[k + 1] : clean.length,
          _isFrameChar,
        ),
      ),
  ];
}

/// Every frame found in a piece of text, for apps that track several
/// transfers at once (see [findSakoFrames]).
final class SakoFrameScan {
  /// Creates a scan result.
  SakoFrameScan({
    required List<SakoFrame> frames,
    required List<SakoException> errors,
  }) : frames = List.unmodifiable(frames),
       errors = List.unmodifiable(errors);

  /// Checksum-verified frames, in the order they appear in the text. May
  /// hold frames of several transfers, and the same frame more than once.
  final List<SakoFrame> frames;

  /// Problems with candidates that were not accepted: [SakoChecksumError]
  /// (damaged part) or [SakoFormatError]. Empty if the text has no `SAKO1.`
  /// at all.
  final List<SakoException> errors;
}

/// Finds and verifies every Sako frame in [text] (an SMS body, a pasted
/// block or a link), with the same paste rules as [SakoAssembler.add], but
/// without choosing a transfer. Group the frames by
/// [SakoFrame.transferId] and [SakoFrame.total], and feed each group's
/// [SakoFrame.text]s to its own [SakoAssembler]. Never throws for bad input.
SakoFrameScan findSakoFrames(String text) {
  final frames = <SakoFrame>[];
  final errors = <SakoException>[];
  for (final s in scanFrames(text)) {
    if (s.frame != null) {
      frames.add(s.frame!);
    } else {
      errors.add(s.error!);
    }
  }
  return SakoFrameScan(frames: frames, errors: errors);
}

FrameScan _parseCandidate(String raw) {
  // Normalise the magic's letter case; everything else is case-sensitive.
  final s = frameMagic + raw.substring(frameMagic.length);
  final f = s.split('.');
  FrameScan bad(String why) => FrameScan(error: SakoFormatError(why));

  final bool multi =
      f.length >= 6 &&
      f[1].length == 4 &&
      RegExp(r'^[0-9]+$').hasMatch(f[2]) &&
      RegExp(r'^[0-9]+$').hasMatch(f[3]);
  final String core;
  final String fcsField;
  String? id;
  var index = 1;
  var total = 1;
  final String chunk;
  if (multi) {
    id = f[1];
    if (!_transferId.hasMatch(id)) return bad('bad transfer id');
    if (!_decimal.hasMatch(f[2]) || !_decimal.hasMatch(f[3])) {
      return bad('bad part number');
    }
    index = int.parse(f[2]);
    total = int.parse(f[3]);
    if (total < 2 || index > total) return bad('bad part number');
    chunk = f[4];
    fcsField = f[5];
    core = '$frameMagic.$id.$index.$total.$chunk';
  } else {
    if (f.length < 3) return bad('truncated frame');
    chunk = f[1];
    fcsField = f[2];
    core = '$frameMagic.$chunk';
  }
  if (chunk.isEmpty || !_b64.hasMatch(chunk)) return bad('bad frame data');
  // Anything glued after the 3 checksum characters (e.g. the next word of
  // the message after a removed line break) is ignored.
  if (fcsField.length < 3) return bad('truncated frame');
  final fcs = fcsField.substring(0, 3);
  if (fcs != frameChecksum(core)) {
    return FrameScan(error: SakoChecksumError(frameIndex: index));
  }
  return FrameScan(
    frame: SakoFrame(transferId: id, index: index, total: total, chunk: chunk),
  );
}
