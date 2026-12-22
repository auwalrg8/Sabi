import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:iconsax/iconsax.dart';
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
const _invoice =
    'lnbc150n1pjexampleqqqsyqcyq5rqwzqfqypqdq5xysxxatsyp3k7enxv4js';

/// Invoice without an amount: To goes to Amount.
const _openInvoice =
    'lnbc1pjexampleqqqsyqcyq5rqwzqfqypqdq5xysxxatsyp3k7enxv4js';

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
const _amountLine = ValueKey('payee_amount_line');
const _loading = ValueKey('payee_check_loading');
const _incomplete = ValueKey('payee_incomplete_note');
const _sheet = ValueKey('payee_tampered_sheet');

void _expectOnTo() => expect(find.text('Who are you paying?'), findsOneWidget);

void _expectOnAmount() =>
    expect(find.byKey(const ValueKey('amount')), findsOneWidget);

void _expectOnConfirm() => expect(find.text('You are sending'), findsOneWidget);

Future<void> _tapContinue(WidgetTester tester) async {
  await tester.tap(find.widgetWithText(SabiButton, 'Continue'));
  await _pumpFor(tester);
}

Future<void> _tapBack(WidgetTester tester) async {
  await tester.tap(find.byIcon(Iconsax.arrow_left));
  await _pumpFor(tester);
}

/// Types 15 on the Amount keypad and moves on to Confirm.
Future<void> _enter15AndContinue(WidgetTester tester) async {
  await tester.tap(find.text('1'));
  await tester.tap(find.text('5'));
  await _pumpFor(tester, 4);
  await _tapContinue(tester);
}

/// The Confirm step's Send button, found by its label so it is found while
/// it shows a spinner too. Typed amounts can be in naira, invoice amounts
/// are in sats.
SabiButton _sendButton(WidgetTester tester) => tester.widget<SabiButton>(
  find.byWidgetPredicate((w) => w is SabiButton && w.label.startsWith('Send ')),
);

/// The Send button is enabled: a payee check never blocks the send.
void _expectSendEnabled(WidgetTester tester) {
  expect(_sendButton(tester).onPressed, isNotNull);
}

/// The verified card on Confirm, with the payee name and "Verified by
/// Branta", sitting under the amount and above the details card.
void _expectVerifiedOnConfirm(WidgetTester tester) {
  final card = find.byKey(_confirmCard);
  expect(card, findsOneWidget);
  expect(
    find.descendant(of: card, matching: find.text('Acme Coffee')),
    findsOneWidget,
  );
  expect(
    find.descendant(of: card, matching: find.text('Verified by Branta')),
    findsOneWidget,
  );
  final cardRect = tester.getRect(card);
  expect(
    cardRect.top,
    greaterThan(tester.getRect(find.byType(SabiAmountHero)).bottom),
  );
  expect(
    cardRect.bottom,
    lessThan(tester.getRect(find.byType(SabiDetailsCard)).top),
  );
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

late FakeBreezSdk _sdk;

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
    _sdk = FakeBreezSdk(balanceSats: 25000);
    BreezSparkService.debugSetSdk(_sdk);
  });

  tearDown(() => BreezSparkService.debugSetSdk(null));

  testWidgets('toggle off: Branta is never called, nothing is shown', (
    tester,
  ) async {
    _settings(enabled: false);
    final verifier = _FakeVerifier();
    await _pumpSend(tester, verifier);

    _expectOnConfirm();
    _expectSendEnabled(tester);
    expect(verifier.calls, isEmpty);
    expect(find.byKey(_loading), findsNothing);
    expect(find.byKey(_confirmCard), findsNothing);
    expect(find.byKey(_incomplete), findsNothing);

    // Nothing for an invoice without an amount either.
    await tester.pumpWidget(const SizedBox());
    await _pumpSend(tester, verifier, initialAddress: _openInvoice);
    _expectOnAmount();
    await _enter15AndContinue(tester);
    _expectOnConfirm();
    expect(verifier.calls, isEmpty);
    expect(find.byKey(_loading), findsNothing);
    expect(find.byKey(_confirmCard), findsNothing);
  });

  testWidgets('invoice with amount: straight to Confirm, skeleton, then the '
      'verified card live', (tester) async {
    _settings(enabled: true);
    final verifier = _FakeVerifier();
    await _pumpSend(tester, verifier);

    // Not parked on To: Confirm right away, the lookup runs behind it.
    _expectOnConfirm();
    expect(verifier.calls, [_invoice]);
    expect(find.byKey(_loading), findsOneWidget);
    expect(find.byKey(_confirmCard), findsNothing);
    _expectSendEnabled(tester);

    verifier.pending.complete(_match);
    await _pumpFor(tester);

    _expectOnConfirm();
    expect(find.byKey(_loading), findsNothing);
    _expectVerifiedOnConfirm(tester);
    _expectSendEnabled(tester);
    expect(verifier.calls, hasLength(1));
  });

  testWidgets('invoice without amount: Amount while checking, then Confirm '
      'shows the verified card', (tester) async {
    _settings(enabled: true);
    final verifier = _FakeVerifier();
    await _pumpSend(tester, verifier, initialAddress: _openInvoice);

    _expectOnAmount();
    expect(verifier.calls, [_openInvoice]);
    expect(find.byKey(_amountLine), findsNothing);

    verifier.pending.complete(_match);
    await _pumpFor(tester);
    _expectOnAmount();
    final line = find.byKey(_amountLine);
    expect(line, findsOneWidget);
    expect(
      find.descendant(of: line, matching: find.text('Acme Coffee')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: line, matching: find.text('Verified by Branta')),
      findsOneWidget,
    );
    // Above the keypad.
    expect(
      tester.getRect(line).bottom,
      lessThanOrEqualTo(tester.getRect(find.text('1')).top),
    );

    await _enter15AndContinue(tester);
    _expectOnConfirm();
    _expectVerifiedOnConfirm(tester);
    _expectSendEnabled(tester);
    expect(verifier.calls, [_openInvoice]);
  });

  testWidgets('invoice without amount: result still pending on Confirm '
      'updates live', (tester) async {
    _settings(enabled: true);
    final verifier = _FakeVerifier();
    await _pumpSend(tester, verifier, initialAddress: _openInvoice);
    await _enter15AndContinue(tester);

    _expectOnConfirm();
    expect(find.byKey(_loading), findsOneWidget);
    _expectSendEnabled(tester);

    verifier.pending.complete(_match);
    await _pumpFor(tester);
    expect(find.byKey(_loading), findsNothing);
    _expectVerifiedOnConfirm(tester);
  });

  testWidgets('"lightning:" invoice: same flow, raw text is what is checked', (
    tester,
  ) async {
    _settings(enabled: true);
    final verifier = _FakeVerifier();
    await _pumpSend(tester, verifier, initialAddress: 'lightning:$_invoice');

    _expectOnConfirm();
    expect(verifier.calls, ['lightning:$_invoice']);
    expect(find.byKey(_loading), findsOneWidget);

    verifier.pending.complete(_match);
    await _pumpFor(tester);
    _expectVerifiedOnConfirm(tester);
    _expectSendEnabled(tester);
  });

  testWidgets('Lightning address: Amount then Confirm, Branta not called', (
    tester,
  ) async {
    _settings(enabled: true);
    final verifier = _FakeVerifier();
    await _pumpSend(tester, verifier, initialAddress: 'alice@example.com');

    _expectOnAmount();
    expect(find.byKey(_loading), findsNothing);
    await _enter15AndContinue(tester);

    _expectOnConfirm();
    expect(verifier.calls, isEmpty);
    expect(find.byKey(_loading), findsNothing);
    expect(find.byKey(_confirmCard), findsNothing);
    expect(find.text('Verified by Branta'), findsNothing);
    _expectSendEnabled(tester);
  });

  testWidgets('unknown on Confirm shows nothing, Send enabled', (tester) async {
    _settings(enabled: true);
    final verifier = _FakeVerifier();
    await _pumpSend(tester, verifier);
    verifier.pending.complete(const PayeeVerification.unknown());
    await _pumpFor(tester);

    _expectOnConfirm();
    expect(find.byKey(_loading), findsNothing);
    expect(find.byKey(_confirmCard), findsNothing);
    expect(find.byKey(_incomplete), findsNothing);
    expect(find.byKey(_sheet), findsNothing);
    _expectSendEnabled(tester);
  });

  testWidgets('incomplete on Confirm shows the grey note, Send enabled', (
    tester,
  ) async {
    _settings(enabled: true);
    final verifier = _FakeVerifier();
    await _pumpSend(tester, verifier);
    verifier.pending.complete(
      const PayeeVerification(status: PayeeStatus.incomplete),
    );
    await _pumpFor(tester);

    _expectOnConfirm();
    expect(find.byKey(_incomplete), findsOneWidget);
    expect(find.text("Couldn't verify this payee right now"), findsOneWidget);
    expect(find.byKey(_confirmCard), findsNothing);
    _expectSendEnabled(tester);
  });

  testWidgets('tampered after moving on to Amount: warning, Cancel returns '
      'to To and clears the recipient', (tester) async {
    _settings(enabled: true);
    final verifier = _FakeVerifier();
    await _pumpSend(tester, verifier, initialAddress: _openInvoice);
    _expectOnAmount();

    verifier.pending.complete(
      const PayeeVerification(status: PayeeStatus.tampered),
    );
    await _pumpFor(tester);
    expect(find.byKey(_sheet), findsOneWidget);
    expect(find.text('This destination was changed'), findsOneWidget);
    expect(find.text('Do not send unless you trust it.'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await _pumpFor(tester);
    _expectOnTo();
    expect(find.byKey(_sheet), findsNothing);
    final field = tester.widget<TextField>(find.byType(TextField).first);
    expect(field.controller?.text, isEmpty);
    expect(find.byKey(_toCard), findsNothing);
  });

  testWidgets('tampered on Confirm: shown once, Send anyway needs two taps', (
    tester,
  ) async {
    _settings(enabled: true);
    final verifier = _FakeVerifier();
    await _pumpSend(tester, verifier);
    _expectOnConfirm();

    verifier.pending.complete(
      const PayeeVerification(status: PayeeStatus.tampered),
    );
    await _pumpFor(tester);
    expect(find.text('This destination was changed'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('payee_tampered_send_anyway')));
    await _pumpFor(tester);
    expect(find.text('Send anyway?'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('payee_tampered_confirm')));
    await _pumpFor(tester);

    expect(find.byKey(_sheet), findsNothing);
    _expectOnConfirm();
    expect(find.byKey(_confirmCard), findsNothing);
    _expectSendEnabled(tester);

    // Back and forward again does not warn a second time.
    await _tapBack(tester);
    _expectOnAmount();
    await _tapContinue(tester);
    _expectOnConfirm();
    expect(find.byKey(_sheet), findsNothing);
    expect(verifier.calls, hasLength(1));
  });

  testWidgets('Send tapped while checking waits, then applies tampered', (
    tester,
  ) async {
    _settings(enabled: true);
    final verifier = _FakeVerifier();
    await _pumpSend(tester, verifier);
    _expectOnConfirm();
    expect(find.byKey(_loading), findsOneWidget);

    await tester.tap(find.widgetWithText(SabiButton, 'Send 15 sats'));
    await _pumpFor(tester);
    // Waiting on the lookup: nothing has been sent yet.
    expect(_sdk.prepareRequests, isEmpty);
    expect(_sdk.sendRequests, isEmpty);
    expect(_sendButton(tester).loading, isTrue);

    verifier.pending.complete(
      const PayeeVerification(status: PayeeStatus.tampered),
    );
    await _pumpFor(tester);
    expect(find.byKey(_sheet), findsOneWidget);
    expect(_sdk.sendRequests, isEmpty);

    await tester.tap(find.text('Cancel'));
    await _pumpFor(tester);
    _expectOnTo();
    expect(find.byKey(_sheet), findsNothing);
    expect(_sdk.prepareRequests, isEmpty);
    expect(_sdk.sendRequests, isEmpty);
  });

  testWidgets('Send tapped while checking waits, then sends on a match', (
    tester,
  ) async {
    _settings(enabled: true);
    final verifier = _FakeVerifier();
    // Only the hand-off to the wallet matters here: keep the payment
    // in flight so the success screen and its side effects never run.
    _sdk.hangOnSend = true;
    await _pumpSend(tester, verifier);

    await tester.tap(find.widgetWithText(SabiButton, 'Send 15 sats'));
    await _pumpFor(tester);
    expect(_sdk.sendRequests, isEmpty);

    verifier.pending.complete(_match);
    await _pumpFor(tester);
    expect(find.byKey(_sheet), findsNothing);
    expect(_sdk.sendRequests, hasLength(1));

    // Let the wallet's send timeout run out after the screen is gone.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 50));
  });

  testWidgets('back to Amount and To and forward again keeps the result, '
      'one lookup', (tester) async {
    _settings(enabled: true);
    final verifier = _FakeVerifier();
    await _pumpSend(tester, verifier, initialAddress: _openInvoice);
    verifier.pending.complete(_match);
    await _pumpFor(tester);
    await _enter15AndContinue(tester);
    _expectVerifiedOnConfirm(tester);

    await _tapBack(tester);
    _expectOnAmount();
    expect(find.byKey(_amountLine), findsOneWidget);

    await _tapBack(tester);
    _expectOnTo();
    expect(find.byKey(_toCard), findsOneWidget);

    await _tapContinue(tester);
    _expectOnAmount();
    await _tapContinue(tester);
    _expectOnConfirm();
    _expectVerifiedOnConfirm(tester);
    expect(verifier.calls, [_openInvoice]);
  });

  testWidgets('editing the recipient drops the result', (tester) async {
    _settings(enabled: true);
    final verifier = _FakeVerifier();
    await _pumpSend(tester, verifier, initialAddress: _openInvoice);
    verifier.pending.complete(_match);
    await _pumpFor(tester);
    await _tapBack(tester);
    _expectOnTo();
    expect(find.byKey(_toCard), findsOneWidget);

    await tester.enterText(find.byType(TextField).first, '${_openInvoice}x');
    await _pumpFor(tester, 2);
    expect(find.byKey(_toCard), findsNothing);
  });

  testWidgets('a late answer for an old recipient is ignored', (tester) async {
    _settings(enabled: true);
    final verifier = _FakeVerifier();
    await _pumpSend(tester, verifier, initialAddress: _openInvoice);
    final first = verifier.pending;
    verifier.pending = Completer<PayeeVerification>();

    // Back to To and pick another destination before the first answer.
    await _tapBack(tester);
    await tester.enterText(find.byType(TextField).first, 'alice@example.com');
    await _pumpFor(tester, 2);
    await _tapContinue(tester);
    _expectOnAmount();

    first.complete(const PayeeVerification(status: PayeeStatus.tampered));
    await _pumpFor(tester);
    expect(find.byKey(_sheet), findsNothing);
    expect(find.byKey(_amountLine), findsNothing);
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
