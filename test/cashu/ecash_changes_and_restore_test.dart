import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/features/cashu/domain/ecash_history.dart';
import 'package:sabi_wallet/services/nostr/nostr_profile_service.dart';

import 'ecash_test_fakes.dart';

/// Lets background work (unawaited futures) finish.
Future<void> _settle() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  group('adding a mint restores the key\'s ecash there', () {
    test('ecash already at the new mint comes back and is recorded', () async {
      final h = EcashHarness();
      const url = 'https://new-mint.example.com';
      h.fetcher.infos[url] = satMintInfo(name: 'New');
      // The key already holds 700 sats at that mint (used on another phone,
      // or a wallet restored from the recovery phrase).
      h.opener.walletFor(url).restorableSats = 700;

      await h.service.addMint(await h.service.checkMint(url));
      await _settle();

      expect(h.opener.walletFor(url).restoreCalls, 1);
      expect(await h.service.totalBalance(), 700);
      final entry = (await h.service.history()).first;
      expect(entry.type, EcashTxType.receive);
      expect(entry.amountSats, 700);
      expect(entry.mintUrl, url);
      expect(entry.note, 'Recovered with your recovery phrase');
    });

    test('a mint with nothing to restore adds no history', () async {
      final h = EcashHarness();
      const url = 'https://empty-mint.example.com';
      h.fetcher.infos[url] = satMintInfo(name: 'Empty');

      await h.service.addMint(await h.service.checkMint(url));
      await _settle();

      expect(h.opener.walletFor(url).restoreCalls, 1);
      expect(await h.service.history(), isEmpty);
    });
  });

  group('changes', () {
    test('fires after a mint, so screens and the home card re-read', () async {
      final h = EcashHarness();
      var fired = 0;
      final sub = h.service.changes.listen((_) => fired++);
      await h.service.mintFromLightning(100);
      await _settle();
      expect(fired, greaterThan(0));
      await sub.cancel();
    });

    test('fires when background restore finds ecash', () async {
      final h = EcashHarness();
      const url = 'https://new-mint.example.com';
      h.fetcher.infos[url] = satMintInfo(name: 'New');
      h.opener.walletFor(url).restorableSats = 50;
      final fired = Completer<void>();
      final sub = h.service.changes.listen((_) {
        if (!fired.isCompleted) fired.complete();
      });

      await h.service.addMint(await h.service.checkMint(url));
      await fired.future.timeout(const Duration(seconds: 2));
      await sub.cancel();
    });
  });

  group('first Nostr profile for a new key', () {
    test('needs enough relays confirming there is none', () {
      expect(NostrProfileService.noProfileConfirmed(0, 0), isFalse,
          reason: 'offline: unknown, never publish');
      expect(NostrProfileService.noProfileConfirmed(2, 14), isFalse,
          reason: 'too few answers to be sure');
      expect(NostrProfileService.noProfileConfirmed(3, 14), isTrue);
      expect(NostrProfileService.noProfileConfirmed(5, 5), isTrue);
    });
  });
}
