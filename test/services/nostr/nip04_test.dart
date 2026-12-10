import 'package:flutter_test/flutter_test.dart';
import 'package:nostr_dart/nostr_dart.dart' show getPublicKey;
import 'package:sabi_wallet/features/nostr/services/nostr_service.dart';

// Fixed test keys (never used anywhere real).
const _alicePriv =
    '5c0c523f52a5b6fad39ed2403092df8cebc36318b39383bca6c00808626fab3a';
const _bobPriv =
    '4b22aa260e4acb7021e32f38a6cdf4b673c6a277755bfce287e370c924dc936d';
const _evePriv =
    '1f6a2d1cf03f1a8ad6a1f9e7b48b4c2b2f6e3e0e0b7c4d0c9a1b2c3d4e5f6a7b';

void main() {
  final alicePub = getPublicKey(_alicePriv);
  final bobPub = getPublicKey(_bobPriv);

  group('NIP-04', () {
    test('Alice -> Bob round-trips', () {
      const message = 'Sannu! Ẹ n lẹ. 1,000 sats for the airtime ⚡';
      final content = NostrService.encryptDM(
        message: message,
        senderHexPrivateKey: _alicePriv,
        receiverHexPubkey: bobPub,
      );

      expect(
        content,
        matches(RegExp(r'^[A-Za-z0-9+/=]+\?iv=[A-Za-z0-9+/=]+$')),
      );
      expect(content, isNot(contains('Sannu')));
      expect(
        NostrService.decryptDM(
          encryptedContent: content,
          senderHexPubkey: alicePub,
          receiverHexPrivateKey: _bobPriv,
        ),
        message,
      );
    });

    test('the sender can also read their own sent message', () {
      final content = NostrService.encryptDM(
        message: 'note to self',
        senderHexPrivateKey: _alicePriv,
        receiverHexPubkey: bobPub,
      );
      // ECDH is symmetric: priv(A)*pub(B) == priv(B)*pub(A).
      expect(
        NostrService.decryptDM(
          encryptedContent: content,
          senderHexPubkey: bobPub,
          receiverHexPrivateKey: _alicePriv,
        ),
        'note to self',
      );
    });

    test('uses a fresh IV each time', () {
      String enc() => NostrService.encryptDM(
        message: 'same text',
        senderHexPrivateKey: _alicePriv,
        receiverHexPubkey: bobPub,
      );
      expect(enc(), isNot(enc()));
    });

    test('a third party cannot decrypt', () {
      final content = NostrService.encryptDM(
        message: 'secret',
        senderHexPrivateKey: _alicePriv,
        receiverHexPubkey: bobPub,
      );
      final result = NostrService.decryptDM(
        encryptedContent: content,
        senderHexPubkey: alicePub,
        receiverHexPrivateKey: _evePriv,
      );
      expect(result, isNot('secret'));
    });

    test('malformed content returns null instead of throwing', () {
      expect(
        NostrService.decryptDM(
          encryptedContent: 'not-nip04',
          senderHexPubkey: alicePub,
          receiverHexPrivateKey: _bobPriv,
        ),
        isNull,
      );
    });

    test('an invalid receiver pubkey throws on encrypt', () {
      expect(
        () => NostrService.encryptDM(
          message: 'x',
          senderHexPrivateKey: _alicePriv,
          receiverHexPubkey: 'zz',
        ),
        throwsException,
      );
    });
  });
}
