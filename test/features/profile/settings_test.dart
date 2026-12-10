import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi_pin_sheet.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi_settings.dart';
import 'package:sabi_wallet/features/profile/presentation/screens/profile_screen.dart';
import 'package:sabi_wallet/features/profile/presentation/screens/settings_screen.dart';
import 'package:sabi_wallet/features/trade/data/chat_settings.dart';
import 'package:sabi_wallet/features/trade/presentation/providers/chat_providers.dart';
import 'package:sabi_wallet/l10n/app_localizations.dart';
import 'package:sabi_wallet/services/firebase/firebase_notification_providers.dart';
import 'package:sabi_wallet/services/firebase_notification_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../trade/fake_dm_service.dart';

Future<void> _pumpFor(WidgetTester tester, [int frames = 10]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<void> _pumpSettings(
  WidgetTester tester, {
  ChatSettingsStore? chatSettings,
  FakeChatScheduler? scheduler,
  SettingsSection? initialSection,
  Size physicalSize = const Size(1080, 2340),
}) async {
  tester.view.physicalSize = physicalSize;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        chatSettingsStoreProvider.overrideWithValue(
          chatSettings ?? MemoryChatSettingsStore(),
        ),
        chatBackgroundSchedulerProvider.overrideWithValue(
          scheduler ?? FakeChatScheduler(),
        ),
      ],
      child: ScreenUtilInit(
        designSize: const Size(390, 844),
        builder:
            (_, __) => MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: SettingsScreen(initialSection: initialSection),
            ),
      ),
    ),
  );
  await _pumpFor(tester);
}

SabiSwitch _rowSwitch(WidgetTester tester, String key) =>
    tester.widget<SabiSwitch>(
      find.descendant(
        of: find.byKey(ValueKey(key)),
        matching: find.byType(SabiSwitch),
      ),
    );

Future<void> _tapRow(WidgetTester tester, String key) async {
  final row = find.byKey(ValueKey(key));
  await tester.ensureVisible(row);
  await _pumpFor(tester, 2);
  await tester.tap(row);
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

  group('Settings > Messages', () {
    setUp(() => FlutterSecureStorage.setMockInitialValues({}));

    testWidgets('shows the chat toggles with their saved values', (
      tester,
    ) async {
      await _pumpSettings(
        tester,
        chatSettings: MemoryChatSettingsStore(
          const ChatSettings(hasActivity: true, previews: true),
        ),
      );
      expect(find.text('MESSAGES'), findsOneWidget);
      expect(find.text('Message notifications'), findsOneWidget);
      expect(find.text('Show message previews'), findsOneWidget);
      expect(find.text('Publish my DM relays automatically'), findsOneWidget);
      // On by default after the first DM.
      expect(_rowSwitch(tester, 'chat_setting_notifications').value, isTrue);
      expect(_rowSwitch(tester, 'chat_setting_previews').value, isTrue);
      expect(_rowSwitch(tester, 'chat_setting_publish_relays').value, isTrue);
      expect(
        find.byKey(const ValueKey('chat_setting_publish_relays_off')),
        findsNothing,
      );
    });

    testWidgets('toggles persist and drive the background check', (
      tester,
    ) async {
      final store = MemoryChatSettingsStore();
      final scheduler = FakeChatScheduler();
      await _pumpSettings(tester, chatSettings: store, scheduler: scheduler);
      expect(scheduler.applied, [false]);
      // Previews need notifications.
      expect(_rowSwitch(tester, 'chat_setting_previews').onChanged, isNull);
      expect(find.text('Turn on message notifications first'), findsOneWidget);

      await _tapRow(tester, 'chat_setting_notifications');
      expect(store.value.notificationsChoice, isTrue);
      expect(scheduler.permissionRequests, 1);
      expect(scheduler.applied.last, isTrue);

      await _tapRow(tester, 'chat_setting_previews');
      expect(store.value.previews, isTrue);

      await _tapRow(tester, 'chat_setting_notifications');
      expect(store.value.notificationsChoice, isFalse);
      expect(scheduler.permissionRequests, 1); // only asked when turning on
      expect(scheduler.applied.last, isFalse);
      expect(_rowSwitch(tester, 'chat_setting_previews').onChanged, isNull);

      await _tapRow(tester, 'chat_setting_publish_relays');
      expect(store.value.publishDmRelays, isFalse);
      expect(
        find.byKey(const ValueKey('chat_setting_publish_relays_off')),
        findsOneWidget,
      );
    });

    testWidgets('opening at the Messages section scrolls it into view', (
      tester,
    ) async {
      // Short screen: the Messages group starts below the fold.
      await _pumpSettings(
        tester,
        physicalSize: const Size(1080, 1200),
        initialSection: SettingsSection.messages,
      );
      final screenHeight = tester.view.physicalSize.height / 3;
      final header = tester.getRect(find.text('MESSAGES'));
      expect(header.top, greaterThanOrEqualTo(0));
      expect(header.top, lessThan(screenHeight / 3));
      // Scrolled past Security.
      expect(tester.getRect(find.text('SECURITY')).bottom, lessThan(0));
      await _pumpFor(tester, 40); // highlight fades out
    });

    testWidgets('without a section the screen opens at the top', (
      tester,
    ) async {
      await _pumpSettings(tester, physicalSize: const Size(1080, 1200));
      expect(
        tester.getRect(find.text('SECURITY')).top,
        greaterThanOrEqualTo(0),
      );
      final relays = find.byKey(const ValueKey('chat_setting_publish_relays'));
      expect(
        tester.getRect(relays).top,
        greaterThan(tester.view.physicalSize.height / 3),
      );
    });
  });
}
