import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sakuga/data/gateway/gateway_api.dart';
import 'package:sakuga/data/gateway/gateway_auth.dart';
import 'package:sakuga/data/gateway/gateway_client.dart';
import 'package:sakuga/data/gateway/gateway_servers.dart';
import 'package:sakuga/data/media_server/media_models.dart';
import 'package:sakuga/data/media_server/server_config.dart';
import 'package:sakuga/data/media_server/server_profile.dart';
import 'package:sakuga/data/media_server/server_repository.dart';
import 'package:sakuga/features/settings/gateway_login_page.dart';
import 'package:sakuga/features/settings/server_config_files.dart';
import 'package:sakuga/features/settings/servers_section_web.dart';
import 'package:sakuga/l10n/generated/app_localizations.dart';
import 'package:sakuga_media/gateway_codec.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

class _EmptyServers extends ServersNotifier {
  @override
  Future<List<ServerProfile>> build() async => const [];
}

class _GatewayBackedServers extends ServersNotifier {
  @override
  Future<List<ServerProfile>> build() =>
      ref.read(gatewayServerDirectoryProvider).load();
}

class _FakeConfigFiles implements ServerConfigFiles {
  Uint8List? picked;
  Uint8List? exported;

  @override
  Future<Uint8List?> pick() async => picked;

  @override
  Future<ServerConfigExportResult> export(
    Uint8List bytes, {
    Rect? sharePositionOrigin,
  }) async {
    exported = bytes;
    return ServerConfigExportResult.saved;
  }
}

void main() {
  const server = ServerProfile(
    id: 'profile',
    name: 'Server',
    baseUrl: 'http://nas.invalid:8096',
    userId: 'bound',
  );

  GatewayApi api(Future<http.Response> Function(http.Request) handler) {
    final instance = GatewayApi(
      client: MockClient(handler),
      origin: Uri.parse('https://sakuga.invalid:8443'),
    );
    addTearDown(instance.close);
    return instance;
  }

  http.Response json(Object? value, [int status = 200]) => http.Response.bytes(
    utf8.encode(jsonEncode(value)),
    status,
    headers: {'Content-Type': 'application/json; charset=utf-8'},
  );

  test('gateway browse keeps item names, paging and credentials on the correct side', () async {
    final client = GatewayMediaServerClient(
      api((request) async {
        expect(request.url.origin, 'https://sakuga.invalid:8443');
        expect(request.url.pathSegments, [
          'api',
          'v1',
          'servers',
          'profile',
          'libraries',
          'db/一',
          'items',
        ]);
        expect(request.url.queryParametersAll['types'], ['movie', 'series']);
        expect(request.url.queryParameters['userId'], isNull);
        expect(request.url.queryParameters['year'], '2026');
        const item = MediaItem(
          id: 'm',
          name: 'アニメ',
          type: MediaType.movie,
          playbackPosition: Duration(milliseconds: 345),
          poster: MediaImageResource(
            urlTemplate: 'http://upstream.invalid/image?api_key=secret',
            cacheKey: 'secret',
            headers: {'token': 'secret'},
          ),
        );
        final payload = GatewayCodec.encodePage(
          const MediaItemsPage(
            items: [item],
            totalRecordCount: null,
            hasMore: true,
            nextStartIndex: 5,
          ),
          artworkUrl: (_) => '/media/artwork/opaque?width={width}',
        );
        expect(jsonEncode(payload), isNot(contains('secret')));
        expect(jsonEncode(payload), isNot(contains('upstream.invalid')));
        return json(payload);
      }),
      server,
    );
    final result = await client.items(
      'untrusted',
      'db/一',
      types: {MediaType.movie, MediaType.series},
      year: 2026,
    );
    expect(result.hasMore, isTrue);
    expect(result.nextStartIndex, 5);
    expect(result.items.single.name, 'アニメ');
    expect(
      result.items.single.poster!.url(width: 600),
      '/media/artwork/opaque?width=600',
    );
    expect(result.items.single.poster!.headers, isEmpty);
    expect(
      result.items.single.playbackPosition,
      const Duration(milliseconds: 345),
    );
  });

  test('banner artwork uses the larger opaque URL only when requested', () {
    final item = GatewayCodec.encodeItem(
      const MediaItem(
        id: 'movie',
        name: 'Movie',
        type: MediaType.movie,
        backdrop: MediaImageResource(
          urlTemplate: 'http://upstream.invalid/secret?maxWidth={width}',
          cacheKey: 'secret',
        ),
      ),
      artworkUrl: (_) => '/media/artwork/thumb',
      bannerArtworkUrl: (_) => '/media/artwork/banner',
    );
    expect(jsonEncode(item), isNot(contains('secret')));
    final backdrop = GatewayCodec.decodeItem(item).backdrop!;
    expect(backdrop.url(), '/media/artwork/thumb');
    expect(backdrop.url(width: 1280), '/media/artwork/banner');
    expect(backdrop.url(width: 1920), '/media/artwork/banner');
    (item['backdrop'] as Map)['largeUrl'] = 'https://upstream.invalid/image';
    expect(() => GatewayCodec.decodeItem(item), throwsFormatException);
  });

  test(
    'playback exposes only same-origin resources and increments event sequence',
    () async {
      final events = <Map<String, dynamic>>[];
      final client = GatewayMediaServerClient(
        api((request) async {
          if (request.url.path.endsWith('/playback')) {
            expect(jsonDecode(request.body), {
              'startPositionMs': 3300,
              'forceTranscode': true,
            });
            return json({
              'sessionId': 'opaque',
              'url': '/media/play/opaque/main.m3u8',
              'format': 'hls',
              'playMethod': 'transcode',
              'startPositionMs': 0,
              'initialPositionMs': 3300,
              'positionOffsetMs': 3300,
              'subtitles': [
                {'url': '/media/play/opaque/jp.vtt', 'language': 'ja'},
              ],
            });
          }
          expect(request.url.path, '/api/v1/playback/opaque/events');
          events.add(jsonDecode(request.body) as Map<String, dynamic>);
          return http.Response('', 204);
        }),
        server,
      );
      final source = await client.openPlayback(
        'bound',
        'm',
        startPosition: const Duration(milliseconds: 3300),
        forceTranscode: true,
      );
      expect(source.headers, isEmpty);
      expect(source.initialPosition.inMilliseconds, 3300);
      expect(source.positionOffset.inMilliseconds, 3300);
      expect(source.subtitles.single.language, 'ja');
      expect(source.subtitles.single.index, isNull);
      expect(source.mediaSourceId, isNull);
      expect(source.audioTracks, isEmpty);
      expect(source.activeAudioStreamIndex, isNull);
      await client.reportPlaybackStarted(
        source.session,
        position: source.initialPosition,
        isPaused: false,
      );
      await client.playbackEvent(
        source.session,
        event: 'stopped',
        position: const Duration(seconds: 18),
        paused: true,
        completed: true,
        failed: false,
        volume: 72.5,
      );
      expect(events.map((event) => event['seq']), [1, 2]);
      expect(events.last['completed'], isTrue);
      expect(events.last['volume'], 72.5);
    },
  );

  test(
    'playback decodes selected audio and stable subtitle identifiers',
    () async {
      final client = GatewayMediaServerClient(
        api((request) async {
          expect(request.method, 'POST');
          expect(jsonDecode(request.body), {
            'startPositionMs': 31500,
            'maxVideoHeight': 720,
            'mediaSourceId': 'source',
            'audioStreamIndex': 7,
          });
          return json({
            'sessionId': 'selected',
            'url': '/media/play/selected/main.m3u8',
            'format': 'hls',
            'playMethod': 'transcode',
            'startPositionMs': 31500,
            'initialPositionMs': 31500,
            'positionOffsetMs': 0,
            'mediaSourceId': 'source',
            'audioTracks': [
              {'index': 7, 'title': 'Second audio', 'language': 'jpn'},
              {'index': 1},
            ],
            'activeAudioStreamIndex': 7,
            'subtitles': [
              {
                'url': '/media/play/selected/sub.vtt',
                'index': 3,
                'embedded': true,
                'language': 'eng',
                'codec': 'vtt',
              },
              {
                'url': '/media/play/selected/sub.ass',
                'index': 8,
                'embedded': true,
                'language': 'chi',
                'codec': 'ass',
              },
            ],
          });
        }),
        server,
      );
      final source = await client.openPlayback(
        'bound',
        'm',
        startPosition: const Duration(milliseconds: 31500),
        maxVideoHeight: 720,
        mediaSourceId: 'source',
        audioStreamIndex: 7,
      );
      expect(source.mediaSourceId, 'source');
      expect(source.audioTracks.map((track) => track.index), [7, 1]);
      expect(source.audioTracks.first.title, 'Second audio');
      expect(source.audioTracks.first.language, 'jpn');
      expect(source.activeAudioStreamIndex, 7);
      expect(source.subtitles, hasLength(2));
      expect(source.subtitles.first.index, 3);
      expect(source.subtitles.first.embedded, isTrue);
      expect(source.subtitles.first.url, '/media/play/selected/sub.vtt');
      expect(source.subtitles.first.codec, 'vtt');
      expect(source.subtitles.last.index, 8);
      expect(source.subtitles.last.url, '/media/play/selected/sub.ass');
      expect(source.subtitles.last.codec, 'ass');
    },
  );

  test('unconfirmed audio response releases the unwanted session', () async {
    final calls = <String>[];
    final client = GatewayMediaServerClient(
      api((request) async {
        calls.add('${request.method} ${request.url.path}');
        if (request.method == 'DELETE') return http.Response('', 204);
        return json({
          'sessionId': 'unconfirmed',
          'format': 'hls',
          'mediaSourceId': 'source',
          'audioTracks': [
            {'index': 1},
            {'index': 7},
          ],
          'activeAudioStreamIndex': 1,
        });
      }),
      server,
    );
    await expectLater(
      client.openPlayback(
        'bound',
        'm',
        mediaSourceId: 'source',
        audioStreamIndex: 7,
      ),
      throwsA(
        isA<GatewayPlaybackResponseFailure>().having(
          (error) => error.code,
          'code',
          'unsupported',
        ),
      ),
    );
    expect(calls, [
      'POST /api/v1/servers/profile/items/m/playback',
      'DELETE /api/v1/playback/unconfirmed',
    ]);
  });

  test(
    'start retries retain the original idempotent snapshot until ack',
    () async {
      final bodies = <Map<String, dynamic>>[];
      final client = GatewayMediaServerClient(
        api((request) async {
          bodies.add(jsonDecode(request.body) as Map<String, dynamic>);
          return bodies.length < 3
              ? json({'error': 'network'}, 502)
              : http.Response('', 204);
        }),
        server,
      );
      final session = GatewayPlaybackSession(
        id: 'opaque',
        format: 'file',
        serverId: server.id,
      );
      await expectLater(
        client.reportPlaybackStarted(
          session,
          position: const Duration(seconds: 3),
          isPaused: false,
        ),
        throwsA(isA<GatewayFailure>()),
      );
      await client.reportPlaybackStarted(
        session,
        position: const Duration(seconds: 4),
        isPaused: false,
      );
      await client.reportPlaybackProgress(
        session,
        position: const Duration(seconds: 5),
        isPaused: false,
      );
      expect(bodies.map((event) => event['seq']), [1, 1, 1, 2]);
      expect(
        bodies.take(3).every((event) => event['positionMs'] == 3000),
        isTrue,
      );
      expect(bodies.last['positionMs'], 5000);
    },
  );

  test('rejects non-media paths and external login return targets', () {
    for (final path in [
      'https://bad.invalid/media/a',
      '//bad.invalid/media/a',
      '/media/%2foutside',
      '/media/../../api',
      '/media/asset#fragment',
      '/media/asset\\x',
    ]) {
      expect(
        () => GatewayCodec.mediaPath(path),
        throwsFormatException,
        reason: path,
      );
    }
    for (final path in [
      'https://bad.invalid',
      '//bad.invalid',
      '/login',
      '/library/%2fexample',
      '/media/id',
      '/library/../../login',
    ]) {
      expect(gatewayReturnLocation(path), '/home', reason: path);
    }
    expect(
      gatewayReturnLocation('/player?item=movie%20id'),
      '/player?item=movie%20id',
    );
    expect(gatewayReturnLocation('/library/detail'), '/library/detail');
  });

  test('server settings do not deserialize upstream credentials', () {
    final record = GatewayServerRecord.fromJson({
      'id': 'id',
      'name': 'name',
      'type': 'jellyfin',
      'baseUrl': 'http://nas.invalid',
      'username': 'guest',
      'authMode': 'apiKey',
      'configured': true,
      'revision': 2,
      'userId': 'visitor',
      'accessToken': 'should never leave gateway',
      'apiKey': 'should never leave gateway',
    });
    expect(record.profile.apiKey, isEmpty);
    expect(record.profile.accessToken, isEmpty);
    expect(record.profile.userId, 'visitor');
    const draft = GatewayServerDraft(
      name: 'edited',
      baseUrl: 'http://nas.invalid',
      type: MediaServerType.jellyfin,
      accountMode: false,
      username: '',
      userId: 'visitor',
    );
    final payload = draft.toJson(existing: record, test: true);
    expect(payload['id'], 'id');
    expect(payload['revision'], 2);
    expect(payload.containsKey('apiKey'), isFalse);
    expect(payload.containsKey('password'), isFalse);
  });

  testWidgets('site login responds to Enter and clears a rejected password', (
    tester,
  ) async {
    final attempted = <String>[];
    final gateway = api((request) async {
      if (request.url.path.endsWith('/session')) {
        return json({'authenticated': false});
      }
      attempted.add(jsonDecode(request.body)['password'] as String);
      return json({'error': 'siteAuth'}, 401);
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [gatewayApiProvider.overrideWithValue(gateway)],
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            ...FLocalizations.localizationsDelegates,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) =>
              FTheme(data: FTheme.neutral.light.touch, child: child!),
          home: const GatewayLoginPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final input = find.descendant(
      of: find.byKey(const ValueKey('gateway-site-password')),
      matching: find.byType(EditableText),
    );
    await tester.enterText(input, 'wrong password');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(attempted, ['wrong password']);
    expect(tester.widget<EditableText>(input).controller.text, isEmpty);
    expect(find.text('That site password was not accepted.'), findsOneWidget);
  });

  Finder key(String id) => find.byKey(ValueKey(id));

  Future<void> tap(WidgetTester tester, String id) async {
    await tester.ensureVisible(key(id));
    await tester.tap(key(id));
    await tester.pumpAndSettle();
  }

  Future<GatewayServerDirectory> openServers(
    WidgetTester tester,
    GatewayApi gateway, {
    ServerConfigFiles? configFiles,
    bool loadFromGateway = false,
  }) async {
    tester.view.physicalSize = const Size(1100, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final preferences = SharedPreferencesAsyncPlatform.instance;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    addTearDown(() => SharedPreferencesAsyncPlatform.instance = preferences);
    final directory = GatewayServerDirectory(gateway, SharedPreferencesAsync());
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          gatewayServerDirectoryProvider.overrideWithValue(directory),
          serversProvider.overrideWith(
            loadFromGateway ? _GatewayBackedServers.new : _EmptyServers.new,
          ),
          if (configFiles != null)
            serverConfigFilesProvider.overrideWithValue(configFiles),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            ...FLocalizations.localizationsDelegates,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => FTheme(
            data: FTheme.neutral.light.touch,
            child: FToaster(child: FTooltipGroup(child: child!)),
          ),
          home: const Scaffold(
            body: SingleChildScrollView(child: ServersSection()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return directory;
  }

  testWidgets('Web Test and Save honor the exact origin confirmation', (
    tester,
  ) async {
    const baseUrl = 'http://nas.invalid:8096';
    const origin = 'http://canonical-nas.invalid:8096';
    const authorize = '/api/v1/servers/authorize';
    final paths = <String>[];
    var authorized = false;
    final gateway = api((request) async {
      paths.add(request.url.path);
      final body = jsonDecode(request.body) as Map;
      if (request.url.path == authorize) {
        expect(request.method, 'POST');
        final confirmation = body['confirmedOrigin'];
        expect(body, {
          'baseUrl': baseUrl,
          'type': 'emby',
          if (confirmation != null) 'confirmedOrigin': origin,
        });
        if (confirmation != null) authorized = true;
        return json({'origin': authorized ? null : origin});
      }
      expect(authorized, isTrue);
      expect(body['name'], 'Media NAS');
      expect(body['type'], 'emby');
      expect(body['baseUrl'], 'http://nas.invalid:8096');
      expect(body['username'], 'viewer');
      expect(body['password'], 'media password');
      if (request.url.path.endsWith('/test')) {
        return json({
          'users': [
            {'id': 'viewer', 'name': 'Viewer'},
          ],
        });
      }
      return json({
        'id': 'profile',
        'name': 'Media NAS',
        'type': 'emby',
        'baseUrl': body['baseUrl'],
        'username': 'viewer',
        'authMode': 'account',
        'revision': 1,
        'configured': true,
        'userId': 'viewer',
      }, 201);
    });
    final directory = await openServers(tester, gateway);

    await tap(tester, 'add-server');
    await tap(tester, 'server-type');
    expect(key('server-type-dialog'), findsOneWidget);
    for (final type in MediaServerType.values) {
      expect(key('pick-server-type-${type.name}'), findsOneWidget);
    }
    await tap(tester, 'cancel-server-type');
    expect(find.text('Jellyfin'), findsOneWidget);
    await tap(tester, 'server-type');
    await tap(tester, 'pick-server-type-emby');
    expect(key('server-type-dialog'), findsNothing);
    expect(find.text('Emby'), findsOneWidget);
    expect(key('server-auth-method'), findsNothing);

    for (final (id, text) in [
      ('server-name', 'Media NAS'),
      ('server-url', 'http://nas.invalid:8096'),
      ('server-username', 'viewer'),
      ('server-password', 'media password'),
    ]) {
      await tester.enterText(
        find.descendant(of: key(id), matching: find.byType(EditableText)),
        text,
      );
      await tester.pump();
    }
    await tap(tester, 'save-server');
    expect(find.text(origin), findsOneWidget);
    expect(paths, [authorize]);
    await tap(tester, 'cancel-server-origin');
    expect(paths, [authorize]);
    expect(key('save-server'), findsOneWidget);

    await tap(tester, 'test-server');
    expect(find.text(origin), findsOneWidget);
    await tap(tester, 'cancel-server-origin');
    expect(paths, [authorize, authorize]);
    expect(find.text('Connected'), findsNothing);

    await tap(tester, 'test-server');
    expect(find.text(origin), findsOneWidget);
    expect(paths, [authorize, authorize, authorize]);
    await tap(tester, 'confirm-server-origin');
    expect(paths, [
      authorize,
      authorize,
      authorize,
      authorize,
      '/api/v1/servers/test',
    ]);
    expect(
      find.descendant(
        of: find.byType(FToast),
        matching: key('server-test-result'),
      ),
      findsOneWidget,
    );
    expect(find.text('Connected'), findsOneWidget);
    await tap(tester, 'save-server');
    expect(
      find.descendant(
        of: find.byType(FToast),
        matching: key('server-test-result'),
      ),
      findsNothing,
    );
    expect(paths, [
      authorize,
      authorize,
      authorize,
      authorize,
      '/api/v1/servers/test',
      authorize,
      '/api/v1/servers',
    ]);
    expect(key('save-server'), findsNothing);
    expect(directory.recordFor('profile')!.profile.accessToken, isEmpty);
  });

  testWidgets('Web Test shows failure in a toast and clears on input change', (
    tester,
  ) async {
    final gateway = api((request) async {
      if (request.url.path == '/api/v1/servers/authorize') {
        return json({'origin': null});
      }
      return json({'error': 'auth'}, 401);
    });
    await openServers(tester, gateway);
    await tap(tester, 'add-server');

    // Validation failure on Test appears in a destructive toast, not inline.
    await tap(tester, 'test-server');
    final toast = find.byType(FToast);
    expect(
      find.descendant(of: toast, matching: key('server-test-error')),
      findsOneWidget,
    );
    expect(tester.widget<FToast>(toast).variant, FToastVariant.destructive);

    // Editing an input dismisses the stale test toast.
    await tester.enterText(
      find.descendant(
        of: key('server-url'),
        matching: find.byType(EditableText),
      ),
      'http://nas.invalid:8096',
    );
    await tester.pumpAndSettle();
    expect(key('server-test-error'), findsNothing);

    await tester.enterText(
      find.descendant(
        of: key('server-username'),
        matching: find.byType(EditableText),
      ),
      'viewer',
    );
    await tester.pumpAndSettle();

    // Gateway auth failure on Test also appears in a destructive toast.
    await tap(tester, 'test-server');
    expect(
      find.descendant(of: toast, matching: key('server-test-error')),
      findsOneWidget,
    );
    expect(tester.widget<FToast>(toast).variant, FToastVariant.destructive);
  });

  testWidgets(
    'Web server editor keeps header and footer fixed while body scrolls',
    (tester) async {
      final gateway = api((request) async => json({'error': 'unexpected'}, 404));
      await openServers(tester, gateway);
      tester.view.physicalSize = const Size(500, 420);
      await tester.pumpAndSettle();

      await tap(tester, 'add-server');
      final titleBefore = tester.getRect(find.text('Add server').last);
      final testBefore = tester.getRect(key('test-server'));
      final saveBefore = tester.getRect(key('save-server'));
      final typeBefore = tester.getRect(key('server-type'));

      await tester.drag(key('server-editor-scroll'), const Offset(0, -160));
      await tester.pumpAndSettle();

      expect(tester.getRect(find.text('Add server').last), titleBefore);
      expect(tester.getRect(key('test-server')), testBefore);
      expect(tester.getRect(key('save-server')), saveBefore);
      expect(
        tester.getRect(key('server-type')).top,
        lessThan(typeBefore.top),
      );

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Ugreen fingerprint waits for origin approval', (tester) async {
    const baseUrl = 'https://nas.invalid:9443/';
    const origin = 'https://nas.invalid:9443';
    const authorize = '/api/v1/servers/authorize';
    const fingerprint = '/api/v1/servers/fingerprint';
    final paths = <String>[];
    var approved = false;
    var forbidden = true;
    final gateway = api((request) async {
      paths.add(request.url.path);
      final body = jsonDecode(request.body) as Map;
      if (request.url.path == authorize) {
        expect(body, {
          'baseUrl': baseUrl,
          'type': 'ugreen',
          if (body.containsKey('confirmedOrigin')) 'confirmedOrigin': origin,
        });
        if (forbidden) return json({'error': 'forbidden'}, 403);
        if (body.containsKey('confirmedOrigin')) approved = true;
        return json({'origin': approved ? null : origin});
      }
      expect(request.url.path, fingerprint);
      expect(body, {'baseUrl': baseUrl});
      expect(approved, isTrue);
      return json({'fingerprint': 'CA:FE'});
    });
    await openServers(tester, gateway);
    await tap(tester, 'add-server');
    await tap(tester, 'server-type');
    await tap(tester, 'pick-server-type-ugreen');
    await tester.enterText(
      find.descendant(
        of: key('server-url'),
        matching: find.byType(EditableText),
      ),
      baseUrl,
    );
    await tester.pump();

    await tap(tester, 'ugreen-fetch-fingerprint');
    expect(
      find.textContaining('The gateway blocks this server address'),
      findsOneWidget,
    );
    expect(key('confirm-server-origin'), findsNothing);
    expect(paths, [authorize]);

    forbidden = false;
    await tap(tester, 'ugreen-fetch-fingerprint');
    expect(find.text(origin), findsOneWidget);
    await tap(tester, 'cancel-server-origin');
    expect(paths, [authorize, authorize]);

    await tap(tester, 'ugreen-fetch-fingerprint');
    await tap(tester, 'confirm-server-origin');
    expect(paths, [authorize, authorize, authorize, authorize, fingerprint]);
    expect(find.text('CA:FE'), findsOneWidget);
  });

  testWidgets('Web ServersSection exports and imports server config', (
    tester,
  ) async {
    final files = _FakeConfigFiles();
    final stored = <Map<String, Object?>>[
      {
        'id': 's1',
        'name': 'Existing Key',
        'type': 'jellyfin',
        'baseUrl': 'https://existing.invalid',
        'username': 'Viewer',
        'authMode': 'apiKey',
        'configured': true,
        'revision': 1,
        'userId': 'viewer',
      },
    ];
    final authorizedOrigins = <String>{'https://existing.invalid'};
    final exportCalls = <bool>[];
    var importCalls = 0;

    final gateway = api((request) async {
      switch ((request.method, request.url.path)) {
        case ('GET', '/api/v1/servers'):
          return json(stored);
        case ('POST', '/api/v1/servers/export'):
          final body = jsonDecode(request.body) as Map;
          final includeCredentials = body['includeCredentials'] as bool;
          exportCalls.add(includeCredentials);
          return http.Response.bytes(
            ServerConfig.encode([
              const ServerProfile(
                id: 's1',
                name: 'Existing Key',
                baseUrl: 'https://existing.invalid',
                apiKey: 'secret-key',
              ),
            ], includeCredentials: includeCredentials),
            200,
            headers: {'Content-Type': 'application/json; charset=utf-8'},
          );
        case ('POST', '/api/v1/servers/authorize'):
          final body = jsonDecode(request.body) as Map;
          final origin = Uri.parse(body['baseUrl'] as String).origin;
          if (body['confirmedOrigin'] == origin) {
            authorizedOrigins.add(origin);
          }
          return json({
            'origin': authorizedOrigins.contains(origin) ? null : origin,
          });
        case ('POST', '/api/v1/servers/import'):
          importCalls++;
          final incoming = ServerConfig.decode(request.bodyBytes);
          expect(incoming, hasLength(2));
          stored.add({
            'id': 's2',
            'name': 'New NAS',
            'type': 'emby',
            'baseUrl': 'https://new-nas.invalid:8920',
            'username': 'alice',
            'authMode': 'account',
            'configured': false,
            'revision': 1,
            'userId': '',
          });
          return json({'added': 1, 'skipped': 1});
        default:
          return json({'error': 'notFound'}, 404);
      }
    });

    await openServers(
      tester,
      gateway,
      configFiles: files,
      loadFromGateway: true,
    );

    // Export without credentials (default).
    await tap(tester, 'server-config-menu');
    await tap(tester, 'export-servers');
    await tap(tester, 'confirm-server-config');
    expect(exportCalls, [false]);
    expect(ServerConfig.decode(files.exported!).single.apiKey, isEmpty);

    // Export with credentials opt-in.
    await tap(tester, 'server-config-menu');
    await tap(tester, 'export-servers');
    await tap(tester, 'server-export-credentials');
    await tap(tester, 'confirm-server-config');
    expect(exportCalls, [false, true]);
    expect(ServerConfig.decode(files.exported!).single.apiKey, 'secret-key');

    // Import containing 1 duplicate (API key) and 1 new server needing origin
    // authorization.
    files.picked = ServerConfig.encode([
      const ServerProfile(
        id: '',
        name: 'Duplicate Key',
        baseUrl: 'https://existing.invalid/',
        type: MediaServerType.jellyfin,
      ),
      const ServerProfile(
        id: '',
        name: 'New NAS',
        baseUrl: 'https://new-nas.invalid:8920',
        type: MediaServerType.emby,
        username: 'alice',
      ),
    ], includeCredentials: false);

    await tap(tester, 'server-config-menu');
    await tap(tester, 'import-servers');
    expect(find.text('To add: 1'), findsOneWidget);
    expect(find.text('Duplicates to skip: 1'), findsOneWidget);
    await tap(tester, 'confirm-server-config');
    expect(find.text('https://new-nas.invalid:8920'), findsOneWidget);
    await tap(tester, 'confirm-server-origin');

    expect(importCalls, 1);
    expect(find.text('New NAS'), findsOneWidget);
  });

  testWidgets(
    'Web ServersSection shows quick origin authorization warning button',
    (tester) async {
      final authorizedOrigins = <String>{};
      final gateway = api((request) async {
        switch ((request.method, request.url.path)) {
          case ('GET', '/api/v1/servers'):
            return json([
              {
                'id': 's1',
                'name': 'Synced WebDAV',
                'type': 'webdav',
                'baseUrl': 'http://192.168.1.50:8080/dav',
                'username': 'alice',
                'authMode': 'account',
                'configured': true,
                'revision': 1,
                'userId': 'webdav',
                if (!authorizedOrigins.contains('http://192.168.1.50:8080'))
                  'needsOriginAuthorization': true,
              },
            ]);
          case ('POST', '/api/v1/servers/authorize'):
            final body = jsonDecode(request.body) as Map;
            final origin = Uri.parse(body['baseUrl'] as String).origin;
            if (body['confirmedOrigin'] == origin) {
              authorizedOrigins.add(origin);
            }
            return json({
              'origin': authorizedOrigins.contains(origin) ? null : origin,
            });
          default:
            return json({'error': 'notFound'}, 404);
        }
      });

      await openServers(tester, gateway, loadFromGateway: true);

      final warningBtn = find.byKey(
        const ValueKey('authorize-server-origin-s1'),
      );
      expect(warningBtn, findsOneWidget);

      await tap(tester, 'authorize-server-origin-s1');
      expect(find.text('http://192.168.1.50:8080'), findsOneWidget);
      await tap(tester, 'confirm-server-origin');

      expect(authorizedOrigins, contains('http://192.168.1.50:8080'));
      expect(warningBtn, findsNothing);
    },
  );

  test('late 401 cannot sign a user out of a newer session', () async {
    final oldResponse = Completer<http.Response>();
    final started = Completer<void>();
    var authenticated = false;
    final gateway = api(
      (request) async => switch (request.url.path) {
        '/api/v1/auth/session' => json({'authenticated': authenticated}),
        '/api/v1/auth/login' => json({'authenticated': authenticated = true}),
        '/api/v1/late' => () {
          started.complete();
          return oldResponse.future;
        }(),
        _ => json({'error': 'siteAuth'}, 401),
      },
    );
    final scope = ProviderContainer(
      overrides: [gatewayApiProvider.overrideWithValue(gateway)],
    );
    addTearDown(scope.dispose);
    expect(await scope.read(gatewayAuthProvider.future), isFalse);
    final late = gateway.request('GET', ['late']);
    final rejected = expectLater(late, throwsA(isA<GatewayFailure>()));
    await started.future;
    await scope.read(gatewayAuthProvider.notifier).login('site password');
    oldResponse.complete(json({'error': 'siteAuth'}, 401));
    await rejected;
    expect(scope.read(gatewayAuthProvider).value, isTrue);
    await expectLater(
      gateway.request('GET', ['expired']),
      throwsA(isA<GatewayFailure>()),
    );
    expect(scope.read(gatewayAuthProvider).value, isFalse);
  });
}
