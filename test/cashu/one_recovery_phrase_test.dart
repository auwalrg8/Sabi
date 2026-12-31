import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/features/cashu/application/one_recovery_phrase.dart';
import 'package:sabi_wallet/features/cashu/data/ecash_seed_store.dart';
import 'package:sabi_wallet/features/cashu/data/fake_cashu_wallet.dart';
import 'package:sabi_wallet/features/cashu/domain/ecash_history.dart';
import 'package:sabi_wallet/features/cashu/domain/ecash_mints.dart';

import 'ecash_test_fakes.dart';

const _main = 'main words one two three four five six seven eight nine ten';
const _random = 'random ecash words a b c d e f g h i';

// Stand-ins for the Rust derivations: deterministic and distinct.
String _deriveEcash(String main) => 'ecash-of($main)';
String _deriveNostr(String ecash) =>
    'ab${ecash.hashCode.toRadixString(16).padLeft(62, '0')}';

class _Harness {
  _Harness({String? main = _main, String? ecash, this.nostr}) {
    seeds.value = ecash;
    phrase = OneRecoveryPhrase(
      readMainPhrase: () async => main,
      deriveEcash: _deriveEcash,
      deriveNostrHex: _deriveNostr,
      seeds: seeds,
      state: state,
      legacy: legacy,
      readNostrHex: () async => nostr,
      importNostrHex: (hex) async {
        imported.add(hex);
        nostr = hex;
      },
      newWalletId: () => 'new-id',
      copyHistory: (from, to) async => copies.add('$from>$to'),
      now: () => now,
    );
  }

  final seeds = InMemoryEcashSeedStore();
  final state = InMemoryEcashWalletStateStore();
  final legacy = InMemoryEcashLegacyStore();
  final imported = <String>[];
  final copies = <String>[];
  String? nostr;
  DateTime now = DateTime.utc(2027, 1, 1);
  late final OneRecoveryPhrase phrase;
}

void main() {
  group('status', () {
    test('derived ecash and identity are covered by the phrase', () async {
      final derived = _deriveEcash(_main);
      final h = _Harness(ecash: derived, nostr: _deriveNostr(derived));
      final s = await h.phrase.status();
      expect(s.hasMainPhrase, isTrue);
      expect(s.ecashDerived, isTrue);
      expect(s.canSwitchEcash, isFalse);
      expect(s.nostrDerived, isTrue);
      expect(s.nostrImported, isFalse);
    });

    test('old random ecash words can switch; imported identity is flagged',
        () async {
      final h = _Harness(ecash: _random, nostr: 'cd' * 32);
      final s = await h.phrase.status();
      expect(s.ecashDerived, isFalse);
      expect(s.canSwitchEcash, isTrue);
      expect(s.nostrImported, isTrue);
    });

    test('no wallet yet: nothing derived, nothing to switch', () async {
      final h = _Harness(main: null, ecash: _random);
      final s = await h.phrase.status();
      expect(s.hasMainPhrase, isFalse);
      expect(s.canSwitchEcash, isFalse);
      expect(s.nostrImported, isFalse);
    });
  });

  group('Nostr identity', () {
    test('created from the phrase when the phone has none', () async {
      final h = _Harness();
      expect(await h.phrase.ensureNostrIdentity(), isTrue);
      expect(h.imported, [_deriveNostr(_deriveEcash(_main))]);
      expect((await h.phrase.status()).nostrDerived, isTrue);
    });

    test('an existing identity (imported) is never replaced', () async {
      final h = _Harness(nostr: 'cd' * 32);
      expect(await h.phrase.ensureNostrIdentity(), isFalse);
      expect(h.imported, isEmpty);
    });

    test('no phrase on the phone: nothing created', () async {
      final h = _Harness(main: null);
      expect(await h.phrase.ensureNostrIdentity(), isFalse);
      expect(h.imported, isEmpty);
    });
  });

  group('switchEcash', () {
    test('keeps the old words first, then switches to the derived ones',
        () async {
      final h = _Harness(ecash: _random);
      h.state.walletId = 'old-id';
      expect(await h.phrase.switchEcash(), isTrue);

      final kept = await h.legacy.read();
      expect(kept!.mnemonic, _random);
      expect(kept.walletId, 'old-id');
      expect(kept.movedAt, h.now);
      expect(h.seeds.value, _deriveEcash(_main));
      expect(h.state.walletId, 'new-id');
      expect(h.state.needsRestore, isTrue);
      expect(h.state.backedUpAt, h.now);
      expect(h.copies, ['old-id>new-id']);
      final s = await h.phrase.status();
      expect(s.ecashDerived, isTrue);
      expect(s.legacyPending, isTrue);
    });

    test('already derived: nothing to do', () async {
      final h = _Harness(ecash: _deriveEcash(_main));
      expect(await h.phrase.switchEcash(), isFalse);
      expect(await h.legacy.read(), isNull);
    });

    test('a move still running is not overwritten', () async {
      final h = _Harness(ecash: _random);
      h.legacy.value = EcashLegacySeed(
        mnemonic: 'first old words',
        walletId: null,
        movedAt: h.now,
      );
      await expectLater(h.phrase.switchEcash(), throwsStateError);
      expect(h.seeds.value, _random, reason: 'key unchanged');
      expect((await h.legacy.read())!.mnemonic, 'first old words');
    });

    test('old words are forgotten only when empty and after 30 days', () {
      final h = _Harness();
      final seed = EcashLegacySeed(
        mnemonic: _random,
        walletId: null,
        movedAt: h.now,
      );
      expect(h.phrase.canForgetLegacy(seed, legacyEmpty: true), isFalse);
      h.now = h.now.add(const Duration(days: 31));
      expect(h.phrase.canForgetLegacy(seed, legacyEmpty: false), isFalse);
      expect(h.phrase.canForgetLegacy(seed, legacyEmpty: true), isTrue);
    });
  });

  group('EcashService.moveFrom / restoreAll', () {
    test('moves every mint, claims the old address, records history',
        () async {
      final h = EcashHarness();
      final legacyLedger = FakeCashuLedger();
      final legacy = FakeWalletOpener(legacyLedger);
      final oldMinibits = legacy.walletFor(EcashMintList.defaultMintUrl)
        ..lightningAddressInbox = 400;
      final oldReal = legacy.walletFor(realMintUrl);
      await _give(oldReal, 1000);
      oldReal.moveFeeSats = 2;

      final result = await h.service.moveFrom(legacy);
      expect(result.moved, 400 + 998);
      expect(result.legacyEmpty, isTrue);
      expect(await oldMinibits.balance(), 0);
      expect(await h.walletAt(EcashMintList.defaultMintUrl).balance(), 400);
      expect(await h.walletAt(realMintUrl).balance(), 998);
      final notes = (await h.service.history()).map((e) => e.note).toSet();
      expect(notes, {'Moved from your old Ecash words'});
    });

    test('a mint that is down leaves the old wallet not empty', () async {
      final h = EcashHarness();
      final legacy = FakeWalletOpener(FakeCashuLedger());
      final oldReal = legacy.walletFor(realMintUrl);
      await _give(oldReal, 500);
      oldReal.failMove = true;

      final result = await h.service.moveFrom(legacy);
      expect(result.moved, 0);
      expect(result.legacyEmpty, isFalse);
      expect(await oldReal.balance(), 500, reason: 'nothing lost');
    });

    test('restoreAll records what the recovery phrase brought back',
        () async {
      final h = EcashHarness();
      h.walletAt(realMintUrl).restorableSats = 700;
      expect(await h.service.restoreAll(), 700);
      final entry = (await h.service.history()).single;
      expect(entry.type, EcashTxType.receive);
      expect(entry.amountSats, 700);
      expect(entry.note, 'Recovered with your recovery phrase');
      // Nothing new on a second run.
      expect(await h.service.restoreAll(), 0);
    });
  });
}

/// Funds a fake wallet through its own mint-quote flow.
Future<void> _give(FakeCashuWallet w, int sats) async {
  final quote = await w.mintQuote(sats);
  w.simulatePayment(quote.id);
  await w.mint(quote.id);
}
