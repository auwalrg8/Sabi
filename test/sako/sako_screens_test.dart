import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/features/cashu/data/fake_cashu_wallet.dart';
import 'package:sabi_wallet/features/cashu/presentation/screens/ecash_beta_screen.dart';
import 'package:sabi_wallet/features/sako/presentation/sako_receive_screen.dart';
import 'package:sabi_wallet/features/sako/presentation/sako_send_screen.dart';
import 'package:sabi_wallet/l10n/app_localizations.dart';
import 'package:sako/sako.dart';

import '../cashu/ecash_test_fakes.dart';
import 'sako_controllers_test.dart' show Phone;
import 'sako_test_support.dart';

Future<void> pump(WidgetTester tester, Phone phone, Widget screen) async {
  tester.view.physicalSize = const Size(1170, 4200);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: phone.container,
      child: ScreenUtilInit(
        designSize: const Size(390, 844),
        builder:
            (_, __) => MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: screen,
            ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('Send by SMS screen', () {
    testWidgets('the warning and test-mode banner are always on screen', (
      tester,
    ) async {
      final phone = Phone(EcashHarness());
      await pump(tester, phone, const SakoSendScreen());
      expect(find.byKey(const Key('sako-warning')), findsOneWidget);
      expect(find.text('This is like cash in an envelope'), findsOneWidget);
      expect(find.byKey(const Key('sako-beta-banner')), findsOneWidget);
      expect(find.textContaining('Beta limit'), findsOneWidget);
    });

    testWidgets('no amount: nothing is created', (tester) async {
      final phone = Phone(EcashHarness());
      await phone.h.service.mintFromLightning(1000);
      await pump(tester, phone, const SakoSendScreen());
      await tester.tap(find.byKey(const Key('sako-prepare')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('sako-understand-confirm')));
      await tester.pumpAndSettle();
      expect(find.text('Enter an amount.'), findsOneWidget);
      expect(await phone.h.service.balance(), 1000);
      expect(phone.composer.opened, isEmpty);
    });

    testWidgets('must accept the warning sheet before a token is made', (
      tester,
    ) async {
      final phone = Phone(EcashHarness());
      await phone.h.service.mintFromLightning(1000);
      await pump(tester, phone, const SakoSendScreen());
      await tester.enterText(find.byKey(const Key('sako-amount')), '40');
      await tester.tap(find.byKey(const Key('sako-prepare')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sako-understand-title')), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(await phone.h.service.balance(), 1000, reason: 'declined');
      expect(phone.sendState.flow, isNull);
    });

    testWidgets('prepare, open the SMS app, confirm, done', (tester) async {
      final phone = Phone(EcashHarness());
      await phone.h.service.mintFromLightning(1000);
      await pump(tester, phone, const SakoSendScreen());
      await tester.enterText(find.byKey(const Key('sako-amount')), '40');
      await tester.enterText(
        find.byKey(const Key('sako-phone')),
        '0803 123 4567',
      );
      await tester.tap(find.byKey(const Key('sako-prepare')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('sako-understand-confirm')));
      await tester.pumpAndSettle();
      expect(await phone.h.service.balance(), 960);
      expect(find.byKey(const Key('sako-segments')), findsOneWidget);
      expect(find.textContaining('text message'), findsWidgets);

      await tester.tap(find.byKey(const Key('sako-open-sms')));
      await tester.pumpAndSettle();
      expect(phone.composer.opened, hasLength(1));
      expect(phone.composer.opened.single.scheme, 'sms');
      // The confirm sheet follows the launch.
      expect(find.text('Did you press Send in your SMS app?'), findsWidgets);
      await tester.tap(find.byKey(const Key('sako-yes-sent')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sako-send-end')), findsOneWidget);
      expect(
        find.text('All texts sent. Ask the receiver to claim the ecash.'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('sako-done')));
      await tester.pumpAndSettle();
      expect(phone.sendState.flow, isNull);
    });

    testWidgets('the mode hint says a long text is billed as several SMS', (
      tester,
    ) async {
      final phone = Phone(EcashHarness());
      await pump(tester, phone, const SakoSendScreen());
      expect(find.text('Long text'), findsOneWidget);
      expect(find.text('One text'), findsNothing);
      expect(
        find.textContaining('longer than one SMS'),
        findsOneWidget,
        reason: 'the default mode must not promise a single SMS',
      );
      await tester.tap(find.text('Short parts'));
      await tester.pumpAndSettle();
      expect(find.textContaining('153 characters'), findsOneWidget);
      expect(find.textContaining('longer than one SMS'), findsNothing);
    });

    testWidgets('long text: the real SMS count is shown before sending', (
      tester,
    ) async {
      final phone = Phone(EcashHarness());
      phone.send.prepare(syntheticToken('testmint_shaped_1000sat'));
      await pump(tester, phone, const SakoSendScreen());
      final st = phone.sendState;
      expect(st.flow!.total, 1, reason: 'one message');
      expect(st.segmentCount, greaterThan(1), reason: 'a token needs more');
      expect(
        find.text(
          'This is one long text message. Your carrier will send it as '
          '${st.segmentCount} SMS and may bill each one.',
        ),
        findsOneWidget,
      );
      expect(phone.composer.opened, isEmpty, reason: 'nothing sent yet');
    });

    testWidgets('short parts: the count is the number of parts', (
      tester,
    ) async {
      final phone = Phone(EcashHarness());
      phone.send.prepare(
        syntheticToken('testmint_shaped_1000sat'),
        mode: SakoMode.parts,
      );
      await pump(tester, phone, const SakoSendScreen());
      final st = phone.sendState;
      expect(st.flow!.total, greaterThan(1));
      expect(st.segmentCount, st.flow!.total, reason: 'one SMS per part');
      expect(
        find.text('This will be ${st.segmentCount} text messages.'),
        findsOneWidget,
      );
    });

    testWidgets('"No" keeps the same text ready to try again', (tester) async {
      final phone = Phone(EcashHarness());
      await phone.h.service.mintFromLightning(1000);
      await pump(tester, phone, const SakoSendScreen());
      await tester.enterText(find.byKey(const Key('sako-amount')), '40');
      await tester.tap(find.byKey(const Key('sako-prepare')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('sako-understand-confirm')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('sako-open-sms')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('sako-not-sent')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sako-open-sms')), findsOneWidget);
      expect(find.byKey(const Key('sako-send-end')), findsNothing);
    });
  });

  group('Receive by SMS screen', () {
    Future<(Phone, String)> bobAndFrame() async {
      final ledger = FakeCashuLedger();
      final alice = Phone(EcashHarness(ledger: ledger));
      final bob = Phone(EcashHarness(ledger: ledger));
      await alice.h.service.mintFromLightning(1000);
      final token = FakeCashuWallet.toSakoShape(
        await alice.h.service.createToken(300),
      );
      return (bob, SakoEncoder().encodeToken(token).frames.single);
    }

    testWidgets('paste, see the amount, claim on a tap', (tester) async {
      final (bob, frame) = await bobAndFrame();
      bob.clipboard.text = frame;
      await pump(tester, bob, const SakoReceiveScreen());
      expect(find.byKey(const Key('sako-candidate')), findsNothing);
      await tester.tap(find.byKey(const Key('sako-paste')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sako-candidate')), findsOneWidget);
      expect(find.textContaining('300 sats'), findsOneWidget);
      expect(
        find.text(
          'This text has no signature proof, so it could not be checked offline.',
        ),
        findsOneWidget,
      );
      expect(await bob.h.service.balance(), 0, reason: 'never auto-claimed');
      await tester.tap(find.byKey(const Key('sako-claim')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sako-claimed')), findsOneWidget);
      expect(find.text('Claimed 300 sats.'), findsOneWidget);
      expect(await bob.h.service.balance(), 300);
    });

    testWidgets('keep for later lists it, delete removes it', (tester) async {
      final (bob, frame) = await bobAndFrame();
      bob.clipboard.text = frame;
      await pump(tester, bob, const SakoReceiveScreen());
      await tester.tap(find.byKey(const Key('sako-paste')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('sako-keep')));
      await tester.pumpAndSettle();
      expect(find.text('Waiting to be claimed'), findsOneWidget);
      expect(find.text('Waiting for a connection'), findsOneWidget);
      expect(find.byKey(const Key('sako-candidate')), findsNothing);
      final id = bob.receiveState.pendingClaims.single.id;
      await tester.tap(find.byKey(Key('sako-delete-$id')));
      await tester.pumpAndSettle();
      expect(find.text('Waiting to be claimed'), findsNothing);
    });

    testWidgets('an empty clipboard says so; text is never shown', (
      tester,
    ) async {
      final (bob, frame) = await bobAndFrame();
      await pump(tester, bob, const SakoReceiveScreen());
      await tester.tap(find.byKey(const Key('sako-paste')));
      await tester.pumpAndSettle();
      expect(find.text('The clipboard is empty.'), findsOneWidget);
      bob.clipboard.text = frame;
      await tester.tap(find.byKey(const Key('sako-paste')));
      await tester.pumpAndSettle();
      expect(find.textContaining(frame.substring(0, 20)), findsNothing);
    });
  });

  testWidgets('the Ecash screen shows both entries only with the flag on', (
    tester,
  ) async {
    Future<void> pumpEcash(bool sako) async {
      tester.view.physicalSize = const Size(1170, 4200);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);
      final phone = Phone(EcashHarness(), enabled: sako);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: phone.container,
          child: ScreenUtilInit(
            designSize: const Size(390, 844),
            builder:
                (_, __) => MaterialApp(
                  localizationsDelegates:
                      AppLocalizations.localizationsDelegates,
                  supportedLocales: AppLocalizations.supportedLocales,
                  home: const EcashBetaScreen(),
                ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await pumpEcash(false);
    expect(find.byKey(const Key('ecash-sako-send')), findsNothing);
    expect(find.byKey(const Key('ecash-sako-receive')), findsNothing);
    await pumpEcash(true);
    expect(find.byKey(const Key('ecash-sako-send')), findsOneWidget);
    expect(find.byKey(const Key('ecash-sako-receive')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('ecash-sako-send')));
    await tester.tap(find.byKey(const Key('ecash-sako-send')));
    await tester.pumpAndSettle();
    expect(find.byType(SakoSendScreen), findsOneWidget);
  });
}
