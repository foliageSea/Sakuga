import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:sakuga_media/data/jellyfin/jellyfin_client.dart';
import 'package:sakuga_media/data/media_server/media_models.dart';
import 'package:sakuga_media/data/media_server/server_profile.dart';
import 'package:sakuga_media/data/openlist/openlist_client.dart';
import 'package:sakuga_media/data/search/pinyin_matcher.dart';
import 'package:sakuga_media/data/search/pinyin_title_index.dart';
import 'package:sakuga_media/data/webdav/webdav_client.dart';
import 'package:test/test.dart';

void main() {
  group('PinyinMatcher', () {
    test('detects Pinyin / Latin queries accurately', () {
      expect(PinyinMatcher.isPinyinQuery('fll'), isTrue);
      expect(PinyinMatcher.isPinyinQuery('fulilian'), isTrue);
      expect(PinyinMatcher.isPinyinQuery('fll 2'), isTrue);
      expect(PinyinMatcher.isPinyinQuery('芙莉莲'), isFalse);
      expect(PinyinMatcher.isPinyinQuery('芙莉莲 fll'), isFalse);
      expect(PinyinMatcher.isPinyinQuery('2025'), isFalse);
      expect(PinyinMatcher.isPinyinQuery('   '), isFalse);
    });

    test('matches full Pinyin, initials, Traditional Chinese, polyphones, and multi-token', () {
      expect(PinyinMatcher.matchesText('葬送的芙莉莲', 'fulilian'), isTrue);
      expect(PinyinMatcher.matchesText('葬送的芙莉莲', 'zsdfll'), isTrue);
      expect(PinyinMatcher.matchesText('葬送的芙莉莲', 'fll'), isTrue);
      expect(PinyinMatcher.matchesText('進擊的巨人', 'jjdjr'), isTrue);
      expect(PinyinMatcher.matchesText('進擊的巨人', 'jinjidejuren'), isTrue);
      expect(PinyinMatcher.matchesText('重庆森林', 'cqsl'), isTrue);
      expect(PinyinMatcher.matchesText('重庆森林', 'zqsl'), isTrue);
      expect(PinyinMatcher.matchesText('绿皮书', 'lvpishu'), isTrue);
      expect(PinyinMatcher.matchesText('绿皮书', 'lupishu'), isTrue);
      expect(PinyinMatcher.matchesText('葬送的芙莉莲 第2季', 'fll 2'), isTrue);
      expect(PinyinMatcher.matchesText('葬送的芙莉莲', 'naruto'), isFalse);
    });

    test('ranks prefix and boundary matches above mid-syllable matches', () {
      final k1 = PinyinSearchKey.fromText('芙莉莲');
      final k2 = PinyinSearchKey.fromText('葬送的芙莉莲');
      expect(
        PinyinMatcher.score(k1, 'fll'),
        greaterThan(PinyinMatcher.score(k2, 'fll')),
      );
      expect(
        PinyinMatcher.score(k1, 'fuli'),
        greaterThan(PinyinMatcher.score(k2, 'fuli')),
      );
    });
  });

  group('PinyinTitleIndex', () {
    test('caches entries within TTL, coalesces concurrent loads, and expires after TTL', () async {
      var now = DateTime(2026, 12, 22, 12, 0);
      final index = PinyinTitleIndex(
        ttl: const Duration(minutes: 10),
        clock: () => now,
      );

      var loadCount = 0;
      Future<List<MediaItem>> loader() async {
        loadCount++;
        await Future<void>.delayed(const Duration(milliseconds: 10));
        return const [
          MediaItem(id: '1', name: '葬送的芙莉莲', type: MediaType.series),
          MediaItem(id: '2', name: '进击的巨人', type: MediaType.series),
        ];
      }

      // Concurrent searches coalesce into a single load.
      final parallel = await Future.wait([
        index.search('u1', 'fll', limit: 10, loader: loader),
        index.search('u1', 'jjdjr', limit: 10, loader: loader),
      ]);
      expect(loadCount, 1);
      expect(parallel[0].single.id, '1');
      expect(parallel[1].single.id, '2');

      // Cached search within TTL does not reload.
      final cached = await index.search('u1', 'fulilian', limit: 10, loader: loader);
      expect(loadCount, 1);
      expect(cached.single.id, '1');

      // Advance clock past TTL -> reloads.
      now = now.add(const Duration(minutes: 11));
      await index.search('u1', 'fll', limit: 10, loader: loader);
      expect(loadCount, 2);
    });
  });

  group('Server Pinyin search integrations', () {
    test('WebDavClient matches Chinese filenames by Pinyin initials and full Pinyin', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      server.listen((req) async {
        if (req.method == 'PROPFIND') {
          req.response.statusCode = 207;
          req.response.headers.set(
            HttpHeaders.contentTypeHeader,
            'application/xml; charset=utf-8',
          );
          req.response.write('''<?xml version="1.0" encoding="utf-8"?>
<d:multistatus xmlns:d="DAV:">
  <d:response><d:href>/dav/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
  <d:response><d:href>/dav/${Uri.encodeComponent('葬送的芙莉莲.mkv')}</d:href><d:propstat><d:prop><d:resourcetype/><d:getcontentlength>1024</d:getcontentlength></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
</d:multistatus>''');
          await req.response.close();
          return;
        }
        req.response.statusCode = 404;
        await req.response.close();
      });

      final client = WebDavClient(
        server: ServerProfile(
          id: 'dav-py',
          name: 'DAV',
          baseUrl: 'http://127.0.0.1:${server.port}/dav',
          type: MediaServerType.webdav,
          userId: 'webdav',
        ),
      );

      final hits = await client.search('webdav', 'zsdfll');
      expect(hits.length, 1);
      expect(hits.single.name, '葬送的芙莉莲');
    });

    test('OpenListClient falls back to BFS Pinyin search when native search returns empty', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      server.listen((req) async {
        req.response.headers.contentType = ContentType.json;
        if (req.uri.path == '/api/fs/search') {
          req.response.write(
            jsonEncode({
              'code': 200,
              'message': 'success',
              'data': {'content': [], 'total': 0},
            }),
          );
        } else if (req.uri.path == '/api/fs/list') {
          req.response.write(
            jsonEncode({
              'code': 200,
              'message': 'success',
              'data': {
                'content': [
                  {
                    'name': '千与千寻.mkv',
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
          id: 'ol-py',
          name: 'OpenList',
          baseUrl: 'http://127.0.0.1:${server.port}',
          type: MediaServerType.openlist,
          apiKey: 'tok',
        ),
      );

      final hits = await client.search('openlist', 'qyqx');
      expect(hits.length, 1);
      expect(hits.single.name, '千与千寻');
    });

    test('JellyfinClient merges server search with cached Pinyin title index', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      var indexRequests = 0;
      server.listen((req) async {
        req.response.headers.contentType = ContentType.json;
        if (req.uri.path == '/Items') {
          final term = req.uri.queryParameters['searchTerm'];
          if (term != null) {
            // Server-side search only matches English title "Frieren".
            final items = term.toLowerCase().contains('fri')
                ? [
                    {'Id': 'en-1', 'Name': 'Frieren', 'Type': 'Series'},
                  ]
                : <Map<String, Object>>[];
            req.response.write(
              jsonEncode({'Items': items, 'TotalRecordCount': items.length}),
            );
          } else {
            indexRequests++;
            req.response.write(
              jsonEncode({
                'Items': [
                  {'Id': 'zh-1', 'Name': '葬送的芙莉莲', 'Type': 'Series'},
                  {'Id': 'en-1', 'Name': 'Frieren', 'Type': 'Series'},
                ],
                'TotalRecordCount': 2,
              }),
            );
          }
        } else {
          req.response.statusCode = 404;
        }
        await req.response.close();
      });

      final client = JellyfinClient(
        server: ServerProfile(
          id: 'jf-py',
          name: 'Jellyfin',
          baseUrl: 'http://127.0.0.1:${server.port}',
          type: MediaServerType.jellyfin,
          apiKey: 'key',
        ),
      );

      // Pinyin search hits Chinese title via index.
      final zhHits = await client.search('u1', 'fll');
      expect(zhHits.map((e) => e.id), ['zh-1']);
      expect(indexRequests, 1);

      // Second Pinyin search reuses cached index and deduplicates with server match.
      final enHits = await client.search('u1', 'fri');
      expect(enHits.map((e) => e.id), ['en-1']);
      expect(indexRequests, 1);
    });
  });
}
