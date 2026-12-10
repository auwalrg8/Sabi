import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/features/cashu/data/fake_cashu_wallet.dart';
import 'package:sabi_wallet/features/cashu/domain/cashu_wallet.dart';

Matcher throwsCashu(CashuErrorCode code) =>
    throwsA(isA<CashuException>().having((e) => e.code, 'code', code));

void main() {
  late FakeCashuWallet wallet;

  Future<void> fund(FakeCashuWallet w, int sats) async {
    final quote = await w.mintQuote(sats);
    w.simulatePayment(quote.id);
    await w.mint(quote.id);
  }

  setUp(() => wallet = FakeCashuWallet());

  group('mint', () {
    test('quote starts unpaid and minting requires payment', () async {
      final quote = await wallet.mintQuote(500);
      expect(quote.state, MintQuoteState.unpaid);
      expect(quote.amountSats, 500);
      await expectLater(
        wallet.mint(quote.id),
        throwsCashu(CashuErrorCode.quoteNotPaid),
      );
      expect(await wallet.balance(), 0);
    });

    test('paid quote mints once and credits balance', () async {
      final quote = await wallet.mintQuote(500);
      wallet.simulatePayment(quote.id);
      expect(
        (await wallet.checkMintQuote(quote.id)).state,
        MintQuoteState.paid,
      );
      expect(await wallet.mint(quote.id), 500);
      expect(await wallet.balance(), 500);
      await expectLater(
        wallet.mint(quote.id),
        throwsCashu(CashuErrorCode.quoteAlreadyIssued),
      );
      expect(await wallet.balance(), 500);
    });

    test('rejects non-positive amounts and unknown quotes', () async {
      await expectLater(
        wallet.mintQuote(0),
        throwsCashu(CashuErrorCode.invalidAmount),
      );
      await expectLater(
        wallet.mint('nope'),
        throwsCashu(CashuErrorCode.quoteNotFound),
      );
    });
  });

  group('send / receive tokens', () {
    test('token moves value between wallets on the same mint', () async {
      final ledger = FakeCashuLedger();
      final alice = FakeCashuWallet(ledger: ledger);
      final bob = FakeCashuWallet(ledger: ledger);
      await fund(alice, 1000);

      final token = await alice.sendToken(300);
      expect(token, startsWith(FakeCashuWallet.tokenPrefix));
      expect(await alice.balance(), 700);

      expect(await bob.receiveToken(token), 300);
      expect(await bob.balance(), 300);
    });

    test('a token can only be claimed once', () async {
      await fund(wallet, 100);
      final token = await wallet.sendToken(100);
      await wallet.receiveToken(token);
      await expectLater(
        wallet.receiveToken(token),
        throwsCashu(CashuErrorCode.tokenAlreadySpent),
      );
      expect(await wallet.balance(), 100);
    });

    test('cannot send more than the balance', () async {
      await fund(wallet, 50);
      await expectLater(
        wallet.sendToken(51),
        throwsCashu(CashuErrorCode.insufficientBalance),
      );
      expect(await wallet.balance(), 50);
    });

    test('rejects garbage and tokens from another mint', () async {
      await expectLater(
        wallet.receiveToken('hello'),
        throwsCashu(CashuErrorCode.invalidToken),
      );
      await expectLater(
        wallet.receiveToken('${FakeCashuWallet.tokenPrefix}!!!'),
        throwsCashu(CashuErrorCode.invalidToken),
      );

      final ledger = FakeCashuLedger();
      final other = FakeCashuWallet(mintUrl: 'https://other', ledger: ledger);
      await fund(other, 10);
      final token = await other.sendToken(10);
      final mine = FakeCashuWallet(ledger: ledger);
      await expectLater(
        mine.receiveToken(token),
        throwsCashu(CashuErrorCode.invalidToken),
      );
    });
  });

  group('melt to Lightning', () {
    test('quotes amount from the invoice and pays it', () async {
      await fund(wallet, 300000);
      final quote = await wallet.meltQuote('lnbc2500u1pfakeinvoice');
      expect(quote.amountSats, 250000);
      expect(quote.feeReserveSats, 2500);

      final result = await wallet.melt(quote.id);
      expect(result.paid, isTrue);
      expect(result.amountSats, 250000);
      expect(await wallet.balance(), 50000);
    });

    test('needs amount plus fee reserve, and quotes are single-use', () async {
      await fund(wallet, 1000);
      final quote = await wallet.meltQuote('lnbc10u1pfake'); // 1000 sats
      await expectLater(
        wallet.melt(quote.id),
        throwsCashu(CashuErrorCode.insufficientBalance),
      );
      expect(await wallet.balance(), 1000);
      await expectLater(
        wallet.melt(quote.id),
        throwsCashu(CashuErrorCode.quoteNotFound),
      );
    });

    test('rejects invoices without an amount', () async {
      await expectLater(
        wallet.meltQuote('lnbc1pnoamount'),
        throwsCashu(CashuErrorCode.invalidInvoice),
      );
      await expectLater(
        wallet.meltQuote('not an invoice'),
        throwsCashu(CashuErrorCode.invalidInvoice),
      );
    });
  });

  test('parseBolt11AmountSats handles every multiplier', () {
    expect(FakeCashuWallet.parseBolt11AmountSats('lnbc1m1x'), 100000);
    expect(FakeCashuWallet.parseBolt11AmountSats('lnbc2500u1x'), 250000);
    expect(FakeCashuWallet.parseBolt11AmountSats('lnbc10n1x'), 1);
    expect(FakeCashuWallet.parseBolt11AmountSats('lnbc10000p1x'), 1);
    expect(FakeCashuWallet.parseBolt11AmountSats('lntb1m1x'), 100000);
    expect(FakeCashuWallet.parseBolt11AmountSats('lnbc1x'), isNull);
  });
}
