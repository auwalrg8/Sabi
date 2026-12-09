import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/features/cashu/domain/ecash_mints.dart';

const _a = 'https://mint.example.com';
const _b = 'https://other-mint.example.com/Bitcoin';

void main() {
  group('EcashMintList', () {
    test('starts with the test mint, active', () {
      final l = EcashMintList.initial();
      expect(l.allowList, ['https://testnut.cashudevkit.org']);
      expect(l.activeUrl, EcashMintList.defaultMintUrl);
      expect(l.active.profile.isTestMint, isTrue);
    });

    test('adds, dedupes, switches and removes mints', () {
      var l = EcashMintList.initial().withMint(
        const EcashMint(url: _a, name: 'A'),
      );
      l = l.withMint(const EcashMint(url: '$_b/', name: 'B'), makeActive: true);
      expect(l.allowList, [EcashMintList.defaultMintUrl, _a, _b]);
      expect(l.activeUrl, _b);
      expect(l.active.profile.isTestMint, isFalse);

      // Same mint again (different case/slash): replaced, not duplicated.
      l = l.withMint(
        const EcashMint(url: 'HTTPS://MINT.example.com/', name: 'A2'),
      );
      expect(l.allowList, hasLength(3));
      expect(l.find(_a)!.name, 'A2');

      l = l.withActive('https://mint.example.com/');
      expect(l.activeUrl, _a);
      expect(
        () => l.withActive('https://nope.example.com'),
        throwsArgumentError,
      );

      // Removing the active mint falls back to the test mint.
      l = l.withoutMint(_a);
      expect(l.allowList, [EcashMintList.defaultMintUrl, _b]);
      expect(l.activeUrl, EcashMintList.defaultMintUrl);
      expect(
        () => l.withoutMint('https://testnut.cashudevkit.org/'),
        throwsArgumentError,
      );
    });

    test('invalid user URLs never get into the list', () {
      final l = EcashMintList.from(const [
        EcashMint(url: 'http://mint.example.com', name: 'x'),
        EcashMint(url: 'https://192.168.1.2', name: 'x'),
        EcashMint(url: 'https://u:p@mint.example.com', name: 'x'),
        EcashMint(url: _a, name: 'ok'),
      ], active: 'http://mint.example.com');
      expect(l.allowList, [EcashMintList.defaultMintUrl, _a]);
      expect(l.activeUrl, EcashMintList.defaultMintUrl);
    });

    test('encode/decode round trip; junk decodes to the default', () {
      final l = EcashMintList.initial()
          .withMint(EcashMint(url: _a, name: 'A', addedAt: DateTime.utc(2026)))
          .withMint(const EcashMint(url: _b, name: 'B'), makeActive: true);
      final back = EcashMintList.decode(l.encode());
      expect(back.allowList, l.allowList);
      expect(back.activeUrl, _b);
      expect(back.find(_a)!.addedAt, DateTime.utc(2026));
      for (final junk in [null, '', '{', '[]', '{"mints": 5}']) {
        expect(EcashMintList.decode(junk).allowList, [
          EcashMintList.defaultMintUrl,
        ], reason: junk);
      }
    });
  });
}
