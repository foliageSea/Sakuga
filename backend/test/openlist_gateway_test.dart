import 'dart:convert';
import 'dart:io';

import 'package:sakuga_backend/src/app/gateway.dart';
import 'package:sakuga_backend/src/core/security/security.dart';
import 'package:test/test.dart';

void main() {
  test(
    'gateway supports OpenList account/guest/token auth, browsing, metadata endpoints, and SSRF-safe /p/ playback fallback',
    () async {
      const siteOrigin = 'http://site.example';
      const jwtToken = 'gw-openlist-jwt';
      const staticToken = 'gw-openlist-static';
      final videoBytes = List<int>.generate(256, (i) => i);
      var proxyVideoHits = 0;
      var proxySubHits = 0;

      // Unauthorized third-party CDN origin (NOT in gateway OutboundPolicy).
      final blockedCdn = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => blockedCdn.close(force: true));
      var cdnHits = 0;
      blockedCdn.listen((req) async {
        cdnHits++;
        req.response.statusCode = HttpStatus.ok;
        await req.response.close();
      });

      final openlist = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => openlist.close(force: true));
      final baseUrl = 'http://127.0.0.1:${openlist.port}';

      Future<Map<String, dynamic>> readBody(HttpRequest req) async {
        final raw = await utf8.decoder.bind(req).join();
        return raw.isEmpty
            ? <String, dynamic>{}
            : jsonDecode(raw) as Map<String, dynamic>;
      }

      void sendJson(HttpResponse res, Map<String, Object?> payload) {
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode(payload));
      }

      openlist.listen((req) async {
        final auth = req.headers.value(HttpHeaders.authorizationHeader) ?? '';
        final path = req.uri.path;

        if (path == '/api/public/settings') {
          sendJson(req.response, {
            'code': 200,
            'message': 'success',
            'data': {'site_title': 'Gateway OpenList', 'version': 'v4.0.0'},
          });
          await req.response.close();
          return;
        }
        if (path == '/api/auth/login') {
          final body = await readBody(req);
          if (body['username'] == 'alice' && body['password'] == 'secret') {
            sendJson(req.response, {
              'code': 200,
              'message': 'success',
              'data': {'token': jwtToken},
            });
          } else {
            sendJson(req.response, {
              'code': 401,
              'message': 'invalid credentials',
              'data': null,
            });
          }
          await req.response.close();
          return;
        }
        final authed = auth == jwtToken || auth == staticToken;
        if (path == '/api/me') {
          sendJson(req.response, {
            'code': 200,
            'message': 'success',
            'data': {
              'id': authed ? 1 : 2,
              'username': auth == staticToken
                  ? 'static-user'
                  : (auth == jwtToken ? 'alice' : 'guest'),
              'disabled': false,
            },
          });
          await req.response.close();
          return;
        }
        if (path == '/api/fs/list') {
          final body = await readBody(req);
          final dirPath = body['path'] as String? ?? '/';
          if (dirPath == '/') {
            sendJson(req.response, {
              'code': 200,
              'message': 'success',
              'data': {
                'total': 1,
                'content': [
                  {'name': 'Movies', 'is_dir': true, 'size': 0},
                ],
              },
            });
          } else if (dirPath == '/Movies') {
            sendJson(req.response, {
              'code': 200,
              'message': 'success',
              'data': {
                'total': 4,
                'content': [
                  {
                    'name': 'Demo.mp4',
                    'is_dir': false,
                    'size': videoBytes.length,
                    'sign': 'demo-sign',
                  },
                  {
                    'name': 'Demo.en.vtt',
                    'is_dir': false,
                    'size': 40,
                    'sign': 'sub-sign',
                  },
                  {
                    'name': 'poster.jpg',
                    'is_dir': false,
                    'size': 6,
                    'sign': 'poster-sign',
                  },
                  {
                    'name': 'movie.nfo',
                    'is_dir': false,
                    'size': 64,
                    'sign': 'nfo-sign',
                  },
                ],
              },
            });
          } else {
            sendJson(req.response, {'code': 404, 'message': 'not found'});
          }
          await req.response.close();
          return;
        }
        if (path == '/api/fs/get') {
          final body = await readBody(req);
          if (body['path'] == '/Movies/Demo.mp4') {
            // Returns a cross-origin CDN raw_url; gateway MUST fall back to same-origin /p/.
            sendJson(req.response, {
              'code': 200,
              'message': 'success',
              'data': {
                'name': 'Demo.mp4',
                'is_dir': false,
                'size': videoBytes.length,
                'sign': 'demo-sign',
                'raw_url': 'http://127.0.0.1:${blockedCdn.port}/cdn/Demo.mp4',
              },
            });
          } else {
            sendJson(req.response, {'code': 404, 'message': 'not found'});
          }
          await req.response.close();
          return;
        }
        if (path == '/p/Movies/movie.nfo') {
          req.response.write(
            '<movie><title>OpenList Film</title><year>2026</year></movie>',
          );
          await req.response.close();
          return;
        }
        if (path == '/p/Movies/poster.jpg') {
          req.response.headers.contentType = ContentType('image', 'jpeg');
          req.response.add([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10]);
          await req.response.close();
          return;
        }
        if (path == '/p/Movies/Demo.en.vtt') {
          proxySubHits++;
          req.response.headers.contentType = ContentType('text', 'vtt');
          req.response.write('WEBVTT\n\n00:00:00.000 --> 00:00:01.000\nHi\n');
          await req.response.close();
          return;
        }
        if (path == '/p/Movies/Demo.mp4') {
          proxyVideoHits++;
          req.response.headers.contentType = ContentType('video', 'mp4');
          final range = req.headers.value(HttpHeaders.rangeHeader);
          if (range != null && range.startsWith('bytes=')) {
            final parts = range.substring(6).split('-');
            final start = int.parse(parts[0]);
            final end = parts[1].isEmpty
                ? videoBytes.length - 1
                : int.parse(parts[1]);
            req.response.statusCode = HttpStatus.partialContent;
            req.response.headers.set(
              HttpHeaders.contentRangeHeader,
              'bytes $start-$end/${videoBytes.length}',
            );
            req.response.add(videoBytes.sublist(start, end + 1));
          } else {
            req.response.add(videoBytes);
          }
          await req.response.close();
          return;
        }
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
      });

      final tempDir = await Directory.systemTemp.createTemp('sakuga-ol-gw-');
      addTearDown(() => tempDir.delete(recursive: true));
      final keyFile = File('${tempDir.path}/key')
        ..writeAsStringSync(base64Encode(List<int>.filled(32, 9)));
      final passwordFile = File('${tempDir.path}/password')
        ..writeAsStringSync('site');
      final store = await EncryptedStore.open(
        databasePath: '${tempDir.path}/state.db',
        keyFile: keyFile.path,
      );
      addTearDown(store.close);
      final auth = await SiteAuth.fromPasswordFile(
        passwordFile: passwordFile.path,
        publicOrigin: Uri.parse(siteOrigin),
      );
      final policy = OutboundPolicy(
        allowedOrigins: [Uri.parse(baseUrl)],
        allowLoopbackForTesting: true,
      );
      final gateway = await Gateway.open(
        auth: auth,
        store: store,
        policy: policy,
      );
      addTearDown(gateway.close);

      final gwServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => gwServer.close(force: true));
      gwServer.listen(gateway.handle);

      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      String? cookie;

      Future<({int status, Object? json, List<int> bytes})> call(
        String method,
        String path, {
        Object? body,
        Map<String, String> headers = const {},
      }) async {
        final req = await client.openUrl(
          method,
          Uri.parse('http://127.0.0.1:${gwServer.port}$path'),
        );
        req.headers.set('Origin', siteOrigin);
        if (cookie != null) req.headers.set(HttpHeaders.cookieHeader, cookie!);
        headers.forEach(req.headers.set);
        if (body != null) {
          req.headers.contentType = ContentType.json;
          req.write(jsonEncode(body));
        }
        final res = await req.close();
        if (res.cookies.isNotEmpty) {
          cookie = '${res.cookies.first.name}=${res.cookies.first.value}';
        }
        final bytes = await res.fold<List<int>>([], (a, b) => a..addAll(b));
        Object? decoded;
        if (bytes.isNotEmpty &&
            (res.headers.contentType?.mimeType.contains('json') ?? false)) {
          decoded = jsonDecode(utf8.decode(bytes));
        }
        return (status: res.statusCode, json: decoded, bytes: bytes);
      }

      // 1. Login to gateway.
      expect(
        (await call('POST', '/api/v1/auth/login', body: {'password': 'site'}))
            .status,
        200,
      );

      // 2. Save OpenList server with account login + metadata mode.
      final created = await call(
        'POST',
        '/api/v1/servers',
        body: {
          'name': 'Home OpenList',
          'type': 'openlist',
          'baseUrl': baseUrl,
          'authMode': 'account',
          'username': 'alice',
          'password': 'secret',
          'webDavMetadataMode': 'auto',
        },
      );
      expect(created.status, 201);
      final serverRecord = created.json as Map<String, dynamic>;
      final serverId = serverRecord['id'] as String;
      expect(serverRecord['type'], 'openlist');
      expect(serverRecord['webDavMetadataMode'], 'auto');
      expect(serverRecord['userId'], 'openlist:1');

      // 3. Also verify static token mode (no userId selection needed) and guest mode.
      final tokenCreated = await call(
        'POST',
        '/api/v1/servers',
        body: {
          'name': 'Token OpenList',
          'type': 'openlist',
          'baseUrl': baseUrl,
          'authMode': 'apiKey',
          'apiKey': staticToken,
        },
      );
      expect(tokenCreated.status, 201);
      expect((tokenCreated.json as Map<String, dynamic>)['authMode'], 'apiKey');

      final guestCreated = await call(
        'POST',
        '/api/v1/servers',
        body: {
          'name': 'Guest OpenList',
          'type': 'openlist',
          'baseUrl': baseUrl,
          'authMode': 'account',
          'username': '',
          'password': '',
        },
      );
      expect(guestCreated.status, 201);
      expect(
        (guestCreated.json as Map<String, dynamic>)['userId'],
        'openlist:2',
      );

      // 4. Browse root -> movie item with NFO & same-origin proxied poster.
      final libs = await call('GET', '/api/v1/servers/$serverId/libraries');
      expect(libs.status, 200);
      final rootId = ((libs.json as List).single as Map)['id'] as String;

      final rootItems = await call(
        'GET',
        '/api/v1/servers/$serverId/libraries/$rootId/items',
      );
      expect(rootItems.status, 200);
      final items = (rootItems.json as Map)['items'] as List;
      expect(items.length, 1);
      final movie = items.single as Map<String, dynamic>;
      expect(movie['name'], 'OpenList Film');
      final posterUrl = (movie['poster'] as Map)['url'] as String;
      expect(posterUrl, startsWith('/media/'));
      final posterRes = await call('GET', posterUrl);
      expect(posterRes.status, 200);
      expect(posterRes.bytes, [0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10]);

      // 5. Playback falls back to same-origin /p/ (never dials blocked third-party CDN).
      final playback = await call(
        'POST',
        '/api/v1/servers/$serverId/items/${movie['id']}/playback',
        body: <String, Object?>{},
      );
      expect(playback.status, 200);
      final pbJson = playback.json as Map<String, dynamic>;
      final streamUrl = pbJson['url'] as String;
      expect(streamUrl, startsWith('/media/'));

      final rangeRes = await call(
        'GET',
        streamUrl,
        headers: {'Range': 'bytes=0-15'},
      );
      expect(rangeRes.status, 206);
      expect(rangeRes.bytes, videoBytes.sublist(0, 16));
      expect(proxyVideoHits, 1);
      expect(cdnHits, 0);

      final subs = pbJson['subtitles'] as List;
      expect(subs.length, 1);
      final subRes = await call('GET', (subs.single as Map)['url'] as String);
      expect(subRes.status, 200);
      expect(utf8.decode(subRes.bytes), contains('WEBVTT'));
      expect(proxySubHits, 1);

      // 6. Metadata cache endpoint works for OpenList server.
      final clearMeta = await call(
        'DELETE',
        '/api/v1/servers/$serverId/metadata/cache',
      );
      expect(clearMeta.status, 204);
    },
  );
}
