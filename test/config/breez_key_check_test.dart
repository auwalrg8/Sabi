import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/config/breez_key_check.dart';
import 'package:sabi_wallet/features/onboarding/domain/wallet_creation_error.dart';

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
  group('BreezKeyCheck', () {
    test('a whole DER-shaped key passes', () {
      expect(BreezKeyCheck.problem(_fakeKey(bodyLen: 371)), isNull);
    });

    test('a key cut to 65 characters is reported as cut short', () {
      final cut = _fakeKey(bodyLen: 371, cutTo: 65);
      expect(cut.length, 65);
      final p = BreezKeyCheck.problem(cut);
      expect(p, contains('cut short'));
      expect(p, contains('65 characters'));
      expect(p, isNot(contains(cut)));
    });

    test('empty and non-base64 keys are reported', () {
      expect(BreezKeyCheck.problem(''), contains('empty'));
      expect(BreezKeyCheck.problem('abc def'), contains('not plain base64'));
    });

    test('a key that is not DER shaped is left to the SDK', () {
      expect(BreezKeyCheck.problem('QUJDREVGR0hJSktMTU5PUA=='), isNull);
    });
  });

  group('WalletCreationFailure', () {
    test('a key problem says so, in plain words', () {
      final f = WalletCreationFailure.from(WalletKeyException('cut short'));
      expect(f.userMessage, contains('no valid wallet key'));
      expect(f.detail, contains('WalletKeyException'));
    });

    test('a missing bridge is its own message', () {
      final f = WalletCreationFailure.from(
        StateError('Error creating wallet: Rust bridge not initialized.'),
      );
      expect(f.userMessage, contains('wallet engine'));
    });

    test('anything else keeps the old network message, with detail', () {
      final f = WalletCreationFailure.from(Exception('socket closed'));
      expect(f.userMessage, contains('Check your internet connection'));
      expect(f.detail, contains('socket closed'));
    });
  });
}
