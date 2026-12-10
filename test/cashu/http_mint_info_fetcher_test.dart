import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sabi_wallet/features/cashu/data/http_mint_info_fetcher.dart';
import 'package:sabi_wallet/features/cashu/domain/ecash_mint_info.dart';

import 'ecash_test_fakes.dart';

const _url = 'https://mint.example.com';

Future<List<InternetAddress>> _public(String host) async => [
  InternetAddress('93.184.216.34'),
];

Matcher _fails(String text) => throwsA(
  isA<EcashMintCheckException>().having(
    (e) => e.message,
    'message',
    contains(text),
  ),
);

void main() {
  test('GETs <url>/v1/info and decodes JSON', () async {
    final seen = <http.BaseRequest>[];
    final f = HttpEcashMintInfoFetcher(
      lookup: _public,
      client: MockClient((r) async {
        seen.add(r);
        return http.Response(jsonEncode(satMintInfo()), 200);
      }),
    );
    final body = await f.fetchInfo(_url);
    expect(EcashMintInfo.parse(_url, body).isSupported, isTrue);
    expect(seen.single.url.toString(), '$_url/v1/info');
    expect(seen.single.method, 'GET');
    expect(seen.single.followRedirects, isFalse);
  });

  test('hosts resolving to private addresses are refused', () async {
    var called = false;
    final f = HttpEcashMintInfoFetcher(
      lookup: (_) async => [InternetAddress('10.0.0.7')],
      client: MockClient((r) async {
        called = true;
        return http.Response('{}', 200);
      }),
    );
    await expectLater(f.fetchInfo(_url), _fails('private network'));
    expect(called, isFalse);
  });

  test('redirects, HTTP errors, junk and huge bodies fail cleanly', () async {
    HttpEcashMintInfoFetcher with_(http.Response r) => HttpEcashMintInfoFetcher(
      lookup: _public,
      maxBytes: 1000,
      client: MockClient((_) async => r),
    );
    await expectLater(
      with_(
        http.Response('', 302, headers: {'location': 'https://x'}),
      ).fetchInfo(_url),
      _fails('redirects'),
    );
    await expectLater(
      with_(http.Response('', 503)).fetchInfo(_url),
      _fails('HTTP 503'),
    );
    await expectLater(
      with_(http.Response('<html>', 200)).fetchInfo(_url),
      _fails('Cashu mint'),
    );
    await expectLater(
      with_(http.Response('x' * 5000, 200)).fetchInfo(_url),
      _fails('too much'),
    );
  });

  test('network errors and timeouts give a message', () async {
    final down = HttpEcashMintInfoFetcher(
      lookup: _public,
      client: MockClient((_) async => throw const SocketException('down')),
    );
    await expectLater(down.fetchInfo(_url), _fails('Could not reach'));

    final slow = HttpEcashMintInfoFetcher(
      lookup: _public,
      timeout: const Duration(milliseconds: 20),
      client: MockClient((_) async {
        await Future<void>.delayed(const Duration(seconds: 1));
        return http.Response('{}', 200);
      }),
    );
    await expectLater(slow.fetchInfo(_url), _fails('10 seconds'));
  });

  test('refuses non-https', () async {
    final f = HttpEcashMintInfoFetcher(lookup: _public);
    await expectLater(f.fetchInfo('http://mint.example.com'), _fails('https'));
  });
}
