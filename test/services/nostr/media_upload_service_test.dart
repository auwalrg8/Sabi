import 'dart:convert';
import 'dart:io' show SocketException;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nostr_dart/nostr_dart.dart';
import 'package:sabi_wallet/services/nostr/image_prep.dart';
import 'package:sabi_wallet/services/nostr/media_upload_service.dart';
import 'package:sabi_wallet/services/nostr/nostr_event_signer.dart';

// Fixed test-only key (never a real user key).
const _privKey =
    '5ee1c8000ab28edd64d74a7d951ac2dd559814887b1b9e1ac7c5f89e96125c12';
const _now = 1765000000;

Map<String, dynamic>? _signer({
  required int kind,
  required String content,
  List<List<String>> tags = const [],
  int? createdAt,
}) => NostrEventSigner.signEventJson(
  privateKeyHex: _privKey,
  kind: kind,
  tags: tags,
  content: content,
  createdAt: createdAt,
);

Map<String, dynamic>? _noKey({
  required int kind,
  required String content,
  List<List<String>> tags = const [],
  int? createdAt,
}) => null;

const _nip96Doc = {
  'api_url': 'https://nostr.build/api/v2/nip96/upload',
  'download_url': 'https://media.nostr.build',
  'supported_nips': [94, 96, 98],
  'content_types': ['image/*', 'video/*', 'audio/*'],
  'plans': {
    'free': {'is_nip98_required': true, 'max_byte_size': 20971520},
  },
};

String _nip96Success(String url) => jsonEncode({
  'status': 'success',
  'message': 'Upload successful.',
  'nip94_event': {
    'tags': [
      ['url', url],
      ['ox', 'abc'],
      ['x', 'def'],
      ['m', 'image/jpeg'],
    ],
    'content': '',
  },
});

final _jpeg = Uint8List.fromList(List.generate(1000, (i) => i % 251));

Future<PreparedImage> _noPrep(Uint8List b, {int? hardLimitBytes}) async =>
    PreparedImage(b, 10, 10);

MediaUploadService _service(
  MockClient client, {
  List<MediaServer> servers = kDefaultMediaServers,
  NostrEventSignFn signer = _signer,
  Future<PreparedImage> Function(Uint8List, {int? hardLimitBytes}) prepare =
      _noPrep,
}) => MediaUploadService(
  client: client,
  signer: signer,
  servers: servers,
  nowSeconds: () => _now,
  pollDelay: Duration.zero,
  prepare: prepare,
);

void main() {
  group('NIP-98 / Blossom auth header', () {
    test('kind 27235 with u + method, valid signature, base64 round trip', () {
      const url = 'https://nostr.build/api/v2/nip96/upload';
      final event =
          _signer(
            kind: MediaUploadProtocol.nip98Kind,
            content: '',
            tags: MediaUploadProtocol.nip98Tags(url: url, method: 'post'),
            createdAt: _now,
          )!;
      final header = MediaUploadProtocol.authorizationHeader(event);
      expect(header, startsWith('Nostr '));
      // Plain base64 of the JSON event.
      final raw = jsonDecode(utf8.decode(base64Decode(header.substring(6))));
      expect(raw, event);

      final decoded = MediaUploadProtocol.decodeAuthorizationHeader(header);
      expect(decoded['kind'], 27235);
      expect(decoded['created_at'], _now);
      expect(decoded['tags'], [
        ['u', url],
        ['method', 'POST'],
      ]);
      expect(decoded['pubkey'], getPublicKey(_privKey));
      final parsed = Event.fromJson(decoded);
      expect(parsed.isValid, isTrue);
      expect(parsed.isSigned, isTrue);
    });

    test('payload tag only when requested', () {
      final tags = MediaUploadProtocol.nip98Tags(
        url: 'https://x.test/u',
        method: 'POST',
        payloadSha256: 'ab' * 32,
      );
      expect(tags.last, ['payload', 'ab' * 32]);
    });

    test('blossom upload tags', () {
      expect(
        MediaUploadProtocol.blossomUploadTags(
          sha256Hex: 'cd' * 32,
          expiration: 99,
        ),
        [
          ['t', 'upload'],
          ['x', 'cd' * 32],
          ['expiration', '99'],
        ],
      );
    });

    test('decode rejects other schemes', () {
      expect(
        () => MediaUploadProtocol.decodeAuthorizationHeader('Bearer abc'),
        throwsFormatException,
      );
    });
  });

  group('NIP-96 discovery parsing', () {
    test('reads api_url, download_url, free plan and content types', () {
      final info = Nip96ServerInfo.parse(
        Map<String, dynamic>.from(_nip96Doc),
        Uri.parse('https://nostr.build'),
      );
      expect(info.apiUrl, 'https://nostr.build/api/v2/nip96/upload');
      expect(info.downloadUrl, 'https://media.nostr.build');
      expect(info.maxByteSize, 20971520);
      expect(info.nip98Required, isTrue);
      expect(info.accepts('image/jpeg'), isTrue);
      expect(info.accepts('application/pdf'), isFalse);
    });

    test('relative api_url resolves; missing or http api_url fails', () {
      final info = Nip96ServerInfo.parse({
        'api_url': '/n96/upload',
      }, Uri.parse('https://media.example'));
      expect(info.apiUrl, 'https://media.example/n96/upload');
      expect(info.maxByteSize, isNull);
      expect(info.nip98Required, isFalse);
      expect(info.accepts('image/jpeg'), isTrue);
      expect(
        () => Nip96ServerInfo.parse({}, Uri.parse('https://a.example')),
        throwsFormatException,
      );
      expect(
        () => Nip96ServerInfo.parse({
          'api_url': 'http://a.example/up',
        }, Uri.parse('https://a.example')),
        throwsFormatException,
      );
    });

    test('discovery is cached for the session', () async {
      var gets = 0;
      final svc = _service(
        MockClient((req) async {
          gets++;
          return http.Response(jsonEncode(_nip96Doc), 200);
        }),
      );
      await svc.discoverNip96('https://nostr.build');
      await svc.discoverNip96('https://nostr.build');
      expect(gets, 1);
    });
  });

  group('upload response parsing', () {
    test('NIP-96 nip94_event url', () {
      final r = MediaUploadProtocol.parseNip96Response(
        200,
        _nip96Success('https://image.nostr.build/a.jpg'),
      );
      expect((r as Nip96Uploaded).url, 'https://image.nostr.build/a.jpg');
    });

    test('legacy nostr.build data[0].url', () {
      final r = MediaUploadProtocol.parseNip96Response(
        200,
        jsonEncode({
          'status': 'success',
          'data': [
            {'url': 'https://image.nostr.build/b.jpg'},
          ],
        }),
      );
      expect((r as Nip96Uploaded).url, 'https://image.nostr.build/b.jpg');
    });

    test('202 processing with processing_url', () {
      final r = MediaUploadProtocol.parseNip96Response(
        202,
        jsonEncode({
          'status': 'processing',
          'processing_url': 'https://nostr.build/p/1',
        }),
      );
      expect((r as Nip96Processing).processingUrl, 'https://nostr.build/p/1');
    });

    test('error shapes', () {
      final unauthorized = MediaUploadProtocol.parseNip96Response(
        401,
        '{"status":"error","message":"Unauthorized, please provide a valid nip-98 token"}',
      );
      expect(
        (unauthorized as Nip96Failed).error.reason,
        MediaUploadErrorReason.needsLogin,
      );
      expect(unauthorized.error.label, 'server needs login');

      final tooBig = MediaUploadProtocol.parseNip96Response(
        413,
        'Request Entity Too Large',
      );
      expect(
        (tooBig as Nip96Failed).error.reason,
        MediaUploadErrorReason.fileTooLarge,
      );

      final fiveXx = MediaUploadProtocol.parseNip96Response(503, '<html>');
      expect((fiveXx as Nip96Failed).error.label, 'server error 503');

      final errorIn200 = MediaUploadProtocol.parseNip96Response(
        200,
        '{"status":"error","message":"File too large"}',
      );
      expect(
        (errorIn200 as Nip96Failed).error.reason,
        MediaUploadErrorReason.fileTooLarge,
      );

      for (final body in [
        'not json',
        '{"status":"success"}',
        jsonEncode({
          'status': 'success',
          'data': [
            {'url': 'http://insecure.example/x.jpg'},
          ],
        }),
      ]) {
        final r = MediaUploadProtocol.parseNip96Response(200, body);
        expect(
          (r as Nip96Failed).error.reason,
          MediaUploadErrorReason.badResponse,
        );
      }
    });

    test('blossom descriptor, hash mismatch and X-Reason', () {
      final sha = 'aa' * 32;
      expect(
        MediaUploadProtocol.parseBlossomResponse(
          201,
          jsonEncode({'url': 'https://b.example/$sha.jpg', 'sha256': sha}),
          expectedSha256: sha,
        ).$1,
        'https://b.example/$sha.jpg',
      );
      expect(
        MediaUploadProtocol.parseBlossomResponse(
          200,
          jsonEncode({'url': 'https://b.example/x', 'sha256': 'bb' * 32}),
          expectedSha256: sha,
        ).$2!.message,
        'hash mismatch',
      );
      final denied =
          MediaUploadProtocol.parseBlossomResponse(
            402,
            '',
            reasonHeader: 'Payment required',
          ).$2!;
      expect(denied.reason, MediaUploadErrorReason.needsLogin);
      expect(denied.message, 'Payment required');
    });
  });

  group('MediaUploadService', () {
    test('NIP-96 upload sends NIP-98 auth and multipart file field', () async {
      late http.Request seen;
      final svc = _service(
        MockClient((req) async {
          if (req.url.path.endsWith('nip96.json')) {
            return http.Response(jsonEncode(_nip96Doc), 200);
          }
          seen = req;
          return http.Response(
            _nip96Success('https://image.nostr.build/ok.jpg'),
            200,
          );
        }),
      );
      final r = await svc.uploadPrepared(_jpeg, 'image/jpeg', caption: 'Hi');
      expect(r.ok, isTrue);
      expect(r.url, 'https://image.nostr.build/ok.jpg');
      expect(r.serverHost, 'nostr.build');

      expect(seen.method, 'POST');
      expect(seen.url.toString(), 'https://nostr.build/api/v2/nip96/upload');
      expect(seen.headers['Content-Type'], startsWith('multipart/form-data'));
      final body = latin1.decode(seen.bodyBytes);
      expect(body, contains('name="file"; filename="photo.jpg"'));
      expect(body, contains('name="caption"'));
      expect(body, contains('name="content_type"'));
      expect(body, contains('name="no_transform"'));

      final auth = MediaUploadProtocol.decodeAuthorizationHeader(
        seen.headers['Authorization']!,
      );
      expect(auth['kind'], 27235);
      expect(auth['created_at'], _now);
      expect(auth['tags'], [
        ['u', 'https://nostr.build/api/v2/nip96/upload'],
        ['method', 'POST'],
      ]);
      expect(Event.fromJson(auth).isSigned, isTrue);
    });

    test('payload tag matches the exact multipart body when enabled', () async {
      late http.Request seen;
      final svc = _service(
        MockClient((req) async {
          if (req.method == 'GET') {
            return http.Response(jsonEncode(_nip96Doc), 200);
          }
          seen = req;
          return http.Response(_nip96Success('https://x.example/a'), 200);
        }),
        servers: const [
          MediaServer.nip96('https://nostr.build', nip98Payload: true),
        ],
      );
      await svc.uploadPrepared(_jpeg, 'image/jpeg');
      final auth = MediaUploadProtocol.decodeAuthorizationHeader(
        seen.headers['Authorization']!,
      );
      final payload = (auth['tags'] as List).firstWhere(
        (t) => t[0] == 'payload',
      );
      expect(payload[1], sha256.convert(seen.bodyBytes).toString());
    });

    test('polls processing_url after 202', () async {
      var polls = 0;
      final svc = _service(
        MockClient((req) async {
          if (req.url.path.endsWith('nip96.json')) {
            return http.Response(jsonEncode(_nip96Doc), 200);
          }
          if (req.method == 'POST') {
            return http.Response(
              jsonEncode({
                'status': 'processing',
                'processing_url': 'https://nostr.build/proc/1',
              }),
              202,
            );
          }
          polls++;
          return polls < 2
              ? http.Response('{"status":"processing","percentage":50}', 200)
              : http.Response(
                _nip96Success('https://image.nostr.build/p.jpg'),
                201,
              );
        }),
      );
      final r = await svc.uploadPrepared(_jpeg, 'image/jpeg');
      expect(r.url, 'https://image.nostr.build/p.jpg');
      expect(polls, 2);
    });

    test(
      'falls back in order: nostr.build -> primal -> nostr.download',
      () async {
        final calls = <String>[];
        final svc = _service(
          MockClient((req) async {
            calls.add('${req.method} ${req.url.host}${req.url.path}');
            if (req.url.host == 'nostr.build') {
              if (req.method == 'GET') {
                return http.Response(jsonEncode(_nip96Doc), 200);
              }
              return http.Response(
                '{"status":"error","message":"Unauthorized, please provide a valid nip-98 token"}',
                401,
              );
            }
            if (req.url.host == 'blossom.primal.net') {
              return http.Response('', 503);
            }
            // nostr.download: check BUD-02 request shape.
            expect(req.method, 'PUT');
            expect(req.headers['Content-Type'], 'image/jpeg');
            expect(req.bodyBytes, _jpeg);
            final auth = MediaUploadProtocol.decodeAuthorizationHeader(
              req.headers['Authorization']!,
            );
            final hash = sha256.convert(_jpeg).toString();
            expect(auth['kind'], 24242);
            expect(auth['tags'], [
              ['t', 'upload'],
              ['x', hash],
              ['expiration', '${_now + 300}'],
            ]);
            expect(Event.fromJson(auth).isSigned, isTrue);
            return http.Response(
              jsonEncode({
                'url': 'https://nostr.download/$hash.jpg',
                'sha256': hash,
              }),
              200,
            );
          }),
        );
        final r = await svc.uploadPrepared(_jpeg, 'image/jpeg');
        expect(calls, [
          'GET nostr.build/.well-known/nostr/nip96.json',
          'POST nostr.build/api/v2/nip96/upload',
          'PUT blossom.primal.net/upload',
          'PUT nostr.download/upload',
        ]);
        expect(r.serverHost, 'nostr.download');
        expect(r.failures.map((f) => f.$2.reason), [
          MediaUploadErrorReason.needsLogin,
          MediaUploadErrorReason.serverError,
        ]);
      },
    );

    test('all servers fail with mixed reasons -> allServersFailed', () async {
      final svc = _service(
        MockClient((req) async {
          if (req.url.host == 'nostr.build') return http.Response('', 500);
          if (req.url.host == 'blossom.primal.net') {
            return http.Response('', 401, headers: {'x-reason': 'nope'});
          }
          return http.Response('{"no":"url"}', 200);
        }),
      );
      final r = await svc.uploadPrepared(_jpeg, 'image/jpeg');
      expect(r.ok, isFalse);
      expect(r.error!.reason, MediaUploadErrorReason.allServersFailed);
      expect(r.error!.label, 'all servers failed');
      expect(r.failures, hasLength(3));
    });

    test('offline everywhere -> no network', () async {
      final svc = _service(
        MockClient((req) async => throw const SocketException('down')),
      );
      final r = await svc.uploadPrepared(_jpeg, 'image/jpeg');
      expect(r.error!.reason, MediaUploadErrorReason.noNetwork);
      expect(r.error!.label, 'no network');
    });

    test('file above the server max is skipped as too large', () async {
      final svc = _service(
        MockClient((req) async {
          if (req.method == 'GET') {
            return http.Response(
              jsonEncode({
                ..._nip96Doc,
                'plans': {
                  'free': {'max_byte_size': 100},
                },
              }),
              200,
            );
          }
          fail('must not upload a file above max_byte_size');
        }),
        servers: const [MediaServer.nip96('https://nostr.build')],
      );
      final r = await svc.uploadPrepared(_jpeg, 'image/jpeg');
      expect(r.error!.reason, MediaUploadErrorReason.fileTooLarge);
      expect(r.error!.label, 'file too large');
    });

    test('no identity stops immediately', () async {
      var posts = 0;
      final svc = _service(
        MockClient((req) async {
          if (req.method == 'GET') {
            return http.Response(jsonEncode(_nip96Doc), 200);
          }
          posts++;
          return http.Response('', 500);
        }),
        signer: _noKey,
      );
      final r = await svc.uploadPrepared(_jpeg, 'image/jpeg');
      expect(posts, 0);
      expect(r.error!.reason, MediaUploadErrorReason.noIdentity);
    });

    test('image preparation errors map to typed reasons', () async {
      final unsupported = await _service(
        MockClient((_) async => fail('no request expected')),
        prepare:
            (b, {int? hardLimitBytes}) async =>
                throw const ImagePrepException(
                  ImagePrepFailure.unsupported,
                  'HEIC/HEIF photos can\'t be converted here; pick a JPEG or PNG',
                ),
      ).uploadImage(_jpeg);
      expect(
        unsupported.error!.reason,
        MediaUploadErrorReason.unsupportedImage,
      );
      expect(unsupported.error!.label, contains('HEIC'));

      final tooLarge = await _service(
        MockClient((_) async => fail('no request expected')),
        prepare:
            (b, {int? hardLimitBytes}) async =>
                throw const ImagePrepException(ImagePrepFailure.tooLarge, 'x'),
      ).uploadImage(_jpeg);
      expect(tooLarge.error!.label, 'file too large');
    });

    test('error messages never contain the auth token or key', () async {
      String? sentHeader;
      final svc = _service(
        MockClient((req) async {
          if (req.method == 'GET') {
            return http.Response(jsonEncode(_nip96Doc), 200);
          }
          sentHeader = req.headers['Authorization'];
          // A hostile/buggy server echoing the header back.
          return http.Response(
            jsonEncode({
              'status': 'error',
              'message': 'bad token: $sentHeader key $_privKey',
            }),
            401,
            headers: {'x-reason': 'echo $sentHeader'},
          );
        }),
      );
      final r = await svc.uploadPrepared(_jpeg, 'image/jpeg');
      expect(sentHeader, isNotNull);
      final token = sentHeader!.substring(6);
      final texts = [
        r.error.toString(),
        r.error!.label,
        r.error!.message,
        for (final f in r.failures) ...[f.$2.toString(), f.$2.label],
      ];
      for (final t in texts) {
        expect(t, isNot(contains(token.substring(0, 40))));
        expect(t, isNot(contains(_privKey)));
      }
      expect(
        MediaUploadProtocol.sanitize('Authorization: Nostr $token'),
        isNot(contains(token.substring(0, 20))),
      );
    });
  });
}
