import 'dart:convert';
import 'dart:io';

import 'package:sakuga_media/data/media_server/media_models.dart';
import 'package:sakuga_media/data/media_server/server_config.dart';
import 'package:sakuga_media/data/media_server/server_profile.dart';
import 'package:sakuga_media/data/openlist/openlist_client.dart';
import 'package:sakuga_media/data/webdav/webdav_client.dart';
import 'package:sakuga_media/data/webdav/webdav_protocol.dart';
import 'package:test/test.dart';

void main() {
  group('DirectoryLibrary model & config serialization', () {
    test('normalizes paths, deduplicates, and resolves display names', () {
      final list = DirectoryLibrary.normalizeList(const [
        DirectoryLibrary(path: 'Anime//', name: '番剧'),
        DirectoryLibrary(path: '/Anime', name: 'Duplicate'),
        DirectoryLibrary(path: '/Media/./Movies/', name: ''),
        DirectoryLibrary(path: '/', name: ''),
      ]);
      expect(list.length, 3);
      expect(list[0].path, '/Anime');
      expect(list[0].displayName(), '番剧');
      expect(list[1].path, '/Media/Movies');
      expect(list[1].displayName(), 'Movies');
      expect(list[2].path, '/');
      expect(list[2].displayName(rootFallback: 'My DAV'), 'My DAV');
    });

    test('ServerProfile and ServerConfig roundtrip directoryLibraries', () {
      const profile = ServerProfile(
        id: 'dav-1',
        name: 'NAS',
        baseUrl: 'http://nas.local:5244/dav',
        type: MediaServerType.webdav,
        username: 'alice',
        accessToken: 'secret',
        userId: 'webdav',
        directoryLibraries: [
          DirectoryLibrary(path: '/Anime', name: '动漫'),
          DirectoryLibrary(path: '/Media/Movies'),
        ],
      );

      final fromProfile = ServerProfile.fromJson(profile.toJson());
      expect(fromProfile.directoryLibraries, profile.directoryLibraries);

      final encoded = ServerConfig.encode([profile], includeCredentials: false);
      final decoded = ServerConfig.decode(encoded);
      expect(decoded.single.directoryLibraries, profile.directoryLibraries);
    });
  });

  group('DirectoryMediaClient multi-directory libraries', () {
    test('WebDavClient maps configured directories to views and scopes latest/search', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      String propfindXml(String selfHref, List<(String href, bool isDir)> children) {
        final buf = StringBuffer()
          ..writeln('<?xml version="1.0" encoding="utf-8"?>')
          ..writeln('<d:multistatus xmlns:d="DAV:">')
          ..writeln(
            '  <d:response><d:href>$selfHref</d:href><d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>',
          );
        for (final (href, isDir) in children) {
          final rt = isDir ? '<d:collection/>' : '';
          buf.writeln(
            '  <d:response><d:href>$href</d:href><d:propstat><d:prop><d:resourcetype>$rt</d:resourcetype><d:getcontentlength>1024</d:getcontentlength></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>',
          );
        }
        buf.writeln('</d:multistatus>');
        return buf.toString();
      }

      server.listen((req) async {
        final p = req.uri.path;
        if (req.method == 'PROPFIND') {
          req.response.statusCode = 207;
          req.response.headers.set(
            HttpHeaders.contentTypeHeader,
            'application/xml; charset=utf-8',
          );
          if (p == '/dav' || p == '/dav/') {
            req.response.write(
              propfindXml('/dav/', const [
                ('/dav/Anime/', true),
                ('/dav/Movies/', true),
                ('/dav/Private/', true),
              ]),
            );
          } else if (p == '/dav/Anime' || p == '/dav/Anime/') {
            req.response.write(
              propfindXml('/dav/Anime/', const [('/dav/Anime/Frieren.mkv', false)]),
            );
          } else if (p == '/dav/Movies' || p == '/dav/Movies/') {
            req.response.write(
              propfindXml('/dav/Movies/', const [('/dav/Movies/Interstellar.mp4', false)]),
            );
          } else if (p == '/dav/Private' || p == '/dav/Private/') {
            req.response.write(
              propfindXml('/dav/Private/', const [('/dav/Private/Secret.mp4', false)]),
            );
          } else {
            req.response.statusCode = 404;
          }
          await req.response.close();
          return;
        }
        req.response.statusCode = 404;
        await req.response.close();
      });

      final codec = WebDavPathCodec();
      final client = WebDavClient(
        server: ServerProfile(
          id: 'dav-multi',
          name: 'My DAV',
          baseUrl: 'http://127.0.0.1:${server.port}/dav',
          type: MediaServerType.webdav,
          userId: 'webdav',
          directoryLibraries: const [
            DirectoryLibrary(path: '/Anime', name: '番剧'),
            DirectoryLibrary(path: '/Movies'),
            DirectoryLibrary(path: '/Missing'),
          ],
        ),
      );

      final views = await client.views('webdav');
      expect(views.length, 3);
      expect(views[0].name, '番剧');
      expect(views[0].id, codec.encode('/Anime', isDirectory: true));
      expect(views[1].name, 'Movies');
      expect(views[1].id, codec.encode('/Movies', isDirectory: true));

      // latest() discovers from /Anime and /Movies, skips missing /Missing, and excludes /Private.
      final latest = await client.latest('webdav');
      final latestNames = latest.map((e) => e.name).toSet();
      expect(latestNames, containsAll(['Frieren', 'Interstellar']));
      expect(latestNames, isNot(contains('Secret')));

      // search() excludes unselected /Private directory.
      final secretSearch = await client.search('webdav', 'Secret');
      expect(secretSearch, isEmpty);
      final animeSearch = await client.search('webdav', 'Frieren');
      expect(animeSearch.length, 1);
      expect(animeSearch.single.name, 'Frieren');
    });

    test('OpenListClient nativeSearch filters hits outside configured directories', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      server.listen((req) async {
        final p = req.uri.path;
        req.response.headers.contentType = ContentType.json;
        if (p == '/api/fs/search') {
          req.response.write(
            jsonEncode({
              'code': 200,
              'message': 'success',
              'data': {
                'content': [
                  {
                    'parent': '/Anime',
                    'name': 'Frieren.mkv',
                    'is_dir': false,
                    'size': 2048,
                  },
                  {
                    'parent': '/Other',
                    'name': 'Frieren_backup.mkv',
                    'is_dir': false,
                    'size': 2048,
                  },
                ],
                'total': 2,
              },
            }),
          );
        } else if (p == '/api/fs/list') {
          req.response.write(
            jsonEncode({
              'code': 200,
              'message': 'success',
              'data': {
                'content': [
                  {
                    'name': 'Frieren.mkv',
                    'is_dir': false,
                    'size': 2048,
                    'sign': '',
                  },
                ],
                'total': 1,
              },
            }),
          );
        } else {
          req.response.statusCode = 404;
        }
        await req.response.close();
      });

      final client = OpenListClient(
        server: ServerProfile(
          id: 'ol-1',
          name: 'OpenList',
          baseUrl: 'http://127.0.0.1:${server.port}',
          type: MediaServerType.openlist,
          apiKey: 'tok',
          directoryLibraries: const [
            DirectoryLibrary(path: '/Anime', name: '动漫'),
          ],
        ),
      );

      final results = await client.search('openlist', 'Frieren');
      expect(results.length, 1);
      expect(results.single.name, 'Frieren');
    });
  });
}
