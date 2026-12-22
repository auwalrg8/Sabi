import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/config/breez_config.dart';

/// A synthetic DER-shaped key: SEQUENCE with a 2-byte length. Not a real key.
String _fakeKey({required int bodyLen, int? cutTo}) {
  final bytes = <int>[0x30, 0x82, bodyLen >> 8, bodyLen & 0xff];
  for (var i = 0; i < bodyLen; i++) {
    bytes.add((i * 7 + 3) & 0xff);
  }
  var b64 = base64.encode(bytes);
  if (cutTo != null) b64 = b64.substring(0, cutTo);
  return b64;
}

void main() {
  group('BreezConfig.usableEmbeddedKey', () {
    test('a whole embedded key is used as is', () {
      final key = _fakeKey(bodyLen: 371);
      expect(BreezConfig.usableEmbeddedKey(key), key);
    });

    test('null or empty means not set', () {
      expect(BreezConfig.usableEmbeddedKey(null), isNull);
      expect(BreezConfig.usableEmbeddedKey(''), isNull);
    });

    test('a key cut to 65 characters falls through to the Worker', () {
      final cut = _fakeKey(bodyLen: 371, cutTo: 65);
      expect(BreezConfig.usableEmbeddedKey(cut, source: 'dart-define'), isNull);
    });

    test('blank or non-base64 keys fall through', () {
      expect(BreezConfig.usableEmbeddedKey('   '), isNull);
      expect(BreezConfig.usableEmbeddedKey('not a key!'), isNull);
    });
  });
}
