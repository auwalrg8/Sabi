import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/features/sako/domain/sms_uri.dart';
import 'package:sako/sako.dart';

import 'sako_test_support.dart';

void main() {
  group('Android flavour', () {
    test('with a number: sms:<number>?body=', () {
      expect(
        SmsUri.build(
          recipient: '+2348012345678',
          body: 'hi',
          flavor: SmsUriFlavor.android,
        ),
        'sms:+2348012345678?body=hi',
      );
    });

    test('without a number: sms:?body=', () {
      expect(
        SmsUri.build(body: 'hi', flavor: SmsUriFlavor.android),
        'sms:?body=hi',
      );
      expect(
        SmsUri.build(recipient: '  ', body: 'hi', flavor: SmsUriFlavor.android),
        'sms:?body=hi',
      );
    });
  });

  group('iOS flavour', () {
    test('with a number: sms:<number>&body=', () {
      expect(
        SmsUri.build(
          recipient: '+2348012345678',
          body: 'hi',
          flavor: SmsUriFlavor.ios,
        ),
        'sms:+2348012345678&body=hi',
      );
    });

    test('without a number: sms:&body=', () {
      expect(
        SmsUri.build(body: 'hi', flavor: SmsUriFlavor.ios),
        'sms:&body=hi',
      );
    });
  });

  group('body encoding', () {
    String enc(String s) => SmsUri.encodeBody(s);

    test('base64url characters and the frame dots stay as they are', () {
      const alphabet =
          'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~';
      expect(enc(alphabet), alphabet);
    });

    test('space is %20, never +; newlines are %0A and %0D', () {
      expect(enc('a b'), 'a%20b');
      expect(enc('a\nb'), 'a%0Ab');
      expect(enc('a\r\nb'), 'a%0D%0Ab');
      expect(enc('a\tb'), 'a%09b');
    });

    test('characters that could split the URI are encoded', () {
      expect(enc('+&#?=%/:;,'), '%2B%26%23%3F%3D%25%2F%3A%3B%2C');
      expect(enc("!*'()"), '%21%2A%27%28%29');
      expect(enc('body=x&to=y'), 'body%3Dx%26to%3Dy');
    });

    test('non-ASCII is UTF-8 percent-encoded', () {
      expect(enc('ƙ'), '%C6%99');
      expect(enc('₦'), '%E2%82%A6');
      expect(enc('🙂'), '%F0%9F%99%82');
    });

    test('empty body', () {
      expect(
        SmsUri.build(body: '', flavor: SmsUriFlavor.android),
        'sms:?body=',
      );
    });

    test('a real Sako frame and a multi-line block round-trip', () {
      final token = syntheticToken('testmint_shaped_1000sat');
      final parts = SakoEncoder().encodeToken(
        token,
        options: const SakoOptions(mode: SakoMode.parts),
      );
      final block = parts.frames.join('\n');
      for (final flavor in SmsUriFlavor.values) {
        for (final body in [parts.frames.first, block, 'Na gode, $block']) {
          final s = SmsUri.build(
            recipient: '+2348012345678',
            body: body,
            flavor: flavor,
          );
          final uri = SmsUri.buildUri(
            recipient: '+2348012345678',
            body: body,
            flavor: flavor,
          );
          expect(uri.toString(), s, reason: 'Uri.parse must not rewrite it');
          expect(uri.scheme, 'sms');
          final encoded = s.substring(s.indexOf('body=') + 5);
          expect(Uri.decodeComponent(encoded), body);
          expect(encoded, isNot(contains(' ')));
          expect(encoded, isNot(contains('\n')));
          expect(encoded, isNot(contains('+')));
        }
        // A single frame needs no escaping at all.
        expect(
          SmsUri.build(body: parts.frames.first, flavor: flavor),
          endsWith('body=${parts.frames.first}'),
        );
      }
    });

    test('Android: Uri.queryParameters reads the body back', () {
      final uri = SmsUri.buildUri(
        recipient: '0803 123 4567',
        body: 'a b\n+c&d=e',
        flavor: SmsUriFlavor.android,
      );
      expect(uri.path, '08031234567');
      expect(uri.queryParameters['body'], 'a b\n+c&d=e');
    });
  });

  group('recipient', () {
    test('separators are removed', () {
      expect(
        SmsUri.normalizeRecipient('+234 (803) 123-4567'),
        '+2348031234567',
      );
      expect(SmsUri.normalizeRecipient('0803.123.4567'), '08031234567');
      expect(SmsUri.normalizeRecipient(null), isNull);
      expect(SmsUri.normalizeRecipient(''), isNull);
    });

    test('anything that could inject parameters is rejected', () {
      for (final bad in [
        '0803?body=x',
        '0803&body=x',
        '0803;0804',
        '0803,0804',
        '++234803',
        '234+803',
        'abc',
        '12',
        '1234567890123456',
        '#123',
      ]) {
        expect(
          () => SmsUri.build(
            recipient: bad,
            body: 'x',
            flavor: SmsUriFlavor.android,
          ),
          throwsA(isA<SmsRecipientException>()),
          reason: bad,
        );
      }
    });
  });
}
