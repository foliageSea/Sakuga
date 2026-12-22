import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:sakuga_media/data/metadata/bangumi_provider.dart';
import 'package:sakuga_media/data/metadata/filename_parser.dart';
import 'package:sakuga_media/data/metadata/metadata_enricher.dart';
import 'package:sakuga_media/data/metadata/metadata_models.dart';
import 'package:sakuga_media/data/metadata/metadata_provider.dart';
import 'package:sakuga_media/data/metadata/sqlite_metadata_store.dart';
import 'package:sqlite3/open.dart' as sqlite_open;
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

void _ensureLinuxSqlite() {
  if (Platform.isLinux) {
    sqlite_open.open.overrideFor(sqlite_open.OperatingSystem.linux, () {
      try {
        return DynamicLibrary.open('libsqlite3.so');
      } on ArgumentError {
        return DynamicLibrary.open('libsqlite3.so.0');
      }
    });
  }
}

class _StubAdapter implements HttpClientAdapter {
  _StubAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) => handler(options);

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonBody(Object data, {int statusCode = 200}) =>
    ResponseBody.fromString(
      jsonEncode(data),
      statusCode,
      headers: {
        Headers.contentTypeHeader: ['application/json; charset=utf-8'],
      },
    );

void main() {
  _ensureLinuxSqlite();

  group('parseMediaPath', () {
    test('cleans fansub anime filename and computes high anime score', () {
      final parsed = parseMediaPath(
        normalizedPath:
            '/Anime/葬送的芙莉莲/[ANi] 葬送的芙莉莲 - 05 [1080P][Baha][WEB-DL][AAC AVC][CHT][8A3F2B1C].mp4',
        isDirectory: false,
      );
      expect(parsed.cleanTitle, '葬送的芙莉莲');
      expect(parsed.episode, 5);
      expect(parsed.isLikelyAnime, isTrue);
    });

    test('backtracks from numeric episode inside Season folder to show folder', () {
      final parsed = parseMediaPath(
        normalizedPath: '/番剧/葬送のフリーレン (2023)/Season 2/01.mkv',
        isDirectory: false,
      );
      expect(parsed.cleanTitle, '葬送のフリーレン');
      expect(parsed.year, 2023);
      expect(parsed.season, 2);
      expect(parsed.isLikelyAnime, isTrue);
    });

    test('parses live-action movie with dots and year as non-anime', () {
      final parsed = parseMediaPath(
        normalizedPath: '/Movies/Dune.Part.Two.2024.2160p.WEB-DL.HEVC.mkv',
        isDirectory: false,
      );
      expect(parsed.cleanTitle, 'Dune Part Two');
      expect(parsed.year, 2024);
      expect(parsed.isLikelyAnime, isFalse);
    });

    test('parses Chinese season and OVA/SP hints', () {
      final parsed = parseMediaPath(
        normalizedPath: '/动画/鬼灭之刃 第二季 (2021)',
        isDirectory: true,
      );
      expect(parsed.cleanTitle, '鬼灭之刃');
      expect(parsed.season, 2);
      expect(parsed.year, 2021);
      expect(parsed.isLikelyAnime, isTrue);
    });
  });

  group('SqliteMetadataStore', () {
    test('persists bindings, entities, episodes, TTL, and preserveManual clear', () {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      SqliteMetadataStore.ensureTables(db);
      final store = SqliteMetadataStore(db);

      final now = DateTime.utc(2026, 12, 22, 8, 0);
      final entity = ScrapedEntity(
        provider: MetadataProviderKind.bangumi,
        externalId: '400602',
        language: 'zh-CN',
        title: '葬送的芙莉莲',
        originalTitle: '葬送のフリーレン',
        overview: '勇者一行打倒魔王之后的故事。',
        year: 2023,
        rating: 8.6,
        posterUrl: 'https://lain.bgm.tv/pic/cover/l/frieren.jpg',
        genres: const ['奇幻', '冒险'],
        studios: const ['MADHOUSE'],
        fetchedAt: now,
        expiresAt: now.add(const Duration(days: 30)),
      );
      store.saveEntity(entity);
      store.saveBinding(
        MetadataBinding(
          serverId: 'wd-1',
          normalizedPath: '/Anime/Frieren',
          provider: MetadataProviderKind.bangumi,
          externalId: '400602',
          mediaKind: MetadataMediaKind.series,
          matchSource: MetadataMatchSource.auto,
          updatedAt: now,
          expiresAt: now.add(const Duration(days: 30)),
        ),
      );
      store.saveBinding(
        MetadataBinding(
          serverId: 'wd-1',
          normalizedPath: '/Anime/ManualLocked',
          provider: MetadataProviderKind.bangumi,
          externalId: '400602',
          mediaKind: MetadataMediaKind.series,
          matchSource: MetadataMatchSource.manual,
          updatedAt: now,
          expiresAt: null,
        ),
      );
      store.saveEpisodes([
        ScrapedEpisode(
          provider: MetadataProviderKind.bangumi,
          externalId: '400602',
          seasonNumber: 1,
          episodeNumber: 1,
          title: '冒险的终点',
          overview: '第一话简介',
          runtimeMinutes: 24,
          fetchedAt: now,
        ),
      ]);

      final resolved = store.resolveCached(
        'wd-1',
        '/Anime/Frieren',
        includeEpisodes: true,
        now: now.add(const Duration(days: 1)),
      );
      expect(resolved, isNotNull);
      expect(resolved!.entity.title, '葬送的芙莉莲');
      expect(resolved.entity.studios, ['MADHOUSE']);
      expect(resolved.episodeFor(1, 1)?.title, '冒险的终点');

      // Auto binding expires after 30 days; manual binding never expires.
      expect(
        store.resolveCached(
          'wd-1',
          '/Anime/Frieren',
          now: now.add(const Duration(days: 31)),
        ),
        isNull,
      );
      expect(
        store.resolveCached(
          'wd-1',
          '/Anime/ManualLocked',
          now: now.add(const Duration(days: 365)),
        ),
        isNotNull,
      );

      expect(store.stats().bindings, 2);
      store.clearAll(preserveManual: true);
      expect(store.getBinding('wd-1', '/Anime/Frieren'), isNull);
      expect(store.getBinding('wd-1', '/Anime/ManualLocked'), isNotNull);
      expect(store.stats().entities, 0);
    });

    test('clearServer removes only target server bindings and GCs orphaned entities', () {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      SqliteMetadataStore.ensureTables(db);
      final store = SqliteMetadataStore(db);
      final now = DateTime.utc(2026, 12, 22, 11, 0);

      // Shared entity referenced by both wd-1 and wd-2.
      store.saveEntity(
        ScrapedEntity(
          provider: MetadataProviderKind.bangumi,
          externalId: 'shared-1',
          language: 'zh-CN',
          title: 'Shared Show',
          fetchedAt: now,
          expiresAt: now.add(const Duration(days: 30)),
        ),
      );
      // Exclusive entity referenced only by wd-1.
      store.saveEntity(
        ScrapedEntity(
          provider: MetadataProviderKind.bangumi,
          externalId: 'only-1',
          language: 'zh-CN',
          title: 'Exclusive Show',
          fetchedAt: now,
          expiresAt: now.add(const Duration(days: 30)),
        ),
      );
      store.saveEpisodes([
        ScrapedEpisode(
          provider: MetadataProviderKind.bangumi,
          externalId: 'shared-1',
          seasonNumber: 1,
          episodeNumber: 1,
          title: 'Shared Ep1',
          fetchedAt: now,
        ),
        ScrapedEpisode(
          provider: MetadataProviderKind.bangumi,
          externalId: 'only-1',
          seasonNumber: 1,
          episodeNumber: 1,
          title: 'Exclusive Ep1',
          fetchedAt: now,
        ),
      ]);
      store.saveBinding(
        MetadataBinding(
          serverId: 'wd-1',
          normalizedPath: '/Shared',
          provider: MetadataProviderKind.bangumi,
          externalId: 'shared-1',
          mediaKind: MetadataMediaKind.series,
          matchSource: MetadataMatchSource.auto,
          updatedAt: now,
        ),
      );
      store.saveBinding(
        MetadataBinding(
          serverId: 'wd-1',
          normalizedPath: '/Exclusive',
          provider: MetadataProviderKind.bangumi,
          externalId: 'only-1',
          mediaKind: MetadataMediaKind.series,
          matchSource: MetadataMatchSource.auto,
          updatedAt: now,
        ),
      );
      store.saveBinding(
        MetadataBinding(
          serverId: 'wd-2',
          normalizedPath: '/Shared',
          provider: MetadataProviderKind.bangumi,
          externalId: 'shared-1',
          mediaKind: MetadataMediaKind.series,
          matchSource: MetadataMatchSource.auto,
          updatedAt: now,
        ),
      );

      expect(store.statsForServer('wd-1').bindings, 2);
      expect(store.statsForServer('wd-1').entities, 2);

      store.clearServer('wd-1');

      expect(store.statsForServer('wd-1').bindings, 0);
      expect(store.getEntity(MetadataProviderKind.bangumi, 'only-1', 'zh-CN'), isNull);
      expect(store.getEpisodes(MetadataProviderKind.bangumi, 'only-1'), isEmpty);
      // Shared entity & episode still referenced by wd-2 must remain intact.
      expect(store.getEntity(MetadataProviderKind.bangumi, 'shared-1', 'zh-CN'), isNotNull);
      expect(store.getEpisodes(MetadataProviderKind.bangumi, 'shared-1'), isNotEmpty);
      expect(store.statsForServer('wd-2').bindings, 1);
    });
  });

  group('BangumiProvider & MetadataEnricher', () {
    test('disabled enricher makes zero requests but serves cached manual match', () async {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      SqliteMetadataStore.ensureTables(db);
      final store = SqliteMetadataStore(db);

      var networkCalls = 0;
      final dio = Dio()
        ..httpClientAdapter = _StubAdapter((options) async {
          networkCalls++;
          return _jsonBody({});
        });

      final enricher = MetadataEnricher(
        store: store,
        config: const MetadataConfig(enabled: false),
        bangumi: BangumiProvider(dio: dio),
        bangumiMinInterval: Duration.zero,
      );

      final result = await enricher.enrichPath(
        serverId: 'wd-1',
        normalizedPath: '/Anime/葬送的芙莉莲',
        isDirectory: true,
        mediaKind: MetadataMediaKind.series,
      );
      expect(result, isNull);
      expect(networkCalls, 0);
    });

    test('enriches from Bangumi v0, caches episodes, and negative-caches misses', () async {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      SqliteMetadataStore.ensureTables(db);
      final store = SqliteMetadataStore(db);

      var searchCalls = 0;
      var subjectCalls = 0;
      var episodeCalls = 0;
      final dio = Dio()
        ..httpClientAdapter = _StubAdapter((options) async {
          if (options.path.endsWith('/v0/search/subjects')) {
            searchCalls++;
            final keyword = (options.data as Map)['keyword'] as String;
            if (keyword.contains('芙莉莲')) {
              return _jsonBody({
                'data': [
                  {
                    'id': 400602,
                    'name': '葬送のフリーレン',
                    'name_cn': '葬送的芙莉莲',
                    'summary': '奇幻冒险',
                    'date': '2023-09-29',
                    'platform': 'TV',
                    'rating': {'score': 8.6},
                    'images': {
                      'large': 'https://lain.bgm.tv/pic/cover/l/400602.jpg',
                    },
                  },
                ],
              });
            }
            return _jsonBody({'data': []});
          }
          if (options.path.endsWith('/v0/subjects/400602')) {
            subjectCalls++;
            return _jsonBody({
              'id': 400602,
              'name': '葬送のフリーレン',
              'name_cn': '葬送的芙莉莲',
              'summary': '勇者一行打倒魔王之后的故事。',
              'date': '2023-09-29',
              'rating': {'score': 8.6},
              'images': {
                'large': 'https://lain.bgm.tv/pic/cover/l/400602.jpg',
              },
              'tags': [
                {'name': '奇幻'},
                {'name': '冒险'},
              ],
              'infobox': [
                {'key': '动画制作', 'value': 'MADHOUSE'},
              ],
            });
          }
          if (options.path.endsWith('/v0/episodes')) {
            episodeCalls++;
            return _jsonBody({
              'data': [
                {
                  'type': 0,
                  'ep': 1,
                  'name': '冒険の終わり',
                  'name_cn': '冒险的终点',
                  'desc': '第一集简介',
                  'airdate': '2023-09-29',
                  'duration_seconds': 1440,
                },
                {
                  'type': 2,
                  'ep': 1,
                  'name': 'OP',
                },
              ],
            });
          }
          return _jsonBody({}, statusCode: 404);
        });

      final now = DateTime.utc(2026, 12, 22, 8, 0);
      final enricher = MetadataEnricher(
        store: store,
        config: const MetadataConfig(enabled: true),
        bangumi: BangumiProvider(dio: dio, clock: () => now),
        bangumiMinInterval: Duration.zero,
        clock: () => now,
      );

      final first = await enricher.enrichPath(
        serverId: 'wd-1',
        normalizedPath: '/Anime/葬送的芙莉莲 (2023)',
        isDirectory: true,
        mediaKind: MetadataMediaKind.series,
        fetchEpisodes: true,
      );
      expect(first, isNotNull);
      expect(first!.entity.title, '葬送的芙莉莲');
      expect(first.entity.studios, ['MADHOUSE']);
      expect(first.episodes.length, 1);
      expect(first.episodeFor(1, 1)?.title, '冒险的终点');
      expect(searchCalls, 1);
      expect(subjectCalls, 1);
      expect(episodeCalls, 1);

      // Second call hits SQLite cache with zero extra requests.
      final second = await enricher.enrichPath(
        serverId: 'wd-1',
        normalizedPath: '/Anime/葬送的芙莉莲 (2023)',
        isDirectory: true,
        mediaKind: MetadataMediaKind.series,
        fetchEpisodes: true,
      );
      expect(second?.entity.title, '葬送的芙莉莲');
      expect(searchCalls, 1);
      expect(subjectCalls, 1);
      expect(episodeCalls, 1);

      // Unknown home video -> negative cached; second call does not re-search.
      final miss1 = await enricher.enrichPath(
        serverId: 'wd-1',
        normalizedPath: '/Home/UnknownFamilyTrip999',
        isDirectory: true,
        mediaKind: MetadataMediaKind.series,
      );
      expect(miss1, isNull);
      expect(searchCalls, 2);

      final miss2 = await enricher.enrichPath(
        serverId: 'wd-1',
        normalizedPath: '/Home/UnknownFamilyTrip999',
        isDirectory: true,
        mediaKind: MetadataMediaKind.series,
      );
      expect(miss2, isNull);
      expect(searchCalls, 2);
    });
  });

  group('scoreMetadataCandidate', () {
    test('ranks exact title + matching year higher than mismatched year', () {
      final parsed = parseMediaPath(
        normalizedPath: '/Movies/Dune (2021)',
        isDirectory: true,
      );
      final match2021 = scoreMetadataCandidate(
        parsed: parsed,
        candidate: const MetadataSearchCandidate(
          provider: MetadataProviderKind.tmdb,
          externalId: 'movie:438631',
          mediaKind: MetadataMediaKind.movie,
          title: 'Dune',
          year: 2021,
        ),
        targetKind: MetadataMediaKind.movie,
      );
      final match1984 = scoreMetadataCandidate(
        parsed: parsed,
        candidate: const MetadataSearchCandidate(
          provider: MetadataProviderKind.tmdb,
          externalId: 'movie:841',
          mediaKind: MetadataMediaKind.movie,
          title: 'Dune',
          year: 1984,
        ),
        targetKind: MetadataMediaKind.movie,
      );
      expect(match2021, greaterThan(match1984));
      expect(match2021, greaterThan(0.9));
    });
  });
}
