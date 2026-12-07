import 'package:bip39/bip39.dart' as bip39;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/core/services/secure_storage_service.dart';
import 'package:sabi_wallet/features/auth/presentation/screens/biometric_auth_screen.dart';
import 'package:sabi_wallet/features/onboarding/presentation/screens/seed_recovery_screen.dart';
import 'package:sabi_wallet/features/profile/presentation/screens/change_pin_screen.dart';

void main() {
  group('PinAttempt lockout policy', () {
    test('no lockout for the first four wrong PINs', () {
      for (var i = 1; i < PinAttempt.freeAttempts; i++) {
        expect(PinAttempt.lockoutAfter(i), isNull);
      }
    });

    test('30 s after the fifth, doubling after that, capped at 1 h', () {
      expect(PinAttempt.lockoutAfter(5), const Duration(seconds: 30));
      expect(PinAttempt.lockoutAfter(6), const Duration(minutes: 1));
      expect(PinAttempt.lockoutAfter(7), const Duration(minutes: 2));
      expect(PinAttempt.lockoutAfter(12), const Duration(hours: 1));
      expect(PinAttempt.lockoutAfter(100), const Duration(hours: 1));
    });

    test('wait text', () {
      expect(
        PinAttempt.waitText(const Duration(seconds: 30)),
        'Try again in 30s',
      );
      expect(
        PinAttempt.waitText(const Duration(seconds: 61)),
        'Try again in 2 min',
      );
      expect(PinAttempt.waitText(const Duration(hours: 1)), 'Try again in 1 h');
    });
  });

  group('SecureStorageService.attemptPin', () {
    late SecureStorageService storage;
    final t0 = DateTime(2026, 1, 1, 12);

    setUp(() {
      FlutterSecureStorage.setMockInitialValues({'pin_code': '2580'});
      storage = SecureStorageService();
    });

    test('right PIN passes', () async {
      final r = await storage.attemptPin('2580', now: t0);
      expect(r.ok, isTrue);
    });

    test('counts down, then locks on the fifth wrong PIN', () async {
      for (var left = 4; left >= 1; left--) {
        final r = await storage.attemptPin('0000', now: t0);
        expect(r.ok, isFalse);
        expect(r.attemptsLeft, left);
      }
      final locked = await storage.attemptPin('0000', now: t0);
      expect(locked.lockedFor, const Duration(seconds: 30));
    });

    test('even the right PIN is refused while locked', () async {
      for (var i = 0; i < 5; i++) {
        await storage.attemptPin('0000', now: t0);
      }
      final during = await storage.attemptPin(
        '2580',
        now: t0.add(const Duration(seconds: 10)),
      );
      expect(during.ok, isFalse);
      expect(during.isLocked, isTrue);

      final after = await storage.attemptPin(
        '2580',
        now: t0.add(const Duration(seconds: 31)),
      );
      expect(after.ok, isTrue);
      // A correct PIN clears the count.
      expect(await storage.pinLockRemaining(now: t0), isNull);
      final next = await storage.attemptPin('0000', now: t0);
      expect(next.attemptsLeft, 4);
    });

    test('lockout survives a new service instance (app restart)', () async {
      for (var i = 0; i < 5; i++) {
        await storage.attemptPin('0000', now: t0);
      }
      final restarted = SecureStorageService();
      expect(
        await restarted.pinLockRemaining(now: t0),
        const Duration(seconds: 30),
      );
    });

    test('a clock moved back cannot lock for longer than the cap', () async {
      for (var i = 0; i < 5; i++) {
        await storage.attemptPin('0000', now: t0);
      }
      final weekEarlier = t0.subtract(const Duration(days: 7));
      expect(
        await storage.pinLockRemaining(now: weekEarlier),
        PinAttempt.maxLockout,
      );
    });
  });

  group('isWeakPin', () {
    test('flags repeated digits and straight runs', () {
      for (final pin in ['0000', '1111', '1234', '6789', '9876', '3210']) {
        expect(isWeakPin(pin), isTrue, reason: pin);
      }
    });

    test('accepts other PINs', () {
      for (final pin in ['2580', '1235', '0912', '1122', '7391']) {
        expect(isWeakPin(pin), isFalse, reason: pin);
      }
    });
  });

  group('checkRecoveryPhrase', () {
    final phrase = bip39.generateMnemonic(strength: 128);

    test('accepts a valid 12-word phrase', () {
      final c = checkRecoveryPhrase(phrase);
      expect(c.error, isNull);
      expect(c.mnemonic, phrase);
    });

    test('accepts a valid 24-word phrase', () {
      final long = bip39.generateMnemonic(strength: 256);
      expect(checkRecoveryPhrase(long).error, isNull);
    });

    test('tidies case, new lines and numbering from a copied list', () {
      final words = phrase.split(' ');
      final messy = [
        for (var i = 0; i < words.length; i++)
          '${i + 1}. ${words[i].toUpperCase()}',
      ].join('\n');
      final c = checkRecoveryPhrase(messy);
      expect(c.error, isNull);
      expect(c.mnemonic, phrase);
    });

    test('names a misspelled word', () {
      final words = phrase.split(' ')..[3] = 'bitcoinn';
      final c = checkRecoveryPhrase(words.join(' '));
      expect(c.unknown, ['bitcoinn']);
      expect(c.error, contains('"bitcoinn"'));
    });

    test('rejects the wrong number of words', () {
      final c = checkRecoveryPhrase(phrase.split(' ').take(11).join(' '));
      expect(c.error, contains('You entered 11'));
    });

    test('rejects real words in the wrong order (bad checksum)', () {
      final words = phrase.split(' ');
      // Swap words until the checksum breaks (almost always the first try).
      var swapped = words;
      for (var i = 1; i < words.length; i++) {
        swapped =
            [...words]
              ..[0] = words[i]
              ..[i] = words[0];
        if (!bip39.validateMnemonic(swapped.join(' '))) break;
      }
      final c = checkRecoveryPhrase(swapped.join(' '));
      expect(c.error, contains('right order'));
    });

    test('word helpers', () {
      expect(isRecoveryWord('abandon'), isTrue);
      expect(isRecoveryWord('aband'), isFalse);
      expect(couldBeRecoveryWord('aband'), isTrue);
      expect(couldBeRecoveryWord('xq'), isFalse);
    });
  });

  group('Lock screen', () {
    Future<void> pumpLock(WidgetTester tester) async {
      // A typical phone screen (360 x 780 logical pixels).
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          child: ScreenUtilInit(
            designSize: const Size(390, 844),
            builder: (_, __) => const MaterialApp(home: BiometricAuthScreen()),
          ),
        ),
      );
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    Future<void> typePin(WidgetTester tester, String pin) async {
      for (final d in pin.split('')) {
        await tester.tap(find.text(d).last);
        await tester.pump();
      }
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    testWidgets('warns before locking, then locks the keypad', (tester) async {
      FlutterSecureStorage.setMockInitialValues({'pin_code': '2580'});
      await pumpLock(tester);
      expect(find.text('Welcome back'), findsOneWidget);

      for (var i = 0; i < 3; i++) {
        await typePin(tester, '1357');
      }
      expect(find.text('Incorrect PIN. 2 tries left'), findsOneWidget);

      await typePin(tester, '1357');
      await typePin(tester, '1357');
      expect(find.textContaining('Too many wrong PINs'), findsOneWidget);

      // Taps are ignored while locked: the right PIN does nothing.
      await typePin(tester, '2580');
      expect(find.byType(BiometricAuthScreen), findsOneWidget);
      expect(find.textContaining('Too many wrong PINs'), findsOneWidget);

      // Dispose the screen so its countdown timer stops.
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('Forgot PIN explains the recovery phrase route', (
      tester,
    ) async {
      FlutterSecureStorage.setMockInitialValues({'pin_code': '2580'});
      await pumpLock(tester);
      await tester.tap(find.text('Forgot PIN?'));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.text('Forgot your PIN?'), findsOneWidget);
      expect(find.textContaining('recovery phrase'), findsWidgets);
    });
  });
}
