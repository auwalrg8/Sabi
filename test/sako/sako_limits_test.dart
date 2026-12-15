import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/config/sako_limits.dart';
import 'package:sabi_wallet/core/services/sensitive_clipboard.dart';
import 'package:sabi_wallet/features/sako/application/sako_send_controller.dart';

import '../cashu/ecash_test_fakes.dart';
import 'sako_controllers_test.dart' show FakeComposer, FakeShare, Phone;

void main() {
  test('the Sako send limit is an unset placeholder (Auwal sets it)', () {
    expect(SakoLimits.maxSendSats, isNull);
    // Unset: only the existing ecash beta cap applies.
    expect(SakoLimits.effectiveMaxSendSats(12345), 12345);
  });

  group('send limit in the controller', () {
    Future<(SakoSendController, EcashHarness)> make(int? limit) async {
      final phone = Phone(EcashHarness());
      await phone.h.service.mintFromLightning(1000);
      final c = SakoSendController(
        enabled: true,
        composer: FakeComposer(),
        shareSheet: FakeShare(),
        clipboard: phone.container.read(sensitiveClipboardProvider),
        ecashService: () async => phone.h.service,
        sendLimitSats: () async => limit,
      );
      addTearDown(c.dispose);
      return (c, phone.h);
    }

    test('over the limit: no token is made, balance untouched', () async {
      final (c, h) = await make(100);
      await c.createAndPrepare(150);
      expect(c.state.error, contains('over the beta limit of 100 sats'));
      expect(c.state.flow, isNull);
      expect(await h.service.balance(), 1000);
    });

    test('at the limit it goes through', () async {
      final (c, h) = await make(100);
      await c.createAndPrepare(100);
      expect(c.state.error, isNull);
      expect(c.state.flow, isNotNull);
      expect(await h.service.balance(), 900);
    });

    test('no limit set: any amount the wallet can cover', () async {
      final (c, h) = await make(null);
      await c.createAndPrepare(500);
      expect(c.state.flow, isNotNull);
      expect(await h.service.balance(), 500);
    });

    test('zero or negative is refused before anything happens', () async {
      final (c, h) = await make(null);
      await c.createAndPrepare(0);
      expect(c.state.error, 'Enter an amount.');
      expect(await h.service.balance(), 1000);
    });
  });
}
