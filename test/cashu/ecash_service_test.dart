import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/features/cashu/application/ecash_service.dart';
import 'package:sabi_wallet/features/cashu/data/ecash_history_store.dart';
import 'package:sabi_wallet/features/cashu/data/ecash_seed_store.dart';
import 'package:sabi_wallet/features/cashu/data/fake_cashu_wallet.dart';
import 'package:sabi_wallet/features/cashu/domain/cashu_wallet.dart';
import 'package:sabi_wallet/features/cashu/domain/ecash_history.dart';
import 'package:sabi_wallet/features/cashu/domain/ecash_limits.dart';
import 'package:sabi_wallet/services/breez_spark_service.dart'
    show PaymentPendingException;

import 'ecash_test_fakes.dart';

Matcher throwsCode(CashuErrorCode code) =>
    throwsA(isA<CashuException>().having((e) => e.code, 'code', code));

void main() {
  group('mintFromLightning', () {
    test('quotes, pays via the Lightning payer, polls and mints', () async {
      final h = EcashHarness();
      final stages = <EcashMintStage>[];
      final minted = await h.service.mintFromLightning(
        1000,
        onStage: stages.add,
      );
      expect(minted, 1000);
      expect(await h.service.balance(), 1000);
      expect(h.payer.paid, hasLength(1));
      expect(stages, EcashMintStage.values);
      final history = await h.service.history();
      expect(history.single.type, EcashTxType.mint);
      expect(history.single.status, EcashTxStatus.completed);
      expect(history.single.amountSats, 1000);
    });

    test('rejects amounts that would exceed the cap before paying', () async {
      final h = EcashHarness(capSats: 1500);
      await h.service.mintFromLightning(1000);
      await expectLater(
        h.service.mintFromLightning(600),
        throwsA(
          isA<EcashUserException>()
              .having((e) => e.code, 'code', CashuErrorCode.balanceCapExceeded)
              .having((e) => e.message, 'message', contains('500 sats')),
        ),
      );
      expect(h.payer.paid, hasLength(1), reason: 'second invoice not paid');
      // Exactly up to the cap is fine.
      expect(await h.service.mintFromLightning(500), 500);
    });

    test('rejects zero amounts', () async {
      final h = EcashHarness();
      expect(
        h.service.mintFromLightning(0),
        throwsCode(CashuErrorCode.invalidAmount),
      );
    });

    test('a failed Lightning payment is recorded as failed', () async {
      final h = EcashHarness()..payer.failWith = Exception('no route');
      await expectLater(
        h.service.mintFromLightning(100),
        throwsCode(CashuErrorCode.lightningPaymentFailed),
      );
      expect((await h.service.history()).single.status, EcashTxStatus.failed);
      expect(await h.service.balance(), 0);
    });

    test('a pending payment stays pending and is resumed later', () async {
      final h = EcashHarness()..payer.failWith = PaymentPendingException();
      await expectLater(
        h.service.mintFromLightning(250),
        throwsCode(CashuErrorCode.lightningPaymentFailed),
      );
      final pending = (await h.service.history()).single;
      expect(pending.status, EcashTxStatus.pending);

      // The payment lands later; opening the screen resumes the mint.
      h.wallet.simulatePayment(pending.quoteId!);
      expect(await h.service.resumePendingMints(), 250);
      expect(await h.service.balance(), 250);
      expect(
        (await h.service.history()).single.status,
        EcashTxStatus.completed,
      );
      expect(await h.service.resumePendingMints(), 0);
    });

    test('mint that never confirms leaves a pending entry', () async {
      final h = EcashHarness()..payer.markPaid = false;
      await expectLater(
        h.service.mintFromLightning(300),
        throwsA(
          isA<EcashUserException>().having(
            (e) => e.message,
            'message',
            contains('You paid the mint'),
          ),
        ),
      );
      expect((await h.service.history()).single.status, EcashTxStatus.pending);
    });
  });

  group('tokens', () {
    test('send then redeem in another wallet, with history', () async {
      final ledger = FakeCashuLedger();
      final alice = EcashHarness(ledger: ledger);
      final bob = EcashHarness(ledger: ledger);
      await alice.service.mintFromLightning(1000);

      final token = await alice.service.createToken(400);
      expect(await alice.service.balance(), 600);
      final info = await bob.service.inspectToken(token);
      expect(info.amountSats, 400);
      expect(await bob.service.redeemToken('  $token\n'), 400);
      expect(await bob.service.balance(), 400);

      expect((await alice.service.history()).first.type, EcashTxType.send);
      expect((await bob.service.history()).single.type, EcashTxType.receive);

      expect(
        bob.service.redeemToken(token),
        throwsCode(CashuErrorCode.tokenAlreadySpent),
      );
    });

    test(
      'redeeming over the cap is refused and leaves the token unspent',
      () async {
        final ledger = FakeCashuLedger();
        final alice = EcashHarness(ledger: ledger);
        final bob = EcashHarness(ledger: ledger, capSats: 100);
        await alice.service.mintFromLightning(500);
        final token = await alice.service.createToken(200);

        await expectLater(
          bob.service.redeemToken(token),
          throwsCode(CashuErrorCode.balanceCapExceeded),
        );
        expect(await bob.service.balance(), 0);
        expect(await bob.service.history(), isEmpty);

        bob.cap = 1000;
        expect(await bob.service.redeemToken(token), 200);
      },
    );

    test('tokens from a non-allow-listed mint are not claimed', () async {
      final ledger = FakeCashuLedger();
      final other = FakeCashuWallet(
        mintUrl: 'https://evil.example',
        ledger: ledger,
      );
      other.simulatePayment((await other.mintQuote(50)).id);
      await other.mint('mintq-1');
      final token = await other.sendToken(50);

      final h = EcashHarness(ledger: ledger);
      final info = await h.service.inspectToken(token);
      expect(info.mintAllowed, isFalse);
      await expectLater(
        h.service.redeemToken(token),
        throwsA(
          isA<EcashUserException>()
              .having((e) => e.code, 'code', CashuErrorCode.mintNotAllowed)
              .having((e) => e.message, 'message', contains('evil.example')),
        ),
      );
      expect(await h.service.balance(), 0);
    });

    test('garbage tokens are invalid', () async {
      final h = EcashHarness();
      expect(
        h.service.redeemToken('hello'),
        throwsCode(CashuErrorCode.invalidToken),
      );
    });
  });

  group('melt', () {
    test('withdraw invoice -> quote -> melt, recorded with fee', () async {
      final h = EcashHarness();
      await h.service.mintFromLightning(5000);
      final invoice = await h.service.withdrawInvoice(1000);
      final quote = await h.service.meltQuote('lightning:$invoice');
      expect(quote.amountSats, 1000);
      expect(quote.feeReserveSats, greaterThan(0));
      final result = await h.service.melt(quote);
      expect(result.paid, isTrue);
      expect(await h.service.balance(), 4000);
      final entry = (await h.service.history()).first;
      expect(entry.type, EcashTxType.melt);
      expect(entry.status, EcashTxStatus.completed);
    });

    test('melting more than the balance fails without history', () async {
      final h = EcashHarness();
      final quote = await h.service.meltQuote('lnbc10u1x');
      expect(
        h.service.melt(quote),
        throwsCode(CashuErrorCode.insufficientBalance),
      );
      expect(await h.service.history(), isEmpty);
    });
  });

  group('limits', () {
    test('cap is N20,000 converted at the given rate', () {
      expect(EcashLimits.betaCapNgn, 20000);
      // 150,000,000 NGN per BTC -> 20,000 NGN = 13,333.33 sats.
      expect(EcashLimits.capSats(150000000), 13333);
      expect(() => EcashLimits.capSats(0), throwsArgumentError);
    });
  });

  group('user messages', () {
    test('map every code without leaking raw mint messages', () {
      for (final code in CashuErrorCode.values) {
        final msg = ecashErrorMessage(CashuException(code, 'RAW-DETAIL'));
        expect(msg, isNotEmpty);
        expect(msg, isNot(contains('RAW-DETAIL')), reason: code.name);
      }
      expect(
        ecashErrorMessage(StateError('x')),
        'Something went wrong. Please try again.',
      );
      expect(
        ecashErrorMessage(
          const EcashUserException(CashuErrorCode.balanceCapExceeded, 'cap!'),
        ),
        'cap!',
      );
    });
  });

  group('history store', () {
    test('file store round-trips and tolerates corruption', () async {
      final dir = await Directory.systemTemp.createTemp('ecash_hist');
      addTearDown(() => dir.delete(recursive: true));
      final store = FileEcashHistoryStore(File('${dir.path}/h/history.json'));
      expect(await store.load(), isEmpty);
      final entry = EcashHistoryEntry(
        id: '1',
        type: EcashTxType.melt,
        amountSats: 10,
        feeSats: 2,
        time: DateTime.fromMillisecondsSinceEpoch(1700000000000),
        status: EcashTxStatus.pending,
        quoteId: 'q',
        note: 'n',
      );
      await store.save([entry]);
      final loaded = (await store.load()).single;
      expect(loaded.toJson(), entry.toJson());

      await store.file.writeAsString('{not json');
      expect(await store.load(), isEmpty);
    });
  });

  group('seed store', () {
    test('generates once, persists, then reuses', () async {
      final store = _MemorySeedStore();
      var calls = 0;
      String gen() => 'phrase-${++calls}';
      expect(await loadOrCreateEcashMnemonic(store, gen), 'phrase-1');
      expect(await loadOrCreateEcashMnemonic(store, gen), 'phrase-1');
      expect(calls, 1);
    });

    test('refuses to continue when the write did not persist', () async {
      final store = _MemorySeedStore()..dropWrites = true;
      expect(loadOrCreateEcashMnemonic(store, () => 'x'), throwsStateError);
    });
  });
}

class _MemorySeedStore implements EcashSeedStore {
  String? value;
  bool dropWrites = false;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String mnemonic) async {
    if (!dropWrites) value = mnemonic;
  }
}
