import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/features/cashu/bridge/generated/api/ecash.dart'
    as ffi;
import 'package:sabi_wallet/features/cashu/data/cdk_cashu_wallet.dart';
import 'package:sabi_wallet/features/cashu/data/ecash_bootstrap.dart';
import 'package:sabi_wallet/features/cashu/domain/cashu_wallet.dart';

/// Stand-in for the Rust opaque wallet; no native library needed.
class _FakeFfiWallet implements ffi.EcashWallet {
  _FakeFfiWallet([this.mintUrl = 'https://testnut.cashudevkit.org']);

  ffi.EcashError? error;
  final List<(String, List<String>)> forMintCalls = [];

  @override
  final String mintUrl;

  @override
  ffi.EcashWallet forMint({
    required String mintUrl,
    required List<String> allowedMints,
  }) {
    forMintCalls.add((mintUrl, allowedMints));
    if (!allowedMints.contains(mintUrl)) {
      throw const ffi.EcashError(code: 'mintNotAllowed', message: 'm');
    }
    return _FakeFfiWallet(mintUrl);
  }

  @override
  Future<BigInt> balance() async {
    if (error != null) throw error!;
    return BigInt.from(42);
  }

  @override
  Future<ffi.EcashMintQuote> mintQuote({required BigInt amountSats}) async =>
      ffi.EcashMintQuote(
        id: 'q1',
        request: 'lnbc1',
        amountSats: amountSats,
        state: ffi.EcashMintQuoteState.paid,
        expiryUnix: BigInt.from(1700000000),
      );

  @override
  Future<String> sendToken({required BigInt amountSats}) async {
    if (error != null) throw error!;
    return 'cashuBxyz';
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('mapEcashError', () {
    test('maps Rust codes to CashuErrorCode', () {
      const cases = {
        'mintNotAllowed': CashuErrorCode.mintNotAllowed,
        'network': CashuErrorCode.network,
        'internal': CashuErrorCode.unknown,
        'tokenAlreadySpent': CashuErrorCode.tokenAlreadySpent,
        'insufficientBalance': CashuErrorCode.insufficientBalance,
        'quoteNotPaid': CashuErrorCode.quoteNotPaid,
        'somethingNew': CashuErrorCode.unknown,
      };
      cases.forEach((rust, dart) {
        final e = mapEcashError(ffi.EcashError(code: rust, message: 'm'));
        expect(e.code, dart, reason: rust);
        expect(e.message, 'm');
      });
    });
  });

  group('CdkCashuWallet', () {
    test('converts FFI types', () async {
      final w = CdkCashuWallet(_FakeFfiWallet(), allowedMints: () => const []);
      expect(w.mintUrl, 'https://testnut.cashudevkit.org');
      expect(await w.balance(), 42);
      final q = await w.mintQuote(100);
      expect(q.amountSats, 100);
      expect(q.state, MintQuoteState.paid);
      expect(q.expiry, DateTime.fromMillisecondsSinceEpoch(1700000000000));
    });

    test('turns EcashError into CashuException', () async {
      final fake =
          _FakeFfiWallet()
            ..error = const ffi.EcashError(
              code: 'mintNotAllowed',
              message: 'https://evil.example',
            );
      final w = CdkCashuWallet(fake, allowedMints: () => const []);
      await expectLater(
        w.balance(),
        throwsA(
          isA<CashuException>().having(
            (e) => e.code,
            'code',
            CashuErrorCode.mintNotAllowed,
          ),
        ),
      );
    });

    test('rejects non-positive amounts before calling Rust', () {
      final w = CdkCashuWallet(_FakeFfiWallet(), allowedMints: () => const []);
      expect(
        w.sendToken(0),
        throwsA(
          isA<CashuException>().having(
            (e) => e.code,
            'code',
            CashuErrorCode.invalidAmount,
          ),
        ),
      );
    });

    test('decodeToken uses the decoder and maps its errors', () async {
      final seen = <List<String>>[];
      var list = ['https://testnut.cashudevkit.org'];
      final w = CdkCashuWallet(
        _FakeFfiWallet(),
        allowedMints: () => list,
        decoder: (t, allowed) {
          seen.add(allowed);
          if (t == 'bad') {
            throw const ffi.EcashError(code: 'invalidToken', message: 'x');
          }
          return ffi.EcashTokenSummary(
            amountSats: BigInt.from(21),
            mintUrl: 'https://testnut.cashudevkit.org',
            mintAllowed: true,
          );
        },
      );
      final info = await w.decodeToken('cashuB…');
      expect(info.amountSats, 21);
      expect(info.mintAllowed, isTrue);
      expect(seen.single, ['https://testnut.cashudevkit.org']);
      // The current list is read on every decode (mints added later count).
      list = [...list, 'https://mint.example.com'];
      await w.decodeToken('cashuB…');
      expect(seen.last, [
        'https://testnut.cashudevkit.org',
        'https://mint.example.com',
      ]);
      expect(
        w.decodeToken('bad'),
        throwsA(
          isA<CashuException>().having(
            (e) => e.code,
            'code',
            CashuErrorCode.invalidToken,
          ),
        ),
      );
    });
  });

  group('CdkEcashWalletOpener', () {
    test('opens other mints with forMint and the user allow-list', () async {
      final root = _FakeFfiWallet();
      var list = [
        'https://testnut.cashudevkit.org',
        'https://mint.example.com',
      ];
      final opener = CdkEcashWalletOpener.withRoot(
        root,
        () => list,
        rootUrl: 'https://testnut.cashudevkit.org',
      );

      final testnut = await opener.open(
        'https://TESTNUT.cashudevkit.org/',
        list,
      );
      expect(identical(testnut, opener.root), isTrue);
      expect(root.forMintCalls, isEmpty);

      final other = await opener.open('https://mint.example.com', list);
      expect(other.mintUrl, 'https://mint.example.com');
      expect(root.forMintCalls.single.$1, 'https://mint.example.com');
      expect(root.forMintCalls.single.$2, list);

      list = ['https://testnut.cashudevkit.org'];
      expect(
        opener.open('https://mint.example.com', list),
        throwsA(
          isA<CashuException>().having(
            (e) => e.code,
            'code',
            CashuErrorCode.mintNotAllowed,
          ),
        ),
      );
    });
  });
}
