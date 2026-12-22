import 'dart:convert';
import 'dart:io';

import 'package:sakuga_backend/src/app/gateway.dart';
import 'package:sakuga_backend/src/core/security/security.dart';
import 'package:sakuga_backend/src/features/metadata/metadata_service.dart';
import 'package:sakuga_media/data/metadata/metadata_models.dart';
import 'package:sakuga_media/data/metadata/metadata_provider.dart';
import 'package:test/test.dart';

class _StubMetadataProvider implements MetadataProvider {
  _StubMetadataProvider(this.posterUrl);

  final String posterUrl;
  int searchCount = 0;

  @override
  MetadataProviderKind get kind => MetadataProviderKind.bangumi;

  @override
  Future<List<MetadataSearchCandidate>> search(
    String query, {
    required MetadataMediaKind kind,
    int? year,
    String language = 'zh-CN',
    int limit = 8,
  }) async {
    searchCount++;
    return [
      MetadataSearchCandidate(
        provider: MetadataProviderKind.bangumi,
        externalId: '400602',
        mediaKind: kind,
        title: '葬送的芙莉莲',
        originalTitle: '葬送のフリーレン',
        year: 2023,
        posterUrl: posterUrl,
        overview: '勇者一行之后的故事',
        rating: 8.6,
      ),
    ];
  }

  @override
  Future<ScrapedEntity?> fetchEntity(
    String externalId, {
    required MetadataMediaKind kind,
    String language = 'zh-CN',
  }) async {
    final now = DateTime.now().toUtc();
    return ScrapedEntity(
      provider: MetadataProviderKind.bangumi,
      externalId: externalId,
      language: language,
      title: '葬送的芙莉莲',
      originalTitle: '葬送のフリーレン',
      overview: '勇者一行之后的故事',
      year: 2023,
      rating: 8.6,
      posterUrl: posterUrl,
      fetchedAt: now,
      expiresAt: now.add(const Duration(days: 30)),
    );
  }

  @override
  Future<List<ScrapedEpisode>> fetchEpisodes(
    String externalId, {
    required MetadataMediaKind kind,
    int? seasonNumber,
    String language = 'zh-CN',
  }) async => [
    ScrapedEpisode(
      provider: MetadataProviderKind.bangumi,
      externalId: externalId,
      seasonNumber: 1,
      episodeNumber: 1,
      title: '冒险的终点',
      fetchedAt: DateTime.now().toUtc(),
    ),
  ];
}

void main() {
  test('gateway metadata endpoints enforce security, persist settings, search/bind, and proxy artwork', () async {
    const siteOrigin = 'http://site.example';
    final posterBytes = <int>[0xFF, 0xD8, 0xFF, 0xE0, 0x01, 0x02];

    final imgServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => imgServer.close(force: true));
    imgServer.listen((req) async {
      if (req.uri.path == '/frieren.jpg') {
        req.response.headers.contentType = ContentType('image', 'jpeg');
        req.response.add(posterBytes);
      } else {
        req.response.statusCode = 404;
      }
      await req.response.close();
    });
    final posterUrl = 'http://127.0.0.1:${imgServer.port}/frieren.jpg';

    final dav = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => dav.close(force: true));
    dav.listen((req) async {
      final path = req.uri.path;
      if (req.method == 'PROPFIND') {
        req.response.statusCode = 207;
        req.response.headers.set(
          HttpHeaders.contentTypeHeader,
          'application/xml; charset=utf-8',
        );
        if (path == '/dav' || path == '/dav/') {
          req.response.write('''<?xml version="1.0" encoding="utf-8"?>
<d:multistatus xmlns:d="DAV:">
  <d:response><d:href>/dav/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
  <d:response><d:href>/dav/Frieren/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
</d:multistatus>''');
        } else if (path == '/dav/Frieren' || path == '/dav/Frieren/') {
          req.response.write('''<?xml version="1.0" encoding="utf-8"?>
<d:multistatus xmlns:d="DAV:">
  <d:response><d:href>/dav/Frieren/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
  <d:response><d:href>/dav/Frieren/S01E01.mkv</d:href><d:propstat><d:prop><d:resourcetype/></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
  <d:response><d:href>/dav/Frieren/S01E02.mkv</d:href><d:propstat><d:prop><d:resourcetype/></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
</d:multistatus>''');
        } else {
          req.response.statusCode = 404;
        }
        await req.response.close();
      } else {
        req.response.statusCode = 404;
        await req.response.close();
      }
    });

    final tempDir = await Directory.systemTemp.createTemp('sakuga-meta-gw-');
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
      allowedOrigins: [Uri.parse('http://127.0.0.1:${dav.port}')],
      allowLoopbackForTesting: true,
    );
    final stubProvider = _StubMetadataProvider(posterUrl);
    final metadataService = await MetadataService.open(
      encryptedStore: store,
      databasePath: '${tempDir.path}/metadata.sqlite3',
      bangumiOverride: stubProvider,
      extraAllowedImageOrigins: [Uri.parse('http://127.0.0.1:${imgServer.port}')],
      allowLoopbackForTesting: true,
    );
    final gateway = await Gateway.open(
      auth: auth,
      store: store,
      policy: policy,
      metadataService: metadataService,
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
    }) async {
      final req = await client.openUrl(
        method,
        Uri.parse('http://127.0.0.1:${gwServer.port}$path'),
      );
      req.headers.set('Origin', siteOrigin);
      if (cookie != null) req.headers.set(HttpHeaders.cookieHeader, cookie!);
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

    // 1. Login & verify metadata scraping is OFF by default.
    expect(
      (await call('POST', '/api/v1/auth/login', body: {'password': 'site'}))
          .status,
      200,
    );
    final initialSettings = await call('GET', '/api/v1/metadata/settings');
    expect(initialSettings.status, 200);
    expect((initialSettings.json as Map)['enabled'], isFalse);
    expect((initialSettings.json as Map)['hasTmdbToken'], isFalse);

    // 2. Reject SSRF / non-HTTPS / private IP proxy URLs.
    final badHttp = await call(
      'PUT',
      '/api/v1/metadata/settings',
      body: {'tmdbApiBaseUrl': 'http://192.168.1.10/3'},
    );
    expect(badHttp.status, 400);
    final badPrivate = await call(
      'PUT',
      '/api/v1/metadata/settings',
      body: {'tmdbApiBaseUrl': 'https://127.0.0.1/3'},
    );
    expect(badPrivate.status, 400);

    // 3. Save valid settings + masked token.
    final updated = await call(
      'PUT',
      '/api/v1/metadata/settings',
      body: {
        'enabled': true,
        'sourceMode': 'auto',
        'tmdbReadAccessToken': 'super-secret-tmdb-token',
        'tmdbApiBaseUrl': 'https://tmdb.example.net/3',
      },
    );
    expect(updated.status, 200);
    final updatedMap = updated.json as Map;
    expect(updatedMap['enabled'], isTrue);
    expect(updatedMap['hasTmdbToken'], isTrue);
    expect(updatedMap.containsKey('tmdbReadAccessToken'), isFalse);

    // 4. Add WebDAV server.
    final created = await call(
      'POST',
      '/api/v1/servers',
      body: {
        'name': 'My DAV',
        'type': 'webdav',
        'baseUrl': 'http://127.0.0.1:${dav.port}/dav',
      },
    );
    expect(created.status, 201);
    final serverId = (created.json as Map)['id'] as String;

    // 5. Manual search & binding -> proxies preview poster & enriches browse.
    final searchRes = await call(
      'POST',
      '/api/v1/servers/$serverId/metadata/search',
      body: {'query': 'Frieren', 'mediaKind': 'series'},
    );
    expect(searchRes.status, 200);
    final candidates = searchRes.json as List;
    expect(candidates, hasLength(1));
    final previewPoster = (candidates.first as Map)['posterUrl'] as String;
    expect(previewPoster, startsWith('/media/'));

    // Fetch proxied external poster via same-origin /media/...
    final proxiedPoster = await call('GET', previewPoster);
    expect(proxiedPoster.status, 200);
    expect(proxiedPoster.bytes, posterBytes);

    // Apply manual binding for /Frieren.
    final bindRes = await call(
      'PUT',
      '/api/v1/servers/$serverId/metadata/binding',
      body: {
        'path': '/Frieren',
        'provider': 'bangumi',
        'externalId': '400602',
        'mediaKind': 'series',
      },
    );
    expect(bindRes.status, 204);

    // Browse WebDAV root -> /Frieren now carries scraped Chinese title & proxied poster!
    final itemsRes = await call(
      'GET',
      '/api/v1/servers/$serverId/libraries/d:/items',
    );
    expect(itemsRes.status, 200);
    final items = ((itemsRes.json as Map)['items'] as List);
    expect(items, hasLength(1));
    final show = items.first as Map;
    expect(show['name'], '葬送的芙莉莲');
    expect((show['poster'] as Map?)?['url'], startsWith('/media/'));

    // Clear single-server cache endpoint succeeds and removes /Frieren binding.
    final clearServer = await call(
      'DELETE',
      '/api/v1/servers/$serverId/metadata/cache',
    );
    expect(clearServer.status, 204);
    final afterClearSettings = await call('GET', '/api/v1/metadata/settings');
    expect(((afterClearSettings.json as Map)['stats'] as Map)['bindings'], 0);

    // Clear binding -> succeeds idempotently.
    final clearBind = await call(
      'DELETE',
      '/api/v1/servers/$serverId/metadata/binding?path=%2FFrieren',
    );
    expect(clearBind.status, 204);

    // Clear cache endpoint succeeds.
    final clearCache = await call('DELETE', '/api/v1/metadata/cache');
    expect(clearCache.status, 204);
  });
}
