/// A deliberately small CBOR (RFC 8949) reader/writer: just enough for
/// Cashu V4 tokens. Definite lengths only; no tags, no floats.
///
/// The writer always produces the shortest ("preferred") header encoding, as
/// serde/ciborium (CDK) and cbor-x (cashu-ts) do. Callers that need exact
/// bytes re-encode and compare, so any input this writer would not reproduce
/// byte for byte is detected rather than silently changed.
library;

import 'dart:convert';
import 'dart:typed_data';

/// A decoded CBOR data item.
sealed class Cbor {
  const Cbor();
}

/// Unsigned integer (major type 0), up to 2^64 - 1.
final class CborUint extends Cbor {
  /// Creates an unsigned integer item.
  CborUint(this.value) : assert(!value.isNegative);

  /// Creates an unsigned integer item from a non-negative [int].
  CborUint.int(int v) : value = BigInt.from(v);

  /// The value.
  final BigInt value;
}

/// Negative integer (major type 1): the value is `-1 - n`.
final class CborNegInt extends Cbor {
  /// Creates the item encoding `-1 - n`.
  CborNegInt(this.n);

  /// The encoded magnitude minus one.
  final BigInt n;
}

/// Byte string (major type 2).
final class CborBytes extends Cbor {
  /// Creates a byte string item.
  CborBytes(this.bytes);

  /// The bytes.
  final Uint8List bytes;
}

/// Text string (major type 3).
final class CborText extends Cbor {
  /// Creates a text item.
  CborText(this.text);

  /// The text.
  final String text;
}

/// Array (major type 4).
final class CborArray extends Cbor {
  /// Creates an array item.
  CborArray(this.items);

  /// The items.
  final List<Cbor> items;
}

/// Map (major type 5). Entry order is kept exactly as encoded.
final class CborMap extends Cbor {
  /// Creates a map item.
  CborMap(this.entries);

  /// Entries in encoded order.
  final List<MapEntry<Cbor, Cbor>> entries;

  /// Keys if every key is text, else null.
  List<String>? get textKeys {
    final keys = <String>[];
    for (final e in entries) {
      final k = e.key;
      if (k is! CborText) return null;
      keys.add(k.text);
    }
    return keys;
  }

  /// The value for text key [key], or null.
  Cbor? operator [](String key) {
    for (final e in entries) {
      final k = e.key;
      if (k is CborText && k.text == key) return e.value;
    }
    return null;
  }
}

/// Simple value (major type 7): false (20), true (21), null (22),
/// undefined (23).
final class CborSimple extends Cbor {
  /// Creates a simple value item.
  const CborSimple(this.value);

  /// CBOR `null`.
  static const CborSimple nullValue = CborSimple(22);

  /// The simple value number.
  final int value;

  /// Whether this is CBOR `null`.
  bool get isNull => value == 22;
}

/// Thrown for CBOR this reader does not accept.
class CborFormatException implements Exception {
  /// Creates the exception.
  const CborFormatException(this.reason);

  /// Why decoding failed (no data contents).
  final String reason;

  @override
  String toString() => 'CborFormatException: $reason';
}

const int _maxDepth = 16;

/// Decodes exactly one CBOR item spanning all of [bytes].
Cbor decodeCbor(Uint8List bytes) {
  final r = _Reader(bytes);
  final item = r.read(0);
  if (r.pos != bytes.length) {
    throw const CborFormatException('trailing bytes');
  }
  return item;
}

/// Encodes [item] with shortest-form headers and definite lengths.
Uint8List encodeCbor(Cbor item) {
  final b = BytesBuilder(copy: false);
  _write(b, item);
  return b.takeBytes();
}

class _Reader {
  _Reader(this.bytes);
  final Uint8List bytes;
  int pos = 0;

  int _byte() {
    if (pos >= bytes.length) throw const CborFormatException('truncated');
    return bytes[pos++];
  }

  BigInt _arg(int info) {
    if (info < 24) return BigInt.from(info);
    final n = switch (info) {
      24 => 1,
      25 => 2,
      26 => 4,
      27 => 8,
      _ => throw const CborFormatException('indefinite or reserved length'),
    };
    var v = BigInt.zero;
    for (var i = 0; i < n; i++) {
      v = (v << 8) | BigInt.from(_byte());
    }
    return v;
  }

  int _len(int info) {
    final v = _arg(info);
    if (v > BigInt.from(bytes.length - pos)) {
      // Every element takes at least one byte, so a length larger than the
      // remaining input is always invalid.
      throw const CborFormatException('length exceeds input');
    }
    return v.toInt();
  }

  Uint8List _take(int n) {
    if (pos + n > bytes.length) throw const CborFormatException('truncated');
    final out = Uint8List.sublistView(bytes, pos, pos + n);
    pos += n;
    return Uint8List.fromList(out);
  }

  Cbor read(int depth) {
    if (depth > _maxDepth) throw const CborFormatException('too deep');
    final ib = _byte();
    final major = ib >> 5;
    final info = ib & 31;
    switch (major) {
      case 0:
        return CborUint(_arg(info));
      case 1:
        return CborNegInt(_arg(info));
      case 2:
        return CborBytes(_take(_len(info)));
      case 3:
        final raw = _take(_len(info));
        try {
          return CborText(const Utf8Decoder().convert(raw));
        } on FormatException {
          throw const CborFormatException('invalid UTF-8');
        }
      case 4:
        final n = _len(info);
        return CborArray([for (var i = 0; i < n; i++) read(depth + 1)]);
      case 5:
        final n = _len(info);
        return CborMap([
          for (var i = 0; i < n; i++)
            MapEntry(read(depth + 1), read(depth + 1)),
        ]);
      case 6:
        throw const CborFormatException('tags not supported');
      default:
        if (info >= 20 && info <= 23) return CborSimple(info);
        throw const CborFormatException('unsupported simple/float value');
    }
  }
}

void _head(BytesBuilder b, int major, BigInt v) {
  final m = major << 5;
  if (v < BigInt.from(24)) {
    b.addByte(m | v.toInt());
    return;
  }
  final int n;
  final int info;
  if (v < BigInt.from(0x100)) {
    n = 1;
    info = 24;
  } else if (v < BigInt.from(0x10000)) {
    n = 2;
    info = 25;
  } else if (v < BigInt.from(0x100000000)) {
    n = 4;
    info = 26;
  } else {
    n = 8;
    info = 27;
  }
  b.addByte(m | info);
  for (var i = n - 1; i >= 0; i--) {
    b.addByte(((v >> (8 * i)) & BigInt.from(0xFF)).toInt());
  }
}

void _write(BytesBuilder b, Cbor item) {
  switch (item) {
    case CborUint(:final value):
      _head(b, 0, value);
    case CborNegInt(:final n):
      _head(b, 1, n);
    case CborBytes(:final bytes):
      _head(b, 2, BigInt.from(bytes.length));
      b.add(bytes);
    case CborText(:final text):
      final raw = utf8.encode(text);
      _head(b, 3, BigInt.from(raw.length));
      b.add(raw);
    case CborArray(:final items):
      _head(b, 4, BigInt.from(items.length));
      for (final i in items) {
        _write(b, i);
      }
    case CborMap(:final entries):
      _head(b, 5, BigInt.from(entries.length));
      for (final e in entries) {
        _write(b, e.key);
        _write(b, e.value);
      }
    case CborSimple(:final value):
      b.addByte(0xE0 | value);
  }
}
