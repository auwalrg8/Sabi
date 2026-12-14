import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/features/send/services/branta_verification_service.dart';
import 'package:sabi_wallet/features/wallet/presentation/screens/send_screen.dart';
import 'package:sabi_wallet/l10n/localization.dart';
import 'package:sabi_wallet/services/app_state_service.dart';
import 'package:sabi_wallet/services/breez_spark_service.dart';
import 'package:sabi_wallet/services/contact_service.dart';
import 'package:sabi_wallet/services/profile_service.dart';
import 'package:sabi_wallet/services/secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/fake_breez_sdk.dart';

/// 15 sat invoice: the Send screen opens straight on Confirm.
const _invoice = 'lnbc150n1pjexampleqqqsyqcyq5rqwzqfqypqdq5xysxxatsyp3k7enxv4js';

/// Fake verifier: answers with whatever the test completes, and counts calls.
class _FakeVerifier implements PayeeVerifier {
  final calls = <String>[];
  Completer<PayeeVerification> pending = Completer<PayeeVerification>();

  @override
  Future<PayeeVerification> verify(String input) {
    calls.add(input);
    return pending.future;
  }
}

const _match = PayeeVerification(
  status: PayeeStatus.match,
  name: 'Acme Coffee',
  parentName: 'PayHub',
  verifyUrl: 'https://guardrail.branta.pro/v2/verify/abc',
  matched: [PayeeDestination(type: 'bolt11', value: _invoice)],
);

/// The Send button is enabled: a payee check never blocks the send.
void _expectSendEnabled(WidgetTester tester) {
  final button = tester.widget<SabiButton>(
    find.widgetWithText(SabiButton, 'Send 15 sats'),
  );
  expect(button.onPressed, isNotNull);
}

Future<void> _pumpFor(WidgetTester tester, [int frames = 12]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<void> _pumpSend(
  WidgetTester tester,
  _FakeVerifier verifier, {
  String? initialAddress = _invoice,
}) async {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [payeeVerifierProvider.overrideWithValue(verifier)],
      child: ScreenUtilInit(
        designSize: const Size(390, 844),
        builder:
            (_, __) => MaterialApp(
              localizationsDelegates: Localization.delegates,
              supportedLocales: Localization.supportedLocales,
              home: SendScreen(initialAddress: initialAddress),
            ),
      ),
    ),
  );
  await _pumpFor(tester);
}

void _settings({required bool enabled, bool suggested = true}) {
  FlutterSecureStorage.setMockInitialValues({
    'payee_verification_enabled': '$enabled',
    'payee_verification_suggested': '$suggested',
  });
}

void main() {
  setUpAll(() async {
    Hive.init(Directory.systemTemp.createTempSync('payee_verify').path);
    final appBox = await Hive.openBox('app_box');
    await appBox.putAll({
      'btc_ngn_rate': 156000000.0,
      'rate_timestamp': DateTime.now().millisecondsSinceEpoch,
    });
    FlutterSecureStorage.setMockInitialValues({});
    await SecureStorage.init();
    await AppStateService.init();
    await ContactService.init();
    await ProfileService.init();
  });

  tearDownAll(() => Hive.close());

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    BreezSparkService.debugSetSdk(FakeBreezSdk(balanceSats: 25000));
  });

  tearDown(() => BreezSparkService.debugSetSdk(null));

  testWidgets('toggle off: Branta is never called', (tester) async {
    _settings(enabled: false);
    final verifier = _FakeVerifier();
    await _pumpSend(tester, verifier);

    expect(find.text('Send 15 sats'), findsOneWidget);
    expect(verifier.calls, isEmpty);
    expect(find.byKey(const ValueKey('payee_check_loading')), findsNothing);
    expect(find.byKey(const ValueKey('payee_verified_card')), findsNothing);
  });

  testWidgets('loading: grey skeleton row while the check runs', (
    tester,
  ) async {
    _settings(enabled: true);
    final verifier = _FakeVerifier();
    await _pumpSend(tester, verifier);

    expect(verifier.calls, [_invoice]);
    expect(find.byKey(const ValueKey('payee_check_loading')), findsOneWidget);
    // Never blocks the send.
    _expectSendEnabled(tester);
  });

  testWidgets('match: green card next to Sabi\'s own amount', (tester) async {
    _settings(enabled: true);
    final verifier = _FakeVerifier();
    await _pumpSend(tester, verifier);
    verifier.pending.complete(_match);
    await _pumpFor(tester);

    expect(find.byKey(const ValueKey('payee_verified_card')), findsOneWidget);
    expect(find.text('Acme Coffee'), findsOneWidget);
    expect(find.text('Verified by Branta'), findsOneWidget);
    expect(find.text('View details'), findsOneWidget);
    expect(find.text('via PayHub'), findsOneWidget);
    expect(find.text('You are sending'), findsOneWidget);
    _expectSendEnabled(tester);
  });

  testWidgets('unknown: shows nothing', (tester) async {
    _settings(enabled: true);
    final verifier = _FakeVerifier();
    await _pumpSend(tester, verifier);
    verifier.pending.complete(const PayeeVerification.unknown());
    await _pumpFor(tester);

    expect(find.byKey(const ValueKey('payee_check_loading')), findsNothing);
    expect(find.byKey(const ValueKey('payee_verified_card')), findsNothing);
    expect(find.byKey(const ValueKey('payee_incomplete_note')), findsNothing);
    expect(find.text('Send 15 sats'), findsOneWidget);
  });

  testWidgets('incomplete: small grey note, send still allowed', (
    tester,
  ) async {
    _settings(enabled: true);
    final verifier = _FakeVerifier();
    await _pumpSend(tester, verifier);
    verifier.pending.complete(
      const PayeeVerification(status: PayeeStatus.incomplete),
    );
    await _pumpFor(tester);

    expect(find.text("Couldn't verify this payee right now"), findsOneWidget);
    expect(find.byKey(const ValueKey('payee_verified_card')), findsNothing);
    _expectSendEnabled(tester);
  });

  testWidgets('tampered: red sheet, Send anyway needs a second confirm', (
    tester,
  ) async {
    _settings(enabled: true);
    final verifier = _FakeVerifier();
    await _pumpSend(tester, verifier);
    verifier.pending.complete(
      const PayeeVerification(status: PayeeStatus.tampered),
    );
    await _pumpFor(tester);

    expect(find.text('This destination was changed'), findsOneWidget);
    expect(find.text('Do not send unless you trust it.'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
    expect(find.byKey(const ValueKey('payee_verified_card')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('payee_tampered_send_anyway')));
    await _pumpFor(tester);
    expect(find.text('Send anyway?'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('payee_tampered_confirm')));
    await _pumpFor(tester);
    expect(find.byKey(const ValueKey('payee_tampered_sheet')), findsNothing);
    expect(find.text('Send 15 sats'), findsOneWidget);
    expect(find.byKey(const ValueKey('payee_verified_card')), findsNothing);
  });

  testWidgets('tampered: Cancel goes back to pick a recipient', (
    tester,
  ) async {
    _settings(enabled: true);
    final verifier = _FakeVerifier();
    await _pumpSend(tester, verifier);
    verifier.pending.complete(
      const PayeeVerification(status: PayeeStatus.tampered),
    );
    await _pumpFor(tester);

    await tester.tap(find.text('Cancel'));
    await _pumpFor(tester);
    expect(find.text('Who are you paying?'), findsOneWidget);
    expect(find.text('Send 15 sats'), findsNothing);
  });

  testWidgets('suggests the setting once on the first Send', (tester) async {
    _settings(enabled: false, suggested: false);
    final verifier = _FakeVerifier();
    await _pumpSend(tester, verifier, initialAddress: null);

    expect(
      find.byKey(const ValueKey('payee_verification_suggestion')),
      findsOneWidget,
    );
    expect(find.text('Turn on'), findsOneWidget);
    expect(find.text('Not now'), findsOneWidget);

    await tester.tap(find.text('Not now'));
    await _pumpFor(tester);
    expect(
      find.byKey(const ValueKey('payee_verification_suggestion')),
      findsNothing,
    );
    expect(verifier.calls, isEmpty);

    // Shown once: the next Send does not suggest it again.
    await tester.pumpWidget(const SizedBox());
    await _pumpSend(tester, verifier, initialAddress: null);
    expect(
      find.byKey(const ValueKey('payee_verification_suggestion')),
      findsNothing,
    );
  });
}
