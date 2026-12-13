import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/features/cashu/domain/ecash_mints.dart';

const _a = 'https://mint.example.com';
const _b = 'https://other-mint.example.com/Bitcoin';

const _builtIns = [
  'https://mint.minibits.cash/Bitcoin',
  'https://kashu.me',
  'https://mint.cashu.chat',
];

void main() {
  group('EcashMintList', () {
    test('starts with the built-in mints, Minibits the default', () {
      final l = EcashMintList.initial();
      expect(l.allowList, _builtIns);
      expect(l.activeUrl, 'https://mint.minibits.cash/Bitcoin');
      expect(EcashMintList.defaultMintUrl, EcashMintList.minibitsUrl);
      expect([for (final m in l.mints) m.name], [
        'Minibits',
        'Kashu',
        'cashu.chat',
      ]);
      expect(l.mints.every((m) => m.isBuiltIn), isTrue);
      expect(l.active.profile.isTestMint, isFalse);
      expect(l.isDefault('https://MINT.minibits.cash/Bitcoin/'), isTrue);
    });

    test('adds, dedupes, switches and removes mints', () {
      var l = EcashMintList.initial().withMint(
        const EcashMint(url: _a, name: 'A'),
      );
      l = l.withMint(const EcashMint(url: '$_b/', name: 'B'), makeActive: true);
      expect(l.allowList, [..._builtIns, _a, _b]);
      expect(l.activeUrl, _b);
      expect(l.find(_a)!.isBuiltIn, isFalse);

      // Same mint again (different case/slash): replaced, not duplicated.
      l = l.withMint(
        const EcashMint(url: 'HTTPS://MINT.example.com/', name: 'A2'),
      );
      expect(l.allowList, hasLength(5));
      expect(l.find(_a)!.name, 'A2');

      l = l.withActive('https://mint.example.com/');
      expect(l.activeUrl, _a);
      expect(
        () => l.withActive('https://nope.example.com'),
        throwsArgumentError,
      );

      // The default mint can't be removed; others can.
      expect(() => l.withoutMint(_a), throwsArgumentError);
      l = l.withActive(EcashMintList.minibitsUrl).withoutMint(_a);
      expect(l.allowList, [..._builtIns, _b]);
      expect(l.activeUrl, EcashMintList.minibitsUrl);
    });

    test('a removed built-in mint stays removed until added again', () {
      var l = EcashMintList.initial().withoutMint(EcashMintList.kashuUrl);
      expect(l.contains(EcashMintList.kashuUrl), isFalse);
      expect(l.removedBuiltIns, {'https://kashu.me'});

      final back = EcashMintList.decode(l.encode());
      expect(back.contains(EcashMintList.kashuUrl), isFalse);

      l = back.withMint(const EcashMint(url: 'https://kashu.me', name: 'K'));
      expect(l.contains(EcashMintList.kashuUrl), isTrue);
      expect(l.removedBuiltIns, isEmpty);
      // Built-ins keep their place and name.
      expect(l.allowList, _builtIns);
      expect(l.find(EcashMintList.kashuUrl)!.name, 'Kashu');
    });

    test('invalid user URLs never get into the list', () {
      final l = EcashMintList.from(const [
        EcashMint(url: 'http://mint.example.com', name: 'x'),
        EcashMint(url: 'https://192.168.1.2', name: 'x'),
        EcashMint(url: 'https://u:p@mint.example.com', name: 'x'),
        EcashMint(url: _a, name: 'ok'),
      ], active: 'http://mint.example.com');
      expect(l.allowList, [..._builtIns, _a]);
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
        expect(EcashMintList.decode(junk).allowList, _builtIns, reason: junk);
      }
    });

    test('beta (v1) lists keep the test mint and user mints, default '
        'moves to Minibits', () {
      const v1 =
          '{"version":1,"active":"https://mint.example.com",'
          '"mints":[{"url":"https://mint.example.com","name":"A"}]}';
      final l = EcashMintList.decode(v1);
      expect(l.allowList, [..._builtIns, EcashMintList.testMintUrl, _a]);
      expect(l.activeUrl, EcashMintList.minibitsUrl);
      expect(l.find(EcashMintList.testMintUrl)!.profile.isTestMint, isTrue);
      // Saved again as version 2, the user's later choice sticks.
      final v2 = EcashMintList.decode(l.withActive(_a).encode());
      expect(v2.activeUrl, _a);
      expect(v2.contains(EcashMintList.testMintUrl), isTrue);
    });
  });
}
