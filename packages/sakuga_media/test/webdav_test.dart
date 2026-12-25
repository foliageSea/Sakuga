import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:sakuga_media/core/app_exception.dart';
import 'package:sakuga_media/data/media_server/media_models.dart';
import 'package:sakuga_media/data/media_server/server_config.dart';
import 'package:sakuga_media/data/media_server/server_profile.dart';
import 'package:sakuga_media/data/webdav/webdav_client.dart';
import 'package:sakuga_media/data/webdav/webdav_nfo.dart';
import 'package:sakuga_media/data/webdav/webdav_protocol.dart';
import 'package:test/test.dart';

void main() {
  group('WebDavPathCodec', () {
    test('encodes and decodes normal, CJK, and long paths safely', () {
      final codec = WebDavPathCodec();
      final validId = RegExp(r'^[A-Za-z0-9_.~:=+@-]+$');

      expect(codec.encode('/', isDirectory: true), webDavRootId);
      expect(codec.decode(webDavRootId), '/');

      final folderId = codec.encode('/动画/葬送的芙莉莲', isDirectory: true);
      expect(validId.hasMatch(folderId), isTrue);
      expect(codec.isFolderId(folderId), isTrue);
      expect(codec.decode(folderId), '/动画/葬送的芙莉莲');

      final fileId = codec.encode('/动画/../动画/S01E01.mkv', isDirectory: false);
      expect(validId.hasMatch(fileId), isTrue);
      expect(codec.isFolderId(fileId), isFalse);
      expect(codec.decode(fileId), '/动画/S01E01.mkv');

      final longPath = '/${List.filled(60, 'very_long_segment').join('/')}';
      final longId = codec.encode(longPath, isDirectory: false);
      expect(longId.length, lessThanOrEqualTo(512));
      expect(validId.hasMatch(longId), isTrue);
      expect(codec.decode(longId), longPath);
    });
  });

  group('parseWebDavNfo', () {
    test('parses movie and episode NFO metadata and ignores invalid XML', () {
      final movie = parseWebDavNfo('''<?xml version="1.0" encoding="utf-8"?>
<movie>
  <title>Spirited Away</title>
  <plot>A magical adventure.</plot>
  <premiered>2001-07-20</premiered>
  <ratings><rating name="tmdb"><value>8.6</value></rating></ratings>
  <runtime>125</runtime>
  <mpaa>PG</mpaa>
  <genre>Animation</genre>
  <genre>Fantasy</genre>
  <studio>Studio Ghibli</studio>
  <actor><name>Rumi Hiiragi</name><role>Chihiro</role></actor>
</movie>''');
      expect(movie, isNotNull);
      expect(movie!.kind, WebDavNfoKind.movie);
      expect(movie.title, 'Spirited Away');
      expect(movie.year, 2001);
      expect(movie.rating, 8.6);
      expect(movie.runtime, const Duration(minutes: 125));
      expect(movie.genres, ['Animation', 'Fantasy']);
      expect(movie.studios, ['Studio Ghibli']);
      expect(movie.people.single.name, 'Rumi Hiiragi');

      final ep = parseWebDavNfo('''<episodedetails>
  <title>The Journey's End</title>
  <showtitle>Frieren</showtitle>
  <season>1</season>
  <episode>1</episode>
</episodedetails>''');
      expect(ep!.kind, WebDavNfoKind.episode);
      expect(ep.season, 1);
      expect(ep.episode, 1);
      expect(ep.showTitle, 'Frieren');

      expect(parseWebDavNfo('<not-an-nfo/>'), isNull);
      expect(parseWebDavNfo('<<<broken xml'), isNull);
    });
  });

  group('WebDavClient + WebDavPlaybackProxy', () {
    test('supports anonymous, Basic, Digest (MD5 + stale refresh), NFO, subtitles, Range, and cross-origin 302 stripping', () async {
      // Secondary origin to verify cross-origin 302 strips Authorization.
      String? cdnReceivedAuth;
      final cdn = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => cdn.close(force: true));
      final videoBytes = List<int>.generate(1024, (i) => i % 251);
      cdn.listen((req) async {
        cdnReceivedAuth = req.headers.value(HttpHeaders.authorizationHeader);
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
          req.response.headers.set(HttpHeaders.contentTypeHeader, 'video/x-matroska');
          req.response.add(videoBytes.sublist(start, end + 1));
        } else {
          req.response.statusCode = HttpStatus.ok;
          req.response.headers.set(HttpHeaders.contentTypeHeader, 'video/x-matroska');
          req.response.add(videoBytes);
        }
        await req.response.close();
      });

      // Mock WebDAV server with configurable auth mode.
      var authMode = 'digest';
      const realm = 'SakugaDAV';
      var activeNonce = 'nonce-v1';
      var digestRequests = 0;

      final dav = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => dav.close(force: true));
      final baseUrl = 'http://127.0.0.1:${dav.port}/dav';

      bool verifyDigest(HttpRequest req, String nonce) {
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
        if (authMode == 'basic') {
          final auth = req.headers.value(HttpHeaders.authorizationHeader);
          if (auth != 'Basic ${base64Encode(utf8.encode('alice:secret'))}') {
            req.response.statusCode = HttpStatus.unauthorized;
            req.response.headers.set(
              HttpHeaders.wwwAuthenticateHeader,
              'Basic realm="$realm"',
            );
            await req.response.close();
            return;
          }
        } else if (authMode == 'digest') {
          final ok = verifyDigest(req, activeNonce);
          if (!ok) {
            final stale = digestRequests > 0 &&
                (req.headers.value(HttpHeaders.authorizationHeader) ?? '')
                    .contains('nonce="nonce-v1"');
            req.response.statusCode = HttpStatus.unauthorized;
            req.response.headers.set(
              HttpHeaders.wwwAuthenticateHeader,
              'Digest realm="$realm", qop="auth", nonce="$activeNonce", algorithm=MD5${stale ? ', stale=true' : ''}',
            );
            await req.response.close();
            return;
          }
          digestRequests++;
          if (digestRequests == 2) {
            // Force a stale nonce rotation for subsequent requests.
            activeNonce = 'nonce-v2';
          }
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
<D:multistatus xmlns:D="DAV:">
  <D:response>
    <D:href>/dav/</D:href>
    <D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat>
  </D:response>
  <D:response>
    <D:href>/dav/Anime/</D:href>
    <D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat>
  </D:response>
  <D:response>
    <D:href>/dav/.DS_Store</D:href>
    <D:propstat><D:prop><D:resourcetype/></D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat>
  </D:response>
</D:multistatus>''');
          } else if (path == '/dav/Anime' || path == '/dav/Anime/') {
            req.response.write('''<?xml version="1.0" encoding="utf-8"?>
<d:multistatus xmlns:d="DAV:">
  <d:response>
    <d:href>/dav/Anime/</d:href>
    <d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>
  </d:response>
  <d:response>
    <d:href>/dav/Anime/Frieren.S01E10.mkv</d:href>
    <d:propstat><d:prop><d:resourcetype/><d:getcontentlength>1024</d:getcontentlength></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>
  </d:response>
  <d:response>
    <d:href>/dav/Anime/Frieren.S01E02.mkv</d:href>
    <d:propstat><d:prop><d:resourcetype/><d:getcontentlength>1024</d:getcontentlength></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>
  </d:response>
  <d:response>
    <d:href>/dav/Anime/Frieren.S01E02.zh.srt</d:href>
    <d:propstat><d:prop><d:resourcetype/><d:getcontentlength>32</d:getcontentlength></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>
  </d:response>
  <d:response>
    <d:href>/dav/Anime/Frieren.S01E02.nfo</d:href>
    <d:propstat><d:prop><d:resourcetype/><d:getcontentlength>120</d:getcontentlength></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>
  </d:response>
  <d:response>
    <d:href>/dav/Anime/tvshow.nfo</d:href>
    <d:propstat><d:prop><d:resourcetype/><d:getcontentlength>90</d:getcontentlength></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>
  </d:response>
  <d:response>
    <d:href>/dav/Anime/poster.jpg</d:href>
    <d:propstat><d:prop><d:resourcetype/><d:getcontentlength>4</d:getcontentlength></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>
  </d:response>
</d:multistatus>''');
          } else {
            req.response.statusCode = HttpStatus.notFound;
          }
          await req.response.close();
          return;
        }

        if (req.method == 'GET') {
          if (path == '/dav/Anime/tvshow.nfo') {
            req.response.write('<tvshow><title>Frieren</title><year>2023</year></tvshow>');
          } else if (path == '/dav/Anime/Frieren.S01E02.nfo') {
            req.response.write('<episodedetails><title>Magic Flower</title><season>1</season><episode>2</episode></episodedetails>');
          } else if (path == '/dav/Anime/Frieren.S01E02.zh.srt') {
            req.response.write('1\n00:00:00,000 --> 00:00:02,000\nHello\n');
          } else if (path == '/dav/Anime/Frieren.S01E02.mkv') {
            req.response.statusCode = HttpStatus.found;
            req.response.headers.set(
              HttpHeaders.locationHeader,
              'http://127.0.0.1:${cdn.port}/signed-video.mkv',
            );
          } else {
            req.response.statusCode = HttpStatus.notFound;
          }
          await req.response.close();
        }
      });

      // 1. Digest auth end-to-end (including stale nonce refresh).
      final client = WebDavClient(
        server: ServerProfile(
          id: 'dav-1',
          name: 'My WebDAV',
          baseUrl: baseUrl,
          type: MediaServerType.webdav,
          username: 'alice',
          accessToken: 'secret',
          userId: 'webdav',
        ),
      );
      final users = await client.users();
      expect(users.single.id, 'webdav');

      final views = await client.views('webdav');
      expect(views.single.id, webDavRootId);

      final rootPage = await client.items('webdav', webDavRootId);
      expect(rootPage.items.length, 1);
      // /dav/Anime contains tvshow.nfo + 2 videos, so it is classified as Series.
      expect(rootPage.items.single.type, MediaType.series);
      expect(rootPage.items.single.name, 'Frieren');
      expect(rootPage.items.single.productionYear, 2023);
      expect(rootPage.items.single.poster, isNotNull);

      final animeId = rootPage.items.single.id;
      final animePage = await client.items('webdav', animeId);
      // Natural sort puts E02 before E10.
      expect(animePage.items.length, 2);
      expect(animePage.items.first.name, 'Magic Flower');
      expect(animePage.items.first.seriesName, 'Frieren');
      expect(animePage.items.first.productionYear, 2023);
      expect(animePage.items.first.indexNumber, 2);
      expect(animePage.items.first.poster, isNotNull);
      expect(animePage.items.last.indexNumber, 10);

      // Search finds files across nested folders.
      final found = await client.search('webdav', 's01e02');
      expect(found.single.id, animePage.items.first.id);

      // Playback proxy serves Range video (stripping auth on cross-origin 302)
      // and proxies Digest-authenticated sibling subtitles.
      final playback = await client.playbackSource(
        'webdav',
        animePage.items.first.id,
      );
      addTearDown(() => client.stopTranscoding(playback.session));
      expect(playback.subtitles.length, 1);
      expect(playback.subtitles.single.language, 'zh');

      final httpClient = HttpClient();
      addTearDown(() => httpClient.close(force: true));

      final mediaReq = await httpClient.getUrl(Uri.parse(playback.url));
      mediaReq.headers.set(HttpHeaders.rangeHeader, 'bytes=10-29');
      final mediaRes = await mediaReq.close();
      expect(mediaRes.statusCode, HttpStatus.partialContent);
      final body = await mediaRes.fold<List<int>>([], (a, b) => a..addAll(b));
      expect(body, videoBytes.sublist(10, 30));
      expect(cdnReceivedAuth, isNull);

      final subReq = await httpClient.getUrl(
        Uri.parse(playback.subtitles.single.url),
      );
      final subRes = await subReq.close();
      expect(subRes.statusCode, HttpStatus.ok);
      final subText = await utf8.decodeStream(subRes);
      expect(subText, contains('Hello'));

      // 2. Basic auth mode.
      authMode = 'basic';
      final basicClient = WebDavClient(
        server: ServerProfile(
          id: 'dav-basic',
          name: 'Basic',
          baseUrl: baseUrl,
          type: MediaServerType.webdav,
          username: 'alice',
          accessToken: 'secret',
          userId: 'webdav',
        ),
      );
      expect((await basicClient.users()).single.id, 'webdav');

      // Wrong password fails with FailureKind.auth.
      final badClient = WebDavClient(
        server: ServerProfile(
          id: 'dav-bad',
          name: 'Bad',
          baseUrl: baseUrl,
          type: MediaServerType.webdav,
          username: 'alice',
          accessToken: 'wrong',
          userId: 'webdav',
        ),
      );
      await expectLater(
        badClient.users(),
        throwsA(isA<AppException>().having((e) => e.kind, 'kind', FailureKind.auth)),
      );

      // 3. Anonymous mode.
      authMode = 'none';
      final anonClient = WebDavClient(
        server: ServerProfile(
          id: 'dav-anon',
          name: 'Anon',
          baseUrl: baseUrl,
          type: MediaServerType.webdav,
          userId: 'webdav',
        ),
      );
      expect((await anonClient.users()).single.id, 'webdav');
    });

    test('ServerConfig exports and imports WebDAV with and without credentials', () {
      final server = ServerProfile(
        id: '1',
        name: 'NAS WebDAV',
        baseUrl: 'https://nas.example.com:5006/dav',
        type: MediaServerType.webdav,
        username: 'alice',
        accessToken: 'secret-pass',
        userId: 'webdav',
      );
      final redacted = ServerConfig.decode(
        ServerConfig.encode([server], includeCredentials: false),
      );
      expect(redacted.single.type, MediaServerType.webdav);
      expect(redacted.single.username, 'alice');
      expect(redacted.single.accessToken, isEmpty);

      final full = ServerConfig.decode(
        ServerConfig.encode([server], includeCredentials: true),
      );
      expect(full.single.accessToken, 'secret-pass');
    });

    test('recognizes Movie folders and 3-level Series -> Season -> Episode folders', () async {
      final dav = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => dav.close(force: true));
      final baseUrl = 'http://127.0.0.1:${dav.port}/dav';

      String xml(List<({String href, bool dir})> items) => '''<?xml version="1.0" encoding="utf-8"?>
<d:multistatus xmlns:d="DAV:">
${items.map((e) => '<d:response><d:href>${e.href}</d:href><d:propstat><d:prop><d:resourcetype>${e.dir ? '<d:collection/>' : ''}</d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>').join('\n')}
</d:multistatus>''';

      dav.listen((req) async {
        final path = req.uri.path;
        if (req.method == 'PROPFIND') {
          req.response.statusCode = 207;
          req.response.headers.set(HttpHeaders.contentTypeHeader, 'application/xml');
          if (path == '/dav' || path == '/dav/') {
            req.response.write(xml([
              (href: '/dav/', dir: true),
              (href: '/dav/Movies/', dir: true),
              (href: '/dav/TV/', dir: true),
            ]));
          } else if (path == '/dav/Movies' || path == '/dav/Movies/') {
            req.response.write(xml([
              (href: '/dav/Movies/', dir: true),
              (href: '/dav/Movies/Big%20Buck%20Bunny/', dir: true),
            ]));
          } else if (path == '/dav/Movies/Big%20Buck%20Bunny' ||
              path == '/dav/Movies/Big%20Buck%20Bunny/') {
            req.response.write(xml([
              (href: '/dav/Movies/Big%20Buck%20Bunny/', dir: true),
              (href: '/dav/Movies/Big%20Buck%20Bunny/Big%20Buck%20Bunny.mp4', dir: false),
              (href: '/dav/Movies/Big%20Buck%20Bunny/movie.nfo', dir: false),
              (href: '/dav/Movies/Big%20Buck%20Bunny/poster.png', dir: false),
            ]));
          } else if (path == '/dav/TV' || path == '/dav/TV/') {
            req.response.write(xml([
              (href: '/dav/TV/', dir: true),
              (href: '/dav/TV/Signal%20Lab/', dir: true),
            ]));
          } else if (path == '/dav/TV/Signal%20Lab' ||
              path == '/dav/TV/Signal%20Lab/') {
            req.response.write(xml([
              (href: '/dav/TV/Signal%20Lab/', dir: true),
              (href: '/dav/TV/Signal%20Lab/tvshow.nfo', dir: false),
              (href: '/dav/TV/Signal%20Lab/poster.png', dir: false),
              (href: '/dav/TV/Signal%20Lab/Season%2001/', dir: true),
            ]));
          } else if (path == '/dav/TV/Signal%20Lab/Season%2001' ||
              path == '/dav/TV/Signal%20Lab/Season%2001/') {
            req.response.write(xml([
              (href: '/dav/TV/Signal%20Lab/Season%2001/', dir: true),
              (href: '/dav/TV/Signal%20Lab/Season%2001/S01E01.mp4', dir: false),
              (href: '/dav/TV/Signal%20Lab/Season%2001/S01E02.mkv', dir: false),
            ]));
          } else {
            req.response.statusCode = 404;
          }
          await req.response.close();
          return;
        }
        if (req.method == 'GET') {
          if (path.endsWith('movie.nfo')) {
            req.response.write('<movie><title>Big Buck Bunny</title><year>2008</year></movie>');
          } else if (path.endsWith('tvshow.nfo')) {
            req.response.write('<tvshow><title>Signal Lab</title><year>2026</year></tvshow>');
          } else {
            req.response.statusCode = 404;
          }
          await req.response.close();
        }
      });

      final client = WebDavClient(
        server: ServerProfile(
          id: 'dav-hier',
          name: 'Hierarchy',
          baseUrl: baseUrl,
          type: MediaServerType.webdav,
          userId: 'webdav',
        ),
      );

      // Root has 2 category folders.
      final root = await client.items('webdav', webDavRootId);
      expect(root.items.map((e) => e.type), [MediaType.folder, MediaType.folder]);
      final moviesFolderId = root.items.first.id;
      final tvFolderId = root.items.last.id;

      // Movies folder directly surfaces Big Buck Bunny as MediaType.movie.
      final movies = await client.items('webdav', moviesFolderId);
      expect(movies.items.single.type, MediaType.movie);
      expect(movies.items.single.name, 'Big Buck Bunny');
      expect(movies.items.single.productionYear, 2008);
      expect(movies.items.single.poster, isNotNull);

      // TV folder directly surfaces Signal Lab as MediaType.series.
      final tv = await client.items('webdav', tvFolderId);
      final series = tv.items.single;
      expect(series.type, MediaType.series);
      expect(series.name, 'Signal Lab');
      expect(series.childCount, 1);
      expect(series.poster, isNotNull);

      // Seasons & Episodes inherit series metadata and link back to seriesId.
      final seasons = await client.seasons('webdav', series.id);
      expect(seasons.single.type, MediaType.season);
      expect(seasons.single.indexNumber, 1);
      expect(seasons.single.childCount, 2);

      final episodes = await client.episodes(
        'webdav',
        series.id,
        seasonId: seasons.single.id,
      );
      expect(episodes.length, 2);
      expect(episodes.first.type, MediaType.episode);
      expect(episodes.first.seriesId, series.id);
      expect(episodes.first.seasonId, seasons.single.id);
      expect(episodes.first.seriesName, 'Signal Lab');
      expect(episodes.first.parentIndexNumber, 1);
      expect(episodes.first.indexNumber, 1);
      expect(episodes.last.indexNumber, 2);
    });

    test('latest and randomItems discover media across nested folders, sort by lastModified, and prioritize backdrops', () async {
      final dav = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => dav.close(force: true));
      final baseUrl = 'http://127.0.0.1:${dav.port}/dav';
      var rootPropfindCalls = 0;

      dav.listen((req) async {
        final path = Uri.decodeComponent(req.uri.path);
        if (req.method == 'PROPFIND') {
          req.response.statusCode = 207;
          req.response.headers.set(
            HttpHeaders.contentTypeHeader,
            'application/xml; charset=utf-8',
          );
          if (path == '/dav' || path == '/dav/') {
            rootPropfindCalls++;
            req.response.write('''<?xml version="1.0" encoding="utf-8"?>
<d:multistatus xmlns:d="DAV:">
  <d:response><d:href>/dav/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
  <d:response><d:href>/dav/Movies/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
  <d:response><d:href>/dav/TV/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
  <d:response><d:href>/dav/NoArt.mp4</d:href><d:propstat><d:prop><d:resourcetype/><d:getlastmodified>Mon, 01 Dec 2025 10:00:00 GMT</d:getlastmodified></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
</d:multistatus>''');
          } else if (path == '/dav/Movies' || path == '/dav/Movies/') {
            req.response.write('''<?xml version="1.0" encoding="utf-8"?>
<d:multistatus xmlns:d="DAV:">
  <d:response><d:href>/dav/Movies/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
  <d:response><d:href>/dav/Movies/PosterOnly/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
</d:multistatus>''');
          } else if (path == '/dav/Movies/PosterOnly' ||
              path == '/dav/Movies/PosterOnly/') {
            req.response.write('''<?xml version="1.0" encoding="utf-8"?>
<d:multistatus xmlns:d="DAV:">
  <d:response><d:href>/dav/Movies/PosterOnly/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
  <d:response><d:href>/dav/Movies/PosterOnly/PosterOnly.mkv</d:href><d:propstat><d:prop><d:resourcetype/><d:getlastmodified>Tue, 02 Dec 2025 10:00:00 GMT</d:getlastmodified></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
  <d:response><d:href>/dav/Movies/PosterOnly/poster.jpg</d:href><d:propstat><d:prop><d:resourcetype/></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
</d:multistatus>''');
          } else if (path == '/dav/TV' || path == '/dav/TV/') {
            req.response.write('''<?xml version="1.0" encoding="utf-8"?>
<d:multistatus xmlns:d="DAV:">
  <d:response><d:href>/dav/TV/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
  <d:response><d:href>/dav/TV/WideShow/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype><d:getlastmodified>Wed, 03 Dec 2025 10:00:00 GMT</d:getlastmodified></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
</d:multistatus>''');
          } else if (path == '/dav/TV/WideShow' || path == '/dav/TV/WideShow/') {
            req.response.write('''<?xml version="1.0" encoding="utf-8"?>
<d:multistatus xmlns:d="DAV:">
  <d:response><d:href>/dav/TV/WideShow/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
  <d:response><d:href>/dav/TV/WideShow/Season%2001/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype><d:getlastmodified>Thu, 04 Dec 2025 10:00:00 GMT</d:getlastmodified></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
  <d:response><d:href>/dav/TV/WideShow/poster.jpg</d:href><d:propstat><d:prop><d:resourcetype/></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
  <d:response><d:href>/dav/TV/WideShow/fanart.jpg</d:href><d:propstat><d:prop><d:resourcetype/></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
</d:multistatus>''');
          } else {
            req.response.statusCode = 404;
          }
          await req.response.close();
          return;
        }
        req.response.statusCode = 404;
        await req.response.close();
      });

      final client = WebDavClient(
        server: ServerProfile(
          id: 'dav-home',
          name: 'HomeDAV',
          baseUrl: baseUrl,
          type: MediaServerType.webdav,
          userId: 'webdav',
        ),
      );

      // Concurrent latest + randomItems share the in-flight scan.
      final results = await Future.wait([
        client.latest('webdav'),
        client.randomItems('webdav'),
      ]);
      expect(rootPropfindCalls, 1);

      final latest = results[0];
      expect(latest.map((e) => e.name), ['WideShow', 'PosterOnly', 'NoArt']);

      final picks = results[1];
      // Excludes NoArt (no artwork) and ranks backdrop-bearing WideShow first.
      expect(picks.map((e) => e.name), ['WideShow', 'PosterOnly']);
      expect((await client.randomItems('webdav', limit: 1)).single.name, 'WideShow');
      expect(await client.latest('webdav', limit: 0), isEmpty);
      expect(await client.randomItems('webdav', limit: 0), isEmpty);
    });

    test('matchSiblingSubtitles matches flexible separators, Chinese labels, and single-video folders', () {
      WebDavEntry entry(String name) => WebDavEntry(
        relativePath: '/Movies/$name',
        name: name,
        uri: Uri.parse('http://nas.local/dav/Movies/$name'),
        isDirectory: false,
      );

      final video = entry('Frieren.E01.mkv');
      final multiVideoSiblings = [
        video,
        entry('Frieren.E02.mkv'),
        entry('Frieren.E01_chs.ass'),
        entry('Frieren.E01 [简日双语].srt'),
        entry('Frieren.E02.zh.srt'),
        entry('other.srt'),
      ];
      final multiMatched = matchSiblingSubtitles(video, multiVideoSiblings);
      expect(multiMatched.map((m) => m.entry.name), [
        'Frieren.E01_chs.ass',
        'Frieren.E01 [简日双语].srt',
      ]);
      expect(multiMatched.every((m) => m.language == 'zh'), isTrue);

      final singleVideoSiblings = [
        video,
        entry('简体中文.srt'),
        entry('English.srt'),
      ];
      final singleMatched = matchSiblingSubtitles(video, singleVideoSiblings);
      expect(singleMatched.map((m) => m.entry.name), [
        '简体中文.srt',
        'English.srt',
      ]);
      expect(singleMatched[0].language, 'zh');
      expect(singleMatched[1].language, 'en');
    });
  });
}
