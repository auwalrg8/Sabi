import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/l10n/app_localizations.dart';
import 'package:sabi_wallet/features/sako/data/sako_pending_claim_store.dart';
import 'package:sabi_wallet/features/sako/domain/sako_dleq.dart';
import 'package:sabi_wallet/features/cashu/data/ecash_seed_store.dart';
import 'package:sabi_wallet/features/cashu/presentation/providers/cashu_providers.dart';
import 'package:sabi_wallet/features/cashu/presentation/screens/ecash_beta_screen.dart';
import 'package:sabi_wallet/features/sako/data/sako_transfer_store.dart';
import 'package:sabi_wallet/features/sako/presentation/sako_debug_screen.dart';
import 'package:sabi_wallet/features/sako/presentation/sako_providers.dart';

import '../cashu/ecash_test_fakes.dart';

Future<EcashHarness> pumpEcash(
  WidgetTester tester, {
  required bool sako,
}) async {
  tester.view.physicalSize = const Size(1170, 2532);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
  final h = EcashHarness();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        ecashServiceProvider.overrideWith((ref) => h.service),
        ecashIntroStoreProvider.overrideWithValue(
          InMemoryEcashIntroStore(value: true),
        ),
        sakoEnabledProvider.overrideWithValue(sako),
        sakoPendingClaimStoreProvider.overrideWithValue(
          InMemorySakoPendingClaimStore(),
        ),
        sakoMintKeysStoreProvider.overrideWithValue(
          InMemorySakoMintKeysStore(),
        ),
        sakoTransferStoreProvider.overrideWithValue(
          InMemorySakoTransferStore(),
        ),
      ],
      child: ScreenUtilInit(
        designSize: const Size(390, 844),
        builder:
            (_, __) => const MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: EcashBetaScreen(),
            ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return h;
}

void main() {
  testWidgets('flag off: no Sako entry on the Ecash screen', (tester) async {
    await pumpEcash(tester, sako: false);
    expect(find.byKey(const Key('ecash-action-send')), findsOneWidget);
    expect(find.byKey(const Key('ecash-sako-debug')), findsNothing);
    expect(find.textContaining('Sako'), findsNothing);
  });

  testWidgets('flag on: the debug screen opens and reads pasted text', (
    tester,
  ) async {
    await pumpEcash(tester, sako: true);
    await tester.tap(find.byKey(const Key('ecash-sako-debug')));
    await tester.pumpAndSettle();
    expect(find.byType(SakoDebugScreen), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('sako-debug-paste')),
      'no ecash here',
    );
    await tester.tap(find.byKey(const Key('sako-debug-read')));
    await tester.pumpAndSettle();
    expect(find.text('No ecash found in that text.'), findsOneWidget);
  });
}
