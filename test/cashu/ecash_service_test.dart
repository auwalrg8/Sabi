import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/features/cashu/application/ecash_service.dart';
import 'package:sabi_wallet/features/cashu/application/lightning_failure.dart';
import 'package:sabi_wallet/features/cashu/data/ecash_history_store.dart';
import 'package:sabi_wallet/features/cashu/data/ecash_seed_store.dart';
import 'package:sabi_wallet/features/cashu/data/fake_cashu_wallet.dart';
import 'package:sabi_wallet/features/cashu/domain/cashu_wallet.dart';
import 'package:sabi_wallet/features/cashu/domain/ecash_history.dart';
import 'package:sabi_wallet/features/cashu/domain/ecash_limits.dart';
import 'package:sabi_wallet/features/cashu/domain/ecash_mint_profile.dart';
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
              .having((e) => e.message, 'message', contains('500 sats'))
              .having((e) => e.message, 'naira', contains('about ₦20,000'))
              .having((e) => e.message, 'no N', isNot(contains('N20'))),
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
        throwsA(
          isA<EcashUserException>()
              .having(
                (e) => e.code,
                'code',
                CashuErrorCode.lightningPaymentFailed,
              )
              .having(
                (e) => e.message,
                'message',
                contains('no Lightning route'),
              ),
        ),
      );
      final entry = (await h.service.history()).single;
      expect(entry.status, EcashTxStatus.failed);
      expect(
        entry.note,
        'Lightning payment failed: no Lightning route to the '
        'mint was found',
      );
      expect(entry.testMint, isFalse);
      expect(await h.service.balance(), 0);
      // The failed entry is closed: it is not resumed later.
      h.wallet.simulatePayment(entry.quoteId!);
      expect(await h.service.resumePendingMints(), 0);
    });

    test('an unknown payment error is stored redacted and trimmed', () async {
      const invoice =
          'lnbc150n1pjexampleqqqsyqcyq5rqwzqfqypqdq5xysxxatsyp3k7enxv4js';
      final h =
          EcashHarness()
            ..payer.failWith = Exception(
              'Peer said nope while paying $invoice '
              '${'and then something else happened ' * 6}',
            );
      Object? thrown;
      try {
        await h.service.mintFromLightning(15);
      } catch (e) {
        thrown = e;
      }
      expect(thrown, isA<EcashUserException>());
      final message = (thrown! as EcashUserException).message;
      final note = (await h.service.history()).single.note!;
      for (final text in [message, note]) {
        expect(text, contains('Peer said nope'));
        expect(text, contains('[redacted]'));
        expect(text, isNot(contains('lnbc150')));
      }
      final reason = note.substring('Lightning payment failed: '.length);
      expect(reason.length, lessThanOrEqualTo(120));
      expect(reason, endsWith('…'));
    });

    test(
      'amount above the main wallet balance is refused before any quote',
      () async {
        final h = EcashHarness()..payer.available = 25;
        await expectLater(
          h.service.mintFromLightning(2000),
          throwsA(
            isA<EcashUserException>()
                .having(
                  (e) => e.code,
                  'code',
                  CashuErrorCode.insufficientBalance,
                )
                .having(
                  (e) => e.message,
                  'message',
                  allOf(
                    contains('You have 25 sats in your main wallet'),
                    contains('2,000 sats'),
                    contains('about 2,020 sats'),
                    contains('Enter a smaller amount'),
                  ),
                ),
          ),
        );
        // 21 + 5 fee reserve > 25.
        await expectLater(
          h.service.mintFromLightning(21),
          throwsCode(CashuErrorCode.insufficientBalance),
        );
        expect(h.wallet.mintQuoteCalls, 0);
        expect(h.payer.payInvoiceCalls, 0);
        expect(await h.service.history(), isEmpty);
        // 20 + 5 fits in 25.
        expect(await h.service.mintFromLightning(20), 20);
      },
    );

    test('an unreadable balance does not block; the payment decides', () async {
      final h = EcashHarness()..payer.balanceError = StateError('x');
      expect(await h.service.mintFromLightning(100), 100);
      expect(h.payer.payInvoiceCalls, 1);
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

  group('test mint (FakeWallet)', () {
    test(
      'never pays from the main wallet; polls until PAID, then mints',
      () async {
        final h = EcashHarness(testMint: true, autoPayAfterChecks: 3);
        final stages = <EcashMintStage>[];
        expect(h.service.mintProfile.isTestMint, isTrue);
        final minted = await h.service.mintFromLightning(
          15,
          onStage: stages.add,
        );
        expect(minted, 15);
        expect(await h.service.balance(), 15);
        expect(h.payer.payInvoiceCalls, 0);
        expect(h.payer.availableSatsCalls, 0, reason: 'no main-wallet check');
        expect(h.wallet.checkMintQuoteCalls, 3);
        expect(h.sleeps, [
          const Duration(seconds: 1),
          const Duration(seconds: 1),
        ]);
        expect(stages, [
          EcashMintStage.requestingInvoice,
          EcashMintStage.waitingForMint,
          EcashMintStage.minting,
        ]);
        final entry = (await h.service.history()).single;
        expect(entry.status, EcashTxStatus.completed);
        expect(entry.testMint, isTrue);
      },
    );

    test('works even when the main wallet is empty', () async {
      final h = EcashHarness(testMint: true)..payer.available = 0;
      expect(await h.service.mintFromLightning(2000), 2000);
      expect(h.payer.payInvoiceCalls, 0);
    });

    test('slow test mint leaves a pending entry that resumes later', () async {
      final h = EcashHarness(
        testMint: true,
        autoPayAfterChecks: 100,
        testMintMaxPolls: 4,
      );
      await expectLater(
        h.service.mintFromLightning(10),
        throwsA(
          isA<EcashUserException>().having(
            (e) => e.message,
            'message',
            contains('test mint has not released'),
          ),
        ),
      );
      expect(h.wallet.checkMintQuoteCalls, 4);
      final pending = (await h.service.history()).single;
      expect(pending.status, EcashTxStatus.pending);
      h.wallet.simulatePayment(pending.quoteId!);
      expect(await h.service.resumePendingMints(), 10);
      expect(h.payer.payInvoiceCalls, 0);
    });

    test('withdraw to the main wallet is refused', () async {
      final h = EcashHarness(testMint: true);
      await h.service.mintFromLightning(100);
      expect(
        () => h.service.withdrawInvoice(50),
        throwsA(
          isA<EcashUserException>().having(
            (e) => e.message,
            'message',
            "Test sats can't be withdrawn to real Bitcoin.",
          ),
        ),
      );
    });

    test('paying a pasted invoice is labelled as a test withdraw', () async {
      final h = EcashHarness(testMint: true);
      await h.service.mintFromLightning(500);
      final quote = await h.service.meltQuote('lnbc1u1pasted');
      final result = await h.service.melt(quote);
      expect(result.paid, isTrue);
      final entry = (await h.service.history()).first;
      expect(entry.type, EcashTxType.melt);
      expect(entry.testMint, isTrue);
      expect(entry.note, 'Test mint: no real sats moved');
    });

    test('profile is derived from the allowed mint URL', () {
      expect(
        EcashMintProfile.forUrl('https://testnut.cashudevkit.org').isTestMint,
        isTrue,
      );
      expect(
        EcashMintProfile.forUrl(
          ' https://TestNut.cashudevkit.org/ ',
        ).isTestMint,
        isTrue,
      );
      expect(
        EcashMintProfile.forUrl('https://mint.example.com').isTestMint,
        isFalse,
      );
      expect(
        EcashMintProfile.forUrl('https://testnut.cashudevkit.org').host,
        'testnut.cashudevkit.org',
      );
    });
  });

  group('lightningFailureReason', () {
    test('maps known cases', () {
      expect(
        lightningFailureReason(Exception('Insufficient funds: need 30')),
        contains('not enough sats'),
      );
      expect(
        lightningFailureReason(Exception('RouteNotFound')),
        contains('no Lightning route'),
      );
      expect(
        lightningFailureReason(Exception('Request timed out')),
        'the payment timed out',
      );
      expect(
        lightningFailureReason(Exception('Invalid invoice: bad checksum')),
        contains('could not be read'),
      );
      expect(
        lightningFailureReason(Exception('Payment failed')),
        'the Lightning payment failed',
      );
      expect(
        lightningFailureReason(Exception('SDK not initialized')),
        contains('not ready'),
      );
    });

    test('redacts invoices, tokens, hex and mnemonic-like runs', () {
      final secret = [
        'abandon',
        'ability',
        'able',
        'about',
        'above',
        'absent',
        'absorb',
        'abstract',
        'absurd',
        'abuse',
        'access',
        'accident',
      ].join(' ');
      final out = redactSecrets(
        'x lightning:lnbc1500n1pxyzxyzxyz y cashuBo2FteCJodHRwczovL '
        '${'ab' * 20} z $secret',
      );
      expect(out, isNot(contains('lnbc')));
      expect(out, isNot(contains('cashuB')));
      expect(out, isNot(contains('abab')));
      expect(out, isNot(contains('abandon')));
      expect(out, startsWith('x [redacted] y [redacted]'));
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
      await expectLater(
        h.service.melt(quote),
        throwsCode(CashuErrorCode.insufficientBalance),
      );
      expect(await h.service.history(), isEmpty);
    });
  });

  group('crash recovery (#121)', () {
    Future<(EcashHarness, MeltQuote)> funded() async {
      final h = EcashHarness();
      await h.service.mintFromLightning(5000);
      final invoice = await h.service.withdrawInvoice(1000);
      return (h, await h.service.meltQuote(invoice));
    }

    test('a melt is recorded with its quote id before paying', () async {
      final (h, quote) = await funded();
      h.wallet.interruptNextMelt = true;
      await expectLater(
        h.service.melt(quote),
        throwsCode(CashuErrorCode.network),
      );
      final entry = (await h.service.history()).first;
      expect(entry.type, EcashTxType.melt);
      expect(entry.status, EcashTxStatus.pending);
      expect(entry.quoteId, quote.id);
      expect(entry.note, contains('Outcome unknown'));
      expect(await h.service.unsettledBalance(), 1000);
    });

    test('recovery settles an interrupted melt that was paid', () async {
      final (h, quote) = await funded();
      h.wallet.interruptNextMelt = true;
      await expectLater(h.service.melt(quote), throwsA(anything));
      h.wallet.pendingMeltsResolveTo = MeltState.paid;

      final report = await h.service.recoverIncomplete();
      expect(report.recovered, 1);
      final entry = (await h.service.history()).first;
      expect(entry.status, EcashTxStatus.completed);
      expect(await h.service.balance(), 4000);
      expect(await h.service.unsettledBalance(), 0);
    });

    test('a melt that failed is marked failed and the ecash returns', () async {
      final (h, quote) = await funded();
      h.wallet.interruptNextMelt = true;
      await expectLater(h.service.melt(quote), throwsA(anything));
      h.wallet.pendingMeltsResolveTo = MeltState.failed;

      await h.service.recoverIncomplete();
      final entry = (await h.service.history()).first;
      expect(entry.status, EcashTxStatus.failed);
      expect(entry.note, contains('returned'));
      expect(await h.service.balance(), 5000);
    });

    test('a melt the mint is still paying stays pending', () async {
      final (h, quote) = await funded();
      h.wallet.nextMeltPending = true;
      final result = await h.service.melt(quote);
      expect(result.paid, isFalse);
      expect(await h.service.unsettledBalance(), 1000);

      final report = await h.service.recoverIncomplete();
      expect(report.skipped, 1);
      expect((await h.service.history()).first.status, EcashTxStatus.pending);

      h.wallet.pendingMeltsResolveTo = MeltState.paid;
      await h.service.recoverIncomplete();
      expect((await h.service.history()).first.status, EcashTxStatus.completed);
    });

    test('recovery runs at every mint in the list', () async {
      final h = EcashHarness();
      final other = h.opener.walletFor(testMintUrl)..reservedSats = 50;
      expect(await h.service.unsettledBalance(), 50);

      final report = await h.service.recoverIncomplete();
      expect(report.compensated, 1);
      expect(h.wallet.recoverCalls, 1);
      expect(other.recoverCalls, 1);
      expect(await other.balance(), 50);
      expect(await h.service.unsettledBalance(), 0);
    });

    test('an unreachable mint does not throw and is retried', () async {
      final h = EcashHarness();
      h.wallet
        ..reservedSats = 30
        ..failRecover = true;
      final report = await h.service.recoverIncomplete();
      expect(report.compensated, 0);
      expect(await h.service.unsettledBalance(), 30);

      h.wallet.failRecover = false;
      await h.service.recoverIncomplete();
      expect(await h.service.unsettledBalance(), 0);
      expect(await h.service.balance(), 30);
    });

    test('concurrent calls share one run', () async {
      final h = EcashHarness();
      await Future.wait([
        h.service.recoverIncomplete(),
        h.service.recoverIncomplete(),
      ]);
      expect(h.wallet.recoverCalls, 1);
      await h.service.recoverIncomplete();
      expect(h.wallet.recoverCalls, 2);
    });

    test('a mint with ecash still being settled cannot be removed', () async {
      final h = EcashHarness();
      h.opener.walletFor(testMintUrl).reservedSats = 20;
      await expectLater(
        h.service.removeMint(testMintUrl, confirmed: true),
        throwsA(
          isA<EcashUserException>().having(
            (e) => e.message,
            'message',
            contains('still being settled'),
          ),
        ),
      );
      expect(h.service.mintList.contains(testMintUrl), isTrue);
      final balances = await h.service.mintBalances();
      final test = balances.firstWhere((b) => b.mint.url == testMintUrl);
      expect(test.unsettledSats, 20);
    });
  });

  group('limits', () {
    test('cap is ₦20,000 converted at the given rate', () {
      expect(EcashLimits.betaCapNgn, 20000);
      expect(EcashLimits.betaCapNgnLabel, '₦20,000');
      expect(EcashLimits.lightningFeeReserveSats(15), 5);
      expect(EcashLimits.lightningFeeReserveSats(2000), 20);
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
        testMint: true,
      );
      await store.save([entry]);
      final loaded = (await store.load()).single;
      expect(loaded.toJson(), entry.toJson());
      expect(loaded.testMint, isTrue);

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
