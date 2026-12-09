import 'dart:async';
import 'dart:convert';
import 'dart:io' show SocketException, HandshakeException;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:sabi_wallet/core/services/logger_service.dart';

import 'image_prep.dart';

/// Signs a Nostr event with the current identity; null when there is no
/// private key. Matches [NostrProfileService.signEvent].
typedef NostrEventSignFn =
    Map<String, dynamic>? Function({
      required int kind,
      required String content,
      List<List<String>> tags,
      int? createdAt,
    });

enum MediaServerKind { nip96, blossom }

/// A media server to try, in order. See [kDefaultMediaServers].
class MediaServer {
  final MediaServerKind kind;

  /// Base URL without trailing slash, e.g. `https://nostr.build`.
  final String baseUrl;

  /// NIP-96 only: add the NIP-98 `payload` tag (sha256 of the exact
  /// multipart body). Off by default: nostr.build accepts `u` + `method`, and
  /// the multipart boundary makes the hash fragile for servers that re-hash
  /// differently.
  final bool nip98Payload;

  const MediaServer.nip96(this.baseUrl, {this.nip98Payload = false})
    : kind = MediaServerKind.nip96;
  const MediaServer.blossom(this.baseUrl)
    : kind = MediaServerKind.blossom,
      nip98Payload = false;

  String get host => Uri.parse(baseUrl).host;

  @override
  String toString() => '${kind.name}:$host';
}

/// Servers tried in order. nostr.build is NIP-96 with NIP-98 auth (its
/// nip96.json says so, and it accepts our auth header). The Blossom
/// fallbacks accept a signed BUD-06 `HEAD /upload` preflight without
/// payment. No full upload was tested against them; see docs/MARKETPLACE.md.
const List<MediaServer> kDefaultMediaServers = [
  MediaServer.nip96('https://nostr.build'),
  MediaServer.blossom('https://blossom.primal.net'),
  MediaServer.blossom('https://nostr.download'),
];

enum MediaUploadErrorReason {
  needsLogin('server needs login'),
  noIdentity('set up your Nostr profile first'),
  fileTooLarge('file too large'),
  unsupportedImage('unsupported image'),
  noNetwork('no network'),
  timeout('server took too long'),
  serverError('server error'),
  badResponse('unexpected server response'),
  allServersFailed('all servers failed');

  final String label;
  const MediaUploadErrorReason(this.label);
}

class MediaUploadError {
  final MediaUploadErrorReason reason;

  /// Short sanitized detail for logs/UI (never contains auth data).
  final String message;
  final int? statusCode;
  const MediaUploadError(this.reason, [this.message = '', this.statusCode]);

  /// What the user sees, e.g. "server error 503" or "file too large".
  String get label =>
      reason == MediaUploadErrorReason.serverError && statusCode != null
          ? 'server error $statusCode'
          : reason == MediaUploadErrorReason.unsupportedImage &&
              message.isNotEmpty
          ? message
          : reason.label;

  @override
  String toString() =>
      'MediaUploadError(${reason.name}${statusCode != null ? ' $statusCode' : ''}'
      '${message.isEmpty ? '' : ': $message'})';
}

class MediaUploadResult {
  final String? url;

  /// Host of the server that stored the file (on success).
  final String? serverHost;
  final MediaUploadError? error;

  /// Per-server failures, in the order tried.
  final List<(MediaServer, MediaUploadError)> failures;

  const MediaUploadResult.success(
    this.url,
    this.serverHost, {
    this.failures = const [],
  }) : error = null;
  const MediaUploadResult.failure(this.error, {this.failures = const []})
    : url = null,
      serverHost = null;

  bool get ok => url != null;
}

/// NIP-96 server description (`/.well-known/nostr/nip96.json`).
class Nip96ServerInfo {
  final String apiUrl;
  final String? downloadUrl;
  final int? maxByteSize;
  final bool nip98Required;
  final List<String> contentTypes;
  const Nip96ServerInfo({
    required this.apiUrl,
    this.downloadUrl,
    this.maxByteSize,
    this.nip98Required = false,
    this.contentTypes = const [],
  });

  /// Parses the document; relative `api_url` values resolve against [base].
  /// Throws [FormatException] when there is no usable https `api_url`.
  static Nip96ServerInfo parse(Map<String, dynamic> json, Uri base) {
    final api = json['api_url'];
    if (api is! String || api.isEmpty) {
      throw const FormatException('nip96.json has no api_url');
    }
    final apiUri = base.resolve(api);
    if (apiUri.scheme != 'https') {
      throw const FormatException('nip96 api_url is not https');
    }
    final plans = json['plans'];
    final free =
        plans is Map && plans['free'] is Map
            ? (plans['free'] as Map).cast<String, dynamic>()
            : const <String, dynamic>{};
    final max = free['max_byte_size'];
    final types = json['content_types'];
    return Nip96ServerInfo(
      apiUrl: apiUri.toString(),
      downloadUrl: json['download_url'] is String ? json['download_url'] : null,
      maxByteSize: max is num && max > 0 ? max.toInt() : null,
      nip98Required: free['is_nip98_required'] == true,
      contentTypes:
          types is List ? types.whereType<String>().toList() : const [],
    );
  }

  /// `image/*` style matching; an empty list means "anything".
  bool accepts(String mime) {
    if (contentTypes.isEmpty) return true;
    final major = mime.split('/').first;
    return contentTypes.any((t) => t == mime || t == '*/*' || t == '$major/*');
  }
}

/// Outcome of parsing one NIP-96 upload / processing response.
sealed class Nip96Response {
  const Nip96Response();
}

class Nip96Uploaded extends Nip96Response {
  final String url;
  const Nip96Uploaded(this.url);
}

class Nip96Processing extends Nip96Response {
  final String? processingUrl;
  const Nip96Processing(this.processingUrl);
}

class Nip96Failed extends Nip96Response {
  final MediaUploadError error;
  const Nip96Failed(this.error);
}

/// Pure helpers (no I/O), exposed for tests.
class MediaUploadProtocol {
  MediaUploadProtocol._();

  static const int nip98Kind = 27235;
  static const int blossomAuthKind = 24242;

  static String sha256Hex(List<int> bytes) => sha256.convert(bytes).toString();

  /// NIP-98 HTTP auth event tags.
  static List<List<String>> nip98Tags({
    required String url,
    required String method,
    String? payloadSha256,
  }) => [
    ['u', url],
    ['method', method.toUpperCase()],
    if (payloadSha256 != null) ['payload', payloadSha256],
  ];

  /// BUD-02 upload authorization tags.
  static List<List<String>> blossomUploadTags({
    required String sha256Hex,
    required int expiration,
  }) => [
    ['t', 'upload'],
    ['x', sha256Hex],
    ['expiration', '$expiration'],
  ];

  /// `Authorization: Nostr <base64(json event)>` (NIP-98 and BUD-01).
  static String authorizationHeader(Map<String, dynamic> signedEvent) =>
      'Nostr ${base64Encode(utf8.encode(jsonEncode(signedEvent)))}';

  /// Decodes an authorization header back to the event (tests/debugging).
  static Map<String, dynamic> decodeAuthorizationHeader(String header) {
    if (!header.startsWith('Nostr ')) {
      throw const FormatException('not a Nostr authorization header');
    }
    return (jsonDecode(utf8.decode(base64Decode(header.substring(6)))) as Map)
        .cast<String, dynamic>();
  }

  /// Maps an HTTP status to an error reason.
  static MediaUploadErrorReason reasonForStatus(int status) {
    // 402 = payment required (Blossom): treat like "needs login".
    if (status == 401 || status == 402 || status == 403) {
      return MediaUploadErrorReason.needsLogin;
    }
    if (status == 413) return MediaUploadErrorReason.fileTooLarge;
    if (status == 415) return MediaUploadErrorReason.unsupportedImage;
    if (status >= 500) return MediaUploadErrorReason.serverError;
    return MediaUploadErrorReason.badResponse;
  }

  static final RegExp _authLike = RegExp(
    r'(Nostr|Bearer|Basic)\s+[A-Za-z0-9+/=_\-\.]{8,}',
    caseSensitive: false,
  );
  static final RegExp _longToken = RegExp(r'[A-Za-z0-9+/=_\-]{40,}');

  /// Server-provided text made safe for logs and UI: single line, no
  /// tokens/keys/long base64 runs, at most 120 chars.
  static String sanitize(String? input) {
    if (input == null) return '';
    var s = input.replaceAll(RegExp(r'\s+'), ' ').trim();
    s = s.replaceAll(_authLike, '[redacted]');
    s = LoggerService.redact(s);
    s = s.replaceAll(_longToken, '[redacted]');
    if (s.length > 120) s = '${s.substring(0, 117)}...';
    return s;
  }

  static String? _httpsUrl(Object? v) {
    if (v is! String) return null;
    final u = Uri.tryParse(v.trim());
    return u != null && u.scheme == 'https' && u.host.isNotEmpty
        ? u.toString()
        : null;
  }

  /// Parses a NIP-96 upload response (or a processing poll). Accepts:
  /// * NIP-96: `{"status":"success","nip94_event":{"tags":[["url",..],..]}}`
  /// * legacy nostr.build: `{"status":"success","data":[{"url":..}]}`
  /// * 202 / `"status":"processing"` with optional `processing_url`
  /// * `{"status":"error","message":..}` and non-2xx statuses.
  static Nip96Response parseNip96Response(int statusCode, String body) {
    Map<String, dynamic>? json;
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map) json = decoded.cast<String, dynamic>();
    } catch (_) {}

    final status = json?['status'];
    final message = sanitize(json?['message']?.toString());

    if (statusCode < 200 || statusCode >= 300 || status == 'error') {
      final reason =
          statusCode >= 200 && statusCode < 300
              ? _reasonFromMessage(message)
              : reasonForStatus(statusCode);
      return Nip96Failed(
        MediaUploadError(
          reason,
          message,
          statusCode >= 300 ? statusCode : null,
        ),
      );
    }
    if (json == null) {
      return const Nip96Failed(
        MediaUploadError(MediaUploadErrorReason.badResponse, 'not JSON'),
      );
    }

    final nip94 = json['nip94_event'];
    if (nip94 is Map && nip94['tags'] is List) {
      for (final t in nip94['tags'] as List) {
        if (t is List && t.length >= 2 && t[0] == 'url') {
          final url = _httpsUrl(t[1]);
          if (url != null) return Nip96Uploaded(url);
        }
      }
    }
    final data = json['data'];
    if (data is List && data.isNotEmpty && data.first is Map) {
      final url = _httpsUrl((data.first as Map)['url']);
      if (url != null) return Nip96Uploaded(url);
    }
    if (statusCode == 202 || status == 'processing') {
      return Nip96Processing(_httpsUrl(json['processing_url']));
    }
    return Nip96Failed(
      MediaUploadError(
        MediaUploadErrorReason.badResponse,
        message.isEmpty ? 'no url in response' : message,
      ),
    );
  }

  static MediaUploadErrorReason _reasonFromMessage(String m) {
    final s = m.toLowerCase();
    if (s.contains('nip-98') ||
        s.contains('nip98') ||
        s.contains('unauthor') ||
        s.contains('auth')) {
      return MediaUploadErrorReason.needsLogin;
    }
    if (s.contains('too large') || s.contains('size')) {
      return MediaUploadErrorReason.fileTooLarge;
    }
    if (s.contains('type') || s.contains('format')) {
      return MediaUploadErrorReason.unsupportedImage;
    }
    return MediaUploadErrorReason.badResponse;
  }

  /// Parses a BUD-02 blob descriptor; [expectedSha256] guards against a
  /// server returning someone else's blob.
  static (String?, MediaUploadError?) parseBlossomResponse(
    int statusCode,
    String body, {
    String? reasonHeader,
    String? expectedSha256,
  }) {
    if (statusCode < 200 || statusCode >= 300) {
      return (
        null,
        MediaUploadError(
          reasonForStatus(statusCode),
          sanitize(reasonHeader),
          statusCode,
        ),
      );
    }
    try {
      final json = (jsonDecode(body) as Map).cast<String, dynamic>();
      final url = _httpsUrl(json['url']);
      final sha = json['sha256'];
      if (url == null) {
        return (
          null,
          const MediaUploadError(
            MediaUploadErrorReason.badResponse,
            'no url in response',
          ),
        );
      }
      if (expectedSha256 != null && sha is String && sha != expectedSha256) {
        return (
          null,
          const MediaUploadError(
            MediaUploadErrorReason.badResponse,
            'hash mismatch',
          ),
        );
      }
      return (url, null);
    } catch (_) {
      return (
        null,
        const MediaUploadError(MediaUploadErrorReason.badResponse, 'not JSON'),
      );
    }
  }
}

/// Uploads photos to public Nostr media servers: NIP-96 (+ NIP-98 auth)
/// first, then Blossom (BUD-02) fallbacks. See docs/MARKETPLACE.md.
class MediaUploadService {
  final http.Client _client;
  final NostrEventSignFn _sign;
  final List<MediaServer> servers;
  final Duration requestTimeout;
  final Duration pollDelay;
  final int maxPolls;
  final int Function() _now;

  /// Image preparation; injectable so tests can skip/replace it.
  final Future<PreparedImage> Function(Uint8List bytes, {int? hardLimitBytes})
  _prepare;

  final Map<String, Nip96ServerInfo> _nip96Cache = {};

  MediaUploadService({
    http.Client? client,
    required NostrEventSignFn signer,
    this.servers = kDefaultMediaServers,
    this.requestTimeout = const Duration(seconds: 45),
    this.pollDelay = const Duration(seconds: 2),
    this.maxPolls = 5,
    int Function()? nowSeconds,
    Future<PreparedImage> Function(Uint8List bytes, {int? hardLimitBytes})?
    prepare,
  }) : _client = client ?? http.Client(),
       _sign = signer,
       _now = nowSeconds ?? _unixNow,
       _prepare = prepare ?? _defaultPrepare;

  static int _unixNow() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

  static Future<PreparedImage> _defaultPrepare(
    Uint8List bytes, {
    int? hardLimitBytes,
  }) => ImagePrep.prepare(bytes, hardLimitBytes: hardLimitBytes);

  /// Largest file any server accepts; matches nostr.build's free plan.
  static const int defaultMaxBytes = 20 * 1024 * 1024;

  /// Prepares [bytes] (resize, JPEG, strip EXIF) and uploads it to the first
  /// server that accepts it. Never throws.
  Future<MediaUploadResult> uploadImage(
    Uint8List bytes, {
    String? caption,
  }) async {
    final PreparedImage prepared;
    try {
      prepared = await _prepare(bytes, hardLimitBytes: defaultMaxBytes);
    } on ImagePrepException catch (e) {
      LoggerService.warn('Photo preparation failed: ${e.reason.name}');
      return MediaUploadResult.failure(
        MediaUploadError(
          e.reason == ImagePrepFailure.tooLarge
              ? MediaUploadErrorReason.fileTooLarge
              : MediaUploadErrorReason.unsupportedImage,
          e.reason == ImagePrepFailure.unsupported ? e.message : '',
        ),
      );
    } catch (e) {
      LoggerService.warn('Photo preparation failed: ${e.runtimeType}');
      return const MediaUploadResult.failure(
        MediaUploadError(MediaUploadErrorReason.unsupportedImage),
      );
    }
    return uploadPrepared(prepared.bytes, prepared.mimeType, caption: caption);
  }

  /// Uploads already-prepared bytes, trying [servers] in order.
  Future<MediaUploadResult> uploadPrepared(
    Uint8List bytes,
    String mimeType, {
    String? caption,
  }) async {
    final failures = <(MediaServer, MediaUploadError)>[];
    for (final server in servers) {
      MediaUploadError? error;
      String? url;
      try {
        final r = switch (server.kind) {
          MediaServerKind.nip96 => await _uploadNip96(
            server,
            bytes,
            mimeType,
            caption,
          ),
          MediaServerKind.blossom => await _uploadBlossom(
            server,
            bytes,
            mimeType,
          ),
        };
        (url, error) = r;
      } on TimeoutException {
        error = const MediaUploadError(MediaUploadErrorReason.timeout);
      } on SocketException {
        error = const MediaUploadError(MediaUploadErrorReason.noNetwork);
      } on HandshakeException {
        error = const MediaUploadError(
          MediaUploadErrorReason.noNetwork,
          'secure connection failed',
        );
      } on http.ClientException {
        error = const MediaUploadError(MediaUploadErrorReason.noNetwork);
      } catch (e) {
        error = MediaUploadError(
          MediaUploadErrorReason.badResponse,
          e.runtimeType.toString(),
        );
      }
      if (url != null) {
        LoggerService.info('Photo uploaded via ${server.host}');
        return MediaUploadResult.success(url, server.host, failures: failures);
      }
      error ??= const MediaUploadError(MediaUploadErrorReason.badResponse);
      LoggerService.warn('Photo upload via ${server.host} failed: $error');
      failures.add((server, error));
      // Without a key no server will work; stop early.
      if (error.reason == MediaUploadErrorReason.noIdentity) break;
    }
    return MediaUploadResult.failure(_summarize(failures), failures: failures);
  }

  static MediaUploadError _summarize(
    List<(MediaServer, MediaUploadError)> failures,
  ) {
    if (failures.isEmpty) {
      return const MediaUploadError(MediaUploadErrorReason.allServersFailed);
    }
    final reasons = failures.map((f) => f.$2.reason).toSet();
    if (reasons.length == 1) {
      // Same cause everywhere (offline, too large, no key): say that.
      final first = failures.first.$2;
      return failures.length == 1
          ? first
          : MediaUploadError(first.reason, first.message);
    }
    return const MediaUploadError(MediaUploadErrorReason.allServersFailed);
  }

  /// NIP-96 discovery, cached for the session (per base URL).
  Future<Nip96ServerInfo> discoverNip96(String baseUrl) async {
    final cached = _nip96Cache[baseUrl];
    if (cached != null) return cached;
    final base = Uri.parse(baseUrl);
    final res = await _client
        .get(base.resolve('/.well-known/nostr/nip96.json'))
        .timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) {
      throw _DiscoveryFailed(res.statusCode);
    }
    final decoded = jsonDecode(res.body);
    if (decoded is! Map) {
      throw const FormatException('nip96.json not an object');
    }
    final info = Nip96ServerInfo.parse(decoded.cast<String, dynamic>(), base);
    return _nip96Cache[baseUrl] = info;
  }

  Future<(String?, MediaUploadError?)> _uploadNip96(
    MediaServer server,
    Uint8List bytes,
    String mimeType,
    String? caption,
  ) async {
    final Nip96ServerInfo info;
    try {
      info = await discoverNip96(server.baseUrl);
    } on _DiscoveryFailed catch (e) {
      return (
        null,
        MediaUploadError(
          MediaUploadProtocol.reasonForStatus(e.status),
          'discovery failed',
          e.status,
        ),
      );
    } on FormatException {
      return (
        null,
        const MediaUploadError(
          MediaUploadErrorReason.badResponse,
          'bad nip96.json',
        ),
      );
    }
    if (info.maxByteSize != null && bytes.length > info.maxByteSize!) {
      return (
        null,
        const MediaUploadError(MediaUploadErrorReason.fileTooLarge),
      );
    }
    if (!info.accepts(mimeType)) {
      return (
        null,
        const MediaUploadError(MediaUploadErrorReason.unsupportedImage),
      );
    }

    // Build the multipart body ourselves so the exact bytes (and, if
    // needed, their hash for the NIP-98 payload tag) are known.
    final multipart =
        http.MultipartRequest('POST', Uri.parse(info.apiUrl))
          ..fields['content_type'] = mimeType
          ..fields['no_transform'] = 'false'
          ..fields['size'] = '${bytes.length}'
          ..files.add(
            http.MultipartFile.fromBytes('file', bytes, filename: 'photo.jpg'),
          );
    if (caption != null && caption.isNotEmpty) {
      multipart.fields['caption'] = caption;
    }
    final body = await multipart.finalize().toBytes();
    final contentType = multipart.headers['content-type']!;

    final headers = <String, String>{'Content-Type': contentType};
    // Always authenticate: nostr.build requires it, others ignore it.
    final event = _sign(
      kind: MediaUploadProtocol.nip98Kind,
      content: '',
      tags: MediaUploadProtocol.nip98Tags(
        url: info.apiUrl,
        method: 'POST',
        payloadSha256:
            server.nip98Payload ? MediaUploadProtocol.sha256Hex(body) : null,
      ),
      createdAt: _now(),
    );
    if (event == null) {
      return (null, const MediaUploadError(MediaUploadErrorReason.noIdentity));
    }
    headers['Authorization'] = MediaUploadProtocol.authorizationHeader(event);

    final res = await _client
        .post(Uri.parse(info.apiUrl), headers: headers, body: body)
        .timeout(requestTimeout);
    var parsed = MediaUploadProtocol.parseNip96Response(
      res.statusCode,
      res.body,
    );

    var polls = 0;
    while (parsed is Nip96Processing) {
      final pollUrl = parsed.processingUrl;
      if (pollUrl == null || polls >= maxPolls) {
        return (
          null,
          const MediaUploadError(
            MediaUploadErrorReason.timeout,
            'still processing',
          ),
        );
      }
      polls++;
      await Future<void>.delayed(pollDelay);
      final poll = await _client
          .get(Uri.parse(pollUrl))
          .timeout(const Duration(seconds: 15));
      parsed = MediaUploadProtocol.parseNip96Response(
        poll.statusCode,
        poll.body,
      );
      if (parsed is Nip96Processing && parsed.processingUrl == null) {
        parsed = Nip96Processing(pollUrl);
      }
    }
    return switch (parsed) {
      Nip96Uploaded(:final url) => (url, null),
      Nip96Failed(:final error) => (null, error),
      Nip96Processing() => (null, null), // unreachable
    };
  }

  Future<(String?, MediaUploadError?)> _uploadBlossom(
    MediaServer server,
    Uint8List bytes,
    String mimeType,
  ) async {
    final hash = MediaUploadProtocol.sha256Hex(bytes);
    final now = _now();
    final event = _sign(
      kind: MediaUploadProtocol.blossomAuthKind,
      content: 'Upload photo',
      tags: MediaUploadProtocol.blossomUploadTags(
        sha256Hex: hash,
        expiration: now + 300,
      ),
      createdAt: now,
    );
    if (event == null) {
      return (null, const MediaUploadError(MediaUploadErrorReason.noIdentity));
    }
    final uri = Uri.parse('${server.baseUrl}/upload');
    final res = await _client
        .put(
          uri,
          headers: {
            'Content-Type': mimeType,
            'Authorization': MediaUploadProtocol.authorizationHeader(event),
          },
          body: bytes,
        )
        .timeout(requestTimeout);
    return MediaUploadProtocol.parseBlossomResponse(
      res.statusCode,
      res.body,
      reasonHeader: res.headers['x-reason'],
      expectedSha256: hash,
    );
  }
}

class _DiscoveryFailed implements Exception {
  final int status;
  const _DiscoveryFailed(this.status);
}
