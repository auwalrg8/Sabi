import 'dart:convert';

import 'package:bech32/bech32.dart';

/// NIP-19 `naddr` encoding for addressable events (e.g. a NIP-99 listing).
///
/// TLV layout: 0 = `d` identifier (UTF-8), 1 = relay URL (UTF-8, optional,
/// repeatable), 2 = author pubkey (32 bytes), 3 = kind (32-bit big-endian).
class Naddr {
  Naddr._();

  /// naddr strings are longer than the 90-character BIP-173 limit.
  static const int _maxLength = 5000;

  /// Returns `naddr1…`, or null if [pubkeyHex] is not 64 hex characters.
  static String? encode({
    required String identifier,
    required String pubkeyHex,
    required int kind,
    List<String> relays = const [],
  }) {
    if (!RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(pubkeyHex)) return null;
    final bytes = <int>[];
    void tlv(int type, List<int> value) {
      if (value.length > 255) return; // TLV length is one byte
      bytes
        ..add(type)
        ..add(value.length)
        ..addAll(value);
    }

    tlv(0, utf8.encode(identifier));
    for (final r in relays) {
      tlv(1, utf8.encode(r));
    }
    tlv(2, [
      for (var i = 0; i < 64; i += 2)
        int.parse(pubkeyHex.substring(i, i + 2), radix: 16),
    ]);
    tlv(3, [
      (kind >> 24) & 0xff,
      (kind >> 16) & 0xff,
      (kind >> 8) & 0xff,
      kind & 0xff,
    ]);
    final words = _convertBits(bytes, 8, 5, true);
    if (words == null) return null;
    return const Bech32Codec().encode(Bech32('naddr', words), _maxLength);
  }

  /// Decodes an `naddr1…` string. Returns null when invalid.
  static ({String identifier, String pubkeyHex, int kind, List<String> relays})?
  decode(String naddr) {
    try {
      final decoded = const Bech32Codec().decode(naddr, _maxLength);
      if (decoded.hrp != 'naddr') return null;
      final bytes = _convertBits(decoded.data, 5, 8, false);
      if (bytes == null) return null;
      String? identifier;
      String? pubkey;
      int? kind;
      final relays = <String>[];
      var i = 0;
      while (i + 2 <= bytes.length) {
        final type = bytes[i];
        final len = bytes[i + 1];
        if (i + 2 + len > bytes.length) return null;
        final value = bytes.sublist(i + 2, i + 2 + len);
        switch (type) {
          case 0:
            identifier = utf8.decode(value);
          case 1:
            relays.add(utf8.decode(value));
          case 2:
            pubkey =
                value.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
          case 3:
            kind =
                (value[0] << 24) | (value[1] << 16) | (value[2] << 8) | value[3];
        }
        i += 2 + len;
      }
      if (identifier == null || pubkey == null || kind == null) return null;
      return (
        identifier: identifier,
        pubkeyHex: pubkey,
        kind: kind,
        relays: relays,
      );
    } catch (_) {
      return null;
    }
  }

  static List<int>? _convertBits(
    List<int> data,
    int fromBits,
    int toBits,
    bool pad,
  ) {
    var acc = 0;
    var bits = 0;
    final out = <int>[];
    final maxv = (1 << toBits) - 1;
    for (final value in data) {
      if (value < 0 || (value >> fromBits) != 0) return null;
      acc = (acc << fromBits) | value;
      bits += fromBits;
      while (bits >= toBits) {
        bits -= toBits;
        out.add((acc >> bits) & maxv);
      }
    }
    if (pad) {
      if (bits > 0) out.add((acc << (toBits - bits)) & maxv);
    } else if (bits >= fromBits || ((acc << (toBits - bits)) & maxv) != 0) {
      return null;
    }
    return out;
  }
}
