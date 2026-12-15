/// Typed errors raised or reported by Sako.
///
/// Messages never contain token, proof or payload contents: only counts,
/// frame numbers, transfer ids (which are random and not secret) and reasons.
library;

/// Base type of every error Sako throws or reports.
sealed class SakoException implements Exception {
  const SakoException();

  /// Human-readable reason. Never contains token or payload contents.
  String get message;

  @override
  String toString() => '$runtimeType: $message';
}

/// The input is not a Sako frame, payload or Cashu token Sako understands.
final class SakoFormatError extends SakoException {
  /// Creates a format error with a short [reason].
  const SakoFormatError(this.reason);

  /// Why the input was rejected.
  final String reason;

  @override
  String get message => reason;
}

/// A checksum did not match.
///
/// [frameIndex] is the (unverified) 1-based part number when a single frame
/// failed its frame checksum, or `null` when the reassembled payload failed
/// its payload checksum (for example parts from two different messages).
final class SakoChecksumError extends SakoException {
  /// Creates a checksum error for one frame or (if [frameIndex] is null) for
  /// the whole payload.
  const SakoChecksumError({this.frameIndex});

  /// 1-based part number of the damaged frame, or null for the payload.
  final int? frameIndex;

  @override
  String get message =>
      frameIndex == null
          ? 'payload checksum mismatch (damaged or mixed-up parts)'
          : 'frame checksum mismatch in part $frameIndex (damaged part)';
}

/// The frame or payload declares a version this package does not support.
final class SakoUnsupportedVersion extends SakoException {
  /// Creates the error for the declared [version].
  const SakoUnsupportedVersion(this.version);

  /// The version found in the input.
  final int version;

  @override
  String get message => 'unsupported Sako version $version';
}

/// The payload type is known to the protocol but not implemented here
/// (for example type 3, sealed payloads, planned for a later version).
final class SakoUnsupportedPayload extends SakoException {
  /// Creates the error for payload [type].
  const SakoUnsupportedPayload(this.type);

  /// The payload type number (low nibble of the first payload byte).
  final int type;

  @override
  String get message => 'unsupported Sako payload type $type';
}

/// Not all parts of a multi-part message have arrived.
final class SakoIncomplete extends SakoException {
  /// Creates the error with the [missing] 1-based part numbers out of [total].
  SakoIncomplete({required List<int> missing, required this.total})
    : missing = List.unmodifiable(missing);

  /// 1-based part numbers still missing, ascending.
  final List<int> missing;

  /// Total number of parts, or 0 if no part has arrived yet.
  final int total;

  @override
  String get message =>
      total == 0
          ? 'no Sako parts received'
          : 'missing part(s) ${missing.join(', ')} of $total';
}

/// A frame belongs to a different transfer than the one being assembled.
final class SakoWrongTransfer extends SakoException {
  /// Creates the error; ids are the 4-character transfer ids, or `single`
  /// for a one-frame message (which has no id).
  const SakoWrongTransfer({required this.expected, required this.found});

  /// Transfer id being assembled.
  final String expected;

  /// Transfer id of the rejected frame.
  final String found;

  @override
  String get message =>
      'frame from another message (expected $expected, got $found)';
}

/// Two different, individually valid frames claim the same part number of
/// the same transfer. The first one is kept.
final class SakoConflictingFrame extends SakoException {
  /// Creates the error for 1-based part [frameIndex].
  const SakoConflictingFrame(this.frameIndex);

  /// 1-based part number that conflicts.
  final int frameIndex;

  @override
  String get message => 'two different versions of part $frameIndex';
}

/// Text contains characters outside the GSM 7-bit alphabet.
final class SakoNotGsmSafe extends SakoException {
  /// Creates the error for the first offending UTF-16 [offset].
  const SakoNotGsmSafe(this.offset);

  /// UTF-16 offset of the first character that is not GSM-7.
  final int offset;

  @override
  String get message => 'character at offset $offset is not GSM-7';
}

/// The payload needs more frames than the format allows.
final class SakoTooLarge extends SakoException {
  /// Creates the error: [frames] would be needed, [max] are allowed.
  const SakoTooLarge({required this.frames, required this.max});

  /// Frames the payload would need.
  final int frames;

  /// Maximum frames allowed.
  final int max;

  @override
  String get message => 'payload needs $frames parts, maximum is $max';
}
