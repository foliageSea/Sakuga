import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:logging/logging.dart';
import 'package:sakuga_backend/src/app/gateway.dart';
import 'package:sakuga_backend/src/core/security/security.dart';
import 'package:sakuga_media/data/media_server/server_config.dart';
import 'package:sakuga_media/data/media_server/server_profile.dart';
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

const _deadline = Duration(seconds: 2);
const _privatePath = '/mnt/private/movie.mp4';

Map<String, Object?> _negotiated(
  String sid, {
  String source = 'source',
  int audio = 1,
  String? url,
}) => {
  'PlaySessionId': sid,
  'MediaSources': [
    {
      'Id': source,
      'SupportsDirectPlay': true,
      'Container': 'mp4',
      'Path': _privatePath,
      'DefaultAudioStreamIndex': audio,
      'MediaStreams': [
        {'Type': 'Video', 'Codec': 'h264', 'Index': 0},
        {
          'Type': 'Audio',
          'Codec': 'aac',
          'Index': 1,
          'DisplayTitle': 'English',
          'Language': 'eng',
        },
        {
          'Type': 'Audio',
          'Codec': 'aac',
          'Index': 2,
          'DisplayTitle': 'Japanese',
          'Language': 'jpn',
        },
        {
          'Type': 'Audio',
          'Codec': 'aac',
          'Index': 3,
          'DisplayTitle': _privatePath,
          'Language': secret,
        },
        {
          'Type': 'Subtitle',
          'Codec': 'webvtt',
          'Index': 4,
          'IsExternal': false,
          'SupportsExternalStream': true,
          'DeliveryMethod': 'External',
          'DisplayTitle': 'English captions',
          'Language': 'eng',
          'DeliveryUrl':
              '/Videos/movie/source/Subtitles/4/0/Stream.vtt?api_key=$secret',
        },
        {
          'Type': 'Subtitle',
          'Codec': 'webvtt',
          'Index': 7,
          'IsExternal': true,
          'SupportsExternalStream': true,
          'DeliveryMethod': 'External',
          'Language': 'jpn',
          'DeliveryUrl':
              '/Videos/movie/source/Subtitles/7/0/Stream.vtt?api_key=$secret',
        },
        {
          'Type': 'Subtitle',
          'Codec': 'ass',
          'Index': 8,
          'IsExternal': false,
          'SupportsExternalStream': true,
          'DeliveryMethod': 'External',
          'DisplayTitle': 'Simplified - Chinese - ASS',
          'Language': 'chi',
          'DeliveryUrl': '/Videos/movie/source/Subtitles/8/0/Stream.ass',
        },
      ],
      'TranscodingSubProtocol': 'hls',
      'TranscodingUrl':
          url ??
          '/Videos/movie/master.m3u8?api_key=$secret'
              '&MediaSourceId=$source&AudioStreamIndex=$audio&SubtitleStreamIndex=-1',
    },
  ],
};

void main() {
  late Fixture app;
  setUp(() async => app = await Fixture.open());
  tearDown(() async => app.close());

  test('shared session login and unsafe Origin validation', () async {
    final health = (await app.api('GET', 'health')).json as Map<String, dynamic>;
    expect(health['ok'], isTrue);
    expect(health['service'], 'sakuga-gateway');
    expect(health['protocolVersion'], 1);
    expect(health['id'], matches(RegExp(r'^[a-f0-9]{32}$')));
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

  group('dynamic site origin', () {
    Future<Reply> login(
      String host,
      String from, {
      Map<String, String> headers = const {},
    }) => app.wire(
      'POST',
      '/api/v1/auth/login',
      origins: [from],
      body: utf8.encode('{"password":"site"}'),
      mime: ContentType.json,
      headers: {...headers, HttpHeaders.hostHeader: host},
    );

    test('matches each request Host, including a nondefault port', () async {
      app.dynamicOrigin = true;
      await app.restart();

      for (final (host, scheme) in [
        ('first.example', 'http'),
        ('second.example:8080', 'https'),
      ]) {
        final reply = await login(host, '$scheme://$host');
        expect(reply.status, 200, reason: host);
        expect(reply.json, {'authenticated': true});
        expect(reply.cookies.single.secure, scheme == 'https');
      }

      for (final from in [
        'http://first.example',
        'http://second.example',
        'https://second.example:443',
      ]) {
        final reply = await login('second.example:8080', from);
        expect(reply.status, 403, reason: from);
        expect(reply.json, {'error': 'forbidden'});
        expect(reply.cookies, isEmpty);
      }
    });

    test('rejects replay of a session on a different host or port', () async {
      app.dynamicOrigin = true;
      await app.restart();

      const host = 'site.example:8080';
      final reply = await login(host, 'http://$host');
      expect(reply.status, 200);
      final session = reply.cookies.single;
      app.cookie = '${session.name}=${session.value}';

      for (final target in ['other.example:8080', 'site.example:8081', host]) {
        final check = await app.wire(
          'GET',
          '/api/v1/auth/session',
          origins: [],
          headers: {HttpHeaders.hostHeader: target},
        );
        expect(check.status, 200, reason: target);
        expect(check.json, {'authenticated': target == host}, reason: target);
      }
    });

    test('rejects a comma-folded Host instead of selecting one', () async {
      app.dynamicOrigin = true;
      await app.restart();

      const hosts = 'first.example, second.example';
      for (final from in ['http://first.example', 'http://second.example']) {
        final reply = await login(hosts, from);
        expect(reply.status, 403, reason: from);
        expect(reply.json, {'error': 'forbidden'});
        expect(reply.cookies, isEmpty);
      }
    });

    test('rejects a browser-marked non-same-origin write', () async {
      app.dynamicOrigin = true;
      await app.restart();

      const host = 'site.example';
      for (final site in ['same-site', 'cross-site', 'none']) {
        final reply = await login(
          host,
          'https://$host',
          headers: {'Sec-Fetch-Site': site},
        );
        expect(reply.status, 403, reason: site);
      }
      final reply = await login(
        host,
        'https://$host',
        headers: {'Sec-Fetch-Site': 'same-origin'},
      );
      expect(reply.status, 200);
    });

    test('ignores forwarded host and scheme headers', () async {
      app.dynamicOrigin = true;
      await app.restart();

      const host = 'site.example:8080';
      const headers = {
        'Forwarded': 'host="proxy.example:8443";proto=https',
        'X-Forwarded-Host': 'proxy.example:8443',
        'X-Forwarded-Proto': 'https',
        'X-Forwarded-Port': '8443',
      };
      final reply = await login(host, 'http://$host', headers: headers);
      expect(reply.status, 200);
      expect(reply.cookies.single.secure, isFalse);

      final forwarded = await login(
        host,
        'https://proxy.example:8443',
        headers: headers,
      );
      expect(forwarded.status, 403);
      expect(forwarded.cookies, isEmpty);
    });

    test(
      'browser HTTPS Origin sets Secure on login and logout cookies',
      () async {
        app.dynamicOrigin = true;
        await app.restart();

        // The socket still uses HTTP, as with a TLS-terminating reverse proxy.
        const host = 'site.example';
        final reply = await login(host, 'https://$host');
        expect(reply.status, 200);
        final session = reply.cookies.single;
        expect(session.name, SiteAuth.cookieName);
        expect(session.secure, isTrue);
        expect(session.domain, isNull);
        app.cookie = '${session.name}=${session.value}';

        final wrongScheme = await app.wire(
          'POST',
          '/api/v1/auth/logout',
          origins: ['http://$host'],
          headers: {HttpHeaders.hostHeader: host},
          body: [],
        );
        expect(wrongScheme.status, 403);
        expect(wrongScheme.cookies, isEmpty);

        final logout = await app.wire(
          'POST',
          '/api/v1/auth/logout',
          origins: ['https://$host'],
          headers: {HttpHeaders.hostHeader: host},
          body: [],
        );
        expect(logout.status, 204);
        expect(logout.cookies.single.secure, isTrue);
        expect(logout.cookies.single.maxAge, 0);
      },
    );
  });

  test('REST enforces byte and MIME limits on actual HTTP bodies', () async {
    const login = '/api/v1/auth/login';
    const body = '{"password":"site"}';
    final atLimit = utf8.encode(body.padRight(16 * 1024));
    final overLimit = [...atLimit, 32];
    for (final chunked in [false, true]) {
      final tooLarge = await app.wire(
        'POST',
        login,
        body: overLimit,
        mime: ContentType.json,
        chunked: chunked,
      );
      expect(tooLarge.status, 413, reason: 'chunked=$chunked');
      expect(tooLarge.json, {'error': 'invalidData'});
      expect(tooLarge.persistentConnection, isFalse);
    }
    final unsupported = await app.wire(
      'POST',
      login,
      body: utf8.encode(body),
      mime: ContentType.text,
    );
    expect(unsupported.status, 415);
    expect(unsupported.json, {'error': 'invalidData'});
    expect(unsupported.persistentConnection, isFalse);
    for (final invalid in [
      utf8.encode('{"password":"PRIVATE-PARSE'),
      [255],
      utf8.encode('[]'),
    ]) {
      final malformed = await app.wire(
        'POST',
        login,
        body: invalid,
        mime: ContentType.json,
      );
      expect(malformed.status, 400);
      expect(malformed.raw, '{"error":"invalidData"}');
      expect(malformed.persistentConnection, isFalse);
    }
    final accepted = await app.wire(
      'POST',
      login,
      body: atLimit,
      mime: ContentType.json,
    );
    expect(accepted.status, 200);
    expect(accepted.json, {'authenticated': true});
  });

  test('REST preserves auth, Origin, query, and fallback precedence', () async {
    expect((await app.api('GET', 'health?ignored=%ff')).status, 200);
    expect((await app.call('GET', '/%61pi/%76%31/health')).status, 200);
    expect((await app.api('GET', 'auth/session?ignored=%ff')).json, {
      'authenticated': false,
    });
    expect((await app.api('GET', '%ff')).json, {'error': 'invalidData'});
    expect((await app.api('GET', 'servers?ignored=%ff')).status, 401);
    expect((await app.api('OPTIONS', 'private-unknown')).status, 401);
    expect((await app.call('GET', '/api/v1')).status, 404);
    expect((await app.call('GET', '/private-native?ignored=%ff')).json, {
      'error': 'notFound',
    });

    final login = await app.api('POST', 'auth/login?ignored=%ff', {
      'password': 'site',
    });
    expect(login.status, 200);
    app.cookie = '${login.cookies.single.name}=${login.cookies.single.value}';
    final badOrigin = await app.wire(
      'POST',
      '/api/v1/servers?ignored=%ff',
      origins: ['http://[bad'],
      body: [255],
      mime: ContentType.text,
    );
    expect(badOrigin.status, 403);
    expect(badOrigin.json, {'error': 'forbidden'});
    final badQuery = await app.wire(
      'POST',
      '/api/v1/servers?ignored=%ff',
      body: [255],
      mime: ContentType.text,
    );
    expect(badQuery.status, 400);
    expect(badQuery.json, {'error': 'invalidData'});
    expect((await app.api('DELETE', 'servers/id?revision=1&revision=2')).json, {
      'error': 'invalidData',
    });
    expect((await app.api('DELETE', 'servers/id')).json, {'error': 'conflict'});
    expect(
      (await app.api(
        'POST',
        'private-unknown',
        {},
        'http://other.example',
      )).status,
      403,
    );
    expect((await app.api('GET', 'private-unknown?ignored=%ff')).status, 400);
    expect((await app.api('OPTIONS', 'private-unknown')).status, 404);
    final unsupported = await app.api('HEAD', 'health');
    expect(unsupported.status, 404);
    expect(unsupported.raw, isEmpty);
    expect(unsupported.headers.value(HttpHeaders.allowHeader), isNull);
  });

  test('REST keeps native cookies and security headers', () async {
    final login = await app.api('POST', 'auth/login', {'password': 'site'});
    expect(login.status, 200);
    final session = login.cookies.single;
    expect(session.name, SiteAuth.cookieName);
    expect(session.path, '/');
    expect(session.sameSite, SameSite.strict);
    expect(session.httpOnly, isTrue);
    expect(session.secure, isFalse);
    expect(session.maxAge, const Duration(hours: 12).inSeconds);
    expect(login.headers.contentType?.mimeType, 'application/json');
    expect(login.headers.contentType?.charset, 'utf-8');
    app.cookie = '${session.name}=${session.value}';
    expect((await app.api('GET', 'auth/session')).json, {
      'authenticated': true,
    });
    expect(
      (await app.wire(
        'GET',
        '/api/v1/auth/session',
        headers: {'Cookie': '${app.cookie}; ${app.cookie}'},
      )).json,
      {'authenticated': false},
    );
    final logout = await app.api('POST', 'auth/logout?ignored=%ff', {});
    expect(logout.status, 204);
    expect(logout.raw, isEmpty);
    expect(logout.headers.contentType?.mimeType, 'text/plain');
    expect(logout.cookies.single.name, SiteAuth.cookieName);
    expect(logout.cookies.single.value, isEmpty);
    expect(logout.cookies.single.maxAge, 0);
    expect((await app.api('GET', 'auth/session')).json, {
      'authenticated': false,
    });
    // dart:io omits Content-Length: 0 for GET, which the native Gateway
    // conservatively treats as unknown length for connection reuse.
    final error = await app.wire('POST', '/api/v1/servers', body: []);
    expect(error.json, {'error': 'siteAuth'});
    expect(error.persistentConnection, isTrue);
    for (final reply in [login, logout, error]) {
      expect(reply.headers.value('cache-control'), 'no-store');
      expect(reply.headers.value('x-content-type-options'), 'nosniff');
      expect(reply.headers.value('referrer-policy'), 'no-referrer');
      expect(reply.headers.value('x-powered-by'), isNull);
      expect(reply.headers.value('x-request-id'), isNull);
    }
  });

  test(
    'REST rejects duplicate Origin and ignores forwarding headers',
    () async {
      const login = '/api/v1/auth/login';
      final body = utf8.encode('{"password":"bad-password"}');
      for (final values in [
        <String>[],
        [origin, origin],
        [origin, 'http://other.example'],
        ['$origin, $origin'],
        ['http://[bad'],
        ['$origin/'],
      ]) {
        final rejected = await app.wire(
          'POST',
          login,
          origins: values,
          body: body,
          mime: ContentType.json,
        );
        expect(rejected.status, 403, reason: '$values');
      }
      for (var i = 0; i < 9; i++) {
        final reply = await app.wire(
          'POST',
          login,
          body: body,
          mime: ContentType.json,
          headers: {
            'Host': 'malformed.example',
            'Forwarded': 'for="unterminated;host=[bad;proto=?!',
            'X-Forwarded-For': '192.0.2.$i',
            'X-Forwarded-Host': '[bad',
            'X-Forwarded-Proto': 'not a scheme',
          },
        );
        expect(reply.status, i < 8 ? 401 : 429);
        expect(reply.json, {'error': i < 8 ? 'siteAuth' : 'rateLimited'});
      }
    },
  );

  test('REST logs Shelf request lines with safe methods and routes', () async {
    final logger = Logger.root;
    final previous = logger.level;
    final records = <LogRecord>[];
    final sub = logger.onRecord
        .where((r) => r.loggerName == 'sakuga.backend.Api')
        .listen(records.add);
    logger.level = Level.FINE;
    addTearDown(() async {
      logger.level = previous;
      await sub.cancel();
    });

    await app.api('GET', 'health?QUERY_MARKER=secret');
    await app.call('GET', '/NATIVE_MARKER');
    await app.call('GET', '/media/MEDIA_MARKER');
    expect(records, isEmpty);
    await app.login();
    final id = await app.addServer();
    final lease = await app.play(id);
    expect(lease.status, 200);
    final leaseId = (lease.json as Map)['sessionId'] as String;
    records.clear();

    final unknown = await app.wire(
      'METHOD_MARKER',
      '/api/v1/PATH_MARKER?QUERY_MARKER=secret',
      headers: {
        'Authorization': 'Bearer AUTHORIZATION_MARKER',
        'Origin': 'http://origin-marker.example',
        'X-Forwarded-For': '192.0.2.55',
        'X-Request-Id': 'REQUEST_ID_MARKER',
      },
    );
    expect(unknown.status, 403);
    expect(unknown.headers.value('x-request-id'), isNull);
    expect(
      (await app.wire(
        'POST',
        '/api/v1/servers',
        body: utf8.encode('{"BODY_MARKER":'),
        mime: ContentType.json,
      )).status,
      400,
    );
    expect((await app.api('GET', 'servers/$id/libraries')).status, 200);
    expect((await app.api('DELETE', 'playback/$leaseId')).status, 204);
    expect(
      (await app.api('GET', 'servers/$id/items/UPSTREAM_MARKER')).status,
      404,
    );
    final upstream = await app.api('GET', 'servers/$id/items/failure');
    expect(upstream.status, 502);
    expect(upstream.json, {'error': 'server'});
    for (var i = 1; i < 8; i++) {
      expect(
        (await app.api('POST', 'auth/login', {
          'password': 'PASSWORD_MARKER',
        })).status,
        401,
      );
    }
    expect(
      (await app.api('POST', 'auth/login', {'password': 'site'})).status,
      429,
    );
    expect(records.length, 14);

    final syntax = RegExp(
      r'^\d{4}-\d\d-\d\dT\S+ +\d+\.\d{3} ms {2}'
      r'(GET {5}|POST {4}|DELETE {2}|OTHER {3})\[(\d{3})\] '
      r'/api/v1/(auth/login|servers(?:/:serverId/(?:libraries|items/:itemId))?'
      r'|playback/:sessionId|unknown)$',
    );
    for (final record in records) {
      final match = syntax.firstMatch(record.message);
      expect(match, isNotNull, reason: record.message);
      final status = int.parse(match!.group(2)!);
      expect(
        record.level,
        status == 429 || status >= 500 ? Level.WARNING : Level.FINE,
      );
      expect(record.error, isNull);
      expect(record.stackTrace, isNull);
      expect(record.message, isNot(contains(secret)));
      expect(record.message, isNot(contains('MARKER')));
      expect(record.message, isNot(contains(id)));
      expect(record.message, isNot(contains(leaseId)));
      expect(record.message, isNot(contains(app.cookie!)));
    }
    expect(records.first.message, endsWith('OTHER   [403] /api/v1/unknown'));
    expect(
      records.map((r) => r.message),
      contains(endsWith('POST    [400] /api/v1/servers')),
    );
    expect(
      records.map((r) => r.message),
      contains(endsWith('GET     [200] /api/v1/servers/:serverId/libraries')),
    );
    expect(
      records.map((r) => r.message),
      contains(endsWith('DELETE  [204] /api/v1/playback/:sessionId')),
    );
  });

  test('REST reports an unexpected error without rendering it', () async {
    app.authClock = () =>
        throw StateError('EXCEPTION_MARKER /url?token=secret');
    await app.restart();
    final records = <LogRecord>[];
    final sub = Logger.root.onRecord
        .where((r) => r.loggerName == 'sakuga.backend.Api')
        .listen(records.add);
    addTearDown(sub.cancel);
    final response = await app.api('POST', 'auth/login', {
      'password': 'BODY_MARKER',
    });
    expect(response.status, 500);
    expect(response.raw, '{"error":"server"}');
    final record = records.single;
    expect(record.level, Level.SEVERE);
    expect(
      record.message,
      matches(
        r'^\d{4}-\d\d-\d\dT\S+ +\d+\.\d{3} ms {2}POST {4}\[500\] /api/v1/auth/login$',
      ),
    );
    expect(record.error, isNull);
    expect(record.stackTrace, isNull);
  });

  group('POST servers/authorize', () {
    test('requires a session and a valid site Origin', () async {
      await app.useWebAuthorization();
      final data = {
        'type': 'jellyfin',
        'baseUrl': app.namedUpstreamUrl,
        'confirmedOrigin': app.namedUpstreamUrl,
      };
      final unauthenticated = await app.api('POST', 'servers/authorize', data);
      expect(unauthenticated.status, 401);
      expect(unauthenticated.json, {'error': 'siteAuth'});
      await app.login();
      final wrongOrigin = await app.api(
        'POST',
        'servers/authorize',
        data,
        'http://other.example',
      );
      expect(wrongOrigin.status, 403);
      expect(wrongOrigin.json, {'error': 'forbidden'});
      final prompt = await app.api(
        'POST',
        'servers/authorize',
        {...data}..remove('confirmedOrigin'),
      );
      expect(prompt.json, {'origin': app.namedUpstreamUrl});
      expect(app.lookups, isEmpty);
      expect(app.upstreamRequests, 0);
    });

    test(
      'prompts, then grants only matching consent and persists it encrypted',
      () async {
        await app.useWebAuthorization();
        await app.login();
        final canonical = app.namedUpstreamUrl;
        final data = {
          'type': 'jellyfin',
          'baseUrl': 'http://MEDIA.fixture.test:${app.upstream.port}/jellyfin/',
        };
        final probeInput = app.input()
          ..remove('userId')
          ..['baseUrl'] = canonical;

        final prompt = await app.api('POST', 'servers/authorize', data);
        expect(prompt.status, 200);
        expect(prompt.json, {'origin': canonical});
        expect(app.lookups, isEmpty);
        expect(app.upstreamRequests, 0);
        final blockedProbe = await app.api('POST', 'servers/test', probeInput);
        expect(blockedProbe.status, 502);
        expect(blockedProbe.json, {'error': 'forbidden'});

        final mismatch = await app.api('POST', 'servers/authorize', {
          ...data,
          'confirmedOrigin': 'https://media.fixture.test:${app.upstream.port}',
        });
        expect(mismatch.status, 400);
        expect(mismatch.json, {'error': 'invalidData'});
        final stillBlocked = await app.api('POST', 'servers/test', probeInput);
        expect(stillBlocked.status, 502);
        expect(stillBlocked.json, {'error': 'forbidden'});
        expect(app.lookups, isEmpty);
        expect(app.upstreamRequests, 0);

        final confirmed = await app.api('POST', 'servers/authorize', {
          ...data,
          'confirmedOrigin': canonical,
        });
        expect(confirmed.status, 200);
        expect(confirmed.json, {'origin': null});
        expect(app.upstreamRequests, 0);

        final firstProbe = await app.api('POST', 'servers/test', probeInput);
        expect(firstProbe.status, 200, reason: firstProbe.raw);
        expect((firstProbe.json as Map)['users'], hasLength(2));
        expect(app.upstreamRequests, greaterThan(0));

        await app.restart();
        // Inspect the closed and reopened database, without relying on the
        // consent table's namespace or choice of record keys.
        final rawDb = latin1.decode(await File(app.file('db')).readAsBytes());
        expect(rawDb, isNot(contains(canonical)));
        expect(rawDb, isNot(contains('media.fixture.test')));
        await app.login();
        final saved = await app.api('POST', 'servers/authorize', data);
        expect(saved.status, 200);
        expect(saved.json, {'origin': null});
        final secondProbe = await app.api('POST', 'servers/test', probeInput);
        expect(secondProbe.status, 200, reason: secondProbe.raw);

        // Reopen the same store with a new, strict policy and no origins.
        app.createPolicy = () => OutboundPolicy(
          allowedOrigins: [],
          allowLoopbackForTesting: true,
          lookupForTesting: app.lookup,
        );
        await app.restart();
        await app.login();
        final calls = app.upstreamRequests;
        final lookups = app.lookups.length;
        final strict = await app.api('POST', 'servers/authorize', {
          ...data,
          'confirmedOrigin': canonical,
        });
        expect(strict.status, 502);
        expect(strict.json, {'error': 'forbidden'});
        final strictProbe = await app.api('POST', 'servers/test', probeInput);
        expect(strictProbe.status, 502);
        expect(strictProbe.json, {'error': 'forbidden'});
        expect(app.upstreamRequests, calls);
        expect(app.lookups, hasLength(lookups));
      },
    );

    test(
      'strict default permits listed origins but rejects new origins',
      () async {
        await app.login();
        final listed = await app.api('POST', 'servers/authorize', {
          'type': 'jellyfin',
          'baseUrl': app.upstreamUrl,
        });
        expect(listed.status, 200);
        expect(listed.json, {'origin': null});
        final unlisted = await app.api('POST', 'servers/authorize', {
          'type': 'jellyfin',
          'baseUrl': app.namedUpstreamUrl,
        });
        expect(unlisted.status, 502);
        expect(unlisted.json, {'error': 'forbidden'});
        expect(app.lookups, isEmpty);
        expect(app.upstreamRequests, 0);
      },
    );

    test('automatic mode refuses sensitive destinations even with consent', () async {
      await app.useWebAuthorization(allowLoopback: false);
      await app.login();
      for (final target in [
        'http://localhost',
        app.upstreamUrl,
        'http://169.254.169.254',
        'http://metadata.google.internal',
      ]) {
        for (final confirmed in [false, true]) {
          final reply = await app.api('POST', 'servers/authorize', {
            'type': 'jellyfin',
            'baseUrl': target,
            if (confirmed) 'confirmedOrigin': target,
          });
          expect(reply.status, 502, reason: target);
          expect(reply.json, {'error': 'forbidden'});
        }
      }
      expect(app.lookups, isEmpty);

      // The unconfirmed call intentionally does not resolve DNS. Confirmation
      // must still reject a name that resolves to loopback in production mode.
      final data = {'type': 'jellyfin', 'baseUrl': app.namedUpstreamUrl};
      final denied = await app.api('POST', 'servers/authorize', {
        ...data,
        'confirmedOrigin': app.namedUpstreamUrl,
      });
      expect(denied.status, 502);
      expect(denied.json, {'error': 'forbidden'});
      expect(app.lookups, ['media.fixture.test']);
      expect((await app.api('POST', 'servers/authorize', data)).json, {
        'origin': app.namedUpstreamUrl,
      });
      expect(app.upstreamRequests, 0);
    });
  });

  group('POST servers/export and servers/import', () {
    test(
      'exports servers with opt-in credentials and imports with deduplication',
      () async {
        final unauth = await app.api('POST', 'servers/export', {
          'includeCredentials': false,
        });
        expect(unauth.status, 401);

        await app.login();
        final created = await app.api('POST', 'servers', {
          'name': 'Primary Emby',
          'type': 'emby',
          'baseUrl': app.upstreamUrl,
          'authMode': 'account',
          'username': 'viewer',
          'password': 'media password',
        });
        expect(created.status, 201);
        final existingId = (created.json as Map)['id'] as String;
        expect(existingId, isNotEmpty);

        // Export without credentials omits tokens and keys.
        final safe = await app.api('POST', 'servers/export', {
          'includeCredentials': false,
        });
        expect(safe.status, 200);
        final safeDecoded = ServerConfig.decode(
          Uint8List.fromList(utf8.encode(safe.raw)),
        );
        expect(safeDecoded, hasLength(1));
        expect(safeDecoded.single.name, 'Primary Emby');
        expect(safeDecoded.single.username, 'Viewer');
        expect(safeDecoded.single.accessToken, isEmpty);

        // Export with credentials preserves accessToken and deviceId.
        final full = await app.api('POST', 'servers/export', {
          'includeCredentials': true,
        });
        expect(full.status, 200);
        final fullDecoded = ServerConfig.decode(
          Uint8List.fromList(utf8.encode(full.raw)),
        );
        expect(fullDecoded.single.accessToken, secret);
        expect(fullDecoded.single.deviceId, isNotEmpty);

        // Re-importing the exact same server skips it as duplicate, while
        // adding new servers on the allowed origin succeeds.
        final bundle = ServerConfig.encode([
          fullDecoded.single,
          ServerProfile(
            id: '',
            name: 'Imported Jellyfin Account',
            baseUrl: app.upstreamUrl,
            type: MediaServerType.jellyfin,
            username: 'viewer',
            userId: 'viewer',
            accessToken: secret,
            deviceId: 'dev-1',
          ),
          ServerProfile(
            id: '',
            name: 'Imported Jellyfin Key',
            baseUrl: app.upstreamUrl,
            type: MediaServerType.jellyfin,
            apiKey: secret,
          ),
          ServerProfile(
            id: '',
            name: 'Imported Without Creds',
            baseUrl: app.upstreamUrl,
            type: MediaServerType.emby,
            username: 'alice',
          ),
        ], includeCredentials: true);
        final imported = await app.api(
          'POST',
          'servers/import',
          jsonDecode(utf8.decode(bundle)),
        );
        expect(imported.status, 200);
        expect(imported.json, {'added': 3, 'skipped': 1});

        final list = ((await app.api('GET', 'servers')).json as List)
            .cast<Map<String, dynamic>>();
        expect(list, hasLength(4));

        final accountServer = list.firstWhere(
          (s) => s['name'] == 'Imported Jellyfin Account',
        );
        expect(accountServer['configured'], isTrue);
        expect(
          (await app.api(
            'GET',
            'servers/${accountServer['id']}/libraries',
          )).status,
          200,
        );

        final noCreds = list.firstWhere(
          (s) => s['name'] == 'Imported Without Creds',
        );
        expect(noCreds['configured'], isFalse);
        expect(
          (await app.api('GET', 'servers/${noCreds['id']}/libraries')).status,
          403,
        );

        // Imported Jellyfin API key server is unconfigured until bound to a
        // user, and keeps its saved API key when bound via PATCH.
        final keyServer = list.firstWhere(
          (s) => s['name'] == 'Imported Jellyfin Key',
        );
        expect(keyServer['authMode'], 'apiKey');
        expect(keyServer['configured'], isFalse);
        expect(
          (await app.api('GET', 'servers/${keyServer['id']}/libraries')).status,
          403,
        );
        final bound = await app.api('PATCH', 'servers/${keyServer['id']}', {
          'revision': keyServer['revision'],
          'userId': 'viewer',
        });
        expect(bound.status, 200);
        expect((bound.json as Map)['configured'], isTrue);
        expect(
          (await app.api('GET', 'servers/${keyServer['id']}/libraries')).status,
          200,
        );
      },
    );

    test(
      'import rejects invalid config and unauthorized origins atomically',
      () async {
        await app.login();
        final invalid = await app.api('POST', 'servers/import', {
          'format': 'wrong',
          'version': 1,
          'servers': [],
        });
        expect(invalid.status, 400);
        expect(invalid.json, {'error': 'invalidData'});

        final forbiddenBundle = ServerConfig.encode([
          ServerProfile(
            id: '',
            name: 'Allowed',
            baseUrl: app.upstreamUrl,
            type: MediaServerType.webdav,
          ),
          const ServerProfile(
            id: '',
            name: 'Forbidden',
            baseUrl: 'https://unlisted.example.test:8096',
            type: MediaServerType.jellyfin,
          ),
        ], includeCredentials: false);
        final denied = await app.api(
          'POST',
          'servers/import',
          jsonDecode(utf8.decode(forbiddenBundle)),
        );
        expect(denied.status, 502);
        expect(denied.json, {'error': 'forbidden'});
        expect((await app.api('GET', 'servers')).json, isEmpty);
      },
    );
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

  test('carousel and detail expose large artwork without enlarging library thumbnails', () async {
    await app.login();
    final id = await app.addServer();
    final featured = (await app.api('GET', 'servers/$id/random')).json as List;
    final detail =
        (await app.api('GET', 'servers/$id/items/movie')).json as Map;
    final library =
        (await app.api('GET', 'servers/$id/libraries/lib/items')).json as Map;
    final thumbnail =
        ((library['items'] as List).single as Map)['poster'] as Map;
    expect(thumbnail['largeUrl'], isNull);
    final fallback = ((featured.first as Map)['poster'] as Map);
    final banner = (detail['backdrop'] as Map);
    expect(fallback['url'], thumbnail['url']);
    expect((detail['poster'] as Map)['largeUrl'], isNull);
    expect(fallback['largeUrl'], startsWith('/media/'));
    expect(banner['largeUrl'], startsWith('/media/'));
    for (final artwork in [fallback, banner]) {
      for (final (key, width) in [('url', 600), ('largeUrl', 1920)]) {
        final response = await app.call('GET', artwork[key] as String);
        expect(response.status, 200, reason: response.raw);
        expect(response.raw, 'GIF89a$width');
      }
    }
  });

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

  for (final emby in [false, true]) {
    final provider = emby ? 'Emby' : 'Jellyfin';
    test('protected audio and subtitle selection ($provider)', () async {
      await app.login();
      final id = await app.addServer(emby: emby);
      app.playbackInfo = (body) async => _negotiated(
        'selected-session',
        audio: body['AudioStreamIndex'] as int,
      );
      final reply = await app.play(id, {
        'mediaSourceId': 'source',
        'audioStreamIndex': 2,
        'startPositionMs': 4800,
      });
      expect(reply.status, 200, reason: reply.raw);
      expect(app.pInfo, containsPair('MediaSourceId', 'source'));
      expect(app.pInfo, containsPair('AudioStreamIndex', 2));
      expect(app.pInfo, containsPair('SubtitleStreamIndex', -1));
      expect(app.pInfo, containsPair('StartTimeTicks', 48000000));
      final play = reply.json as Map;
      expect(play['mediaSourceId'], 'source');
      expect(play['activeAudioStreamIndex'], 2);
      expect(play['initialPositionMs'], 4800);
      expect(play['format'], 'hls');
      expect(play['audioTracks'], [
        {'index': 1, 'title': 'English', 'language': 'eng'},
        {'index': 2, 'title': 'Japanese', 'language': 'jpn'},
        {'index': 3},
      ]);
      expect(reply.raw, isNot(contains(secret)));
      expect(reply.raw, isNot(contains(_privatePath)));
      expect(reply.raw, isNot(contains('selected-session')));
      expect(reply.raw, isNot(contains('/Videos/')));
      final subtitles = (play['subtitles'] as List).cast<Map>();
      expect(subtitles.map((track) => track['index']), [4, 7, if (!emby) 8]);
      expect(subtitles.map((track) => track['embedded']), [
        true,
        false,
        if (!emby) true,
      ]);
      if (!emby) {
        final converted = subtitles.last;
        expect(converted['title'], 'Simplified - Chinese - ASS');
        expect(converted['language'], 'chi');
        final convertedUrl = converted['url'] as String;
        expect(convertedUrl, startsWith('/media/'));
        final vtt = await app.call('GET', convertedUrl);
        expect(vtt.status, 200, reason: vtt.raw);
        expect(vtt.raw, contains('中文字幕'));
      }
      final url = subtitles.first['url'] as String;
      expect(url, startsWith('/media/'));
      expect((await app.call('GET', url)).raw, contains('Hello'));
      final cookie = app.cookie;
      app.cookie = null;
      expect((await app.call('GET', url)).status, 401);
      await app.login();
      expect((await app.call('GET', url)).status, 404);
      app.cookie = cookie;
      final sid = play['sessionId'];
      await app.api('DELETE', 'playback/$sid');
      expect((await app.call('GET', url)).status, 404);
      expect(app.stoppedSessions, ['selected-session']);
    });
  }

  test(
    'reject malformed options before upstream and hide unsafe source metadata',
    () async {
      await app.login();
      final id = await app.addServer();
      for (final input in <Map<String, Object?>>[
        {'mediaSourceId': null},
        {'mediaSourceId': 3},
        {'mediaSourceId': ''},
        {'mediaSourceId': 'a' * 129},
        {'mediaSourceId': 'a\n'},
        {'mediaSourceId': '../source'},
        {'mediaSourceId': 'source%2fother'},
        {'mediaSourceId': 'https://example.invalid/source'},
        {'audioStreamIndex': 2},
        {'mediaSourceId': 'source', 'audioStreamIndex': null},
        {'mediaSourceId': 'source', 'audioStreamIndex': -1},
        {'mediaSourceId': 'source', 'audioStreamIndex': 1.0},
        {'mediaSourceId': 'source', 'audioStreamIndex': '1'},
        {'mediaSourceId': 'source', 'audioStreamIndex': 0x80000000},
      ]) {
        final reply = await app.play(id, input);
        expect(reply.status, 400, reason: reply.raw);
        expect(reply.json, {'error': 'invalidData'});
      }
      expect(app.playbackRequests, isEmpty);
      for (final unsafe in [_privatePath, secret]) {
        app.playbackInfo = (_) async =>
            _negotiated('unexposed', source: unsafe);
        final reply = await app.play(id);
        expect(reply.status, 200, reason: reply.raw);
        final play = reply.json as Map;
        expect(play['mediaSourceId'], isNull);
        expect(play['audioTracks'], isEmpty);
        expect(play['activeAudioStreamIndex'], isNull);
        expect(reply.raw, isNot(contains(unsafe)));
      }
    },
  );

  test(
    'source-only selection stays on that version without forcing audio',
    () async {
      await app.login();
      final id = await app.addServer();
      app.playbackInfo = (_) async => _negotiated('direct-version');
      final reply = await app.play(id, {'mediaSourceId': 'source'});
      expect(reply.status, 200, reason: reply.raw);
      final play = reply.json as Map;
      expect(play['mediaSourceId'], 'source');
      expect(play['playMethod'], 'directPlay');
      expect(play['format'], 'file');
      expect(play['audioTracks'], hasLength(3));
      expect(play['activeAudioStreamIndex'], isNull);
      expect(app.pInfo, containsPair('MediaSourceId', 'source'));
      expect(app.pInfo, isNot(contains('AudioStreamIndex')));
    },
  );

  test('out-of-order success leaves newer progress enabled while stale cleanup blocks', () async {
    await app.login();
    final id = await app.addServer();
    final oldNegotiating = Completer<void>();
    final finishOld = Completer<void>();
    final finishCleanup = Completer<void>();
    addTearDown(() {
      if (!finishOld.isCompleted) finishOld.complete();
      if (!finishCleanup.isCompleted) finishCleanup.complete();
    });
    app.playbackInfo = (body) async {
      final index = body['AudioStreamIndex'] as int;
      if (index == 1) {
        oldNegotiating.complete();
        await finishOld.future;
      }
      return _negotiated('play-$index', audio: index);
    };
    app.beforeCleanup = (sid) async {
      if (sid == 'play-1') await finishCleanup.future;
    };
    final old = app.play(id, {
      'mediaSourceId': 'source',
      'audioStreamIndex': 1,
    });
    await oldNegotiating.future.timeout(_deadline);
    final reply = await app
        .play(id, {'mediaSourceId': 'source', 'audioStreamIndex': 2})
        .timeout(_deadline);
    expect(reply.status, 200, reason: reply.raw);
    final play = reply.json as Map;
    final sid = play['sessionId'] as String;
    expect((await app.event(sid, 1, 'started', 2000)).status, 204);
    finishOld.complete();
    final stale = await old.timeout(_deadline);
    expect(stale.status, 409, reason: stale.raw);
    expect(stale.json, {'error': 'conflict'});
    await app.cleaned.future.timeout(_deadline);
    expect(app.stoppedSessions, ['play-1']);
    expect(
      (await app.event(sid, 2, 'progress', 6000).timeout(_deadline)).status,
      204,
    );
    expect(app.updated.last, 60000000);
    expect((await app.call('GET', play['url'] as String)).status, 200);
    finishCleanup.complete();
  });

  test(
    'newer success fences older negotiation even after its lease is removed',
    () async {
      await app.login();
      final id = await app.addServer();
      final oldNegotiating = Completer<void>();
      final finishOld = Completer<void>();
      addTearDown(() {
        if (!finishOld.isCompleted) finishOld.complete();
      });
      app.playbackInfo = (body) async {
        final index = body['AudioStreamIndex'] as int;
        if (index == 1) {
          oldNegotiating.complete();
          await finishOld.future;
        }
        return _negotiated('play-$index', audio: index);
      };
      final old = app.play(id, {
        'mediaSourceId': 'source',
        'audioStreamIndex': 1,
      });
      await oldNegotiating.future.timeout(_deadline);
      final newer = await app.play(id, {
        'mediaSourceId': 'source',
        'audioStreamIndex': 2,
      });
      expect(newer.status, 200, reason: newer.raw);
      final sid = (newer.json as Map)['sessionId'];
      expect((await app.api('DELETE', 'playback/$sid')).status, 204);
      finishOld.complete();
      final stale = await old.timeout(_deadline);
      expect(stale.json, {'error': 'conflict'});
      final next = await app.play(id, {
        'mediaSourceId': 'source',
        'audioStreamIndex': 2,
      });
      expect(next.status, 200, reason: next.raw);
    },
  );

  test('failed source and audio replacements leave the old progress lease writable', () async {
    await app.login();
    final id = await app.addServer();
    final initial = await app.play(id, {'forceTranscode': true});
    expect(initial.status, 200, reason: initial.raw);
    final play = initial.json as Map;
    final sid = play['sessionId'] as String;
    expect((await app.event(sid, 1, 'started', 3000)).status, 204);
    app.playbackInfo = (_) async => _negotiated('failed-play');
    final mismatched = await app.play(id, {'mediaSourceId': 'different'});
    final unconfirmed = await app.play(id, {
      'mediaSourceId': 'source',
      'audioStreamIndex': 2,
    });
    for (final failed in [mismatched, unconfirmed]) {
      expect(failed.status, 400, reason: failed.raw);
      expect(failed.json, {'error': 'unsupported'});
    }
    app.playbackInfo = (_) async => _negotiated(
      'unregistrable-play',
      audio: 2,
      url: 'http://denied.example/master.m3u8?MediaSourceId=source&AudioStreamIndex=2',
    );
    final unregistrable = await app.play(id, {
      'mediaSourceId': 'source',
      'audioStreamIndex': 2,
    });
    expect(unregistrable.status, 502, reason: unregistrable.raw);
    expect(unregistrable.json, {'error': 'invalidData'});
    expect((await app.event(sid, 2, 'progress', 6900)).status, 204);
    expect(app.updated.last, 69000000);
    expect((await app.call('GET', play['url'] as String)).status, 200);
    expect(app.stoppedSessions, isNot(contains('external-session')));
    app.playbackInfo = (_) async => _negotiated('replacement', audio: 2);
    final next = await app.play(id, {
      'mediaSourceId': 'source',
      'audioStreamIndex': 2,
    });
    expect(next.status, 200, reason: next.raw);
    final count = app.updated.length;
    expect((await app.event(sid, 3, 'stopped', 7000)).status, 204);
    expect(app.updated, hasLength(count));
    expect(app.stoppedSessions, contains('external-session'));
    expect((await app.call('GET', play['url'] as String)).status, 404);
    expect(app.playbackReports, [
      ('/Sessions/Playing', 'external-session'),
      ('/Sessions/Playing/Progress', 'external-session'),
    ]);
    final current = (next.json as Map)['sessionId'] as String;
    expect((await app.event(current, 1, 'started', 7100)).status, 204);
    expect((await app.event(current, 2, 'stopped', 7200)).status, 204);
    expect(app.playbackReports.skip(2), [
      ('/Sessions/Playing', 'replacement'),
      ('/Sessions/Playing/Stopped', 'replacement'),
    ]);
    expect(app.updated.last, 72000000);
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
    final ugPlay = playback.json as Map;
    expect(ugPlay['mediaSourceId'], isNull);
    expect(ugPlay['audioTracks'], isEmpty);
    expect(ugPlay['activeAudioStreamIndex'], isNull);
    final countBeforeSelection = calls.length;
    final unsupported = await app.play(id, {
      'mediaSourceId': 'source',
      'audioStreamIndex': 0,
    });
    expect(unsupported.status, 400);
    expect(unsupported.json, {'error': 'unsupported'});
    expect(calls, hasLength(countBeforeSelection));
    final sid = ugPlay['sessionId'] as String;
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

typedef Reply = ({
  int status,
  String raw,
  Object? json,
  List<Cookie> cookies,
  HttpHeaders headers,
  bool persistentConnection,
});

class Fixture {
  Fixture(this.dir, this.upstream);
  final Directory dir;
  final HttpServer upstream;
  final client = HttpClient();
  final cleaned = Completer<void>();
  int cleanupCount = 0;
  final playbackRequests = <Map<String, dynamic>>[];
  final stoppedSessions = <String?>[];
  final playbackReports = <(String, Object?)>[];
  Future<Map<String, Object?>> Function(Map<String, dynamic>)? playbackInfo;
  Future<void> Function(String?)? beforeCleanup;
  final updated = <int>[];
  Uri? extraOrigin;
  bool dynamicOrigin = false;
  OutboundPolicy Function()? createPolicy;
  final lookups = <String>[];
  int upstreamRequests = 0;
  String? boundUser;
  Map? pInfo;
  String? cookie;
  DateTime now = DateTime.utc(2026);
  DateTime Function()? authClock;
  late EncryptedStore store;
  late Gateway gateway;
  late HttpServer server;

  String get upstreamUrl => 'http://127.0.0.1:${upstream.port}';
  String get namedUpstreamUrl => 'http://media.fixture.test:${upstream.port}';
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
      publicOrigin: dynamicOrigin ? null : Uri.parse(origin),
      clockForTesting: authClock,
    );
    final policy =
        createPolicy?.call() ??
        OutboundPolicy(
          allowedOrigins: [Uri.parse(upstreamUrl), ?extraOrigin],
          allowLoopbackForTesting: true,
          lookupForTesting: lookup,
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

  Future<List<InternetAddress>> lookup(String host) async {
    lookups.add(host);
    return host == 'media.fixture.test'
        ? [InternetAddress.loopbackIPv4]
        : InternetAddress.lookup(host);
  }

  Future<void> useWebAuthorization({bool allowLoopback = true}) async {
    createPolicy = () => OutboundPolicy(
      allowedOrigins: [],
      allowWebAuthorization: true,
      allowLoopbackForTesting: allowLoopback,
      lookupForTesting: lookup,
    );
    await restart();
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

  Future<String> addServer({bool emby = false}) async {
    final reply = await api(
      'POST',
      'servers',
      emby
          ? {
              'name': 'Emby',
              'type': 'emby',
              'baseUrl': upstreamUrl,
              'authMode': 'account',
              'username': 'Viewer',
              'password': 'password',
            }
          : input(),
    );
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

  Future<Reply> play(String serverId, [Map<String, Object?>? input]) =>
      api('POST', 'servers/$serverId/items/movie/playback', input ?? {});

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
  ]) => wire(
    method,
    path,
    origins: [from],
    body: data == null ? null : utf8.encode(jsonEncode(data)),
    mime: data == null ? null : ContentType.json,
  );

  Future<Reply> wire(
    String method,
    String path, {
    List<String> origins = const [origin],
    List<int>? body,
    ContentType? mime,
    bool chunked = false,
    Map<String, String> headers = const {},
  }) async {
    final request = await client.openUrl(
      method,
      Uri.parse('http://127.0.0.1:${server.port}$path'),
    );
    request.headers.noFolding('Origin');
    for (final value in origins) {
      request.headers.add('Origin', value);
    }
    if (cookie != null) request.headers.set('Cookie', cookie!);
    headers.forEach((name, value) => request.headers.set(name, value));
    if (mime != null) request.headers.contentType = mime;
    if (body != null) {
      request.contentLength = chunked ? -1 : body.length;
      request.add(body);
    }
    final response = await request.close();
    final raw = await utf8.decoder.bind(response).join();
    return (
      status: response.statusCode,
      raw: raw,
      cookies: response.cookies,
      headers: response.headers,
      persistentConnection: response.persistentConnection,
      json:
          raw.isNotEmpty &&
              response.headers.contentType?.mimeType == 'application/json'
          ? jsonDecode(raw)
          : null,
    );
  }

  Future<void> handleUpstream(HttpRequest request) async {
    upstreamRequests++;
    final fullPath = request.uri.path;
    final path = fullPath.startsWith('/emby/')
        ? fullPath.substring(5)
        : fullPath;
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

    if (path == '/Users/AuthenticateByName') {
      json({
        'User': {'Id': 'viewer', 'Name': 'Viewer'},
        'AccessToken': secret,
        'ServerId': 'fixture',
      });
      await response.close();
      return;
    }
    final authorized =
        (request.headers.value('Authorization') ?? '').contains(secret) ||
        request.headers.value('X-Emby-Token') == secret ||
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
        case '/Users/viewer':
          json({'Id': 'viewer', 'Name': 'Viewer'});
        case '/UserViews':
        case '/Users/viewer/Views':
          boundUser = q['userId'];
          json({
            'Items': [
              {'Id': 'lib', 'Name': 'Movies', 'CollectionType': 'movies'},
            ],
          });
        case '/Items':
          json({
            'Items': [movie],
            'TotalRecordCount': 1,
          });
        case '/Items/movie':
          json({
            ...movie,
            'BackdropImageTags': ['backdrop'],
          });
        case '/Items/movie/Images/Primary':
        case '/Items/movie/Images/Backdrop/0':
          response.headers.contentType = ContentType('image', 'gif');
          response.write('GIF89a${q['maxWidth']}');
        case '/Items/failure':
          json({'private': 'UPSTREAM_BODY_MARKER'}, status: 503);
        case '/Users/viewer/Items/Resume':
          json({'Items': []});
        case '/Items/movie/PlaybackInfo':
          pInfo = body;
          playbackRequests.add(body);
          final reply = playbackInfo;
          json(
            reply != null
                ? await reply(body)
                : {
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
                        'TranscodingUrl':
                            '/Videos/movie/master.m3u8?api_key=$secret',
                        'TranscodingSubProtocol': 'hls',
                      },
                    ],
                  },
          );
        case '/Videos/movie/master.m3u8':
          response.headers.set('Content-Type', 'application/vnd.apple.mpegurl');
          response.write(
            '#EXTM3U\n#EXTINF:4,\nsegment.ts?api_key=$secret\n#EXT-X-ENDLIST\n',
          );
        case '/Videos/movie/source/Subtitles/8/0/Stream.vtt':
          if (q['CopyTimestamps'] != 'true') {
            response.statusCode = 400;
          } else {
            response.headers.contentType = ContentType(
              'text',
              'vtt',
              charset: 'utf-8',
            );
            response.write('WEBVTT\n\n00:00:00.000 --> 00:00:01.000\n中文字幕\n');
          }
        case '/Videos/movie/source/Subtitles/4/0/Stream.vtt':
        case '/Videos/movie/source/Subtitles/7/0/Stream.vtt':
          response.headers.contentType = ContentType('text', 'vtt');
          response.write('WEBVTT\n\n00:00:00.000 --> 00:00:01.000\nHello\n');
        case '/UserItems/movie/UserData':
          updated.add(body['PlaybackPositionTicks'] as int);
          json({'secret': secret}, status: 503);
        case '/Sessions/Playing':
        case '/Sessions/Playing/Progress':
        case '/Sessions/Playing/Stopped':
          playbackReports.add((path, body['PlaySessionId']));
          response.statusCode = 204;
        case '/Videos/ActiveEncodings':
          final sid = q['playSessionId'];
          stoppedSessions.add(sid);
          cleanupCount++;
          if (!cleaned.isCompleted) cleaned.complete();
          await beforeCleanup?.call(sid);
          response.statusCode = 204;
        default:
          json({'path': path}, status: 404);
      }
    }
    await response.close();
  }
}
