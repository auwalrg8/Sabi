import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/features/cashu/application/ecash_service.dart';
import 'package:sabi_wallet/features/cashu/data/fake_cashu_wallet.dart';
import 'package:sabi_wallet/features/cashu/domain/cashu_wallet.dart';
import 'package:sabi_wallet/features/cashu/domain/ecash_history.dart';
import 'package:sabi_wallet/features/cashu/domain/ecash_mint_info.dart';
import 'package:sabi_wallet/features/cashu/domain/ecash_mints.dart';

import 'ecash_test_fakes.dart';

const _builtIns = [
  EcashMintList.minibitsUrl,
  EcashMintList.kashuUrl,
  EcashMintList.cashuChatUrl,
];

Matcher _code(CashuErrorCode c) =>
    throwsA(isA<CashuException>().having((e) => e.code, 'code', c));

/// Give [h] [sats] at [url] by minting there (test-mint quotes pay
/// themselves; real-mint quotes are paid by the fake payer).
Future<void> _fund(EcashHarness h, String url, int sats) async {
  final before = h.service.mintUrl;
  await h.service.setActiveMint(url);
  await h.service.mintFromLightning(sats);
  await h.service.setActiveMint(before);
}

void main() {
  group('cap across mints', () {
    test('two mints whose sum hits the cap block mint on either', () async {
      final h = EcashHarness(capSats: 1000);
      await _fund(h, realMintUrl, 600);
      await _fund(h, testMintUrl, 300);
      expect(await h.service.balance(), 600);
      expect(await h.service.totalBalance(), 900);

      // 200 more would be 1,100 in total: refused on both mints.
      for (final url in [realMintUrl, testMintUrl]) {
        await h.service.setActiveMint(url);
        final paidBefore = h.payer.payInvoiceCalls;
        await expectLater(
          h.service.mintFromLightning(200),
          throwsA(
            isA<EcashUserException>()
                .having(
                  (e) => e.code,
                  'code',
                  CashuErrorCode.balanceCapExceeded,
                )
                .having((e) => e.message, 'message', contains('all mints'))
                .having((e) => e.message, 'message', contains('100 sats')),
          ),
        );
        expect(h.payer.payInvoiceCalls, paidBefore);
      }
      // Exactly up to the cap is fine.
      await h.service.mintFromLightning(100);
      expect(await h.service.totalBalance(), 1000);
    });

    test('receive is blocked when the total would pass the cap', () async {
      final ledger = FakeCashuLedger();
      final alice = EcashHarness(ledger: ledger);
      await alice.service.mintFromLightning(500);
      final token = await alice.service.createToken(400);

      final bob = EcashHarness(ledger: ledger, capSats: 1000);
      await _fund(bob, testMintUrl, 700);
      // Bob's real-mint balance is 0, but 700 + 400 > 1,000 in total.
      expect(await bob.service.balance(), 0);
      await expectLater(
        bob.service.redeemToken(token),
        _code(CashuErrorCode.balanceCapExceeded),
      );
      expect(await bob.service.totalBalance(), 700);
    });
  });

  group('active mint', () {
    test('switching changes the mint, its profile and is saved', () async {
      final h = EcashHarness();
      expect(h.service.mintUrl, realMintUrl);
      expect(h.service.mintProfile.isTestMint, isFalse);

      await h.service.setActiveMint('https://testnut.cashudevkit.org/');
      expect(h.service.mintUrl, testMintUrl);
      expect(h.service.mintProfile.isTestMint, isTrue);
      expect(EcashMintList.decode(h.mintStore.value).activeUrl, testMintUrl);

      await expectLater(
        h.service.setActiveMint('https://unknown.example.com'),
        _code(CashuErrorCode.mintNotAllowed),
      );
      expect(h.service.mintUrl, testMintUrl);
    });

    test('test-vs-real behaviour follows the active mint', () async {
      final h = EcashHarness();
      // Real mint: paid from the main wallet, withdraw allowed.
      await h.service.mintFromLightning(100);
      expect(h.payer.payInvoiceCalls, 1);
      expect(await h.service.withdrawInvoice(10), startsWith('lnbc'));

      // Test mint: free sats, no payment, no real withdraw.
      await h.service.setActiveMint(testMintUrl);
      await h.service.mintFromLightning(50);
      expect(h.payer.payInvoiceCalls, 1);
      expect(
        () => h.service.withdrawInvoice(10),
        _code(CashuErrorCode.mintNotAllowed),
      );

      final rows = await h.service.history();
      expect(rows.map((e) => (e.mintUrl, e.testMint)), [
        (testMintUrl, true),
        (realMintUrl, false),
      ]);
      expect(await h.service.balance(), 50);
      expect(await h.walletAt(realMintUrl).balance(), 100);
    });

    test('mint balances list every mint with the active one marked', () async {
      final h = EcashHarness(extraMints: [otherMintUrl]);
      await _fund(h, otherMintUrl, 70);
      final list = await h.service.mintBalances();
      expect(list.map((m) => (m.mint.url, m.sats, m.active)), [
        for (final url in _builtIns) (url, 0, false),
        (testMintUrl, 0, false),
        (realMintUrl, 0, true),
        (otherMintUrl, 70, false),
      ]);
    });
  });

  group('allow-list passed to the wallet', () {
    test('every wallet is opened with the user list', () async {
      final h = EcashHarness(extraMints: [otherMintUrl]);
      await h.service.setActiveMint(otherMintUrl);
      expect(h.opener.opened.last.$1, otherMintUrl);
      expect(h.opener.opened.last.$2, [
        ..._builtIns,
        testMintUrl,
        realMintUrl,
        otherMintUrl,
      ]);
    });

    test('adding a mint extends the list the wallets get', () async {
      final h = EcashHarness();
      const url = 'https://new-mint.example.com';
      h.fetcher.infos[url] = satMintInfo(name: 'New');
      final info = await h.service.checkMint('new-mint.example.com/');
      expect(info.url, url);
      await h.service.addMint(info);
      expect(h.opener.opened.last.$1, url);
      expect(h.opener.opened.last.$2, [
        ..._builtIns,
        testMintUrl,
        realMintUrl,
        url,
      ]);
      expect(h.service.mintList.allowList, [
        ..._builtIns,
        testMintUrl,
        realMintUrl,
        url,
      ]);
      expect(h.service.mintUrl, realMintUrl, reason: 'not made active');
      final saved = EcashMintList.decode(h.mintStore.value);
      expect(saved.allowList, h.service.mintList.allowList);
      expect(saved.find(url)!.name, 'New');
    });
  });

  group('checkMint / addMint', () {
    test('bad URLs fail before any network call', () async {
      final h = EcashHarness();
      for (final u in [
        'http://mint.example.com',
        'https://user:pw@mint.example.com',
        'https://192.168.0.2',
        'ftp://mint.example.com',
      ]) {
        await expectLater(
          h.service.checkMint(u),
          throwsA(isA<EcashMintCheckException>()),
          reason: u,
        );
      }
      expect(h.fetcher.calls, isEmpty);
    });

    test('already listed and unreachable mints give a message', () async {
      final h = EcashHarness();
      await expectLater(
        h.service.checkMint('https://testnut.cashudevkit.org/'),
        throwsA(
          isA<EcashMintCheckException>().having(
            (e) => e.message,
            'message',
            contains('already'),
          ),
        ),
      );
      await expectLater(
        h.service.checkMint('https://down.example.com'),
        throwsA(isA<EcashMintCheckException>()),
      );
      expect(h.fetcher.calls, ['https://down.example.com']);
    });

    test('unsupported mints are shown but cannot be added', () async {
      final h = EcashHarness();
      const url = 'https://usd-mint.example.com';
      h.fetcher.infos[url] = satMintInfo(units: ['usd']);
      final info = await h.service.checkMint(url);
      expect(info.isSupported, isFalse);
      await expectLater(
        h.service.addMint(info),
        throwsA(isA<EcashMintCheckException>()),
      );
      expect(h.service.mintList.contains(url), isFalse);
      expect(h.mintStore.value, isNull);
    });
  });

  group('removeMint', () {
    test('the default mint cannot be removed', () async {
      final h = EcashHarness();
      await expectLater(
        h.service.removeMint(realMintUrl, confirmed: true),
        throwsA(
          isA<EcashUserException>().having(
            (e) => e.message,
            'message',
            contains('default'),
          ),
        ),
      );
      expect(h.service.mintList.contains(realMintUrl), isTrue);
    });

    test('with a balance it is blocked, even when confirmed', () async {
      final h = EcashHarness();
      await h.service.mintFromLightning(80);
      await h.service.setActiveMint(EcashMintList.minibitsUrl);
      await expectLater(
        h.service.removeMint(realMintUrl, confirmed: true),
        throwsA(
          isA<EcashUserException>().having(
            (e) => e.message,
            'message',
            contains('80 sats'),
          ),
        ),
      );
      expect(h.service.mintList.contains(realMintUrl), isTrue);
      expect(await h.service.totalBalance(), 80);
    });

    test('an unreadable balance needs confirmation', () async {
      final h = EcashHarness();
      await h.service.setActiveMint(EcashMintList.minibitsUrl);
      h.walletAt(realMintUrl).failBalance = true;
      await expectLater(
        h.service.removeMint(realMintUrl),
        throwsA(
          isA<EcashUserException>().having(
            (e) => e.message,
            'message',
            contains('Could not read'),
          ),
        ),
      );
      await h.service.removeMint(realMintUrl, confirmed: true);
      expect(h.service.mintList.contains(realMintUrl), isFalse);
      expect(
        EcashMintList.decode(h.mintStore.value).contains(realMintUrl),
        isFalse,
      );
    });

    test('with a zero balance it goes ahead', () async {
      final h = EcashHarness(extraMints: [otherMintUrl]);
      await h.service.removeMint(otherMintUrl);
      expect(h.service.mintList.contains(otherMintUrl), isFalse);
      expect(h.service.mintUrl, realMintUrl);
    });
  });

  group('tokens from other mints', () {
    test(
      'unlisted mint: not claimed; after adding it, claimed there',
      () async {
        final ledger = FakeCashuLedger();
        final alice = EcashHarness(ledger: ledger, extraMints: [otherMintUrl]);
        await _fund(alice, otherMintUrl, 300);
        await alice.service.setActiveMint(otherMintUrl);
        final token = await alice.service.createToken(120);

        final bob = EcashHarness(ledger: ledger);
        final info = await bob.service.inspectToken(token);
        expect(info.mintUrl, otherMintUrl);
        expect(info.mintAllowed, isFalse);
        await expectLater(
          bob.service.redeemToken(token),
          throwsA(
            isA<EcashUserException>()
                .having((e) => e.code, 'code', CashuErrorCode.mintNotAllowed)
                .having((e) => e.message, 'message', contains('Add the mint')),
          ),
        );

        bob.fetcher.infos[otherMintUrl] = satMintInfo();
        await bob.service.addMint(await bob.service.checkMint(otherMintUrl));
        expect((await bob.service.inspectToken(token)).mintAllowed, isTrue);
        expect(await bob.service.redeemToken(token), 120);
        // Claimed at the token's mint, not the active one.
        expect(await bob.service.balance(), 0);
        expect(await bob.walletAt(otherMintUrl).balance(), 120);
        final row = (await bob.service.history()).first;
        expect(row.type, EcashTxType.receive);
        expect(row.mintUrl, otherMintUrl);
        expect(row.testMint, isFalse);
      },
    );
  });

  test(
    'pending mints resume at their own mint; removed mints are skipped',
    () async {
      final h = EcashHarness(extraMints: [otherMintUrl]);
      h.payer.markPaid = false;
      await h.service.setActiveMint(otherMintUrl);
      await expectLater(
        h.service.mintFromLightning(40),
        throwsA(isA<EcashUserException>()),
      );
      final pending = (await h.service.history()).single;
      expect(pending.status, EcashTxStatus.pending);
      expect(pending.mintUrl, otherMintUrl);

      await h.service.setActiveMint(realMintUrl);
      h.walletAt(otherMintUrl).simulatePayment(pending.quoteId!);
      expect(await h.service.resumePendingMints(), 40);
      expect(await h.walletAt(otherMintUrl).balance(), 40);
      expect(await h.service.balance(), 0);
    },
  );

  test('old history rows without a mint resume on the test mint', () async {
    final h = EcashHarness(testMint: true);
    final quote = await h.walletAt(testMintUrl).mintQuote(25);
    h.walletAt(testMintUrl).simulatePayment(quote.id);
    await h.store.save([
      EcashHistoryEntry(
        id: 'old',
        type: EcashTxType.mint,
        amountSats: 25,
        time: DateTime(2026, 12, 1),
        status: EcashTxStatus.pending,
        quoteId: quote.id,
      ),
    ]);
    expect(await h.service.resumePendingMints(), 25);
    expect(await h.walletAt(testMintUrl).balance(), 25);
  });
}
