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
      expect(subtitles.map((track) => track['index']), [4, 7]);
      expect(subtitles.map((track) => track['embedded']), [true, false]);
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

typedef Reply = ({int status, String raw, Object? json, List<Cookie> cookies});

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
        case '/Items/movie':
          json(movie);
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
