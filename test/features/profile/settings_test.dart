import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi_pin_sheet.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi_settings.dart';
import 'package:sabi_wallet/features/profile/presentation/screens/profile_screen.dart';
import 'package:sabi_wallet/features/profile/presentation/screens/settings_screen.dart';
import 'package:sabi_wallet/l10n/app_localizations.dart';
import 'package:sabi_wallet/services/firebase/firebase_notification_providers.dart';
import 'package:sabi_wallet/services/firebase_notification_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _pumpFor(WidgetTester tester, [int frames = 10]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<void> _pumpSettings(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      child: ScreenUtilInit(
        designSize: const Size(390, 844),
        builder:
            (_, __) => const MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: SettingsScreen(),
            ),
      ),
    ),
  );
  await _pumpFor(tester);
}

SabiSwitch _biometricSwitch(WidgetTester tester) => tester.widget<SabiSwitch>(
  find.descendant(
    of: find.ancestor(
      of: find.text('Biometric login'),
      matching: find.byType(SabiSettingsRow),
    ),
    matching: find.byType(SabiSwitch),
  ),
);

void main() {
  group('NotificationPreferences', () {
    test('loads saved choices (they used to reset every launch)', () async {
      SharedPreferences.setMockInitialValues({
        'notif_payments': false,
        'notif_sound': false,
      });
      final prefs = await NotificationPreferences.load();
      expect(prefs.paymentsEnabled, isFalse);
      expect(prefs.soundEnabled, isFalse);
      expect(prefs.vtuEnabled, isTrue);
    });

    test('allows() follows the category switches', () {
      const prefs = NotificationPreferences(
        paymentsEnabled: false,
        socialEnabled: true,
        vtuEnabled: false,
      );
      expect(prefs.allows(PushNotificationType.paymentReceived), isFalse);
      expect(prefs.allows(PushNotificationType.zapReceived), isTrue);
      expect(prefs.allows(PushNotificationType.vtuOrderFailed), isFalse);
      expect(prefs.allows(PushNotificationType.general), isTrue);
    });

    test('notifier restores saved choices', () async {
      SharedPreferences.setMockInitialValues({'notif_vtu': false});
      final container = ProviderContainer();
      addTearDown(container.dispose);
      container.read(notificationPreferencesProvider);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(
        container.read(notificationPreferencesProvider).vtuEnabled,
        isFalse,
      );
    });
  });

  test('shortKey shortens long keys only', () {
    expect(shortKey('npub1short'), 'npub1short');
    final long = 'npub1${'a' * 58}';
    expect(shortKey(long), '${long.substring(0, 12)}…${long.substring(55)}');
  });

  group('Settings', () {
    testWidgets('without a PIN, biometrics is off and locked', (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      await _pumpSettings(tester);
      expect(find.text('Create PIN'), findsOneWidget);
      expect(find.text('Turn off PIN'), findsNothing);
      expect(find.text('Create a PIN first'), findsOneWidget);
      expect(_biometricSwitch(tester).onChanged, isNull);
    });

    testWidgets('turning off the PIN asks for the PIN', (tester) async {
      FlutterSecureStorage.setMockInitialValues({'pin_code': '2580'});
      await _pumpSettings(tester);
      expect(find.text('Change PIN'), findsOneWidget);
      expect(_biometricSwitch(tester).onChanged, isNotNull);

      await tester.tap(find.text('Turn off PIN'));
      await _pumpFor(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Turn off PIN'));
      await _pumpFor(tester, 15);
      expect(find.byType(SabiPinSheet), findsOneWidget);
    });
  });
}
