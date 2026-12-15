import 'dart:convert';

import 'package:sako/sako.dart';
import 'package:test/test.dart';

/// Records requests and answers from a script. Mock only: no network.
class _Mock {
  final List<SakoGatewayRequest> seen = [];
  Object Function(SakoGatewayRequest) answer =
      (_) => const SakoGatewayResponse(202, '{"accepted":true,"ref":"m-1"}');

  Future<SakoGatewayResponse> call(SakoGatewayRequest r) async {
    seen.add(r);
    final a = answer(r);
    if (a is SakoGatewayResponse) return a;
    throw a;
  }
}

SakoOutgoingText msg({String to = '+2348031234567', String? key = 'tx1:1'}) =>
    SakoOutgoingText(to: to, body: 'sako1:SECRETBODY', idempotencyKey: key);

void main() {
  group('SakoOutgoingText', () {
    test('never prints the body or the number', () {
      final s = msg().toString();
      expect(s, isNot(contains('SECRETBODY')));
      expect(s, isNot(contains('803')));
      expect(s, contains('bodyLength: 16'));
    });

    test('forPart builds a stable key', () {
      final m = SakoOutgoingText.forPart(
        to: '+234803',
        body: 'x',
        transferId: 'abc',
        part: 2,
      );
      expect(m.idempotencyKey, 'abc:2');
    });
  });

  group('SakoIntentGateway (the default)', () {
    test(
      'hands over to the SMS app and says the person must press Send',
      () async {
        final opened = <(String, String)>[];
        final g = SakoIntentGateway(
          open: (to, body) async {
            opened.add((to, body));
            return true;
          },
        );
        expect(g.kind, SakoSmsGatewayKind.intent);
        expect(g.needsPersonToPressSend, isTrue);
        expect(await g.isAvailable(), isTrue);
        final r = await g.send(msg());
        expect(r.status, SakoSmsStatus.handedToSmsApp);
        expect(r.isHandedOver, isTrue);
        expect(opened.single.$1, '+2348031234567');
      },
    );

    test('works without a number (the person picks the contact)', () async {
      String? got;
      final g = SakoIntentGateway(
        open: (to, body) async {
          got = to;
          return true;
        },
      );
      expect((await g.send(msg(to: ''))).isHandedOver, isTrue);
      expect(got, '');
    });

    test('no SMS app: unavailable and retryable', () async {
      final g = SakoIntentGateway(open: (_, __) async => false);
      final r = await g.send(msg());
      expect(r.status, SakoSmsStatus.unavailable);
      expect(r.isRetryable, isTrue);
      expect(r.isHandedOver, isFalse);
    });

    test('an error is reported by type only, never the text', () async {
      final g = SakoIntentGateway(
        open: (_, body) async => throw StateError('boom $body'),
      );
      final r = await g.send(msg());
      expect(r.status, SakoSmsStatus.failed);
      expect(r.detail, contains('StateError'));
      expect(r.detail, isNot(contains('SECRETBODY')));
    });
  });

  group('SakoHttpSmsGateway (skeleton, mock transport)', () {
    final base = Uri.parse('https://sms.operator.example/gw');
    late _Mock mock;
    SakoHttpSmsGateway make({SakoUpstream up = SakoUpstream.termii}) =>
        SakoHttpSmsGateway(base: base, transport: mock.call, upstream: up);

    setUp(() => mock = _Mock());

    test(
      'posts the documented contract and reports accepted, not delivered',
      () async {
        final g = make();
        final r = await g.send(msg());
        expect(r.status, SakoSmsStatus.accepted);
        expect(r.reference, 'm-1');
        expect(g.needsPersonToPressSend, isFalse);
        final req = mock.seen.single;
        expect(req.method, 'POST');
        expect(req.url.toString(), 'https://sms.operator.example/gw/v1/sms');
        expect(req.idempotencyKey, 'tx1:1');
        final j = jsonDecode(req.jsonBody!) as Map;
        expect(j, {
          'provider': 'termii',
          'to': '+2348031234567',
          'body': 'sako1:SECRETBODY',
        });
        expect(req.toString(), isNot(contains('SECRETBODY')));
      },
    );

    test('there is nowhere to put a credential', () async {
      // The request has no headers field and the body has only three keys.
      await make().send(msg());
      final j = jsonDecode(mock.seen.single.jsonBody!) as Map;
      expect(j.keys.toSet(), {'provider', 'to', 'body'});
    });

    test('upstream labels and kinds', () {
      expect(
        make(up: SakoUpstream.gatewayPhone).kind,
        SakoSmsGatewayKind.phoneAsGateway,
      );
      expect(make(up: SakoUpstream.africasTalking).id, 'http-africastalking');
      expect(
        make(up: SakoUpstream.africasTalking).kind,
        SakoSmsGatewayKind.httpApi,
      );
      expect(make(up: SakoUpstream.termii).id, 'http-termii');
    });

    test('a retried send reuses the same idempotency key', () async {
      final g = make();
      await g.send(msg());
      await g.send(msg());
      expect(mock.seen.map((r) => r.idempotencyKey).toSet(), {'tx1:1'});
    });

    test('refused messages are rejected, not retryable', () async {
      for (final code in [400, 401, 403, 422]) {
        mock.answer = (_) => SakoGatewayResponse(code);
        final r = await make().send(msg());
        expect(r.status, SakoSmsStatus.rejected, reason: '$code');
        expect(r.isRetryable, isFalse);
      }
    });

    test('busy or down is unavailable and retryable', () async {
      for (final code in [408, 429, 500, 503]) {
        mock.answer = (_) => SakoGatewayResponse(code);
        final r = await make().send(msg());
        expect(r.status, SakoSmsStatus.unavailable, reason: '$code');
        expect(r.isRetryable, isTrue);
      }
    });

    test('no network is unavailable, and the text is not leaked', () async {
      mock.answer = (r) => StateError('down ' + r.jsonBody!);
      final r = await make().send(msg());
      expect(r.status, SakoSmsStatus.unavailable);
      expect(r.detail, isNot(contains('SECRETBODY')));
    });

    test('a 200 without accepted:true is a failure', () async {
      for (final body in ['', 'ok', '{"accepted":false}', '[]']) {
        mock.answer = (_) => SakoGatewayResponse(200, body);
        expect(
          (await make().send(msg())).status,
          SakoSmsStatus.failed,
          reason: body,
        );
      }
    });

    test('accepted without a ref is still accepted', () async {
      mock.answer = (_) => const SakoGatewayResponse(200, '{"accepted":true}');
      final r = await make().send(msg());
      expect(r.status, SakoSmsStatus.accepted);
      expect(r.reference, isNull);
    });

    test('bad input never reaches the server', () async {
      final g = make();
      expect((await g.send(msg(to: ''))).status, SakoSmsStatus.rejected);
      expect(
        (await g.send(msg(to: '08031234567'))).status,
        SakoSmsStatus.rejected,
      );
      expect((await g.send(msg(key: null))).status, SakoSmsStatus.rejected);
      expect((await g.send(msg(key: ''))).status, SakoSmsStatus.rejected);
      expect(
        (await g.send(
          const SakoOutgoingText(
            to: '+2348031234567',
            body: '',
            idempotencyKey: 'k',
          ),
        )).status,
        SakoSmsStatus.rejected,
      );
      expect(mock.seen, isEmpty);
    });

    test('health check', () async {
      final g = make();
      mock.answer = (_) => const SakoGatewayResponse(200, 'ok');
      expect(await g.isAvailable(), isTrue);
      expect(mock.seen.single.method, 'GET');
      expect(mock.seen.single.url.path, '/gw/v1/health');
      mock.answer = (_) => const SakoGatewayResponse(503);
      expect(await g.isAvailable(), isFalse);
      mock.answer = (_) => throw StateError('x');
      expect(await g.isAvailable(), isFalse);
    });

    test(
      'the base must be https (http only on localhost) and hold no secrets',
      () {
        SakoHttpSmsGateway build(String u) =>
            SakoHttpSmsGateway(base: Uri.parse(u), transport: mock.call);
        expect(() => build('http://sms.operator.example'), throwsArgumentError);
        expect(
          () => build('https://user:pw@sms.operator.example'),
          throwsArgumentError,
        );
        expect(
          () => build('https://sms.operator.example/?key=abc'),
          throwsArgumentError,
        );
        expect(() => build('http://localhost:8080'), returnsNormally);
        expect(() => build('https://sms.operator.example'), returnsNormally);
      },
    );
  });
}
