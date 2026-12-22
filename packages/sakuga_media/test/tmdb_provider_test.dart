import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:sakuga_media/data/metadata/bangumi_provider.dart';
import 'package:sakuga_media/data/metadata/metadata_enricher.dart';
import 'package:sakuga_media/data/metadata/metadata_models.dart';
import 'package:sakuga_media/data/metadata/sqlite_metadata_store.dart';
import 'package:sakuga_media/data/metadata/tmdb_provider.dart';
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

ResponseBody _json(Object body, {int status = 200}) => ResponseBody.fromString(
  jsonEncode(body),
  status,
  headers: {
    Headers.contentTypeHeader: ['application/json; charset=utf-8'],
  },
);

void main() {
  _ensureLinuxSqlite();

  group('TmdbProvider', () {
    test('supports custom proxy URLs, Bearer auth, detail, and season episodes', () async {
      final seenUris = <Uri>[];
      String? seenAuth;
      final dio = Dio()
        ..httpClientAdapter = _StubAdapter((options) async {
          seenUris.add(options.uri);
          seenAuth = options.headers['Authorization']?.toString();
          if (options.uri.path.endsWith('/search/tv')) {
            return _json({
              'results': [
                {
                  'id': 209867,
                  'name': '葬送的芙莉莲',
                  'original_name': '葬送のフリーレン',
                  'first_air_date': '2023-09-29',
                  'poster_path': '/frieren_poster.jpg',
                  'backdrop_path': '/frieren_bg.jpg',
                  'overview': '勇者一行之后的故事',
                  'vote_average': 8.9,
                },
              ],
            });
          }
          if (options.uri.path.endsWith('/tv/209867')) {
            return _json({
              'id': 209867,
              'name': '葬送的芙莉莲',
              'original_name': '葬送のフリーレン',
              'first_air_date': '2023-09-29',
              'status': 'Returning Series',
              'poster_path': '/frieren_poster.jpg',
              'backdrop_path': '/frieren_bg.jpg',
              'overview': '勇者一行之后的故事',
              'vote_average': 8.9,
              'genres': [
                {'id': 16, 'name': '动画'},
                {'id': 10759, 'name': '奇幻'},
              ],
              'production_companies': [
                {'id': 1, 'name': 'MADHOUSE'},
              ],
              'credits': {
                'cast': [
                  {
                    'id': 11,
                    'name': '种崎敦美',
                    'character': '芙莉莲',
                    'profile_path': '/cv.jpg',
                  },
                ],
              },
              'images': {
                'logos': [
                  {
                    'file_path': '/vector_logo.svg',
                    'iso_639_1': 'zh',
                    'vote_average': 9.0,
                    'width': 1000,
                  },
                  {
                    'file_path': '/frieren_en.png',
                    'iso_639_1': 'en',
                    'vote_average': 8.0,
                    'width': 800,
                  },
                  {
                    'file_path': '/frieren_zh.png',
                    'iso_639_1': 'zh',
                    'vote_average': 7.5,
                    'width': 700,
                  },
                ],
              },
            });
          }
          if (options.uri.path.endsWith('/tv/209867/season/1')) {
            return _json({
              'episodes': [
                {
                  'episode_number': 1,
                  'name': '冒险的终点',
                  'overview': '第一话',
                  'still_path': '/ep1.jpg',
                  'runtime': 24,
                  'air_date': '2023-09-29',
                },
              ],
            });
          }
          return _json({}, status: 404);
        });

      final provider = TmdbProvider(
        readAccessToken: 'eyJhbGci.payload.signature',
        dio: dio,
        apiBaseUrl: 'https://tmdb-proxy.example/3',
        imageBaseUrl: 'https://tmdb-img.example/t/p',
      );

      final hits = await provider.search(
        '葬送的芙莉莲',
        kind: MetadataMediaKind.series,
        year: 2023,
      );
      expect(seenAuth, 'Bearer eyJhbGci.payload.signature');
      expect(seenUris.first.host, 'tmdb-proxy.example');
      expect(hits, hasLength(1));
      expect(hits.first.externalId, 'tv:209867');
      expect(
        hits.first.posterUrl,
        'https://tmdb-img.example/t/p/w500/frieren_poster.jpg',
      );
      expect(
        hits.first.backdropUrl,
        'https://tmdb-img.example/t/p/w1280/frieren_bg.jpg',
      );

      final entity = await provider.fetchEntity(
        'tv:209867',
        kind: MetadataMediaKind.series,
      );
      expect(entity, isNotNull);
      expect(entity!.isOngoing, isTrue);
      expect(entity.studios, ['MADHOUSE']);
      expect(entity.people.first.name, '种崎敦美');
      expect(
        entity.logoUrl,
        'https://tmdb-img.example/t/p/w500/frieren_zh.png',
      );

      final episodes = await provider.fetchEpisodes(
        'tv:209867',
        kind: MetadataMediaKind.series,
        seasonNumber: 1,
      );
      expect(episodes, hasLength(1));
      expect(
        episodes.first.stillUrl,
        'https://tmdb-img.example/t/p/w780/ep1.jpg',
      );
    });

    test('supports 32-char v3 API key via query param, auto /3 suffix, and year-less fallback', () async {
      final seenUris = <Uri>[];
      String? seenAuth;
      final dio = Dio()
        ..httpClientAdapter = _StubAdapter((options) async {
          seenUris.add(options.uri);
          seenAuth = options.headers['Authorization']?.toString();
          if (options.uri.queryParameters.containsKey('first_air_date_year')) {
            return _json({'results': []});
          }
          return _json({
            'results': [
              {
                'id': 85937,
                'name': '鬼灭之刃',
                'original_name': '鬼滅の刃',
                'first_air_date': '2019-04-06',
                'poster_path': '/knY.jpg',
              },
            ],
          });
        });

      final provider = TmdbProvider(
        readAccessToken: '0123456789abcdef0123456789abcdef',
        dio: dio,
        apiBaseUrl: 'https://tmdb-mirror.example',
      );

      final hits = await provider.search(
        '鬼灭之刃',
        kind: MetadataMediaKind.series,
        year: 2021,
      );
      expect(seenAuth, isNull);
      expect(seenUris, hasLength(2));
      expect(seenUris.first.path, '/3/search/tv');
      expect(
        seenUris.first.queryParameters['api_key'],
        '0123456789abcdef0123456789abcdef',
      );
      expect(seenUris.last.queryParameters.containsKey('first_air_date_year'), isFalse);
      expect(hits, hasLength(1));
      expect(hits.first.externalId, 'tv:85937');
    });
  });

  group('Dual-source routing (Bangumi + TMDB)', () {
    test('routes anime to Bangumi + supplements TMDB backdrop, and movies to TMDB', () async {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      SqliteMetadataStore.ensureTables(db);
      final store = SqliteMetadataStore(db);

      final bgmDio = Dio()
        ..httpClientAdapter = _StubAdapter((options) async {
          if (options.path.endsWith('/v0/search/subjects')) {
            return _json({
              'data': [
                {
                  'id': 400602,
                  'name': '葬送のフリーレン',
                  'name_cn': '葬送的芙莉莲',
                  'date': '2023-09-29',
                  'platform': 'TV',
                  'images': {'large': 'https://lain.bgm.tv/400602.jpg'},
                },
              ],
            });
          }
          if (options.path.endsWith('/v0/subjects/400602')) {
            return _json({
              'id': 400602,
              'name': '葬送のフリーレン',
              'name_cn': '葬送的芙莉莲',
              'summary': 'Bangumi 简介',
              'date': '2023-09-29',
              'images': {'large': 'https://lain.bgm.tv/400602.jpg'},
            });
          }
          return _json({}, status: 404);
        });

      final tmdbDio = Dio()
        ..httpClientAdapter = _StubAdapter((options) async {
          if (options.uri.path.endsWith('/search/tv')) {
            return _json({
              'results': [
                {
                  'id': 209867,
                  'name': '葬送的芙莉莲',
                  'original_name': '葬送のフリーレン',
                  'first_air_date': '2023-09-29',
                  'backdrop_path': '/frieren_tmdb_bg.jpg',
                },
              ],
            });
          }
          if (options.uri.path.endsWith('/tv/209867/images')) {
            return _json({
              'logos': [
                {
                  'file_path': '/frieren_logo_zh.png',
                  'iso_639_1': 'zh',
                  'vote_average': 8.5,
                  'width': 900,
                },
              ],
            });
          }
          if (options.uri.path.endsWith('/search/movie')) {
            return _json({
              'results': [
                {
                  'id': 693134,
                  'title': 'Dune: Part Two',
                  'original_title': 'Dune: Part Two',
                  'release_date': '2024-02-27',
                  'poster_path': '/dune2.jpg',
                  'backdrop_path': '/dune2_bg.jpg',
                },
              ],
            });
          }
          if (options.uri.path.endsWith('/movie/693134')) {
            return _json({
              'id': 693134,
              'title': '沙丘2',
              'original_title': 'Dune: Part Two',
              'release_date': '2024-02-27',
              'overview': '保罗在厄拉科斯星球的旅程。',
              'poster_path': '/dune2.jpg',
              'backdrop_path': '/dune2_bg.jpg',
            });
          }
          return _json({}, status: 404);
        });

      final enricher = MetadataEnricher(
        store: store,
        config: const MetadataConfig(
          enabled: true,
          sourceMode: MetadataSourceMode.auto,
          tmdbReadAccessToken: 'tok-123',
        ),
        bangumi: BangumiProvider(dio: bgmDio),
        tmdb: TmdbProvider(readAccessToken: 'tok-123', dio: tmdbDio),
        bangumiMinInterval: Duration.zero,
        tmdbMinInterval: Duration.zero,
      );

      // 1. Anime path -> Bangumi primary + TMDB backdrop supplement.
      final anime = await enricher.enrichPath(
        serverId: 'wd-1',
        normalizedPath: '/Anime/[ANi] 葬送的芙莉莲 (2023)',
        isDirectory: true,
        mediaKind: MetadataMediaKind.series,
      );
      expect(anime, isNotNull);
      expect(anime!.entity.provider, MetadataProviderKind.bangumi);
      expect(anime.entity.posterUrl, 'https://lain.bgm.tv/400602.jpg');
      expect(
        anime.effectiveBackdropUrl,
        'https://image.tmdb.org/t/p/w1280/frieren_tmdb_bg.jpg',
      );
      expect(
        anime.entity.logoUrl,
        'https://image.tmdb.org/t/p/w500/frieren_logo_zh.png',
      );

      // 2. Non-anime movie -> TMDB primary.
      final movie = await enricher.enrichPath(
        serverId: 'wd-1',
        normalizedPath: '/Movies/Dune.Part.Two.2024.2160p.mkv',
        isDirectory: false,
        mediaKind: MetadataMediaKind.movie,
      );
      expect(movie, isNotNull);
      expect(movie!.entity.provider, MetadataProviderKind.tmdb);
      expect(movie.entity.title, '沙丘2');
      expect(
        movie.effectiveBackdropUrl,
        'https://image.tmdb.org/t/p/w1280/dune2_bg.jpg',
      );
    });
  });
}
