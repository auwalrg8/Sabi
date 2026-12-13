import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/features/vtu/presentation/screens/utilities_hub_screen.dart';
import 'package:sabi_wallet/features/vtu/presentation/screens/vtu_order_history_screen.dart';
import 'package:sabi_wallet/features/vtu/presentation/widgets/amount_selector.dart';
import 'package:sabi_wallet/l10n/app_localizations.dart';

/// Phase 3 Bills hub: uniform service cards, Order history pill, one
/// coming-soon line, pill amount presets and the dark keypad sheet.

Future<void> _pumpFor(WidgetTester tester, [int frames = 8]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<void> _pump(WidgetTester tester, Widget home) async {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      child: ScreenUtilInit(
        designSize: const Size(390, 844),
        builder:
            (_, __) => MaterialApp(
              theme: ThemeData.dark().copyWith(
                splashFactory: InkRipple.splashFactory,
              ),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: home,
            ),
      ),
    ),
  );
  await _pumpFor(tester);
}

void main() {
  setUpAll(() async {
    Hive.init(Directory.systemTemp.createTempSync('bills_hub').path);
  });

  tearDownAll(() => Hive.close());

  group('UtilitiesHubScreen', () {
    testWidgets('four uniform service cards with monochrome icons', (
      tester,
    ) async {
      await _pump(tester, const UtilitiesHubScreen());
      expect(tester.takeException(), isNull);

      final ids = ['airtime', 'data', 'electricity', 'cable'];
      final sizes = <Size>{};
      for (final id in ids) {
        final card = find.byKey(ValueKey('bill_service_$id'));
        expect(card, findsOneWidget, reason: id);
        sizes.add(tester.getSize(card));
        // Icons inside the cards are white, never a brand or tone colour.
        for (final icon in tester.widgetList<Icon>(
          find.descendant(of: card, matching: find.byType(Icon)),
        )) {
          expect(icon.color, AppColors.textPrimary, reason: id);
        }
      }
      expect(sizes, hasLength(1), reason: 'all four cards are the same size');
      expect(find.text('Data'), findsOneWidget);
      expect(find.text('Electricity'), findsOneWidget);
      expect(find.text('Cable TV'), findsOneWidget);
    });

    testWidgets('coming-soon services collapse into one line', (tester) async {
      await _pump(tester, const UtilitiesHubScreen());
      final line = find.byKey(const ValueKey('bills_coming_soon'));
      expect(line, findsOneWidget);
      expect(
        find.descendant(
          of: line,
          matching: find.text('Coming soon: Water · Internet · Betting'),
        ),
        findsOneWidget,
      );
      // No separate tiles for them.
      expect(find.text('Water'), findsNothing);
      expect(find.text('Betting'), findsNothing);
    });

    testWidgets('Order history is a pill at the top that opens the history', (
      tester,
    ) async {
      await _pump(tester, const UtilitiesHubScreen());
      final pill = find.byKey(const ValueKey('order_history_pill'));
      expect(pill, findsOneWidget);
      expect(tester.widget<SabiFilterPill>(pill).label, 'Order history');
      // Top right: above the service cards and right of centre.
      expect(
        tester.getCenter(pill).dy,
        lessThan(tester.getTopLeft(find.byKey(const ValueKey('bill_service_airtime'))).dy),
      );
      expect(tester.getCenter(pill).dx, greaterThan(390 / 2));

      await tester.tap(pill);
      await _pumpFor(tester);
      expect(find.byType(VtuOrderHistoryScreen), findsOneWidget);
    });
  });

  group('Bill amounts', () {
    testWidgets('presets are pills; the selected one is white', (tester) async {
      double? picked;
      await _pump(
        tester,
        Scaffold(
          body: StatefulBuilder(
            builder:
                (context, setState) => AmountSelector(
                  amounts: const [100, 500, 1000],
                  selectedAmount: picked,
                  onAmountSelected: (a) => setState(() => picked = a),
                ),
          ),
        ),
      );
      expect(find.text('₦100'), findsOneWidget);
      expect(find.text('₦1k'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('amount_preset_500')));
      await _pumpFor(tester, 4);
      expect(picked, 500);
      expect(
        tester
            .widget<SabiFilterPill>(
              find.byKey(const ValueKey('amount_preset_500')),
            )
            .selected,
        isTrue,
      );
      expect(
        tester
            .widget<SabiFilterPill>(
              find.byKey(const ValueKey('amount_preset_100')),
            )
            .selected,
        isFalse,
      );
    });

    testWidgets('custom amount is typed on the dark keypad sheet', (
      tester,
    ) async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      String? changed;
      await _pump(
        tester,
        Scaffold(
          body: CustomAmountInput(
            controller: controller,
            onChanged: (v) => changed = v,
            minAmount: 50,
            maxAmount: 50000,
          ),
        ),
      );

      await tester.tap(find.byKey(const ValueKey('custom_amount_field')));
      await _pumpFor(tester);
      expect(find.byKey(const ValueKey('bill_keypad_sheet')), findsOneWidget);

      for (final d in ['2', '5', '0', '0']) {
        await tester.tap(find.text(d).last);
        await tester.pump();
      }
      final amount =
          tester
              .widget<Text>(find.byKey(const ValueKey('bill_keypad_amount')))
              .textSpan!
              .toPlainText();
      expect(amount, '₦2,500');

      await tester.tap(find.byKey(const ValueKey('bill_keypad_done')));
      await _pumpFor(tester);
      expect(find.byKey(const ValueKey('bill_keypad_sheet')), findsNothing);
      expect(controller.text, '2500');
      expect(changed, '2500');
      expect(find.text('2,500'), findsOneWidget);
    });
  });
}
