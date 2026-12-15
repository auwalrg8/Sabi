import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/core/services/sensitive_clipboard.dart';
import 'package:sabi_wallet/features/cashu/data/fake_cashu_wallet.dart';
import 'package:sabi_wallet/features/sako/application/sako_send_controller.dart';
import 'package:sabi_wallet/features/sako/domain/sako_send_flow.dart';
import 'package:sabi_wallet/features/sako/data/sako_outbound.dart';
import 'package:sabi_wallet/features/sako/domain/sms_uri.dart';
import 'package:sabi_wallet/features/sako/presentation/sako_providers.dart';
import 'package:sako/sako.dart';

import '../cashu/ecash_test_fakes.dart';
import 'sako_controllers_test.dart' show FakeComposer, Phone;

class _Recorder implements SakoSmsGateway {
  _Recorder(this.status);
  final SakoSmsStatus status;
  final List<SakoOutgoingText> sent = [];

  @override
  String get id => 'rec';
  @override
  SakoSmsGatewayKind get kind => SakoSmsGatewayKind.intent;
  @override
  bool get needsPersonToPressSend => true;
  @override
  Future<bool> isAvailable() async => true;
  @override
  Future<SakoSmsSendResult> send(SakoOutgoingText message) async {
    sent.add(message);
    return SakoSmsSendResult(status);
  }
}

void main() {
  group('the default gateway is the SMS app, as before', () {
    test('it opens the same sms: link the composer was always given', () async {
      final composer = FakeComposer();
      final g = sakoIntentGatewayFor(composer);
      expect(g.kind, SakoSmsGatewayKind.intent);
      final r = await g.send(
        const SakoOutgoingText(to: '08031234567', body: 'sako1:hello world'),
      );
      expect(r.status, SakoSmsStatus.handedToSmsApp);
      expect(
        composer.opened.single,
        SmsUri.buildUri(
          recipient: '08031234567',
          body: 'sako1:hello world',
          flavor: composer.flavor,
        ),
      );
    });

    test('an empty number means no recipient in the link', () async {
      final composer = FakeComposer();
      await sakoIntentGatewayFor(
        composer,
      ).send(const SakoOutgoingText(to: '', body: 'x'));
      expect(composer.opened.single.toString(), startsWith('sms:?body='));
    });

    test('the provider gives the intent gateway', () {
      final phone = Phone(EcashHarness());
      expect(
        phone.container.read(sakoSmsGatewayProvider).kind,
        SakoSmsGatewayKind.intent,
      );
    });

    test('the send controller uses the gateway it is given', () async {
      final phone = Phone(EcashHarness());
      final rec = _Recorder(SakoSmsStatus.handedToSmsApp);
      final c = SakoSendController(
        enabled: true,
        composer: phone.composer,
        shareSheet: phone.share,
        clipboard: phone.container.read(sensitiveClipboardProvider),
        ecashService: () async => phone.h.service,
        gateway: rec,
      );
      c.prepare(
        FakeCashuWallet.toSakoShape(
          '${FakeCashuWallet.tokenPrefix}eyJpZCI6IngiLCJhbW91bnQiOjF9',
        ),
        recipient: '08031234567',
      );
      await c.openCurrentPart();
      expect(rec.sent, hasLength(1));
      expect(rec.sent.single.to, '08031234567');
      expect(rec.sent.single.body, startsWith('SAKO1.'));
      expect(phone.composer.opened, isEmpty, reason: 'composer not touched');
      expect(c.state.flow!.phase, SakoSendPhase.awaitingConfirmation);
    });

    test(
      'a gateway that cannot hand over gives the no-SMS-app notice',
      () async {
        final phone = Phone(EcashHarness());
        final c = SakoSendController(
          enabled: true,
          composer: phone.composer,
          shareSheet: phone.share,
          clipboard: phone.container.read(sensitiveClipboardProvider),
          ecashService: () async => phone.h.service,
          gateway: _Recorder(SakoSmsStatus.unavailable),
        );
        c.prepare(
          FakeCashuWallet.toSakoShape(
            '${FakeCashuWallet.tokenPrefix}eyJpZCI6IngiLCJhbW91bnQiOjF9',
          ),
        );
        await c.openCurrentPart();
        expect(c.state.notice, SakoSendNotice.noSmsApp);
        expect(c.state.flow!.phase, SakoSendPhase.ready);
      },
    );
  });
}
