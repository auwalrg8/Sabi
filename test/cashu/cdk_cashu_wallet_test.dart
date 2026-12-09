import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/features/cashu/bridge/generated/api/ecash.dart'
    as ffi;
import 'package:sabi_wallet/features/cashu/data/cdk_cashu_wallet.dart';
import 'package:sabi_wallet/features/cashu/domain/cashu_wallet.dart';

/// Stand-in for the Rust opaque wallet; no native library needed.
class _FakeFfiWallet implements ffi.EcashWallet {
  ffi.EcashError? error;

  @override
  String get mintUrl => 'https://testnut.cashudevkit.org';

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
      final w = CdkCashuWallet(_FakeFfiWallet());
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
      final w = CdkCashuWallet(fake);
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
      final w = CdkCashuWallet(_FakeFfiWallet());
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
      final w = CdkCashuWallet(
        _FakeFfiWallet(),
        decoder: (t) {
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
}
