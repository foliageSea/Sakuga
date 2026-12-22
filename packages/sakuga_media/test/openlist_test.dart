import 'dart:convert';
import 'dart:io';

import 'package:sakuga_media/core/app_exception.dart';
import 'package:sakuga_media/data/media_server/media_models.dart';
import 'package:sakuga_media/data/media_server/server_config.dart';
import 'package:sakuga_media/data/media_server/server_profile.dart';
import 'package:sakuga_media/data/openlist/openlist_auth.dart';
import 'package:sakuga_media/data/openlist/openlist_client.dart';
import 'package:sakuga_media/data/openlist/openlist_protocol.dart';
import 'package:sakuga_media/data/webdav/webdav_protocol.dart';
import 'package:test/test.dart';

void main() {
  test('openlist_protocol parses envelopes, URIs, and Go http.Header maps', () {
    final base = Uri.parse('https://nas.example.com:5244/alist');
    expect(
      openListApiUri(base, '/api/fs/list').toString(),
      'https://nas.example.com:5244/alist/api/fs/list',
    );
    expect(
      openListDownloadUri(base, '/番剧/第01集.mkv', sign: 'abc=:0').toString(),
      'https://nas.example.com:5244/alist/d/%E7%95%AA%E5%89%A7/%E7%AC%AC01%E9%9B%86.mkv?sign=abc%3D%3A0',
    );
    expect(
      openListDownloadUri(
        base,
        '/Movies/Demo.mp4',
        sign: 's1',
        proxy: true,
      ).toString(),
      'https://nas.example.com:5244/alist/p/Movies/Demo.mp4?sign=s1',
    );

    expect(
      parseOpenListEnvelope({'code': 200, 'message': 'success', 'data': 42}),
      42,
    );
    expect(
      () => parseOpenListEnvelope({'code': 401, 'message': 'token expired'}),
      throwsA(
        isA<AppException>().having((e) => e.kind, 'kind', FailureKind.auth),
      ),
    );
    expect(
      () => parseOpenListEnvelope({'code': 404, 'message': 'object not found'}),
      throwsA(
        isA<AppException>().having(
          (e) => e.kind,
          'kind',
          FailureKind.invalidData,
        ),
      ),
    );
    expect(
      () => parseOpenListEnvelope({'code': 500, 'message': 'storage offline'}),
      throwsA(
        isA<AppException>().having((e) => e.kind, 'kind', FailureKind.server),
      ),
    );

    final headers = parseOpenListHeaders({
      'Referer': ['https://pan.example.com/'],
      'User-Agent': 'CloudClient/1.0',
      'Host': 'evil.example',
      'Range': 'bytes=0-1',
    });
    expect(headers, {
      'Referer': 'https://pan.example.com/',
      'User-Agent': 'CloudClient/1.0',
    });
  });

  test(
    'OpenListClient supports account/guest/token auth, pagination, native search + fallback, thumb fallback, NFO, custom CDN headers, and /p/ fallback',
    () async {
      const jwtToken = 'jwt-token-xyz';
      const staticToken = 'alist-static-perm-token';
      final videoBytes = List<int>.generate(512, (i) => i % 256);
      var guestEnabled = true;
      var searchEnabled = true;
      var failCdn = false;
      String? cdnSeenAuth;
      String? cdnSeenReferer;
      String? cdnSeenUa;
      var proxyFallbackHits = 0;

      // External CDN server simulating a cloud drive direct link (e.g. 115 / Aliyun).
      final cdn = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => cdn.close(force: true));
      cdn.listen((req) async {
        cdnSeenAuth = req.headers.value(HttpHeaders.authorizationHeader);
        cdnSeenReferer = req.headers.value('referer');
        cdnSeenUa = req.headers.value(HttpHeaders.userAgentHeader);
        if (failCdn) {
          req.response.statusCode = HttpStatus.forbidden;
          await req.response.close();
          return;
        }
        if (req.uri.path == '/cdn/ep01.mkv') {
          req.response.headers.contentType = ContentType('video', 'x-matroska');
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
        } else if (req.uri.path == '/cdn/ep01.chs.ass') {
          req.response.headers.contentType = ContentType('text', 'plain');
          req.response.write('[Script Info]\nTitle: Sub\n');
        } else {
          req.response.statusCode = HttpStatus.notFound;
        }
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
            'data': {'site_title': 'My OpenList', 'version': 'v4.0.0'},
          });
          await req.response.close();
          return;
        }

        if (path == '/api/auth/login') {
          final body = await readBody(req);
          if (body['username'] == 'admin' && body['password'] == 'pass123') {
            sendJson(req.response, {
              'code': 200,
              'message': 'success',
              'data': {'token': jwtToken},
            });
          } else {
            sendJson(req.response, {
              'code': 401,
              'message': 'password is incorrect',
              'data': null,
            });
          }
          await req.response.close();
          return;
        }

        final isAuthed = auth == jwtToken || auth == staticToken;
        if (path == '/api/me') {
          if (isAuthed) {
            sendJson(req.response, {
              'code': 200,
              'message': 'success',
              'data': {
                'id': 1,
                'username': auth == staticToken ? 'api-admin' : 'admin',
                'base_path': '/',
                'role': 2,
                'disabled': false,
              },
            });
          } else if (auth.isEmpty && guestEnabled) {
            sendJson(req.response, {
              'code': 200,
              'message': 'success',
              'data': {
                'id': 2,
                'username': 'guest',
                'base_path': '/',
                'role': 1,
                'disabled': false,
              },
            });
          } else {
            sendJson(req.response, {
              'code': 401,
              'message': 'guest user is disabled',
              'data': null,
            });
          }
          await req.response.close();
          return;
        }

        if (path == '/api/fs/list') {
          if (!isAuthed && !(auth.isEmpty && guestEnabled)) {
            sendJson(req.response, {
              'code': 401,
              'message': 'unauthorized',
              'data': null,
            });
            await req.response.close();
            return;
          }
          final body = await readBody(req);
          final dirPath = body['path'] as String? ?? '/';
          final page = body['page'] as int? ?? 1;
          if (dirPath == '/') {
            // Test multi-page listing even when per_page=0.
            if (page == 1) {
              sendJson(req.response, {
                'code': 200,
                'message': 'success',
                'data': {
                  'total': 2,
                  'content': [
                    {
                      'name': 'Frieren',
                      'size': 0,
                      'is_dir': true,
                      'modified': '2026-01-10T12:00:00Z',
                    },
                  ],
                },
              });
            } else {
              sendJson(req.response, {
                'code': 200,
                'message': 'success',
                'data': {
                  'total': 2,
                  'content': [
                    {
                      'name': 'Solo.mp4',
                      'size': 1024,
                      'is_dir': false,
                      'modified': '2026-01-12T12:00:00Z',
                      'sign': 'solo-sign',
                      'thumb': 'http://127.0.0.1:${cdn.port}/thumb/solo.jpg',
                    },
                  ],
                },
              });
            }
          } else if (dirPath == '/Frieren') {
            sendJson(req.response, {
              'code': 200,
              'message': 'success',
              'data': {
                'total': 5,
                'content': [
                  {
                    'name': 'tvshow.nfo',
                    'size': 80,
                    'is_dir': false,
                    'sign': 'nfo-sign',
                  },
                  {
                    'name': 'poster.jpg',
                    'size': 100,
                    'is_dir': false,
                    'sign': 'poster-sign',
                  },
                  {
                    'name': 'Ep01.mkv',
                    'size': videoBytes.length,
                    'is_dir': false,
                    'modified': '2026-01-11T10:00:00Z',
                    'sign': 'ep1-sign',
                  },
                  {
                    'name': 'Ep02.mkv',
                    'size': videoBytes.length,
                    'is_dir': false,
                    'modified': '2026-01-11T11:00:00Z',
                    'sign': 'ep2-sign',
                  },
                  {
                    'name': 'Ep01.chs.ass',
                    'size': 64,
                    'is_dir': false,
                    'sign': 'sub1-sign',
                  },
                ],
              },
            });
          } else {
            sendJson(req.response, {
              'code': 404,
              'message': 'object not found',
              'data': null,
            });
          }
          await req.response.close();
          return;
        }

        if (path == '/api/fs/get') {
          final body = await readBody(req);
          final targetPath = body['path'] as String? ?? '';
          if (targetPath == '/Frieren/Ep01.mkv') {
            sendJson(req.response, {
              'code': 200,
              'message': 'success',
              'data': {
                'name': 'Ep01.mkv',
                'size': videoBytes.length,
                'is_dir': false,
                'sign': 'ep1-fresh-sign',
                'raw_url': 'http://127.0.0.1:${cdn.port}/cdn/ep01.mkv',
                'header': {
                  'Referer': ['https://pan.example.com/'],
                  'User-Agent': 'PanClient/2.0',
                },
                'provider': '115',
                'related': [],
              },
            });
          } else if (targetPath == '/Frieren/Ep01.chs.ass') {
            sendJson(req.response, {
              'code': 200,
              'message': 'success',
              'data': {
                'name': 'Ep01.chs.ass',
                'size': 64,
                'is_dir': false,
                'sign': 'sub1-sign',
                'raw_url': 'http://127.0.0.1:${cdn.port}/cdn/ep01.chs.ass',
                'header': {'Referer': 'https://pan.example.com/'},
              },
            });
          } else {
            sendJson(req.response, {
              'code': 404,
              'message': 'not found',
              'data': null,
            });
          }
          await req.response.close();
          return;
        }

        if (path == '/api/fs/search') {
          if (!searchEnabled) {
            sendJson(req.response, {
              'code': 500,
              'message': 'search index is not enabled',
              'data': null,
            });
          } else {
            sendJson(req.response, {
              'code': 200,
              'message': 'success',
              'data': {
                'total': 1,
                'content': [
                  {
                    'parent': '/',
                    'name': 'Frieren',
                    'is_dir': true,
                    'size': 0,
                    'type': 1,
                  },
                ],
              },
            });
          }
          await req.response.close();
          return;
        }

        if (path == '/d/Frieren/tvshow.nfo') {
          req.response.write(
            '<tvshow><title>葬送的芙莉莲</title><year>2023</year></tvshow>',
          );
          await req.response.close();
          return;
        }

        if (path == '/p/Frieren/Ep01.mkv') {
          proxyFallbackHits++;
          req.response.headers.contentType = ContentType('video', 'x-matroska');
          req.response.add(videoBytes);
          await req.response.close();
          return;
        }

        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
      });

      // 1. Account login.
      final authService = OpenListAuthService();
      final authRes = await authService.authenticate(
        baseUrl: baseUrl,
        username: 'admin',
        password: 'pass123',
      );
      expect(authRes.accessToken, jwtToken);
      expect(authRes.userId, 'openlist:1');
      expect(authRes.serverName, 'My OpenList');
      expect(authRes.version, 'v4.0.0');

      // 2. Guest login works when enabled, fails when disabled.
      final guestRes = await authService.authenticate(baseUrl: baseUrl);
      expect(guestRes.accessToken, isEmpty);
      expect(guestRes.userId, 'openlist:2');

      guestEnabled = false;
      await expectLater(
        () => authService.authenticate(baseUrl: baseUrl),
        throwsA(
          isA<AppException>().having((e) => e.kind, 'kind', FailureKind.auth),
        ),
      );

      // 3. Static token probe & client.
      final probeRes = await OpenListProbe().probe(
        baseUrl,
        apiKey: staticToken,
      );
      expect(probeRes.name, 'My OpenList');

      final profile = ServerProfile(
        id: 'ol-1',
        name: 'My OpenList',
        baseUrl: baseUrl,
        type: MediaServerType.openlist,
        apiKey: staticToken,
      );
      expect(profile.usesAccount, isFalse);

      final client = OpenListClient(server: profile);
      final users = await client.users();
      expect(users.single.id, 'openlist:1');
      expect(users.single.name, 'api-admin');

      // 4. Paginated listing + NFO + Series classification + thumb fallback.
      final rootPage = await client.items(users.single.id, webDavRootId);
      expect(rootPage.totalRecordCount, 2);
      final series = rootPage.items.firstWhere(
        (i) => i.type == MediaType.series,
      );
      expect(series.name, '葬送的芙莉莲');
      expect(series.productionYear, 2023);
      expect(series.poster?.url(), contains('/d/Frieren/poster.jpg?sign=poster-sign'));

      final solo = rootPage.items.firstWhere((i) => i.type == MediaType.movie);
      expect(solo.name, 'Solo');
      expect(solo.poster?.url(), 'http://127.0.0.1:${cdn.port}/thumb/solo.jpg');

      // 5. Native search and BFS fallback.
      final nativeHits = await client.search(users.single.id, 'Frieren');
      expect(nativeHits.map((i) => i.name), ['葬送的芙莉莲']);

      searchEnabled = false;
      final bfsHits = await client.search(users.single.id, 'Solo');
      expect(bfsHits.map((i) => i.name), ['Solo']);

      // 6. Playback via loopback proxy: custom headers injected, auth stripped, Range seek works.
      final eps = await client.episodes(users.single.id, series.id);
      expect(eps.length, 2);
      final playback = await client.playbackSource(users.single.id, eps.first.id);
      addTearDown(() => client.stopTranscoding(playback.session));
      expect(playback.subtitles.length, 1);
      expect(playback.subtitles.single.language, 'zh');

      final httpClient = HttpClient();
      addTearDown(() => httpClient.close(force: true));

      final rangeReq = await httpClient.getUrl(Uri.parse(playback.url));
      rangeReq.headers.set(HttpHeaders.rangeHeader, 'bytes=10-19');
      final rangeRes = await rangeReq.close();
      final chunk = await rangeRes.fold<List<int>>([], (a, b) => a..addAll(b));
      expect(rangeRes.statusCode, HttpStatus.partialContent);
      expect(chunk, videoBytes.sublist(10, 20));
      expect(cdnSeenAuth, isNull);
      expect(cdnSeenReferer, 'https://pan.example.com/');
      expect(cdnSeenUa, 'PanClient/2.0');

      // Subtitle proxying works too.
      final subReq = await httpClient.getUrl(
        Uri.parse(playback.subtitles.single.url),
      );
      final subRes = await subReq.close();
      final subText = await utf8.decoder.bind(subRes).join();
      expect(subRes.statusCode, HttpStatus.ok);
      expect(subText, contains('[Script Info]'));

      // 7. When CDN fails (403), proxy automatically falls back to /p/<path>?sign=...
      failCdn = true;
      final fbReq = await httpClient.getUrl(Uri.parse(playback.url));
      final fbRes = await fbReq.close();
      final fbBytes = await fbRes.fold<List<int>>([], (a, b) => a..addAll(b));
      expect(fbRes.statusCode, HttpStatus.ok);
      expect(fbBytes, videoBytes);
      expect(proxyFallbackHits, 1);
    },
  );

  test(
    'ServerConfig exports and imports OpenList account, guest, and static token modes',
    () {
      const account = ServerProfile(
        id: 'ol-acc',
        name: 'OL Account',
        baseUrl: 'https://alist.example.com',
        type: MediaServerType.openlist,
        username: 'admin',
        userId: 'openlist:1',
        accessToken: 'jwt-secret',
        webDavMetadataMode: WebDavMetadataMode.auto,
      );
      const guest = ServerProfile(
        id: 'ol-guest',
        name: 'OL Guest',
        baseUrl: 'http://192.168.1.2:5244',
        type: MediaServerType.openlist,
        userId: 'openlist:2',
        webDavMetadataMode: WebDavMetadataMode.bangumi,
      );
      const token = ServerProfile(
        id: 'ol-token',
        name: 'OL Token',
        baseUrl: 'https://alist2.example.com',
        type: MediaServerType.openlist,
        apiKey: 'perm-static-token',
        webDavMetadataMode: WebDavMetadataMode.tmdb,
      );

      expect(account.usesAccount, isTrue);
      expect(guest.usesAccount, isTrue);
      expect(token.usesAccount, isFalse);

      final redacted = ServerConfig.decode(
        ServerConfig.encode([account, guest, token], includeCredentials: false),
      );
      expect(redacted.length, 3);
      expect(redacted[0].usesAccount, isTrue);
      expect(redacted[0].username, 'admin');
      expect(redacted[0].accessToken, isEmpty);
      expect(redacted[0].webDavMetadataMode, WebDavMetadataMode.auto);

      expect(redacted[1].usesAccount, isTrue);
      expect(redacted[1].username, isEmpty);
      expect(redacted[1].userId, 'openlist:2');
      expect(redacted[1].webDavMetadataMode, WebDavMetadataMode.bangumi);

      expect(redacted[2].usesAccount, isFalse);
      expect(redacted[2].apiKey, isEmpty);
      expect(redacted[2].webDavMetadataMode, WebDavMetadataMode.tmdb);

      final full = ServerConfig.decode(
        ServerConfig.encode([account, guest, token], includeCredentials: true),
      );
      expect(full[0].accessToken, 'jwt-secret');
      expect(full[2].apiKey, 'perm-static-token');
      expect(full[2].usesAccount, isFalse);

      // Rejects contradictory apiKey + username in backup JSON.
      final badJson = utf8.encode(
        jsonEncode({
          'format': 'sakuga-server-config',
          'version': 1,
          'servers': [
            {
              'name': 'Bad',
              'type': 'openlist',
              'baseUrl': 'http://192.168.1.2:5244',
              'username': 'admin',
              'apiKey': 'token',
            },
          ],
        }),
      );
      expect(() => ServerConfig.decode(badJson), throwsFormatException);
    },
  );
}
