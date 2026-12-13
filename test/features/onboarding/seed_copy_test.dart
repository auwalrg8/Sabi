import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/core/services/sensitive_clipboard.dart';
import 'package:sabi_wallet/features/onboarding/presentation/screens/seed_phrase_screen.dart';

const _phrase =
    'abandon abandon abandon abandon abandon abandon abandon abandon '
    'abandon abandon abandon about';

/// In-memory clipboard that records what the screen did with it.
class FakeClipboardPort implements ClipboardPort {
  String? text;
  bool sensitive = false;
  int clears = 0;

  /// When true, reads return null (Android, app in the background).
  bool unreadable = false;

  @override
  Future<void> setSensitive(String value) async {
    text = value;
    sensitive = true;
  }

  @override
  Future<String?> getText() async => unreadable ? null : text;

  @override
  Future<void> clear() async {
    clears++;
    text = null;
  }
}

Future<FakeClipboardPort> _pumpBackup(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1170, 2532);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
  FlutterSecureStorage.setMockInitialValues({'wallet_seed': _phrase});
  final port = FakeClipboardPort();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [clipboardPortProvider.overrideWithValue(port)],
      child: ScreenUtilInit(
        designSize: const Size(390, 844),
        builder:
            (_, __) => MaterialApp(
              theme: ThemeData(splashFactory: InkRipple.splashFactory),
              home: const SeedPhraseScreen(isExistingWallet: true),
            ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return port;
}

void main() {
  group('SensitiveClipboard', () {
    test('clears after 60 seconds if the phrase is still there', () async {
      final port = FakeClipboardPort();
      final clipboard = SensitiveClipboard(
        port,
        clearAfter: const Duration(milliseconds: 10),
      );
      await clipboard.copy('secret words');
      expect(port.text, 'secret words');
      expect(port.sensitive, isTrue);
      expect(clipboard.pendingClear, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(port.clears, 1);
      expect(port.text, isNull);
    });

    test('leaves the clipboard alone if something else was copied', () async {
      final port = FakeClipboardPort();
      final clipboard = SensitiveClipboard(
        port,
        clearAfter: const Duration(milliseconds: 10),
      );
      await clipboard.copy('secret words');
      port.text = 'a shopping list';
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(port.clears, 0);
      expect(port.text, 'a shopping list');
    });

    test('when the clipboard cannot be read, asks the port to clear '
        '(the native side only clears its own clip)', () async {
      final port = FakeClipboardPort()..unreadable = true;
      final clipboard = SensitiveClipboard(
        port,
        clearAfter: const Duration(milliseconds: 10),
      );
      await clipboard.copy('secret words');
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(port.clears, 1);
    });

    test('defaults to 60 seconds', () {
      expect(
        SensitiveClipboard(FakeClipboardPort()).clearAfter,
        const Duration(seconds: 60),
      );
    });
  });

  group('Backup phrase copy', () {
    testWidgets('Copy shows a warning; Cancel copies nothing', (tester) async {
      final port = await _pumpBackup(tester);
      expect(find.byKey(const ValueKey('seed_copy')), findsNothing);

      await tester.tap(find.text('Tap to reveal'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('seed_copy')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('seed_copy')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('seed_copy_sheet')), findsOneWidget);
      expect(find.text(seedCopyWarning), findsOneWidget);
      expect(
        seedCopyWarning,
        'Anyone with these words can take your funds. Only paste them '
        'somewhere private.',
      );

      await tester.tap(find.byKey(const ValueKey('seed_copy_cancel')));
      await tester.pumpAndSettle();
      expect(port.text, isNull);
    });

    testWidgets('Copy puts the phrase on the clipboard, toasts and clears '
        'it after 60 seconds', (tester) async {
      final haptics = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'HapticFeedback.vibrate') {
            haptics.add('${call.arguments}');
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      final port = await _pumpBackup(tester);
      await tester.tap(find.text('Tap to reveal'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('seed_copy')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('seed_copy_confirm')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(port.text, _phrase);
      expect(port.sensitive, isTrue);
      expect(find.text(seedCopiedMessage), findsOneWidget);
      expect(seedCopiedMessage, 'Copied. Clipboard clears in 60 seconds.');
      expect(haptics, contains('HapticFeedbackType.mediumImpact'));

      // Still there just before the minute is up.
      await tester.pump(const Duration(seconds: 58));
      expect(port.text, _phrase);
      expect(port.clears, 0);

      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(port.clears, 1);
      expect(port.text, isNull);

      // Let the snackbar go before the test ends.
      await tester.pumpAndSettle(const Duration(seconds: 5));
    });
  });
}
