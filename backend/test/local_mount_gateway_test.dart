import 'dart:convert';
import 'dart:io';

import 'package:sakuga_backend/src/app/gateway.dart';
import 'package:sakuga_backend/src/core/security/security.dart';
import 'package:test/test.dart';

void main() {
  test(
    'Gateway local mount: whitelist, Range 206 stream, SRT->VTT, Sync export & Bearer remote access',
    () async {
      final temp = await Directory.systemTemp.createTemp('sakuga_gw_local_');
      final mediaRoot = await Directory(
        '${temp.path}${Platform.pathSeparator}media',
      ).create();
      final outsideDir = await Directory(
        '${temp.path}${Platform.pathSeparator}outside',
      ).create();
      final moviesDir = await Directory(
        '${mediaRoot.path}${Platform.pathSeparator}Movies',
      ).create();

      final videoBytes = List<int>.generate(1024, (i) => i % 251);
      await File(
        '${moviesDir.path}${Platform.pathSeparator}Demo.2026.mkv',
      ).writeAsBytes(videoBytes);
      await File(
        '${moviesDir.path}${Platform.pathSeparator}Demo.2026.zh.srt',
      ).writeAsString('1\n00:00:01,000 --> 00:00:03,500\n你好 Sakuga\n');
      await File(
        '${moviesDir.path}${Platform.pathSeparator}poster.jpg',
      ).writeAsBytes([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46]);

      final keyFile = File('${temp.path}${Platform.pathSeparator}storage.key');
      await keyFile.writeAsString(base64Encode(List.filled(32, 7)));

      final store = await EncryptedStore.open(
        databasePath: '${temp.path}${Platform.pathSeparator}sakuga.sqlite3',
        keyFile: keyFile.path,
      );
      final auth = SiteAuth.fromPassword(
        password: 'test-password-1234',
        publicOrigin: null,
      );
      final gateway = await Gateway.open(
        auth: auth,
        store: store,
        policy: OutboundPolicy(
          allowedOrigins: const [],
          allowLoopbackForTesting: true,
        ),
        localMediaRoots: [mediaRoot.path],
        metadataDatabasePath:
            '${temp.path}${Platform.pathSeparator}metadata.sqlite3',
      );
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen(gateway.handle);
      final origin = 'http://127.0.0.1:${server.port}';
      final client = HttpClient();

      try {
        Future<HttpClientResponse> req(
          String method,
          String path, {
          String? cookie,
          String? bearer,
          Object? jsonBody,
          Map<String, String> headers = const {},
        }) async {
          final request = await client.openUrl(method, Uri.parse('$origin$path'));
          request.followRedirects = false;
          if (cookie != null) request.headers.set('cookie', cookie);
          if (bearer != null) {
            request.headers.set('authorization', 'Bearer $bearer');
          } else {
            request.headers.set('origin', origin);
          }
          headers.forEach(request.headers.set);
          if (jsonBody != null) {
            request.headers.contentType = ContentType.json;
            request.write(jsonEncode(jsonBody));
          }
          return request.close();
        }

        // 1. Login as Web admin
        final loginRes = await req(
          'POST',
          '/api/v1/auth/login',
          jsonBody: {'password': 'test-password-1234'},
        );
        expect(loginRes.statusCode, 200);
        await loginRes.drain<void>();
        final cookie = loginRes.cookies.map((c) => '${c.name}=${c.value}').join('; ');

        // 2. GET /api/v1/local-roots
        final rootsRes = await req('GET', '/api/v1/local-roots', cookie: cookie);
        expect(rootsRes.statusCode, 200);
        final rootsJson =
            jsonDecode(await utf8.decoder.bind(rootsRes).join())
                as Map<String, dynamic>;
        expect(rootsJson['enabled'], isTrue);
        expect(rootsJson['roots'], hasLength(1));

        // 3. Reject creating local mount outside allowed roots
        final badRes = await req(
          'POST',
          '/api/v1/servers',
          cookie: cookie,
          jsonBody: {
            'name': 'Outside',
            'type': 'local',
            'baseUrl': outsideDir.path,
            'authMode': 'account',
          },
        );
        expect(badRes.statusCode, anyOf(400, 403));
        await badRes.drain<void>();

        // 4. Create valid local mount
        final createRes = await req(
          'POST',
          '/api/v1/servers',
          cookie: cookie,
          jsonBody: {
            'name': 'NAS Local',
            'type': 'local',
            'baseUrl': mediaRoot.path,
            'authMode': 'account',
            'directoryLibraries': [
              {'path': '/Movies', 'name': '电影'},
            ],
          },
        );
        expect(createRes.statusCode, 201);
        final created =
            jsonDecode(await utf8.decoder.bind(createRes).join())
                as Map<String, dynamic>;
        final serverId = created['id'] as String;
        expect(created['type'], 'local');
        expect(created['configured'], isTrue);

        // 5. Issue a Sync Bearer token (simulating a connected Native client)
        final tokenRes = await req(
          'POST',
          '/api/v1/sync/tokens',
          cookie: cookie,
          jsonBody: {'deviceName': 'TestPhone'},
        );
        expect(tokenRes.statusCode, 201);
        final tokenJson =
            jsonDecode(await utf8.decoder.bind(tokenRes).join())
                as Map<String, dynamic>;
        final bearer = tokenJson['token'] as String;
        final tokenId = (tokenJson['device'] as Map<String, dynamic>)['id'] as String;

        // 6. Sync exchange exports local mount with gatewayServerId + gatewayInstanceId
        //    and ignores any client-pushed local mount attempt
        final syncRes = await req(
          'POST',
          '/api/v1/sync/exchange',
          bearer: bearer,
          jsonBody: {
            'sinceVersion': 0,
            'syncServers': true,
            'syncCredentials': false,
            'syncProgress': true,
            'syncMetadataBindings': false,
            'servers': [
              {
                'syncKey': 'local|account|%2Fetc|',
                'updatedAtMs': 9999999999999,
                'deleted': false,
                'profile': {
                  'name': 'Evil',
                  'type': 'local',
                  'baseUrl': '/etc',
                  'authMode': 'account',
                },
              },
            ],
            'progress': [],
            'metadataBindings': [],
          },
        );
        expect(syncRes.statusCode, 200);
        final syncJson =
            jsonDecode(await utf8.decoder.bind(syncRes).join())
                as Map<String, dynamic>;
        final syncedServers = (syncJson['servers'] as List).cast<Map<String, dynamic>>();
        expect(syncedServers, hasLength(1));
        final syncedProfile = syncedServers.single['profile'] as Map<String, dynamic>;
        expect(syncedProfile['type'], 'local');
        expect(syncedProfile['gatewayServerId'], serverId);
        expect(syncedProfile['gatewayInstanceId'], gateway.instanceId);

        // 7. Bearer token cannot perform web-only admin mutations (POST /api/v1/servers -> 401)
        final forbiddenAdmin = await req(
          'POST',
          '/api/v1/servers',
          bearer: bearer,
          jsonBody: {'name': 'X', 'type': 'local', 'baseUrl': mediaRoot.path},
        );
        expect(forbiddenAdmin.statusCode, 401);
        await forbiddenAdmin.drain<void>();

        // 8. Bearer token CAN browse libraries, items, open playback, and stream Range 206 + VTT subtitle!
        final libsRes = await req(
          'GET',
          '/api/v1/servers/$serverId/libraries',
          bearer: bearer,
        );
        expect(libsRes.statusCode, 200);
        final libs = (jsonDecode(await utf8.decoder.bind(libsRes).join()) as List)
            .cast<Map<String, dynamic>>();
        expect(libs.single['name'], '电影');
        final libId = libs.single['id'] as String;

        final itemsRes = await req(
          'GET',
          '/api/v1/servers/$serverId/libraries/$libId/items',
          bearer: bearer,
        );
        expect(itemsRes.statusCode, 200);
        final itemsPage =
            jsonDecode(await utf8.decoder.bind(itemsRes).join())
                as Map<String, dynamic>;
        final items = (itemsPage['items'] as List).cast<Map<String, dynamic>>();
        expect(items, hasLength(1));
        final itemId = items.single['id'] as String;

        final playRes = await req(
          'POST',
          '/api/v1/servers/$serverId/items/$itemId/playback',
          bearer: bearer,
          jsonBody: {},
        );
        expect(playRes.statusCode, 200);
        final playJson =
            jsonDecode(await utf8.decoder.bind(playRes).join())
                as Map<String, dynamic>;
        final mediaPath = playJson['url'] as String;
        expect(mediaPath, startsWith('/media/'));
        final subtitles = (playJson['subtitles'] as List).cast<Map<String, dynamic>>();
        expect(subtitles, hasLength(1));
        final subPath = subtitles.single['url'] as String;

        // Stream Range 206
        final rangeRes = await req(
          'GET',
          mediaPath,
          bearer: bearer,
          headers: {'range': 'bytes=10-19'},
        );
        expect(rangeRes.statusCode, 206);
        expect(rangeRes.headers.value('content-range'), 'bytes 10-19/1024');
        final chunk = await rangeRes.fold<List<int>>(<int>[], (a, b) => a..addAll(b));
        expect(chunk, videoBytes.sublist(10, 20));

        // Fetch converted WebVTT subtitle
        final subRes = await req('GET', subPath, bearer: bearer);
        expect(subRes.statusCode, 200);
        final vtt = await utf8.decoder.bind(subRes).join();
        expect(vtt, contains('WEBVTT'));
        expect(vtt, contains('你好 Sakuga'));

        // 9. Revoking sync token immediately invalidates its media handle!
        final revokeRes = await req(
          'DELETE',
          '/api/v1/sync/tokens/$tokenId',
          cookie: cookie,
        );
        expect(revokeRes.statusCode, 204);
        await revokeRes.drain<void>();

        final afterRevoke = await req('GET', mediaPath, bearer: bearer);
        expect(afterRevoke.statusCode, 401);
        await afterRevoke.drain<void>();
      } finally {
        client.close(force: true);
        await server.close(force: true);
        await gateway.close();
        await store.close();
        if (await temp.exists()) await temp.delete(recursive: true);
      }
    },
  );
}
