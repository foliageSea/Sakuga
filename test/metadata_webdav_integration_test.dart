import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sakuga/core/database/sakuga_database_io.dart';
import 'package:sakuga/features/metadata/metadata_scrape_queue.dart';
import 'package:sakuga_media/data/media_server/media_models.dart';
import 'package:sakuga_media/data/media_server/server_profile.dart';
import 'package:sakuga_media/data/metadata/metadata_enricher.dart';
import 'package:sakuga_media/data/metadata/metadata_models.dart';
import 'package:sakuga_media/data/metadata/metadata_provider.dart';
import 'package:sakuga_media/data/metadata/sqlite_metadata_store.dart';
import 'package:sakuga_media/data/webdav/webdav_client.dart';
import 'package:sakuga_media/data/webdav/webdav_protocol.dart';

class _FakeWebDavAdapter implements HttpClientAdapter {
  _FakeWebDavAdapter(this.directories, {this.files = const {}});

  final Map<String, List<({String name, bool isDir})>> directories;
  final Map<String, String> files;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = Uri.decodeComponent(options.uri.path);
    if (options.method == 'PROPFIND') {
      final clean = path.endsWith('/') && path.length > 1
          ? path.substring(0, path.length - 1)
          : path;
      final children = directories[clean];
      if (children == null) {
        return ResponseBody.fromString('Not Found', 404);
      }
      final buf = StringBuffer(
        '<?xml version="1.0" encoding="utf-8"?><d:multistatus xmlns:d="DAV:">',
      );
      buf.write(
        '<d:response><d:href>${Uri.encodeFull(clean == '/' ? '/' : '$clean/')}</d:href>'
        '<d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop>'
        '<d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>',
      );
      for (final c in children) {
        final href = clean == '/' ? '/${c.name}' : '$clean/${c.name}';
        final encodedHref = Uri.encodeFull(c.isDir ? '$href/' : href);
        buf.write(
          '<d:response><d:href>$encodedHref</d:href><d:propstat><d:prop>'
          '${c.isDir ? '<d:resourcetype><d:collection/></d:resourcetype>' : '<d:resourcetype/>'}'
          '</d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>',
        );
      }
      buf.write('</d:multistatus>');
      return ResponseBody.fromString(
        buf.toString(),
        207,
        headers: {
          Headers.contentTypeHeader: ['application/xml; charset=utf-8'],
        },
      );
    }
    final content = files[path];
    if (content != null) {
      return ResponseBody.fromString(content, 200);
    }
    return ResponseBody.fromString('Not Found', 404);
  }

  @override
  void close({bool force = false}) {}
}

class _FakeProvider implements MetadataProvider {
  _FakeProvider({this.delay = Duration.zero});

  final Duration delay;
  int searchCalls = 0;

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
    searchCalls++;
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    return [
      MetadataSearchCandidate(
        provider: MetadataProviderKind.bangumi,
        externalId: '400602',
        mediaKind: kind,
        title: query,
        year: 2023,
        posterUrl: 'https://lain.bgm.tv/pic/cover/l/400602.jpg',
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
      overview: '来自 Bangumi 的简介',
      year: 2023,
      rating: 8.6,
      posterUrl: 'https://lain.bgm.tv/pic/cover/l/400602.jpg',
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
  test('WebDavClient respects priority: manual > local NFO > auto cache', () async {
    final db = SakugaDatabase.openInMemory();
    addTearDown(db.close);
    final store = SqliteMetadataStore(db.raw);

    final dio = Dio()
      ..httpClientAdapter = _FakeWebDavAdapter(
        {
          '/': [(name: 'ShowA', isDir: true), (name: 'ShowB', isDir: true)],
          '/ShowA': [
            (name: 'S01E01.mkv', isDir: false),
            (name: 'S01E02.mkv', isDir: false),
          ],
          '/ShowB': [
            (name: 'tvshow.nfo', isDir: false),
            (name: 'poster.jpg', isDir: false),
            (name: 'S01E01.mkv', isDir: false),
            (name: 'S01E02.mkv', isDir: false),
          ],
        },
        files: {
          '/ShowB/tvshow.nfo':
              '<tvshow><title>本地NFO标题</title><plot>本地简介</plot></tvshow>',
        },
      );

    final now = DateTime.now().toUtc();
    store.saveEntity(
      ScrapedEntity(
        provider: MetadataProviderKind.bangumi,
        externalId: '101',
        language: 'zh-CN',
        title: '在线刮削标题',
        overview: '在线简介',
        year: 2024,
        posterUrl: 'https://lain.bgm.tv/poster.jpg',
        backdropUrl: 'https://image.tmdb.org/t/p/original/bg.jpg',
        fetchedAt: now,
        expiresAt: now.add(const Duration(days: 30)),
      ),
    );
    store.saveEpisodes([
      ScrapedEpisode(
        provider: MetadataProviderKind.bangumi,
        externalId: '101',
        seasonNumber: 1,
        episodeNumber: 1,
        title: '第一话：启程',
        fetchedAt: now,
      ),
    ]);

    // Auto bindings for both ShowA (no NFO) and ShowB (has NFO + local poster).
    for (final path in ['/ShowA', '/ShowB']) {
      store.saveBinding(
        MetadataBinding(
          serverId: 'wd-1',
          normalizedPath: path,
          provider: MetadataProviderKind.bangumi,
          externalId: '101',
          mediaKind: MetadataMediaKind.series,
          matchSource: MetadataMatchSource.auto,
          updatedAt: now,
          expiresAt: now.add(const Duration(days: 30)),
        ),
      );
    }

    final client = WebDavClient(
      server: const ServerProfile(
        id: 'wd-1',
        name: 'DAV',
        baseUrl: 'http://dav.test',
        type: MediaServerType.webdav,
      ),
      dio: dio,
      metadataStore: store,
    );

    final page = await client.items('webdav', webDavRootId);
    final showA = page.items.firstWhere(
      (e) => client.decodeItemPath(e.id) == '/ShowA',
    );
    final showB = page.items.firstWhere(
      (e) => client.decodeItemPath(e.id) == '/ShowB',
    );

    // ShowA has no NFO -> auto scraped metadata fills everything.
    expect(showA.name, '在线刮削标题');
    expect(showA.overview, '在线简介');
    expect(showA.poster?.url(), 'https://lain.bgm.tv/poster.jpg');

    // ShowB has local NFO + local poster -> local wins over auto cache,
    // while scraped backdrop still supplements missing local backdrop.
    expect(showB.name, '本地NFO标题');
    expect(showB.overview, '本地简介');
    expect(showB.poster?.url(), contains('/ShowB/poster.jpg'));
    expect(showB.backdrop?.url(), 'https://image.tmdb.org/t/p/original/bg.jpg');

    // Episodes pick up scraped episode title.
    final epsA = await client.episodes('webdav', showA.id);
    expect(epsA.first.name, '第一话：启程');

    // Upgrade ShowB binding to manual -> manual overrides local NFO & poster.
    store.saveBinding(
      MetadataBinding(
        serverId: 'wd-1',
        normalizedPath: '/ShowB',
        provider: MetadataProviderKind.bangumi,
        externalId: '101',
        mediaKind: MetadataMediaKind.series,
        matchSource: MetadataMatchSource.manual,
        updatedAt: now,
        expiresAt: null,
      ),
    );
    final showBManual = await client.item('webdav', showB.id);
    expect(showBManual.name, '在线刮削标题');
    expect(showBManual.poster?.url(), 'https://lain.bgm.tv/poster.jpg');
  });

  test('MetadataScrapeQueue deduplicates, emits updates, and respects scope cancel', () async {
    final db = SakugaDatabase.openInMemory();
    addTearDown(db.close);
    final store = SqliteMetadataStore(db.raw);
    final provider = _FakeProvider(delay: const Duration(milliseconds: 20));
    final enricher = MetadataEnricher(
      store: store,
      config: const MetadataConfig(enabled: true),
      bangumi: provider,
      bangumiMinInterval: Duration.zero,
    );
    final queue = MetadataScrapeQueue(enricher: enricher, maxConcurrent: 1);
    addTearDown(queue.dispose);

    final events = <MetadataUpdateEvent>[];
    final sub = queue.updates.listen(events.add);
    addTearDown(sub.cancel);

    final scopeA = Object();
    final scopeB = Object();

    // Duplicate enqueues of the same path only trigger once.
    queue.enqueue(
      serverId: 'wd-1',
      normalizedPath: '/Anime/葬送的芙莉莲',
      isDirectory: true,
      mediaKind: MetadataMediaKind.series,
      scopeToken: scopeA,
    );
    queue.enqueue(
      serverId: 'wd-1',
      normalizedPath: '/Anime/葬送的芙莉莲',
      isDirectory: true,
      mediaKind: MetadataMediaKind.series,
      scopeToken: scopeA,
    );
    queue.enqueue(
      serverId: 'wd-1',
      normalizedPath: '/Anime/CancelledShow',
      isDirectory: true,
      mediaKind: MetadataMediaKind.series,
      scopeToken: scopeB,
    );
    queue.cancelScope(scopeB);

    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(events, hasLength(1));
    expect(events.first.normalizedPath, '/Anime/葬送的芙莉莲');
    expect(provider.searchCalls, 1);

    final patched = applyResolvedMetadataToItem(
      const MediaItem(id: 'd:/Anime/葬送的芙莉莲', name: 'Raw', type: MediaType.series),
      events.first.resolved!,
    );
    expect(patched.name, '葬送的芙莉莲');
    expect(patched.poster?.url(), 'https://lain.bgm.tv/pic/cover/l/400602.jpg');

    // Re-enqueuing an already-cached path (e.g. after provider invalidation)
    // must NOT re-emit updates or cause an infinite reload loop.
    queue.enqueue(
      serverId: 'wd-1',
      normalizedPath: '/Anime/葬送的芙莉莲',
      isDirectory: true,
      mediaKind: MetadataMediaKind.series,
      scopeToken: scopeA,
    );
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(events, hasLength(1));
  });
}
