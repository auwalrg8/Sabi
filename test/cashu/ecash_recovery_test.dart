import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/features/cashu/application/ecash_recovery.dart';
import 'package:sabi_wallet/features/cashu/data/ecash_seed_store.dart';
import 'package:sabi_wallet/features/cashu/domain/ecash_backup_quiz.dart';

import 'ecash_recovery_fakes.dart';

void main() {
  final words = vectorA.split(' ');

  group('EcashBackupQuiz', () {
    test('asks 3 distinct, sorted, in-range positions', () {
      for (var seed = 0; seed < 200; seed++) {
        final q = EcashBackupQuiz(words, random: Random(seed));
        final p = q.positions;
        expect(p, hasLength(3));
        expect(p.toSet(), hasLength(3));
        expect(p.every((i) => i >= 0 && i < 12), isTrue);
        expect(p, List.of(p)..sort());
      }
    });

    test('positions vary with the random source', () {
      final seen = {
        for (var seed = 0; seed < 50; seed++)
          EcashBackupQuiz(words, random: Random(seed)).positions.join(','),
      };
      expect(seen.length, greaterThan(10));
    });

    test('correct answers pass (case and spaces ignored)', () {
      final q = EcashBackupQuiz(words, random: Random(1));
      final answers = [
        for (final i in q.positions) ' ${words[i].toUpperCase()} ',
      ];
      expect(q.check(answers), EcashQuizResult.correct);
    });

    test('one wrong word fails and keeps the positions', () {
      final q = EcashBackupQuiz(words, random: Random(2));
      final before = q.positions;
      final answers = [for (final i in q.positions) words[i]];
      answers[1] = 'zoo';
      expect(q.check(answers), EcashQuizResult.wrong);
      expect(q.positions, before);
      expect(q.failures, 1);
    });

    test('third wrong answer picks new positions; then correct passes', () {
      final q = EcashBackupQuiz(words, random: Random(3));
      final first = q.positions;
      final wrong = ['x', 'y', 'z'];
      expect(q.check(wrong), EcashQuizResult.wrong);
      expect(q.check(wrong), EcashQuizResult.wrong);
      expect(q.check(wrong), EcashQuizResult.wrongNewPositions);
      expect(q.failures, 0);
      // With a seeded Random the re-roll is deterministic; it must still be
      // a valid set (it may by chance equal the first one).
      expect(q.positions.toSet(), hasLength(3));
      expect(first, hasLength(3));
      final answers = [for (final i in q.positions) words[i]];
      expect(q.check(answers), EcashQuizResult.correct);
    });

    test('re-roll changes positions for a seed where they differ', () {
      var changed = false;
      for (var seed = 0; seed < 20 && !changed; seed++) {
        final q = EcashBackupQuiz(words, random: Random(seed));
        final first = q.positions.join(',');
        for (var i = 0; i < 3; i++) {
          q.check(['x', 'y', 'z']);
        }
        changed = q.positions.join(',') != first;
      }
      expect(changed, isTrue);
    });

    test('rejects a wrong number of answers', () {
      final q = EcashBackupQuiz(words, random: Random(4));
      expect(() => q.check(['a']), throwsArgumentError);
    });
  });

  group('validateWords', () {
    test('accepts valid 12-word phrases, any case/spacing', () {
      expect(EcashRecovery.validateWords(vectorA), isNull);
      expect(
        EcashRecovery.validateWords('  ${vectorB.toUpperCase()}\n'),
        isNull,
      );
    });

    test('rejects wrong count, unknown words and bad checksum', () {
      expect(
        EcashRecovery.validateWords('abandon abandon'),
        contains('all 12'),
      );
      expect(EcashRecovery.validateWords(''), contains('you entered 0'));
      final unknown = vectorA.replaceFirst('about', 'bitcoinz');
      expect(EcashRecovery.validateWords(unknown), contains('Word 12'));
      // Valid words, wrong checksum.
      final badChecksum = List.filled(12, 'abandon').join(' ');
      expect(
        EcashRecovery.validateWords(badChecksum),
        contains('not a valid recovery phrase'),
      );
    });

    test('messages never echo the words', () {
      final unknown = vectorA.replaceFirst('about', 'bitcoinz');
      expect(EcashRecovery.validateWords(unknown), isNot(contains('bitcoinz')));
    });
  });

  group('backup flag', () {
    test('markBackedUp persists a timestamp in the state store', () async {
      final h = RecoveryHarness(seed: vectorA);
      expect(await h.recovery.backedUpAt(), isNull);
      await h.recovery.markBackedUp();
      expect(await h.recovery.backedUpAt(), h.now);
      expect(h.state.backedUpAt, h.now);
    });

    test('secure store round-trips the flag and wallet id', () async {
      FlutterSecureStorage.setMockInitialValues({});
      final store = SecureEcashWalletStateStore();
      expect(await store.readBackedUpAt(), isNull);
      final t = DateTime.utc(2026, 12, 9, 10, 30);
      await store.writeBackedUpAt(t);
      expect(await store.readBackedUpAt(), t);
      await store.writeBackedUpAt(null);
      expect(await store.readBackedUpAt(), isNull);
      await store.writeWalletId('abc');
      expect(await store.readWalletId(), 'abc');
      expect(ecashWalletFileNames(null).db, 'wallet.sqlite');
      expect(ecashWalletFileNames('abc').history, 'history-abc.json');
    });

    test('revealWords returns the 12 stored words', () async {
      final h = RecoveryHarness(seed: vectorA);
      expect(await h.recovery.revealWords(), words);
    });
  });

  group('restore', () {
    test(
      'valid words: restorer gets the words and mint; state updated',
      () async {
        final h = RecoveryHarness(seed: vectorA)..restorer.sats = 42;
        h.state.walletId = 'old';
        final sats = await h.recovery.restore(
          '  ${vectorB.toUpperCase()} ',
          currentBalance: 0,
        );
        expect(sats, 42);
        expect(h.restorer.calls, [(vectorB, testMint)]);
        expect(h.seeds.value, vectorB);
        expect(h.state.walletId, 'restored-1');
        expect(h.state.backedUpAt, h.now);
        expect(h.restorer.deleted, ['old']);
      },
    );

    test('invalid words are rejected before the mint is contacted', () async {
      final h = RecoveryHarness(seed: vectorA);
      await expectLater(
        h.recovery.restore('abandon abandon', currentBalance: 0),
        throwsA(
          isA<EcashRestoreException>().having(
            (e) => e.block,
            'block',
            EcashRestoreBlock.invalidWords,
          ),
        ),
      );
      expect(h.restorer.calls, isEmpty);
      expect(h.seeds.value, vectorA);
    });

    test('balance > 0 needs confirmation', () async {
      final h = RecoveryHarness(seed: vectorA);
      await h.recovery.markBackedUp();
      expect(
        await h.recovery.restoreGate(10),
        EcashRestoreBlock.needsConfirmation,
      );
      await expectLater(
        h.recovery.restore(vectorB, currentBalance: 10),
        throwsA(
          isA<EcashRestoreException>().having(
            (e) => e.block,
            'block',
            EcashRestoreBlock.needsConfirmation,
          ),
        ),
      );
      expect(h.restorer.calls, isEmpty);
      await h.recovery.restore(
        vectorB,
        currentBalance: 10,
        confirmedReplace: true,
      );
      expect(h.restorer.calls, hasLength(1));
      expect(h.seeds.value, vectorB);
    });

    test(
      'balance > 0 and not backed up is blocked even if confirmed',
      () async {
        final h = RecoveryHarness(seed: vectorA);
        expect(
          await h.recovery.restoreGate(10),
          EcashRestoreBlock.currentNotBackedUp,
        );
        await expectLater(
          h.recovery.restore(
            vectorB,
            currentBalance: 10,
            confirmedReplace: true,
          ),
          throwsA(
            isA<EcashRestoreException>().having(
              (e) => e.block,
              'block',
              EcashRestoreBlock.currentNotBackedUp,
            ),
          ),
        );
        expect(h.restorer.calls, isEmpty);
        expect(h.seeds.value, vectorA);
      },
    );

    test('zero balance needs no confirmation or backup', () async {
      final h = RecoveryHarness(seed: vectorA);
      expect(await h.recovery.restoreGate(0), isNull);
      await h.recovery.restore(vectorB, currentBalance: 0);
      expect(h.seeds.value, vectorB);
    });

    test('same words as the current wallet need no confirmation', () async {
      final h = RecoveryHarness(seed: vectorA);
      await h.recovery.restore(vectorA, currentBalance: 500);
      expect(h.restorer.calls, hasLength(1));
    });

    test('a mint failure leaves the current wallet untouched', () async {
      final h = RecoveryHarness(seed: vectorA)
        ..restorer.failWith = StateError('mint down');
      h.state.walletId = 'old';
      await expectLater(
        h.recovery.restore(vectorB, currentBalance: 0),
        throwsStateError,
      );
      expect(h.seeds.value, vectorA);
      expect(h.state.walletId, 'old');
      expect(h.state.backedUpAt, isNull);
      expect(h.restorer.deleted, isEmpty);
    });
  });
}
