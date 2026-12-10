import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/features/cashu/domain/ecash_backup_quiz.dart';
import 'package:sabi_wallet/features/cashu/presentation/providers/cashu_providers.dart';
import 'package:sabi_wallet/features/cashu/presentation/screens/ecash_beta_screen.dart';
import 'package:sabi_wallet/features/cashu/presentation/screens/ecash_recovery_screens.dart';

import 'ecash_recovery_fakes.dart';
import 'ecash_test_fakes.dart';

Widget _app(Widget child, {List<Override> overrides = const []}) =>
    ProviderScope(
      overrides: overrides,
      child: ScreenUtilInit(
        designSize: const Size(390, 844),
        builder: (_, __) => MaterialApp(home: child),
      ),
    );

void _usePhoneSize(WidgetTester tester) {
  tester.view.physicalSize = const Size(1170, 2532);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
}

Future<void> _enter(WidgetTester tester, Key key, String text) =>
    tester.enterText(
      find.descendant(of: find.byKey(key), matching: find.byType(TextField)),
      text,
    );

void main() {
  group('not backed up banner', () {
    Future<void> pumpHome(WidgetTester tester, RecoveryHarness r) async {
      final h = EcashHarness(testMint: true);
      await tester.pumpWidget(
        _app(
          const EcashBetaScreen(),
          overrides: [
            ecashServiceProvider.overrideWith((ref) => h.service),
            ecashRecoveryProvider.overrideWith((ref) => r.recovery),
          ],
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('shown when not backed up, opens the backup flow', (
      tester,
    ) async {
      _usePhoneSize(tester);
      final r = RecoveryHarness(seed: vectorA);
      await pumpHome(tester, r);
      expect(find.byKey(const Key('ecash-not-backed-up')), findsOneWidget);
      expect(find.byKey(const Key('ecash-menu')), findsOneWidget);

      await tester.tap(find.byKey(const Key('ecash-not-backed-up')));
      await tester.pumpAndSettle();
      expect(find.byType(EcashBackupScreen), findsOneWidget);
      expect(find.text(ecashWordsWarning), findsOneWidget);
    });

    testWidgets('hidden once backed up', (tester) async {
      _usePhoneSize(tester);
      final r = RecoveryHarness(seed: vectorA);
      await r.recovery.markBackedUp();
      await pumpHome(tester, r);
      expect(find.byKey(const Key('ecash-not-backed-up')), findsNothing);
    });

    testWidgets('menu offers backup and restore', (tester) async {
      _usePhoneSize(tester);
      final r = RecoveryHarness(seed: vectorA);
      await pumpHome(tester, r);
      await tester.tap(find.byKey(const Key('ecash-menu')));
      await tester.pumpAndSettle();
      expect(find.text('Back up recovery words'), findsOneWidget);
      await tester.tap(find.text('Restore from recovery words'));
      await tester.pumpAndSettle();
      expect(find.byType(EcashRestoreScreen), findsOneWidget);
    });
  });

  group('EcashBackupScreen', () {
    Future<List<bool>> pumpBackup(
      WidgetTester tester,
      RecoveryHarness r, {
      bool authOk = true,
      int seed = 7,
    }) async {
      final secure = <bool>[];
      await tester.pumpWidget(
        _app(
          Builder(
            builder:
                (context) => Scaffold(
                  body: Center(
                    child: TextButton(
                      onPressed:
                          () => Navigator.of(context).push(
                            MaterialPageRoute<bool>(
                              builder:
                                  (_) => EcashBackupScreen(
                                    recovery: r.recovery,
                                    authenticate: (_) async => authOk,
                                    secureScreen: (on) async => secure.add(on),
                                    random: Random(seed),
                                  ),
                            ),
                          ),
                      child: const Text('open'),
                    ),
                  ),
                ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      return secure;
    }

    testWidgets('failed unlock shows no words', (tester) async {
      _usePhoneSize(tester);
      final r = RecoveryHarness(seed: vectorA);
      final secure = await pumpBackup(tester, r, authOk: false);
      await tester.tap(find.byKey(const Key('ecash-backup-reveal')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('ecash-backup-words')), findsNothing);
      expect(secure, isEmpty);
    });

    testWidgets('reveal, wrong answer, then correct marks backed up', (
      tester,
    ) async {
      _usePhoneSize(tester);
      final r = RecoveryHarness(seed: vectorB);
      final words = vectorB.split(' ');
      final secure = await pumpBackup(tester, r);

      await tester.tap(find.byKey(const Key('ecash-backup-reveal')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('ecash-backup-words')), findsOneWidget);
      expect(find.text('sausage'), findsOneWidget);
      expect(find.text('12'), findsOneWidget);
      expect(secure, [true]);

      await tester.tap(find.byKey(const Key('ecash-backup-written')));
      await tester.pumpAndSettle();

      // Same seeded Random as the screen: positions are predictable.
      final quiz = EcashBackupQuiz(words, random: Random(7));
      for (var i = 0; i < 3; i++) {
        await _enter(tester, Key('ecash-verify-$i'), 'wrong');
      }
      await tester.pump();
      await tester.tap(find.byKey(const Key('ecash-backup-confirm')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('ecash-backup-mismatch')), findsOneWidget);
      expect(r.state.backedUpAt, isNull);

      for (var i = 0; i < 3; i++) {
        await _enter(tester, Key('ecash-verify-$i'), words[quiz.positions[i]]);
      }
      await tester.pump();
      await tester.tap(find.byKey(const Key('ecash-backup-confirm')));
      await tester.pumpAndSettle();
      expect(r.state.backedUpAt, r.now);
      expect(find.byType(EcashBackupScreen), findsNothing);
      expect(secure, [true, false]);
    });

    testWidgets('going to the background hides the words', (tester) async {
      _usePhoneSize(tester);
      final r = RecoveryHarness(seed: vectorB);
      await pumpBackup(tester, r);
      await tester.tap(find.byKey(const Key('ecash-backup-reveal')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('ecash-backup-words')), findsOneWidget);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pumpAndSettle();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('ecash-backup-words')), findsNothing);
      expect(find.byKey(const Key('ecash-backup-reveal')), findsOneWidget);
    });
  });

  group('EcashRestoreScreen', () {
    Future<void> pumpRestore(
      WidgetTester tester,
      RecoveryHarness r,
      EcashHarness h,
    ) async {
      await tester.pumpWidget(
        _app(
          EcashRestoreScreen(
            recovery: r.recovery,
            service: h.service,
            secureScreen: (_) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> fundWallet(EcashHarness h, int sats) async {
      await h.service.mintFromLightning(sats);
    }

    testWidgets('invalid words show an error and do not restore', (
      tester,
    ) async {
      _usePhoneSize(tester);
      final r = RecoveryHarness(seed: vectorA);
      final h = EcashHarness();
      await pumpRestore(tester, r, h);
      await _enter(tester, const Key('ecash-restore-words'), 'abandon zebra');
      await tester.tap(find.byKey(const Key('ecash-restore-submit')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('ecash-restore-error')), findsOneWidget);
      expect(r.restorer.calls, isEmpty);
    });

    testWidgets('empty wallet: restores and shows the amount', (tester) async {
      _usePhoneSize(tester);
      final r = RecoveryHarness(seed: vectorA)..restorer.sats = 1234;
      final h = EcashHarness();
      await pumpRestore(tester, r, h);
      expect(find.byKey(const Key('ecash-restore-confirm')), findsNothing);
      await _enter(tester, const Key('ecash-restore-words'), vectorB);
      await tester.tap(find.byKey(const Key('ecash-restore-submit')));
      await tester.pumpAndSettle();
      expect(r.restorer.calls, [(vectorB, testMint)]);
      expect(find.text('Restored 1,234 sats'), findsOneWidget);
      expect(r.state.backedUpAt, isNotNull);
    });

    testWidgets('funded wallet needs the confirm box', (tester) async {
      _usePhoneSize(tester);
      final r = RecoveryHarness(seed: vectorA);
      await r.recovery.markBackedUp();
      final h = EcashHarness();
      await fundWallet(h, 50);
      await pumpRestore(tester, r, h);
      expect(find.textContaining('holds 50 sats'), findsOneWidget);
      await _enter(tester, const Key('ecash-restore-words'), vectorB);
      await tester.pump();
      final submit = find.byKey(const Key('ecash-restore-submit'));
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(r.restorer.calls, isEmpty);

      await tester.tap(find.byKey(const Key('ecash-restore-confirm')));
      await tester.pump();
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(r.restorer.calls, hasLength(1));
      expect(find.byKey(const Key('ecash-restore-result')), findsOneWidget);
    });

    testWidgets('funded, not backed up: blocked', (tester) async {
      _usePhoneSize(tester);
      final r = RecoveryHarness(seed: vectorA);
      final h = EcashHarness();
      await fundWallet(h, 50);
      await pumpRestore(tester, r, h);
      expect(find.byKey(const Key('ecash-restore-blocked')), findsOneWidget);
      expect(find.byKey(const Key('ecash-restore-confirm')), findsNothing);
      await _enter(tester, const Key('ecash-restore-words'), vectorB);
      await tester.tap(find.byKey(const Key('ecash-restore-submit')));
      await tester.pumpAndSettle();
      expect(r.restorer.calls, isEmpty);
    });
  });
}
