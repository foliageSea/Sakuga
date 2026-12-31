import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:logging/logging.dart';
import 'package:sakuga_backend/src/core/security/security.dart';
import 'package:sakuga_backend/src/features/media/resources.dart';
import 'package:sakuga_media/data/fnmovie/fnmovie_protocol.dart';
import 'package:sakuga_media/data/media_server/media_models.dart';
import 'package:sakuga_media/data/media_server/playback_models.dart';
import 'package:sakuga_media/data/media_server/server_profile.dart';
import 'package:test/test.dart';

import 'security_tls_fixture.dart';

class _Session implements PlaybackSession {}

typedef _Response = ({int status, List<int> bytes, HttpHeaders headers});

const _owner = 'browser-session';
const _data = [0, 0, 0, 20, 102, 116, 121, 112, 109, 112, 52, 50, 1, 2, 3, 4];
const _validator = '"clip-r1"';
const _modified = 'Wed, 21 Oct 2015 07:28:00 GMT';

void main() {
  late HttpServer origin, gateway, other;
  late Uri base, otherBase, local;
  late ResourceService resources;
  late ServerProfile profile;
  late HttpClient client;
  late FutureOr<void> Function(HttpRequest) serve;
  late int otherRequests;
  late Uri pinnedBase;
  late List<Uri> lookups;
  late Future<bool> handled;
  late Duration mediaTime;

  setUp(() async {
    origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    other = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    gateway = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    base = Uri.parse('http://127.0.0.1:${origin.port}');
    pinnedBase = Uri.parse('http://example.invalid:${origin.port}');
    otherBase = Uri.parse('http://127.0.0.1:${other.port}');
    local = Uri.parse('http://127.0.0.1:${gateway.port}');
    client = HttpClient();
    lookups = [];
    mediaTime = Duration.zero;
    resources = ResourceService(
      policy: OutboundPolicy(
        allowedOrigins: [base, otherBase, pinnedBase],
        allowLoopbackForTesting: true,
        lookupForTesting: (host) async {
          lookups.add(Uri(host: host));
          return [InternetAddress.loopbackIPv4];
        },
      ),
      manifestLimit: 1024,
      subtitleLimit: 128,
      monotonicNow: () => mediaTime,
    );
    profile = ServerProfile(
      id: 'one',
      name: 'Fake media server',
      baseUrl: base.toString(),
      apiKey: 'upstream-secret',
    );
    otherRequests = 0;
    other.listen((req) async {
      otherRequests++;
      await _reply(req, 'video/mp4', _data);
    });
    origin.listen((req) async {
      try {
        await serve(req);
      } catch (_) {
        // A media seek or limit can cancel the origin socket.
      }
    });
    gateway.listen((req) async {
      final owner = req.cookies
          .where((c) => c.name == 'test-session')
          .firstOrNull
          ?.value;
      if (owner == null) {
        req.response.statusCode = 401;
        await req.response.close();
      } else if (!await (handled = resources.handle(req, owner: owner))) {
        req.response.statusCode = 404;
        await req.response.close();
      }
    });
  });

  tearDown(() async {
    resources.close();
    client.close(force: true);
    await gateway.close(force: true);
    await origin.close(force: true);
    await other.close(force: true);
  });

  RegisteredPlayback playback(
    String path, {
    ServerProfile? server,
    List<SubtitleSource> subtitles = const [],
    bool hls = false,
  }) => resources.registerPlayback(
    owner: _owner,
    profile: server ?? profile,
    source: PlaybackSource(
      url: (server == null ? base : Uri.parse(server.baseUrl))
          .resolve(path)
          .toString(),
      headers: const {},
      session: _Session(),
      subtitles: subtitles,
      playMethod: hls ? PlayMethod.transcode : PlayMethod.directPlay,
    ),
  );

  Future<_Response> request(
    String path, {
    String method = 'GET',
    String? owner = _owner,
    Map<String, String> headers = const {},
  }) async {
    final out = await client.openUrl(method, local.resolve(path));
    if (owner != null) out.cookies.add(Cookie('test-session', owner));
    headers.forEach(out.headers.set);
    final response = await out.close();
    final chunks = await response.expand((chunk) => chunk).toList();
    return (
      status: response.statusCode,
      bytes: chunks,
      headers: response.headers,
    );
  }

  test('opaque URL is owner bound, does not accept browser target, and revokes on close', () async {
    final logs = _captureMediaLogs();
    var hits = 0;
    serve = (req) async {
      hits++;
      expect(req.uri.query, 'api_key=origin-only');
      expect(req.headers.value('authorization'), contains('upstream-secret'));
      expect(req.headers.value('cookie'), isNull);
      req.response.cookies.add(Cookie('origin-cookie', 'secret'));
      req.response.headers.set('x-debug-upstream', base.toString());
      await _reply(req, 'video/mp4', _data);
    };
    final ref = playback('/movie.mp4?api_key=origin-only');
    expect(ref.url, matches(r'^/media/[a-zA-Z0-9_-]{32}$'));
    expect(ref.format, 'file');
    expect((await request(ref.url, owner: null)).status, 401);
    expect((await request(ref.url, owner: 'other')).status, 404);
    expect((await request('${ref.url}?url=$otherBase/evil')).status, 404);
    expect((await request(ref.url, method: 'POST')).status, 405);
    expect(hits, 0);
    final got = await request(ref.url);
    expect(got.status, 200);
    expect(got.bytes, _data);
    expect(got.headers.value('x-content-type-options'), 'nosniff');
    expect(got.headers.value('set-cookie'), isNull);
    expect(got.headers.value('x-debug-upstream'), isNull);
    await ref.close();
    expect((await request(ref.url)).status, 404);
    expect(hits, 1);
    await handled;
    expect(logs, isEmpty);
  });

  test('serves Range, If-Range, HEAD, validators, 304, and 416', () async {
    serve = (req) async {
      final response = req.response;
      response.headers.set('etag', _validator);
      response.headers.set('last-modified', _modified);
      response.headers.set('accept-ranges', 'bytes');
      final range = req.headers.value('range');
      final validator = req.headers.value('if-range');
      if (req.headers.value('if-none-match') == _validator ||
          req.headers.value('if-modified-since') == _modified) {
        response.statusCode = 304;
        await response.close();
      } else if (range == 'bytes=9999-') {
        response.statusCode = 416;
        response.headers.set('content-range', 'bytes */16');
        await _reply(
          req,
          'text/html',
          utf8.encode('<html>private error</html>'),
        );
      } else if (range == 'bytes=8-11' &&
          (validator == null || validator == _validator)) {
        response.statusCode = 206;
        response.headers.set('content-range', 'bytes 8-11/16');
        await _reply(req, 'video/mp4', _data.sublist(8, 12));
      } else if (range == 'bytes=-4') {
        response.statusCode = 206;
        response.headers.set('content-range', 'bytes 12-15/16');
        await _reply(req, 'video/mp4', _data.sublist(12));
      } else {
        await _reply(req, 'video/mp4', _data);
      }
    };
    final url = playback('/clip.mp4').url;
    final seek = await request(
      url,
      headers: {'range': 'bytes=8-11', 'if-range': _validator},
    );
    expect(seek.status, 206);
    expect(seek.bytes, _data.sublist(8, 12));
    expect(seek.headers.value('content-range'), 'bytes 8-11/16');
    expect(seek.headers.value('accept-ranges'), 'bytes');
    expect(seek.headers.value('content-length'), '4');
    expect(seek.headers.value('etag'), _validator);
    expect(seek.headers.value('last-modified'), _modified);
    final head = await request(url, method: 'HEAD');
    expect(head.status, 200);
    expect(head.headers.value('content-length'), '16');
    expect(head.bytes, isEmpty);
    final wrongValidator = await request(
      url,
      headers: {'range': 'bytes=8-11', 'if-range': '"old"'},
    );
    expect(wrongValidator.status, 200);
    expect(wrongValidator.bytes, _data);
    expect(
      (await request(url, headers: {'range': 'bytes=-4'})).bytes,
      _data.sublist(12),
    );
    final notModified = await request(
      url,
      headers: {'if-none-match': _validator},
    );
    expect(notModified.status, 304);
    expect(notModified.headers.value('etag'), _validator);
    expect(notModified.bytes, isEmpty);
    expect(
      (await request(url, headers: {'if-modified-since': _modified})).status,
      304,
    );
    final unsatisfied = await request(url, headers: {'range': 'bytes=9999-'});
    expect(unsatisfied.status, 416);
    expect(unsatisfied.headers.value('content-range'), 'bytes */16');
    expect(unsatisfied.bytes, isEmpty);
  });

  test(
    'relays an upstream without a Content-Length with correct chunk framing',
    () async {
      serve = (req) async {
        req.response.headers.contentType = ContentType.parse('video/mp4');
        req.response.bufferOutput = false;
        req.response.add(_data);
        await req.response.flush();
        req.response.add(_data);
        await req.response.close();
      };
      final got = await request(playback('/unknown-length.mp4').url);
      expect(got.status, 200);
      expect(got.headers.value('transfer-encoding'), 'chunked');
      expect(got.bytes, [..._data, ..._data]);
    },
  );

  test(
    'throttles only matching warnings for 30 seconds and logs safe fields',
    () async {
      final logs = _captureMediaLogs();
      final named = profile.copyWith(id: 'private-profile-id');
      final file = playback(
        '/private-item.mp4?api_key=private-query',
        server: named,
      );
      final image = resources.registerImage(
        owner: _owner,
        profile: named,
        image: MediaImageResource(
          urlTemplate: base.resolve('/private-image.png').toString(),
          cacheKey: 'private-cache-key',
        ),
      )!;
      final redirect = playback('/redirect.mp4');
      serve = (req) async {
        mediaTime += const Duration(milliseconds: 1);
        if (req.uri.path == '/redirect.mp4') {
          req.response.headers.set('location', 'http://[private-exception');
          req.response.statusCode = 307;
          await req.response.close();
        } else {
          await _replyText(req, 'video/mp4', '<html>private-body</html>');
        }
      };
      Future<void> fails(String url) async {
        final result = await request(url);
        expect(result.status, 502);
        expect(result.bytes, isEmpty);
        await handled;
      }

      await fails(file.url);
      expect(logs, hasLength(1));
      mediaTime = const Duration(seconds: 29, milliseconds: 999);
      await fails(file.url); // 29.999 seconds since the first emitted warning.
      expect(logs, hasLength(1));
      await fails(file.url); // Exactly 30 seconds: allow the next warning.
      await fails(file.url);
      await fails(image); // Different kind is not suppressed.
      await fails(redirect.url); // Different phase/outcome is not suppressed.

      expect(logs.map((row) => row.level), everyElement(Level.WARNING));
      expect(logs.map((row) => row.message), [
        'kind=file phase=validate elapsed_ms=1 outcome=invalid_content',
        'kind=file phase=validate elapsed_ms=1 outcome=invalid_content',
        'kind=image phase=validate elapsed_ms=1 outcome=invalid_content',
        'kind=file phase=open elapsed_ms=1 outcome=upstream_failure',
      ]);
      for (final row in logs) {
        expect(row.error, isNull);
        expect(row.stackTrace, isNull);
        for (final marker in [
          base.toString(),
          _owner,
          named.id,
          named.apiKey,
          file.url,
          image,
          'private-item',
          'private-query',
          'private-cache-key',
          'private-body',
          'private-exception',
        ]) {
          expect(row.message, isNot(contains(marker)));
        }
      }
    },
  );

  test('per-hop origin restriction blocks even other allowable origin and validates actual dial', () async {
    final paths = <String>[];
    serve = (req) async {
      paths.add(req.uri.toString());
      expect(req.headers.value('host'), 'example.invalid:${origin.port}');
      if (req.uri.path == '/start') {
        await req.response.redirect(
          Uri.parse('/next?auth=visible-only-upstream'),
          status: 307,
        );
      } else {
        await req.response.redirect(
          otherBase.resolve('/forbidden?secret=bad'),
          status: 301,
        );
      }
    };
    final custom = profile.copyWith(baseUrl: pinnedBase.toString());
    final got = await request(playback('/start', server: custom).url);
    expect(got.status, 502);
    expect(got.headers.value('location'), isNull);
    expect(got.bytes, isEmpty);
    expect(paths, ['/start', '/next?auth=visible-only-upstream']);
    expect(otherRequests, 0);
    expect(lookups.map((x) => x.host), everyElement('example.invalid'));
    expect(lookups, isNotEmpty);
    expect(
      resources.registerImage(
        owner: _owner,
        profile: profile,
        image: MediaImageResource(
          urlTemplate: otherBase.resolve('/cross.png').toString(),
          cacheKey: 'bad',
        ),
      ),
      isNull,
    );
  });

  test(
    'does not serve upstream active or mislabeled bodies; accepts safe artwork',
    () async {
      serve = (req) async {
        final path = req.uri.path;
        final (type, body) = switch (path) {
          '/false-video.mp4' => (
            'video/mp4',
            utf8.encode('<!-- private --><script>boom()</script>'),
          ),
          '/err.mp4' => (
            'text/html',
            utf8.encode('<html>private error</html>'),
          ),
          '/icon.svg' => ('image/svg+xml', utf8.encode('<svg/>')),
          '/wrong.png' => ('image/png', utf8.encode('arbitrary bytes')),
          _ => (
            'application/octet-stream',
            [137, 80, 78, 71, 13, 10, 26, 10, ..._data],
          ),
        };
        await _reply(req, type, body);
      };
      for (final path in ['/false-video.mp4', '/err.mp4']) {
        final res = await request(playback(path).url);
        expect(res.status, 502);
        expect(res.bytes, isEmpty);
        expect(res.headers.value('x-content-type-options'), 'nosniff');
      }
      String artwork(String path) => resources.registerImage(
        owner: _owner,
        profile: profile,
        image: MediaImageResource(
          urlTemplate: base.resolve(path).toString(),
          cacheKey: path,
        ),
      )!;
      final a = artwork('/image.png');
      expect(artwork('/image.png'), a);
      final png = await request(a);
      expect(png.status, 200);
      expect(png.headers.contentType?.mimeType, 'image/png');
      expect((await request(artwork('/icon.svg'))).status, 502);
      expect((await request(artwork('/wrong.png'))).status, 502);
      resources.revokeProfile(profile.id);
      expect((await request(a)).status, 404);
    },
  );

  test('rewrites nested manifests, variant URI attributes, keys, map and segment queries', () async {
    final seen = <String>[];
    serve = (req) async {
      final path = req.uri.path;
      seen.add(req.uri.toString());
      if (path == '/hls/master.m3u8') {
        await req.response.redirect(
          Uri.parse('/nested/master.m3u8?secret=redirect'),
          status: 302,
        );
      } else if (path == '/nested/master.m3u8') {
        await _replyText(req, 'application/vnd.apple.mpegurl', '''#EXTM3U
# https://remove.invalid/api_key=comment
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="audio",NAME="Track",URI="sound?auth=aud"
#EXT-X-I-FRAME-STREAM-INF:BANDWIDTH=100,URI="/iframe.m3u8?key=ifr"
#EXT-X-STREAM-INF:BANDWIDTH=123456,CODECS="avc1.64001e,mp4a.40.2",AUDIO="audio"
child?auth=transcode
''');
      } else if (path == '/nested/child') {
        await _replyText(req, 'application/x-mpegurl', '''#EXTM3U
#EXT-X-KEY:METHOD=AES-128,URI="../secret.key?auth=only-upstream"
#EXT-X-MAP:URI="init.mp4?secret=setup"
#EXTINF:4.0,https://remove.invalid/api_key=title
/segment.ts?auth=a&auth=b%2Bc
#EXT-X-ENDLIST
''');
      } else if (path == '/secret.key') {
        await _reply(req, 'application/octet-stream', List.filled(16, 42));
      } else {
        await _reply(
          req,
          path.endsWith('.ts') ? 'video/mp2t' : 'video/mp4',
          _data,
        );
      }
    };
    final ref = playback('/hls/master.m3u8?private=root', hls: true);
    expect(ref.format, 'hls');
    expect(ref.url, endsWith('.m3u8'));
    final master = await request(ref.url);
    final text = utf8.decode(master.bytes);
    expect(master.status, 200);
    expect(
      master.headers.contentType?.mimeType,
      'application/vnd.apple.mpegurl',
    );
    expect(text, isNot(contains('secret')));
    expect(text, isNot(contains('auth=')));
    expect(text, isNot(contains('http')));
    expect(
      RegExp(r'URI="/media/[^"\n]+\.m3u8"').allMatches(text),
      hasLength(2),
    );
    final childUrl = text
        .split('\n')
        .singleWhere((l) => l.startsWith('/media/'));
    expect(childUrl, endsWith('.m3u8'));
    final childRes = await request(childUrl);
    final child = utf8.decode(childRes.bytes);
    expect(childRes.status, 200);
    expect(child, isNot(contains('auth=')));
    expect(child, isNot(contains('http')));
    for (final uri in RegExp(r'URI="(/media/[^"\n]+)"').allMatches(child)) {
      expect((await request(uri[1]!)).status, 200);
    }
    final segment = child
        .split('\n')
        .singleWhere((l) => l.startsWith('/media/'));
    expect((await request(segment)).bytes, _data);
    expect(
      seen,
      containsAll([
        '/hls/master.m3u8?private=root',
        '/nested/master.m3u8?secret=redirect',
        '/nested/child?auth=transcode',
        '/secret.key?auth=only-upstream',
        '/nested/init.mp4?secret=setup',
        '/segment.ts?auth=a&auth=b%2Bc',
      ]),
    );
    final head = await request(ref.url, method: 'HEAD');
    expect(
      head.headers.value('content-length'),
      master.bytes.length.toString(),
    );
    expect(head.bytes, isEmpty);
    final cached = await request(
      ref.url,
      headers: {'if-none-match': master.headers.value('etag')!},
    );
    expect(cached.status, 304);
    await ref.close();
    expect((await request(segment)).status, 404);
  });

  test('rejects unknown URI constructs, cross-origin, variable substitution, and oversized HLS', () async {
    final manifests = <String, String>{
      'unknown-tag': '#EXT-X-CUSTOM:URL="/other"',
      'unknown-attr': '#EXT-X-MAP:URI="/allowed.mp4",URL="/other"',
      'steering': '#EXT-X-CONTENT-STEERING:SERVER-URI="/other"',
      'variable': r'#EXT-X-MAP:URI="{$NAME}"',
      'bad-origin': '#EXT-X-STREAM-INF:BANDWIDTH=10\n$otherBase/other.m3u8',
      'bad-scheme': '#EXT-X-MAP:URI="data:video/mp4,private"',
      'too-large': List.filled(1024, 'a').join(),
    };
    serve = (req) async {
      final name = req.uri.pathSegments.last.split('.').first;
      await _replyText(
        req,
        'application/x-mpegurl',
        '#EXTM3U\n${manifests[name]}\n',
      );
    };
    for (final name in manifests.keys) {
      final res = await request(playback('/$name.m3u8').url);
      expect(res.status, 502, reason: name);
      expect(res.bytes, isEmpty);
    }
    expect(otherRequests, 0);
  });

  test('converts SRT, preserves VTT and ASS, caps subtitles, and emits translated validators', () async {
    const assBody =
        '[Script Info]\nScriptType: v4.00+\n[Events]\n'
        'Dialogue: 0,0:00:01.00,0:00:03.00,Default,,0,0,0,,{\\c&H0000FF&}特效字幕\n';
    final upstream = <String, String>{
      'en.srt': '1\r\n00:01:02,003 --> 00:01:04,005\r\nSome dialogue.\r\n',
      'es.vtt': 'WEBVTT\n\n00:01:02.003 --> 00:01:04.005\nOtra voz.\n',
      'zh.ass': assBody,
      'bad.srt': '<html>private</html>',
      'bad.ass': '<html>private</html>',
      'huge.srt': List.filled(130, 'x').join(),
    };
    serve = (req) =>
        _replyText(req, 'text/plain', upstream[req.uri.pathSegments.last]!);
    final ref = playback(
      '/movie.mp4',
      subtitles: [
        for (final track in [...upstream.keys, 'unsupported.sup'])
          SubtitleSource(
            url: base.resolve('/subs/$track').toString(),
            language: track.split('.').first,
            index: 4,
            embedded: track.endsWith('.vtt'),
          ),
      ],
    );
    expect(ref.subtitles, hasLength(6));
    expect(ref.subtitles[0].index, 4);
    expect(ref.subtitles.map((track) => track.embedded), [
      false,
      true,
      false,
      false,
      false,
      false,
    ]);
    expect(ref.subtitles[0].url, startsWith('/media/'));
    expect(ref.subtitles[0].url, endsWith('.vtt'));
    expect(ref.subtitles[2].url, endsWith('.ass'));
    expect(ref.subtitles[2].codec, 'ass');
    final en = await request(ref.subtitles[0].url);
    expect(en.status, 200);
    expect(en.headers.contentType?.mimeType, 'text/vtt');
    expect(
      utf8.decode(en.bytes),
      'WEBVTT\n\n00:01:02.003 --> 00:01:04.005\nSome dialogue.\n\n',
    );
    expect(
      utf8.decode((await request(ref.subtitles[1].url)).bytes),
      upstream['es.vtt'],
    );
    final zhAss = await request(ref.subtitles[2].url);
    expect(zhAss.status, 200);
    expect(zhAss.headers.contentType?.mimeType, 'text/x-ssa');
    expect(utf8.decode(zhAss.bytes), assBody);
    expect((await request(ref.subtitles[3].url)).status, 502);
    expect((await request(ref.subtitles[4].url)).status, 502);
    expect((await request(ref.subtitles[5].url)).status, 502);
    expect(
      (await request(
        ref.subtitles[0].url,
        headers: {'if-none-match': en.headers.value('etag')!},
      )).status,
      304,
    );
    expect(
      (await request(
        ref.subtitles[2].url,
        headers: {'if-none-match': zhAss.headers.value('etag')!},
      )).status,
      304,
    );
  });

  test(
    'fnOS signs every hop and fallback and pins the first GET representation',
    () async {
      final logs = _captureMediaLogs();
      final requests = <(String, String?, String?)>[];
      serve = (req) async {
        final path = req.uri.path;
        requests.add((
          path,
          req.headers.value('authx'),
          req.headers.value('range'),
        ));
        expect(req.headers.value('authorization'), 'fn-token');
        expect(req.headers.value('user-agent'), fnMoviePlaybackUserAgent);
        final signature = req.headers.value('authx')!;
        final values = Uri.splitQueryString(signature);
        final signed = fnMovieSignature(
          base.resolve(req.uri.toString()),
          req.method,
          nonce: int.parse(values['nonce']!),
          timestamp: int.parse(values['timestamp']!),
        );
        expect(signature, signed);
        if (path == '/direct') {
          await req.response.redirect(
            Uri.parse('/direct-hop?auth=only-origin'),
            status: 307,
          );
        } else if (path == '/original' && req.headers.value('range') != null) {
          req.response.statusCode = 206;
          req.response.headers.set('content-range', 'bytes 4-7/16');
          await _reply(req, 'video/mp4', _data.sublist(4, 8));
        } else {
          await _reply(req, 'video/mp4', _data);
        }
      };
      final fn = profile.copyWith(type: MediaServerType.fnmovie);
      final starter = resources.fnMovieStarter(owner: _owner, profile: fn);
      final ref = await starter(
        base: base,
        upstream: base.resolve('/direct'),
        fallback: base.resolve('/original'),
        token: 'fn-token',
      );
      expect((await request(ref.url, method: 'HEAD')).status, 200);
      expect(
        (await request(ref.url, headers: {'range': 'bytes=4-7'})).status,
        206,
      );
      expect((await request(ref.url)).status, 200);
      expect(requests.map((x) => x.$1), [
        '/direct',
        '/direct-hop',
        '/direct',
        '/direct-hop',
        '/original',
        '/original',
      ]);
      expect(requests.map((x) => x.$2).toSet().length, greaterThan(2));
      await ref.close();
      expect((await request(ref.url)).status, 404);
      await handled;
      expect(logs, isEmpty);
    },
  );

  test(
    'UGREEN checks the leaf pin before sending original stream credentials',
    () async {
      final context = SecurityContext()
        ..useCertificateChainBytes(utf8.encode(securityFixtureCertificate))
        ..usePrivateKeyBytes(utf8.encode(securityFixturePrivateKey));
      final tls = await HttpServer.bindSecure(
        InternetAddress.loopbackIPv4,
        0,
        context,
      );
      addTearDown(() => tls.close(force: true));
      final tlsBase = Uri.parse('https://media.fixture.test:${tls.port}');
      final fingerprint = sha256
          .convert(
            base64.decode(
              securityFixtureCertificate
                  .split('\n')
                  .where((line) => line.isNotEmpty && !line.startsWith('-'))
                  .join(),
            ),
          )
          .toString();
      resources.close();
      resources = ResourceService(
        policy: OutboundPolicy(
          allowedOrigins: [tlsBase],
          allowLoopbackForTesting: true,
          lookupForTesting: (_) async => [InternetAddress.loopbackIPv4],
        ),
      );
      final received = <String>[];
      tls.listen((request) async {
        received.add(request.uri.toString());
        await _reply(request, 'video/mp4', _data);
      });
      for (final good in [true, false]) {
        final pin = good ? fingerprint : List.filled(64, '0').join();
        final ug = profile.copyWith(
          type: MediaServerType.ugreen,
          baseUrl: tlsBase.toString(),
          certificateFingerprint: pin,
          accessToken: 'ugreen-private',
        );
        final ref = await resources.ugreenStarter(owner: _owner, profile: ug)(
          baseUrl: ug.baseUrl,
          fingerprint: pin,
          upstream: tlsBase.resolve(
            '/emby/Videos/1/stream.mp4?api_key=ugreen-private',
          ),
        );
        final result = await request(ref.url);
        expect(result.status, good ? 200 : 502);
        expect(result.bytes, good ? _data : isEmpty);
        expect(ref.url, isNot(contains('ugreen-private')));
      }
      expect(received, ['/emby/Videos/1/stream.mp4?api_key=ugreen-private']);
    },
  );

  for (final partial in [false, true]) {
    final status = partial ? 206 : 200;
    test('reports an upstream interruption after starting $status', () async {
      final logs = _captureMediaLogs();
      final rawOrigin = await ServerSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      addTearDown(rawOrigin.close);
      final rawBase = Uri.parse('http://127.0.0.1:${rawOrigin.port}');
      final stop = Completer<void>();
      rawOrigin.listen((socket) async {
        try {
          // Hold the origin after its sniff prefix to prove the stream has
          // actually reached the browser before the upstream disconnect.
          await socket.first;
          socket.write(
            'HTTP/1.1 $status ${partial ? 'Partial Content' : 'OK'}\r\n'
            'Content-Type: video/mp4\r\nContent-Length: 32\r\n'
            '${partial ? 'Content-Range: bytes 8-39/64\r\n' : ''}\r\n',
          );
          socket.add(_data);
          await socket.flush();
          await stop.future;
        } finally {
          socket.destroy();
        }
      });
      resources.close();
      resources = ResourceService(
        policy: OutboundPolicy(
          allowedOrigins: [rawBase],
          allowLoopbackForTesting: true,
        ),
      );
      final ref = playback(
        '/private-upstream.mp4',
        server: profile.copyWith(baseUrl: rawBase.toString()),
      );
      final browser = await client.getUrl(local.resolve(ref.url));
      browser.cookies.add(Cookie('test-session', _owner));
      if (partial) browser.headers.set('range', 'bytes=8-39');
      try {
        final response = await browser.close().timeout(
          const Duration(seconds: 3),
        );
        expect(response.statusCode, status);
        expect(response.contentLength, 32);
        expect(
          response.headers.value('content-range'),
          partial ? 'bytes 8-39/64' : null,
        );
        final received = <int>[];
        await expectLater(
          response
              .map((chunk) {
                received.addAll(chunk);
                if (received.length >= _data.length && !stop.isCompleted) {
                  stop.complete();
                }
                return chunk;
              })
              .drain<void>()
              .timeout(const Duration(seconds: 3)),
          throwsA(isA<HttpException>()),
        );
        expect(received, _data);
      } finally {
        if (!stop.isCompleted) stop.complete();
      }
      await handled;
      expect(logs, hasLength(1));
      expect(logs.single.level, Level.WARNING);
      expect(
        logs.single.message,
        matches(
          r'^kind=file phase=stream elapsed_ms=\d+ outcome=upstream_failure$',
        ),
      );
    });
  }

  for (final revoke in [false, true]) {
    test('aborts a stalled origin on ${revoke ? 'revocation' : 'browser disconnect'}', () async {
      final logs = _captureMediaLogs();
      // The raw origin observes peer EOF independently of response writes. The
      // gateway must close it promptly even when it cannot relay another chunk.
      final stalled = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final stalledBase = Uri.parse('http://127.0.0.1:${stalled.port}');
      final cancelled = Completer<void>();
      addTearDown(stalled.close);
      stalled.listen((socket) {
        var written = false;
        socket.listen(
          (_) {
            if (written) return;
            written = true;
            socket.write(
              'HTTP/1.1 200 OK\r\nContent-Type: video/mp4\r\nContent-Length: 1000000\r\n\r\n',
            );
            socket.add(_data);
          },
          onDone: () {
            cancelled.complete();
            socket.destroy();
          },
        );
      });
      resources.close();
      resources = ResourceService(
        policy: OutboundPolicy(
          allowedOrigins: [stalledBase],
          allowLoopbackForTesting: true,
        ),
      );
      final socket = await Socket.connect(
        InternetAddress.loopbackIPv4,
        gateway.port,
      );
      final ref = playback(
        '/stream.mp4',
        server: profile.copyWith(baseUrl: stalledBase.toString()),
      );
      final url = ref.url;
      socket.write(
        'GET $url HTTP/1.1\r\nHost: 127.0.0.1\r\nCookie: test-session=$_owner\r\n\r\n',
      );
      try {
        final received = await socket.first.timeout(const Duration(seconds: 3));
        expect(latin1.decode(received), contains('200 OK'));
        expect(cancelled.isCompleted, isFalse);
        if (revoke) {
          await ref.close();
        } else {
          socket.destroy();
        }
        await cancelled.future.timeout(const Duration(seconds: 3));
        await handled;
        expect(logs, hasLength(1));
        expect(logs.single.level, Level.FINE);
        // The header packet may arrive before the first write has flushed.
        final phase = revoke ? '(stream|write)' : 'write';
        final outcome = revoke ? 'revoked' : 'browser_disconnect';
        expect(
          logs.single.message,
          matches(
            RegExp(
              '^kind=file phase=$phase elapsed_ms=\\d+ outcome=$outcome\$',
            ),
          ),
        );
      } finally {
        socket.destroy();
      }
    });
  }
}

List<LogRecord> _captureMediaLogs() {
  final logger = Logger.root;
  final previous = logger.level;
  logger.level = Level.FINE;
  final records = <LogRecord>[];
  final subscription = logger.onRecord
      .where((row) => row.loggerName == 'sakuga.backend.Media')
      .listen(records.add);
  addTearDown(() async {
    await subscription.cancel();
    logger.level = previous;
  });
  return records;
}

Future<void> _replyText(HttpRequest req, String type, String text) =>
    _reply(req, type, utf8.encode(text));

Future<void> _reply(HttpRequest req, String mime, List<int> body) async {
  req.response.headers.contentType = ContentType.parse(mime);
  req.response.contentLength = body.length;
  if (req.method != 'HEAD') req.response.add(body);
  await req.response.close();
}
