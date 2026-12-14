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

/// 15 sat invoice: carries its own amount, so To goes straight to Confirm.
const _invoice = 'lnbc150n1pjexampleqqqsyqcyq5rqwzqfqypqdq5xysxxatsyp3k7enxv4js';

/// Invoice without an amount: To goes to Amount.
const _openInvoice = 'lnbc1pjexampleqqqsyqcyq5rqwzqfqypqdq5xysxxatsyp3k7enxv4js';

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
  matched: [
    PayeeDestination(type: 'bolt11', value: _invoice),
    PayeeDestination(type: 'bolt11', value: _openInvoice),
  ],
);

const _toCard = ValueKey('payee_to_card');
const _confirmCard = ValueKey('payee_verified_card');
const _loading = ValueKey('payee_check_loading');

void _expectOnTo() => expect(find.text('Who are you paying?'), findsOneWidget);

Future<void> _tapContinue(WidgetTester tester) async {
  await tester.tap(find.widgetWithText(SabiButton, 'Continue'));
  await _pumpFor(tester);
}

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

  testWidgets('toggle off: Branta is never called, To moves on at once', (
    tester,
  ) async {
    _settings(enabled: false);
    final verifier = _FakeVerifier();
    await _pumpSend(tester, verifier);

    expect(find.text('Send 15 sats'), findsOneWidget);
    expect(verifier.calls, isEmpty);
    expect(find.byKey(_loading), findsNothing);
    expect(find.byKey(_toCard), findsNothing);
    expect(find.byKey(_confirmCard), findsNothing);
  });

  testWidgets('To step: grey skeleton under the field while checking', (
    tester,
  ) async {
    _settings(enabled: true);
    final verifier = _FakeVerifier();
    await _pumpSend(tester, verifier);

    _expectOnTo();
    expect(verifier.calls, [_invoice]);
    expect(find.byKey(_loading), findsOneWidget);
    expect(find.byKey(_toCard), findsNothing);
  });

  testWidgets('To step: match shows the payee card under the field', (
    tester,
  ) async {
    _settings(enabled: true);
    final verifier = _FakeVerifier();
    await _pumpSend(tester, verifier);
    verifier.pending.complete(_match);
    await _pumpFor(tester);

    _expectOnTo();
    expect(find.byKey(_loading), findsNothing);
    expect(find.byKey(_toCard), findsOneWidget);
    final card = find.byKey(_toCard);
    expect(
      find.descendant(of: card, matching: find.text('Acme Coffee')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: card, matching: find.text('Verified by Branta')),
      findsOneWidget,
    );
    // The card sits directly under the recipient field.
    final field = tester.getRect(find.byType(TextField).first);
    final cardRect = tester.getRect(card);
    expect(cardRect.top, greaterThan(field.bottom));
    expect(cardRect.top - field.bottom, lessThan(40));

    // Continue carries the result to Confirm: full card, no second lookup.
    await _tapContinue(tester);
    expect(find.byKey(_confirmCard), findsOneWidget);
    expect(find.text('You are sending'), findsOneWidget);
    _expectSendEnabled(tester);
    expect(verifier.calls, hasLength(1));
  });

  testWidgets('match carries to Amount (one line) and Confirm, one lookup', (
    tester,
  ) async {
    _settings(enabled: true);
    final verifier = _FakeVerifier();
    await _pumpSend(tester, verifier, initialAddress: _openInvoice);
    verifier.pending.complete(_match);
    await _pumpFor(tester);
    expect(find.byKey(_toCard), findsOneWidget);

    await _tapContinue(tester);
    final line = find.byKey(const ValueKey('payee_amount_line'));
    expect(line, findsOneWidget);
    expect(
      find.descendant(of: line, matching: find.text('Acme Coffee')),
      findsOneWidget,
    );
    // Above the keypad.
    expect(
      tester.getRect(line).bottom,
      lessThanOrEqualTo(tester.getRect(find.text('1')).top),
    );

    await tester.tap(find.text('1'));
    await tester.tap(find.text('5'));
    await _pumpFor(tester, 4);
    await _tapContinue(tester);
    expect(find.byKey(_confirmCard), findsOneWidget);
    expect(verifier.calls, [_openInvoice]);
  });

  testWidgets('To step: editing the field drops the card', (tester) async {
    _settings(enabled: true);
    final verifier = _FakeVerifier();
    await _pumpSend(tester, verifier);
    verifier.pending.complete(_match);
    await _pumpFor(tester);
    expect(find.byKey(_toCard), findsOneWidget);

    await tester.enterText(find.byType(TextField).first, '${_invoice}x');
    await _pumpFor(tester, 2);
    expect(find.byKey(_toCard), findsNothing);
  });

  testWidgets('To step: unknown shows nothing and moves on', (tester) async {
    _settings(enabled: true);
    final verifier = _FakeVerifier();
    await _pumpSend(tester, verifier);
    verifier.pending.complete(const PayeeVerification.unknown());
    await _pumpFor(tester);

    expect(find.byKey(_loading), findsNothing);
    expect(find.byKey(_toCard), findsNothing);
    expect(find.byKey(_confirmCard), findsNothing);
    expect(find.byKey(const ValueKey('payee_incomplete_note')), findsNothing);
    _expectSendEnabled(tester);
  });

  testWidgets('To step: incomplete shows the grey note, send still allowed', (
    tester,
  ) async {
    _settings(enabled: true);
    final verifier = _FakeVerifier();
    await _pumpSend(tester, verifier);
    verifier.pending.complete(
      const PayeeVerification(status: PayeeStatus.incomplete),
    );
    await _pumpFor(tester);

    _expectOnTo();
    expect(find.text("Couldn't verify this payee right now"), findsOneWidget);
    expect(find.byKey(_toCard), findsNothing);

    await _tapContinue(tester);
    expect(find.text("Couldn't verify this payee right now"), findsOneWidget);
    expect(find.byKey(_confirmCard), findsNothing);
    _expectSendEnabled(tester);
  });

  testWidgets('To step: tampered warns before any amount is typed', (
    tester,
  ) async {
    _settings(enabled: true);
    final verifier = _FakeVerifier();
    await _pumpSend(tester, verifier, initialAddress: _openInvoice);
    verifier.pending.complete(
      const PayeeVerification(status: PayeeStatus.tampered),
    );
    await _pumpFor(tester);

    expect(find.text('This destination was changed'), findsOneWidget);
    expect(find.text('Do not send unless you trust it.'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
    expect(find.byKey(_toCard), findsNothing);
    // Still on To: the Amount keypad has not been shown.
    _expectOnTo();
    expect(find.byKey(const ValueKey('amount')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('payee_tampered_send_anyway')));
    await _pumpFor(tester);
    expect(find.text('Send anyway?'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('payee_tampered_confirm')));
    await _pumpFor(tester);
    expect(find.byKey(const ValueKey('payee_tampered_sheet')), findsNothing);
    // Confirmed twice: moves on to Amount, with no verified card anywhere.
    expect(find.byKey(const ValueKey('amount')), findsOneWidget);
    expect(find.byKey(const ValueKey('payee_amount_line')), findsNothing);
  });

  testWidgets('To step: tampered Cancel clears the recipient', (tester) async {
    _settings(enabled: true);
    final verifier = _FakeVerifier();
    await _pumpSend(tester, verifier);
    verifier.pending.complete(
      const PayeeVerification(status: PayeeStatus.tampered),
    );
    await _pumpFor(tester);

    await tester.tap(find.text('Cancel'));
    await _pumpFor(tester);
    _expectOnTo();
    expect(find.byKey(const ValueKey('payee_tampered_sheet')), findsNothing);
    expect(find.text('Send 15 sats'), findsNothing);
    final field = tester.widget<TextField>(find.byType(TextField).first);
    expect(field.controller?.text, isEmpty);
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
