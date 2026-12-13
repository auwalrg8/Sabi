import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/features/profile/presentation/screens/profile_screen.dart';
import 'package:sabi_wallet/features/shorguard/application/exposure_checker.dart';
import 'package:sabi_wallet/features/shorguard/data/fake_shorguard_service.dart';
import 'package:sabi_wallet/features/shorguard/data/shorguard_service.dart';
import 'package:sabi_wallet/features/shorguard/presentation/screens/quantum_exposure_screen.dart';

import 'shorguard_vectors.dart';

Future<void> _pump(
  WidgetTester tester, {
  required ShorguardService service,
  ReceiveAddressLoader? receiveAddress,
  ScanLauncher? scan,
  Widget? home,
}) async {
  tester.view.physicalSize = const Size(1080, 6000);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        shorguardServiceProvider.overrideWithValue(service),
        receiveAddressLoaderProvider.overrideWithValue(
          receiveAddress ?? () async => null,
        ),
      ],
      child: ScreenUtilInit(
        designSize: const Size(390, 844),
        builder:
            (_, __) => MaterialApp(
              home:
                  home ??
                  (scan == null
                      ? const QuantumExposureScreen()
                      : QuantumExposureScreen(scan: scan)),
            ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _enterAndCheck(WidgetTester tester, String text) async {
  await tester.enterText(
    find.descendant(
      of: find.byKey(const Key('exposure-input')),
      matching: find.byType(TextField),
    ),
    text,
  );
  await tester.tap(find.text('Check exposure'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shows the honest banner and both input paths', (tester) async {
    await _pump(tester, service: FakeShorguardService());

    expect(find.text('Quantum exposure check'), findsOneWidget);
    expect(find.text(quantumExposureBanner), findsOneWidget);
    expect(find.text('Check my address'), findsOneWidget);
    expect(find.text('Scan'), findsOneWidget);
    expect(find.text('Paste'), findsOneWidget);
    expect(find.byKey(const Key('exposure-report')), findsNothing);
    expect(find.byKey(const Key('exposure-error')), findsNothing);
  });

  testWidgets('checks pasted addresses and shows each result', (tester) async {
    final fake = FakeShorguardService(
      report: fakeReportJson(
        outputs: [
          fakeOutput(
            address: genesisP2pkh,
            level: 'EXPOSED_AT_REST',
            outputType: 'p2pkh',
            reasons: ['own_spend'],
          ),
          fakeOutput(address: segwitV0, level: 'UNDETERMINED'),
        ],
      ),
    );
    await _pump(tester, service: fake);
    await _enterAndCheck(tester, '$genesisP2pkh\n$segwitV0');

    expect(jsonDecode(fake.requests.single)['addresses'], [
      genesisP2pkh,
      segwitV0,
    ]);
    expect(find.byKey(const Key('exposure-report')), findsOneWidget);
    // Badges are upper-cased by SabiBadge.
    expect(find.text('EXPOSED AT REST'), findsOneWidget);
    expect(find.text('UNDETERMINED'), findsOneWidget);
    expect(find.text('1 EXPOSED AT REST'), findsOneWidget);
    expect(find.text('Legacy (P2PKH)'), findsOneWidget);
    expect(find.textContaining('revealed its key'), findsOneWidget);
    // Both outputs carry MIGRATE (UNDETERMINED fails closed).
    expect(find.textContaining('plan to move these funds'), findsNWidgets(2));
    expect(find.textContaining('treated as exposed'), findsOneWidget);
    expect(find.text('What was checked'), findsOneWidget);
    expect(find.text('What wasn\'t checked'), findsOneWidget);
    expect(find.text('Copy JSON report'), findsOneWidget);
  });

  testWidgets('copies the JSON report', (tester) async {
    final fake = FakeShorguardService();
    await _pump(tester, service: fake);

    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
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

    await _enterAndCheck(tester, segwitV0);
    await tester.ensureVisible(find.text('Copy JSON report'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Copy JSON report'));
    await tester.pump();

    expect(copied, isNotNull);
    expect(jsonDecode(copied!)['schema_version'], '0.1.0');
    expect(find.text('Report copied'), findsOneWidget);
  });

  testWidgets('refuses a recovery phrase without calling Shorguard', (
    tester,
  ) async {
    final fake = FakeShorguardService();
    await _pump(tester, service: fake);
    await _enterAndCheck(tester, mnemonic12);

    expect(fake.requests, isEmpty);
    expect(find.byKey(const Key('exposure-error')), findsOneWidget);
    expect(find.textContaining('recovery phrase or private key'), findsWidgets);
    expect(find.byKey(const Key('exposure-report')), findsNothing);
  });

  testWidgets('shows invalid input errors', (tester) async {
    await _pump(tester, service: FakeShorguardService());
    await _enterAndCheck(tester, 'not-an-address');
    expect(find.byKey(const Key('exposure-error')), findsOneWidget);
    expect(find.textContaining('isn\'t a Bitcoin address'), findsOneWidget);

    await _enterAndCheck(tester, '');
    expect(find.textContaining('Paste or scan'), findsOneWidget);
  });

  testWidgets('shows Shorguard refusals and clears an old report', (
    tester,
  ) async {
    final failing = FakeShorguardService(
      failure: ShorguardFailure.privateKeyRefused,
    );
    await _pump(tester, service: failing);
    await _enterAndCheck(tester, 'wpkh($xpub/0/*)');

    expect(failing.requests, hasLength(1));
    expect(find.textContaining('Private keys are never accepted'), findsOneWidget);
    expect(find.byKey(const Key('exposure-report')), findsNothing);
  });

  testWidgets('shows when the native library is unavailable', (tester) async {
    await _pump(
      tester,
      service: FakeShorguardService(failure: ShorguardFailure.unavailable),
    );
    await _enterAndCheck(tester, segwitV0);
    expect(find.textContaining('isn\'t available on this device'), findsOneWidget);
  });

  testWidgets('one tap checks the wallet receive address', (tester) async {
    final fake = FakeShorguardService(level: 'EXPOSED_AT_REST');
    await _pump(tester, service: fake, receiveAddress: () async => taproot);

    await tester.tap(find.text('Check my address'));
    await tester.pumpAndSettle();

    expect(jsonDecode(fake.requests.single), {
      'network': 'bitcoin',
      'addresses': [taproot],
    });
    expect(find.byKey(const Key('exposure-report')), findsOneWidget);
  });

  testWidgets('explains when there is no receive address yet', (tester) async {
    final fake = FakeShorguardService();
    await _pump(tester, service: fake, receiveAddress: () async => null);

    await tester.tap(find.text('Check my address'));
    await tester.pumpAndSettle();

    expect(fake.requests, isEmpty);
    expect(find.textContaining('receive address isn\'t available'), findsOneWidget);
  });

  testWidgets('Scan fills the input with the scanned code', (tester) async {
    final fake = FakeShorguardService();
    await _pump(
      tester,
      service: fake,
      scan: (_) async => 'bitcoin:$segwitV0?amount=1',
    );

    await tester.tap(find.text('Scan'));
    await tester.pumpAndSettle();
    expect(find.text('bitcoin:$segwitV0?amount=1'), findsOneWidget);

    await tester.tap(find.text('Check exposure'));
    await tester.pumpAndSettle();
    expect(jsonDecode(fake.requests.single)['addresses'], [segwitV0]);
  });

  testWidgets('Profile menu opens the check', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    await _pump(
      tester,
      service: FakeShorguardService(),
      home: const Scaffold(
        body: SingleChildScrollView(child: ProfileMenuSection()),
      ),
    );

    expect(find.text('Quantum exposure check'), findsOneWidget);
    await tester.tap(find.text('Quantum exposure check'));
    await tester.pumpAndSettle();

    expect(find.byType(QuantumExposureScreen), findsOneWidget);
    expect(find.text(quantumExposureBanner), findsOneWidget);
  });
}
