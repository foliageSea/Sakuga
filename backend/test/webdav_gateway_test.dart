import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:sakuga_backend/src/app/gateway.dart';
import 'package:sakuga_backend/src/core/security/security.dart';
import 'package:test/test.dart';

void main() {
  test('gateway supports WebDAV add/test/browse/artwork/playback/subtitles with Digest auth', () async {
    const siteOrigin = 'http://site.example';
    const realm = 'GatewayDAV';
    const nonce = 'gw-nonce-1';
    final videoBytes = List<int>.generate(256, (i) => i);

    final dav = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => dav.close(force: true));
    final davBaseUrl = 'http://127.0.0.1:${dav.port}/dav';

    bool verifyDigest(HttpRequest req) {
      final header = req.headers.value(HttpHeaders.authorizationHeader) ?? '';
      if (!header.startsWith('Digest ')) return false;
      final params = <String, String>{};
      for (final m in RegExp(r'''([a-zA-Z0-9_-]+)=("([^"]*)"|([^,\s]+))''')
          .allMatches(header.substring(7))) {
        params[m.group(1)!] = m.group(3) ?? m.group(4) ?? '';
      }
      if (params['username'] != 'alice' || params['nonce'] != nonce) {
        return false;
      }
      String h(String s) => md5.convert(utf8.encode(s)).toString();
      final ha1 = h('alice:$realm:secret');
      final ha2 = h('${req.method}:${params['uri']}');
      final expected = h(
        '$ha1:$nonce:${params['nc']}:${params['cnonce']}:auth:$ha2',
      );
      return params['response'] == expected;
    }

    dav.listen((req) async {
      if (!verifyDigest(req)) {
        req.response.statusCode = HttpStatus.unauthorized;
        req.response.headers.set(
          HttpHeaders.wwwAuthenticateHeader,
          'Digest realm="$realm", qop="auth", nonce="$nonce", algorithm=MD5',
        );
        await req.response.close();
        return;
      }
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
  <d:response><d:href>/dav/Movies/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
</d:multistatus>''');
        } else if (path == '/dav/Movies' || path == '/dav/Movies/') {
          req.response.write('''<?xml version="1.0" encoding="utf-8"?>
<d:multistatus xmlns:d="DAV:">
  <d:response><d:href>/dav/Movies/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
  <d:response><d:href>/dav/Movies/Demo.mp4</d:href><d:propstat><d:prop><d:resourcetype/><d:getcontentlength>${videoBytes.length}</d:getcontentlength></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
  <d:response><d:href>/dav/Movies/Demo.en.vtt</d:href><d:propstat><d:prop><d:resourcetype/><d:getcontentlength>40</d:getcontentlength></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
  <d:response><d:href>/dav/Movies/poster.jpg</d:href><d:propstat><d:prop><d:resourcetype/><d:getcontentlength>6</d:getcontentlength></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
  <d:response><d:href>/dav/Movies/movie.nfo</d:href><d:propstat><d:prop><d:resourcetype/><d:getcontentlength>64</d:getcontentlength></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
</d:multistatus>''');
        } else {
          req.response.statusCode = 404;
        }
        await req.response.close();
        return;
      }
      if (req.method == 'GET') {
        if (path == '/dav/Movies/movie.nfo') {
          req.response.write('<movie><title>Demo Film</title><year>2025</year></movie>');
        } else if (path == '/dav/Movies/poster.jpg') {
          req.response.headers.contentType = ContentType('image', 'jpeg');
          req.response.add([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10]);
        } else if (path == '/dav/Movies/Demo.en.vtt') {
          req.response.headers.contentType = ContentType('text', 'vtt');
          req.response.write('WEBVTT\n\n00:00:00.000 --> 00:00:01.000\nHi\n');
        } else if (path == '/dav/Movies/Demo.mp4') {
          req.response.headers.contentType = ContentType('video', 'mp4');
          final range = req.headers.value(HttpHeaders.rangeHeader);
          if (range != null && range.startsWith('bytes=')) {
            final parts = range.substring(6).split('-');
            final start = int.parse(parts[0]);
            final end = parts[1].isEmpty ? videoBytes.length - 1 : int.parse(parts[1]);
            req.response.statusCode = HttpStatus.partialContent;
            req.response.headers.set(
              HttpHeaders.contentRangeHeader,
              'bytes $start-$end/${videoBytes.length}',
            );
            req.response.add(videoBytes.sublist(start, end + 1));
          } else {
            req.response.add(videoBytes);
          }
        } else {
          req.response.statusCode = 404;
        }
        await req.response.close();
      }
    });

    final tempDir = await Directory.systemTemp.createTemp('sakuga-webdav-gw-');
    addTearDown(() => tempDir.delete(recursive: true));
    final keyFile = File('${tempDir.path}/key')
      ..writeAsStringSync(base64Encode(List<int>.filled(32, 7)));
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
    final gateway = await Gateway.open(auth: auth, store: store, policy: policy);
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
      (await call('POST', '/api/v1/auth/login', body: {'password': 'site'})).status,
      200,
    );

    // 2. Test & save WebDAV server.
    final payload = {
      'name': 'Home DAV',
      'type': 'webdav',
      'baseUrl': davBaseUrl,
      'authMode': 'account',
      'username': 'alice',
      'password': 'secret',
    };
    expect((await call('POST', '/api/v1/servers/test', body: payload)).status, 200);
    final created = await call('POST', '/api/v1/servers', body: payload);
    expect(created.status, 201);
    final serverId = (created.json as Map)['id'] as String;

    // 3. Browse root -> Movies folder is auto-recognized as Movie ("Demo Film").
    final libs = await call('GET', '/api/v1/servers/$serverId/libraries');
    expect(libs.status, 200);
    final rootId = ((libs.json as List).single as Map)['id'] as String;

    final rootItems = await call(
      'GET',
      '/api/v1/servers/$serverId/libraries/$rootId/items',
    );
    expect(rootItems.status, 200);
    final movie = ((rootItems.json as Map)['items'] as List).single as Map;
    expect(movie['type'], 'movie');
    expect(movie['name'], 'Demo Film');
    expect(movie['productionYear'], 2025);

    // 4. Fetch proxied poster image via gateway.
    final posterUrl = (movie['poster'] as Map)['url'] as String;
    final posterRes = await call('GET', posterUrl);
    expect(posterRes.status, 200);
    expect(posterRes.bytes, [0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10]);

    // 5. Start playback and fetch proxied Range video + VTT subtitle.
    final pb = await call(
      'POST',
      '/api/v1/servers/$serverId/items/${movie['id']}/playback',
      body: const {},
    );
    expect(pb.status, 200);
    final pbJson = pb.json as Map;
    final streamRes = await call(
      'GET',
      pbJson['url'] as String,
      headers: const {'Range': 'bytes=0-15'},
    );
    expect(streamRes.status, 206);
    expect(streamRes.bytes, videoBytes.sublist(0, 16));

    final subs = pbJson['subtitles'] as List;
    expect(subs.length, 1);
    final subRes = await call('GET', (subs.single as Map)['url'] as String);
    expect(subRes.status, 200);
    expect(utf8.decode(subRes.bytes), contains('Hi'));

    // 6. List subdirectories via draft endpoint and saved-server endpoint.
    final draftDirs = await call(
      'POST',
      '/api/v1/servers/directories',
      body: {...payload, 'path': '/'},
    );
    expect(draftDirs.status, 200);
    expect(
      ((draftDirs.json as Map)['entries'] as List).map((e) => (e as Map)['path']),
      ['/Movies'],
    );

    final savedDirs = await call(
      'GET',
      '/api/v1/servers/$serverId/directories?path=/',
    );
    expect(savedDirs.status, 200);
    expect(
      ((savedDirs.json as Map)['entries'] as List).map((e) => (e as Map)['path']),
      ['/Movies'],
    );

    // 7. Update directoryLibraries via PATCH and verify /libraries reflects categories.
    final rev = (created.json as Map)['revision'] as int;
    final patched = await call(
      'PATCH',
      '/api/v1/servers/$serverId',
      body: {
        'revision': rev,
        'directoryLibraries': [
          {'path': '/Movies', 'name': '电影'},
        ],
      },
    );
    expect(patched.status, 200);
    expect((patched.json as Map)['directoryLibraries'], [
      {'path': '/Movies', 'name': '电影'},
    ]);

    final updatedLibs = await call('GET', '/api/v1/servers/$serverId/libraries');
    expect(updatedLibs.status, 200);
    final updatedList = updatedLibs.json as List;
    expect(updatedList.length, 1);
    expect((updatedList.single as Map)['name'], '电影');
  });
}
