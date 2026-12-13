import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:sabi_wallet/core/services/secure_storage_service.dart';
import 'package:sabi_wallet/core/widgets/amount_keypad.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi_pin_sheet.dart';
import 'package:sabi_wallet/features/vtu/data/models/models.dart';
import 'package:sabi_wallet/features/vtu/presentation/screens/vtu_order_history_screen.dart';

Widget _app(Widget child) => ProviderScope(
  child: ScreenUtilInit(
    designSize: const Size(390, 844),
    builder: (_, __) => MaterialApp(home: child),
  ),
);

/// Pumps fixed frames: pumpAndSettle never settles with a blinking cursor
/// or a spinner on screen.
Future<void> _pumpFor(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _typePin(WidgetTester tester, String pin) async {
  for (final digit in pin.split('')) {
    await tester.tap(
      find.descendant(
        of: find.byType(AmountKeypad),
        matching: find.text(digit),
      ),
    );
    await tester.pump();
  }
}

void main() {
  group('SabiPinSheet', () {
    Future<bool?> open(WidgetTester tester, String correctPin) async {
      bool? result;
      await tester.pumpWidget(
        _app(
          Builder(
            builder:
                (context) => Scaffold(
                  body: TextButton(
                    onPressed: () async {
                      result = await showModalBottomSheet<bool>(
                        context: context,
                        isScrollControlled: true,
                        builder:
                            (_) => SabiPinSheet(
                              message: 'Bill payments need your PIN.',
                              attempt:
                                  (pin) async =>
                                      pin == correctPin
                                          ? const PinAttempt.ok()
                                          : const PinAttempt.wrong(4),
                            ),
                      );
                    },
                    child: const Text('open'),
                  ),
                ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await _pumpFor(tester);
      return result;
    }

    testWidgets('rejects a wrong PIN and stays open', (tester) async {
      await open(tester, '1234');
      await _typePin(tester, '9999');
      await _pumpFor(tester);
      expect(find.text('Incorrect PIN'), findsOneWidget);
      expect(find.byType(SabiPinSheet), findsOneWidget);
    });

    testWidgets('accepts the right PIN', (tester) async {
      bool? result;
      await tester.pumpWidget(
        _app(
          Builder(
            builder:
                (context) => Scaffold(
                  body: TextButton(
                    onPressed: () async {
                      result = await showModalBottomSheet<bool>(
                        context: context,
                        isScrollControlled: true,
                        builder:
                            (_) => SabiPinSheet(
                              message: 'x',
                              attempt:
                                  (pin) async =>
                                      pin == '1234'
                                          ? const PinAttempt.ok()
                                          : const PinAttempt.wrong(4),
                            ),
                      );
                    },
                    child: const Text('open'),
                  ),
                ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await _pumpFor(tester);
      await _typePin(tester, '1234');
      await _pumpFor(tester);
      expect(find.byType(SabiPinSheet), findsNothing);
      expect(result, isTrue);
    });
  });

  testWidgets('failed orders show as not charged and offer no refund', (
    tester,
  ) async {
    final box =
        (await tester.runAsync(() async {
          Hive.init(Directory.systemTemp.createTempSync('hive').path);
          final box = await Hive.openBox('vtu_orders');
          final order = VtuOrder(
            id: 'failed-1',
            serviceType: VtuServiceType.data,
            recipient: '08031234567',
            amountNaira: 1500,
            amountSats: 1000,
            status: VtuOrderStatus.failed,
            createdAt: DateTime.now(),
            networkCode: 'mtn',
            errorMessage: 'Invalid plan',
          );
          await box.put(order.id, jsonEncode(order.toJson()));
          return box;
        }))!;

    tester.view.physicalSize = const Size(390, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_app(const VtuOrderHistoryScreen()));
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future.delayed(const Duration(milliseconds: 100)),
      );
      await _pumpFor(tester);
    }

    expect(find.text('Not charged'), findsOneWidget);
    expect(
      find.textContaining('You weren\'t charged for this order.'),
      findsOneWidget,
    );
    expect(find.textContaining('Request refund'), findsNothing);
    await tester.runAsync(() => box.deleteFromDisk());
  });
}
