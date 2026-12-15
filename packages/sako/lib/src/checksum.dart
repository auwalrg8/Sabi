/// Checksums used by Sako. Neither is a security feature: they detect
/// accidental damage and mixed-up parts, not tampering.
///
/// * Whole payload: **CRC-32/ISO-HDLC** (the zlib/PNG CRC; polynomial
///   0x04C11DB7 reflected, init and xor-out 0xFFFFFFFF; check value
///   `0xCBF43926` for ASCII `123456789`), appended big-endian as the last 4
///   payload bytes.
/// * Each text frame: **CRC-16/CCITT-FALSE** (polynomial 0x1021, init 0xFFFF,
///   not reflected, no xor-out; check value `0x29B1`) of the frame text before
///   the checksum, written as 3 base64url characters.
library;

import 'dart:typed_data';

final Uint32List _crc32Table = () {
  final table = Uint32List(256);
  for (var n = 0; n < 256; n++) {
    var c = n;
    for (var k = 0; k < 8; k++) {
      c = (c & 1) != 0 ? 0xEDB88320 ^ (c >>> 1) : c >>> 1;
    }
    table[n] = c;
  }
  return table;
}();

/// CRC-32/ISO-HDLC of [bytes] (same as zlib `crc32`).
int crc32(List<int> bytes, [int start = 0, int? end]) {
  var c = 0xFFFFFFFF;
  final stop = end ?? bytes.length;
  for (var i = start; i < stop; i++) {
    c = _crc32Table[(c ^ bytes[i]) & 0xFF] ^ (c >>> 8);
  }
  return (c ^ 0xFFFFFFFF) & 0xFFFFFFFF;
}

/// CRC-16/CCITT-FALSE of [bytes].
int crc16CcittFalse(List<int> bytes) {
  var c = 0xFFFF;
  for (final b in bytes) {
    c ^= (b & 0xFF) << 8;
    for (var k = 0; k < 8; k++) {
      c = (c & 0x8000) != 0 ? ((c << 1) ^ 0x1021) : (c << 1);
      c &= 0xFFFF;
    }
  }
  return c;
}
