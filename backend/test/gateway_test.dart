import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:sakuga_backend/src/gateway.dart';
import 'package:sakuga_backend/src/security.dart';
import 'package:test/test.dart';

import 'security_tls_fixture.dart';

const origin = 'http://site.example';
const secret = 'PRIVATE-API-KEY';
const movie = {
  'Id': 'movie',
  'Name': 'Movie',
  'Type': 'Movie',
  'RunTimeTicks': 600000000,
  'ImageTags': {'Primary': 'poster'},
};

void main() {
  late Fixture app;
  setUp(() async => app = await Fixture.open());
  tearDown(() async => app.close());

  test('shared session login and unsafe Origin validation', () async {
    expect((await app.api('GET', 'health')).json, {'ok': true});
    expect((await app.api('GET', 'servers')).json, {'error': 'siteAuth'});
    expect((await app.api('GET', 'auth/session')).json, {
      'authenticated': false,
    });
    expect(
      (await app.api('POST', 'auth/login', {
        'password': 'site',
      }, 'http://evil.example')).status,
      403,
    );
    expect(
      (await app.api('POST', 'auth/login', {'password': 'wrong'})).status,
      401,
    );
    await app.login();
    expect((await app.api('GET', 'auth/session')).json, {
      'authenticated': true,
    });
    expect((await app.api('POST', 'auth/logout', {})).status, 204);
    expect((await app.api('GET', 'auth/session')).json, {
      'authenticated': false,
    });
  });

  test(
    'verify user binding and fence stale or identity-changing writes',
    () async {
      await app.login();
      final input = app.input()..remove('userId');
      final probe = await app.api('POST', 'servers/test', input);
      expect((probe.json as Map)['users'], hasLength(2));
      expect((await app.api('POST', 'servers', input)).status, 400);
      expect(
        (await app.api('POST', 'servers', {
          ...input,
          'userId': 'missing',
        })).json,
        {'error': 'auth'},
      );
      final id = await app.addServer();
      final libraries = await app.api(
        'GET',
        'servers/$id/libraries?userId=other',
      );
      expect(libraries.status, 200);
      expect(app.boundUser, 'viewer');
      expect((await app.api('GET', 'servers/$id/items/bad%2fid')).status, 400);
      final renamed = await app.api('PATCH', 'servers/$id', {
        'revision': 1,
        'name': 'Renamed',
      });
      expect((renamed.json as Map)['revision'], 2);
      expect(
        (await app.api('PATCH', 'servers/$id', {
          'revision': 1,
          'name': 'Stale',
        })).status,
        409,
      );
      expect(
        (await app.api('PATCH', 'servers/$id', {
          'revision': 2,
          'userId': 'other',
        })).status,
        400,
      );
      expect(
        (await app.api('POST', 'servers/test', {
          ...input,
          'baseUrl': 'https://denied.example',
        })).json,
        {'error': 'forbidden'},
      );
      expect((await app.api('DELETE', 'servers/$id?revision=1')).status, 409);
      expect((await app.api('DELETE', 'servers/$id?revision=2')).status, 204);
      expect((await app.api('GET', 'servers')).json, isEmpty);
    },
  );

  test(
    'simultaneous mutations cannot commit the same revision twice',
    () async {
      await app.login();
      final id = await app.addServer();
      final results = await Future.wait([
        app.api('PATCH', 'servers/$id', {'name': 'First', 'revision': 1}),
        app.api('PATCH', 'servers/$id', {'name': 'Second', 'revision': 1}),
      ]);
      expect(results.map((r) => r.status), unorderedEquals([200, 409]));
      final saved =
          ((await app.api('GET', 'servers')).json as List).single as Map;
      expect(saved['revision'], 2);
      expect(
        saved['name'],
        (results.singleWhere((r) => r.status == 200).json as Map)['name'],
      );
    },
  );

  test('browser-profile playback, isolated resources, ordered progress and durable resume', () async {
    await app.login();
    final id = await app.addServer();
    final item = (await app.api('GET', 'servers/$id/items/movie')).json as Map;
    expect((item['poster'] as Map)['url'], startsWith('/media/'));
    final reply = await app.api('POST', 'servers/$id/items/movie/playback', {
      'forceTranscode': true,
    });
    expect(reply.status, 200, reason: reply.raw);
    final play = reply.json as Map;
    expect(play['format'], 'hls');
    expect(play['playMethod'], 'transcode');
    expect(app.pInfo?['EnableDirectPlay'], false);
    expect((app.pInfo?['DeviceProfile'] as Map)['Name'], 'Sakuga-Web');
    final pid = play['sessionId'] as String;
    final url = play['url'] as String;
    final manifest = await app.call('GET', url);
    expect(manifest.status, 200, reason: manifest.raw);
    expect(manifest.raw, contains('/media/'));
    expect(manifest.raw, isNot(contains(secret)));
    final original = app.cookie;
    app.cookie = null;
    expect((await app.call('GET', url)).status, 401);
    await app.login();
    expect((await app.call('GET', url)).status, 404);
    app.cookie = original;
    expect((await app.event(pid, 1, 'progress', 9000)).status, 409);
    expect((await app.event(pid, 1, 'started', 9000)).status, 204);
    expect((await app.event(pid, 3, 'paused', 11000)).status, 204);
    final count = app.updated.length;
    expect((await app.event(pid, 2, 'progress', 30000)).status, 204);
    expect(app.updated, hasLength(count));
    expect((await app.event(pid, 4, 'stopped', 8000)).status, 204);
    expect((await app.event(pid, 4, 'stopped', 8000)).status, 204);
    expect(app.updated.last, 80000000);
    expect(app.cleanupCount, 1);
    expect((await app.call('GET', url)).status, 404);
    var resume = (await app.api('GET', 'servers/$id/resume')).json as List;
    expect((resume.single as Map)['playbackPositionMs'], 8000);
    await app.restart();
    await app.login();
    resume = (await app.api('GET', 'servers/$id/resume')).json as List;
    expect((resume.single as Map)['playbackPositionMs'], 8000);
  });

  test('UGREEN pin observation does not enroll; pinned account keeps local progress', () async {
    final context = SecurityContext()
      ..useCertificateChainBytes(utf8.encode(securityFixtureCertificate))
      ..usePrivateKeyBytes(utf8.encode(securityFixturePrivateKey));
    final nas = await HttpServer.bindSecure(
      InternetAddress.loopbackIPv4,
      0,
      context,
    );
    addTearDown(() => nas.close(force: true));
    final expected = sha256
        .convert(
          base64.decode(
            securityFixtureCertificate
                .split('\n')
                .where((line) => line.isNotEmpty && !line.startsWith('---'))
                .join(),
          ),
        )
        .toString();
    final calls = <String>[];
    nas.listen((request) async {
      final path = request.uri.path;
      calls.add(path);
      final raw = await utf8.decoder.bind(request).join();
      final response = request.response;
      final Object? value = switch (path) {
        '/emby/Users/AuthenticateByName'
            when (jsonDecode(raw) as Map)['Pw'] == '' =>
          {
            'User': {'Id': 'verified', 'Name': 'Verified Name'},
            'AccessToken': secret,
            'ServerId': 'ugos',
          },
        '/emby/Users/verified/Views' => {'Items': []},
        '/emby/Users/verified/Items/movie' => movie,
        '/emby/Users/verified/Items/Resume' => {'Items': []},
        '/emby/Items/movie/PlaybackInfo' => {
          'MediaSources': [
            {'DirectStreamUrl': '/video.mp4'},
          ],
        },
        _ => null,
      };
      response.statusCode = value == null ? 404 : 200;
      if (value != null) {
        response.headers.contentType = ContentType.json;
        response.write(jsonEncode(value));
      }
      await response.close();
    });
    final base = 'https://media.fixture.test:${nas.port}';
    app.extraOrigin = Uri.parse(base);
    await app.restart();
    await app.login();
    final offered = await app.api('POST', 'servers/fingerprint', {
      'baseUrl': base,
    });
    expect(offered.json, {'fingerprint': expected}, reason: offered.raw);
    expect((await app.api('GET', 'servers')).json, isEmpty);
    expect(calls, isEmpty);
    final config = {
      'baseUrl': base,
      'type': 'ugreen',
      'name': 'NAS',
      'username': 'requested',
      'authMode': 'account',
      'password': '',
      'userId': 'untrusted',
    };
    final wrongPin = await app.api('POST', 'servers', {
      ...config,
      'certificateFingerprint': '0' * 64,
    });
    expect(wrongPin.json, {'error': 'certificate'});
    final creation = await app.api('POST', 'servers', {
      ...config,
      'certificateFingerprint': expected,
    });
    expect(creation.status, 201, reason: creation.raw);
    expect(creation.raw, isNot(contains(secret)));
    final saved = creation.json as Map;
    expect(saved['userId'], 'verified');
    expect(saved['username'], 'Verified Name');
    final id = saved['id'];
    final playback = await app.api(
      'POST',
      'servers/$id/items/movie/playback',
      {},
    );
    expect(playback.status, 200, reason: playback.raw);
    final sid = (playback.json as Map)['sessionId'] as String;
    expect((await app.event(sid, 1, 'started', 1500)).status, 204);
    expect((await app.event(sid, 2, 'stopped', 4000)).status, 204);
    expect(
      calls.where((p) => p.contains('Sessions') || p.contains('UserData')),
      isEmpty,
    );
    final rename = await app.api('PATCH', 'servers/$id', {
      'name': 'Renamed',
      'revision': 1,
    });
    expect(rename.status, 200, reason: rename.raw);
    await app.restart();
    await app.login();
    final resume = await app.api('GET', 'servers/$id/resume');
    expect(((resume.json as List).single as Map)['playbackPositionMs'], 4000);
  });

  test('idle playback expiry terminates upstream transcode', () async {
    await app.login();
    final id = await app.addServer();
    final play =
        (await app.api('POST', 'servers/$id/items/movie/playback', {
              'forceTranscode': true,
            })).json
            as Map;
    final pid = play['sessionId'] as String;
    expect((await app.event(pid, 1, 'started', 1500)).status, 204);
    app.now = app.now.add(const Duration(hours: 1));
    await app.cleaned.future.timeout(const Duration(seconds: 3));
    expect((await app.call('GET', play['url'] as String)).status, 404);
    expect((await app.event(pid, 2, 'progress', 2000)).status, 404);
  });
}

typedef Reply = ({int status, String raw, Object? json, List<Cookie> cookies});

class Fixture {
  Fixture(this.dir, this.upstream);
  final Directory dir;
  final HttpServer upstream;
  final client = HttpClient();
  final cleaned = Completer<void>();
  int cleanupCount = 0;
  final updated = <int>[];
  Uri? extraOrigin;
  String? boundUser;
  Map? pInfo;
  String? cookie;
  DateTime now = DateTime.utc(2026);
  late EncryptedStore store;
  late Gateway gateway;
  late HttpServer server;

  String get upstreamUrl => 'http://127.0.0.1:${upstream.port}';
  String file(String name) => '${dir.path}/$name';

  static Future<Fixture> open() async {
    final app = Fixture(
      await Directory.systemTemp.createTemp('sakuga-gateway-test-'),
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    );
    await File(app.file('key'))
        .writeAsString(base64.encode(List.filled(32, 42)));
    await File(app.file('password')).writeAsString('site');
    app.upstream.listen(app.handleUpstream);
    await app.start();
    return app;
  }

  Future<void> start() async {
    store = await EncryptedStore.open(
      databasePath: file('db'),
      keyFile: file('key'),
    );
    final auth = await SiteAuth.fromPasswordFile(
      passwordFile: file('password'),
      publicOrigin: Uri.parse(origin),
    );
    final policy = OutboundPolicy(
      allowedOrigins: [Uri.parse(upstreamUrl), ?extraOrigin],
      allowLoopbackForTesting: true,
      lookupForTesting: (host) async => host == 'media.fixture.test'
          ? [InternetAddress.loopbackIPv4]
          : InternetAddress.lookup(host),
    );
    gateway = await Gateway.open(
      auth: auth,
      store: store,
      policy: policy,
      playbackTtl: const Duration(minutes: 10),
      sweepInterval: const Duration(milliseconds: 50),
      clock: () => now,
    );
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen(gateway.handle);
  }

  Future<void> stop() async {
    await server.close(force: true);
    await gateway.close();
    await store.close();
  }

  Future<void> restart() async {
    await stop();
    cookie = null;
    await start();
  }

  Future<void> close() async {
    client.close(force: true);
    await stop();
    await upstream.close(force: true);
    await dir.delete(recursive: true);
  }

  Map<String, Object> input() => {
    'name': 'Server',
    'type': 'jellyfin',
    'baseUrl': upstreamUrl,
    'authMode': 'apiKey',
    'apiKey': secret,
    'userId': 'viewer',
  };

  Future<String> addServer() async {
    final reply = await api('POST', 'servers', input());
    expect(reply.status, 201, reason: reply.raw);
    expect(reply.raw, isNot(contains(secret)));
    expect((reply.json as Map)['username'], 'Viewer');
    return (reply.json as Map)['id'] as String;
  }

  Future<void> login() async {
    final response = await api('POST', 'auth/login', {'password': 'site'});
    expect(response.status, 200, reason: response.raw);
    final session = response.cookies.singleWhere(
      (c) => c.name == SiteAuth.cookieName,
    );
    expect(session.httpOnly, true);
    expect(session.sameSite, SameSite.strict);
    cookie = '${session.name}=${session.value}';
  }

  Future<Reply> event(String id, int seq, String event, int position) => api(
    'POST',
    'playback/$id/events',
    {'seq': seq, 'event': event, 'positionMs': position},
  );

  Future<Reply> api(
    String method,
    String path, [
    Map? data,
    String from = origin,
  ]) => call(method, '/api/v1/$path', data, from);

  Future<Reply> call(
    String method,
    String path, [
    Map? data,
    String from = origin,
  ]) async {
    final request = await client.openUrl(
      method,
      Uri.parse('http://127.0.0.1:${server.port}$path'),
    );
    request.headers.set('Origin', from);
    if (cookie != null) request.headers.set('Cookie', cookie!);
    if (data != null) {
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(data));
    }
    final response = await request.close();
    final raw = await utf8.decoder.bind(response).join();
    return (
      status: response.statusCode,
      raw: raw,
      cookies: response.cookies,
      json:
          raw.isNotEmpty &&
              response.headers.contentType?.mimeType == 'application/json'
          ? jsonDecode(raw)
          : null,
    );
  }

  Future<void> handleUpstream(HttpRequest request) async {
    final path = request.uri.path;
    final q = request.uri.queryParameters;
    final response = request.response;
    final raw = await utf8.decoder.bind(request).join();
    final body = raw.isEmpty
        ? <String, dynamic>{}
        : jsonDecode(raw) as Map<String, dynamic>;
    void json(Object value, {int status = 200}) {
      response.statusCode = status;
      response.headers.contentType = ContentType.json;
      response.write(jsonEncode(value));
    }

    final authorized =
        (request.headers.value('Authorization') ?? '').contains(secret) ||
        q['api_key'] == secret;
    if (!authorized) {
      json({'secret': secret}, status: 403);
    } else {
      switch (path) {
        case '/Users':
          json([
            {'Id': 'viewer', 'Name': 'Viewer'},
            {'Id': 'other', 'Name': 'Other'},
          ]);
        case '/UserViews':
          boundUser = q['userId'];
          json({
            'Items': [
              {'Id': 'lib', 'Name': 'Movies', 'CollectionType': 'movies'},
            ],
          });
        case '/Items/movie':
          json(movie);
        case '/Users/viewer/Items/Resume':
          json({'Items': []});
        case '/Items/movie/PlaybackInfo':
          pInfo = body;
          json({
            'PlaySessionId': 'external-session',
            'MediaSources': [
              {
                'Id': 'source',
                'SupportsDirectPlay': true,
                'Container': 'mp4',
                'MediaStreams': [
                  {'Type': 'Video', 'Codec': 'h264'},
                  {'Type': 'Audio', 'Codec': 'aac'},
                ],
                'TranscodingUrl': '/Videos/movie/master.m3u8?api_key=$secret',
                'TranscodingSubProtocol': 'hls',
              },
            ],
          });
        case '/Videos/movie/master.m3u8':
          response.headers.set('Content-Type', 'application/vnd.apple.mpegurl');
          response.write(
            '#EXTM3U\n#EXTINF:4,\nsegment.ts?api_key=$secret\n#EXT-X-ENDLIST\n',
          );
        case '/UserItems/movie/UserData':
          updated.add(body['PlaybackPositionTicks'] as int);
          json({'secret': secret}, status: 503);
        case '/Sessions/Playing':
        case '/Sessions/Playing/Progress':
        case '/Sessions/Playing/Stopped':
          response.statusCode = 204;
        case '/Videos/ActiveEncodings':
          cleanupCount++;
          if (!cleaned.isCompleted) cleaned.complete();
          response.statusCode = 204;
        default:
          json({'path': path}, status: 404);
      }
    }
    await response.close();
  }
}
