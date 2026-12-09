import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/features/cashu/domain/ecash_mint_url.dart';

void main() {
  String? ok(String input) => EcashMintUrl.parse(input).url;
  String? err(String input) => EcashMintUrl.parse(input).error;

  group('EcashMintUrl.parse', () {
    test('accepts https mints and normalises them', () {
      expect(ok('https://mint.example.com'), 'https://mint.example.com');
      expect(ok('  https://Mint.Example.COM/  '), 'https://mint.example.com');
      expect(ok('https://mint.example.com///'), 'https://mint.example.com');
      expect(
        ok('HTTPS://mint.example.com/Bitcoin/'),
        'https://mint.example.com/Bitcoin',
      );
      expect(ok('https://mint.example.com:443/'), 'https://mint.example.com');
      expect(
        ok('https://mint.example.com:3338'),
        'https://mint.example.com:3338',
      );
      expect(ok('https://8.8.8.8'), 'https://8.8.8.8');
      expect(ok('https://[2606:4700::1]/'), 'https://[2606:4700::1]');
    });

    test('adds https:// when no scheme is typed', () {
      expect(ok('mint.example.com'), 'https://mint.example.com');
      expect(ok('mint.example.com:3338/'), 'https://mint.example.com:3338');
    });

    test('refuses plain http', () {
      expect(err('http://mint.example.com'), contains('https://'));
      expect(ok('http://mint.example.com'), isNull);
      expect(ok('HTTP://mint.example.com'), isNull);
    });

    test('refuses other schemes', () {
      for (final u in [
        'ftp://mint.example.com',
        'ws://mint.example.com',
        'file:///etc/passwd',
        'javascript:alert(1)',
        'cashu:mint.example.com',
      ]) {
        expect(ok(u), isNull, reason: u);
        expect(err(u), contains('https://'), reason: u);
      }
    });

    test('refuses credentials in the URL', () {
      for (final u in [
        'https://user:pass@mint.example.com',
        'https://user@mint.example.com',
        'https://:secret@mint.example.com/',
      ]) {
        expect(ok(u), isNull, reason: u);
        expect(err(u), contains('user name or password'), reason: u);
      }
    });

    test('refuses localhost, private and reserved addresses', () {
      for (final u in [
        'https://localhost',
        'https://localhost:3338',
        'https://mint.localhost',
        'https://127.0.0.1',
        'https://127.1.2.3:8080',
        'https://10.0.0.5',
        'https://172.16.0.1',
        'https://172.31.255.255',
        'https://192.168.1.10',
        'https://169.254.169.254',
        'https://100.64.0.1',
        'https://0.0.0.0',
        'https://224.0.0.1',
        'https://[::1]',
        'https://[fd00::1]',
        'https://[fe80::1]',
        'https://[::ffff:192.168.1.1]',
        'https://printer.local',
        'https://mint.internal',
        'https://2130706433',
        'https://0x7f.1',
      ]) {
        expect(ok(u), isNull, reason: u);
        expect(err(u), isNotNull, reason: u);
      }
      expect(err('https://192.168.1.10'), contains('private'));
    });

    test('refuses single-label hosts, queries, fragments and junk', () {
      for (final u in [
        '',
        '   ',
        'https://',
        'https://mint',
        'https://mint.example.com?x=1',
        'https://mint.example.com/#frag',
        'https://mint example.com',
        'https://mint_example.com',
      ]) {
        expect(ok(u), isNull, reason: u);
        expect(err(u), isNotNull, reason: u);
      }
    });

    test('172.15 and 172.32 are public', () {
      expect(ok('https://172.15.0.1'), isNotNull);
      expect(ok('https://172.32.0.1'), isNotNull);
    });
  });

  group('EcashMintUrl.isPublicAddress', () {
    bool pub(String ip) =>
        EcashMintUrl.isPublicAddress(InternetAddress.tryParse(ip)!);

    test('classifies addresses', () {
      expect(pub('1.1.1.1'), isTrue);
      expect(pub('2606:4700::1111'), isTrue);
      for (final ip in [
        '127.0.0.1',
        '10.1.1.1',
        '192.168.0.1',
        '169.254.1.1',
        '100.100.1.1',
        '::',
        '::1',
        'fc00::1',
        'fe80::1',
        'ff02::1',
        '::ffff:10.0.0.1',
        '2001:db8::1',
      ]) {
        expect(pub(ip), isFalse, reason: ip);
      }
      expect(pub('::ffff:8.8.8.8'), isTrue);
    });
  });
}
