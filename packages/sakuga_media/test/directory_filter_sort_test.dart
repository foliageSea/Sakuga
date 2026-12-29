import 'package:sakuga_media/data/directory_media/directory_media_client.dart';
import 'package:sakuga_media/data/media_server/media_models.dart';
import 'package:sakuga_media/data/media_server/playback_models.dart';
import 'package:sakuga_media/data/media_server/server_profile.dart';
import 'package:sakuga_media/data/metadata/metadata_models.dart';
import 'package:sakuga_media/data/metadata/sqlite_metadata_store.dart';
import 'package:sakuga_media/data/webdav/webdav_nfo.dart';
import 'package:sakuga_media/data/webdav/webdav_protocol.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

class _FakeDirectoryClient extends DirectoryMediaClient {
  _FakeDirectoryClient({
    required super.server,
    required this.tree,
    super.metadataStore,
    super.playedItemIdsLoader,
  });

  final Map<String, List<WebDavEntry>> tree;
  final List<String> listedPaths = [];

  @override
  String get defaultLabel => 'FakeDir';

  @override
  void requireReady() {}

  @override
  Future<List<WebDavEntry>> listDirectory(String relativePath) async {
    final normalized = WebDavPathCodec.normalizeRelativePath(relativePath);
    listedPaths.add(normalized);
    return tree[normalized] ?? const [];
  }

  @override
  Future<WebDavNfoMetadata?> fetchNfo(WebDavEntry entry) async => null;

  @override
  MediaImageResource? imageResourceFor(WebDavEntry? entry) => null;

  @override
  Future<List<MediaUser>> users() async => const [
    MediaUser(id: 'local', name: 'Local'),
  ];

  @override
  Future<PlaybackSource> playbackSource(
    String userId,
    String itemId, {
    Duration? startPosition,
    int? maxStreamingBitrate,
    int? maxVideoHeight,
  }) => throw UnimplementedError();

  @override
  Future<void> stopTranscoding(PlaybackSession session) async {}
}

void main() {
  late Database db;
  late SqliteMetadataStore store;
  late Map<String, List<WebDavEntry>> tree;

  WebDavEntry entry(
    String relativePath, {
    bool isDirectory = false,
    DateTime? lastModified,
  }) => WebDavEntry(
    relativePath: relativePath,
    name: relativePath.split('/').last,
    isDirectory: isDirectory,
    uri: Uri.parse('http://127.0.0.1:18080/dav$relativePath'),
    lastModified: lastModified,
  );

  setUp(() {
    db = sqlite3.openInMemory();
    SqliteMetadataStore.ensureTables(db);
    store = SqliteMetadataStore(db);

    tree = {
      '/Anime': [
        entry(
          '/Anime/Frieren',
          isDirectory: true,
          lastModified: DateTime.utc(2025, 1, 10),
        ),
        entry(
          '/Anime/Bocchi',
          isDirectory: true,
          lastModified: DateTime.utc(2025, 1, 20),
        ),
        entry(
          '/Anime/Unscraped',
          isDirectory: true,
          lastModified: DateTime.utc(2025, 1, 5),
        ),
        entry(
          '/Anime/Eva',
          isDirectory: true,
          lastModified: DateTime.utc(2025, 1, 15),
        ),
      ],
      '/Anime/Frieren': [
        entry('/Anime/Frieren/01.mkv'),
        entry('/Anime/Frieren/02.mkv'),
      ],
      '/Anime/Bocchi': [
        entry('/Anime/Bocchi/01.mkv'),
        entry('/Anime/Bocchi/02.mkv'),
      ],
      '/Anime/Unscraped': [
        entry('/Anime/Unscraped/01.mkv'),
        entry('/Anime/Unscraped/02.mkv'),
      ],
      '/Anime/Eva': [
        entry('/Anime/Eva/01.mkv'),
        entry('/Anime/Eva/02.mkv'),
      ],
    };

    final now = DateTime.now().toUtc();
    final expires = now.add(const Duration(days: 30));
    void seed({
      required String path,
      required String extId,
      required String title,
      required int year,
      required double rating,
      required List<String> genres,
    }) {
      store.saveBinding(
        MetadataBinding(
          serverId: 'srv-1',
          normalizedPath: path,
          provider: MetadataProviderKind.bangumi,
          externalId: extId,
          mediaKind: MetadataMediaKind.series,
          matchSource: MetadataMatchSource.auto,
          updatedAt: now,
          expiresAt: expires,
        ),
      );
      store.saveEntity(
        ScrapedEntity(
          provider: MetadataProviderKind.bangumi,
          externalId: extId,
          language: 'zh-CN',
          title: title,
          year: year,
          rating: rating,
          genres: genres,
          fetchedAt: now,
          expiresAt: expires,
        ),
      );
    }

    seed(
      path: '/Anime/Frieren',
      extId: '1',
      title: '葬送的芙莉莲',
      year: 2023,
      rating: 9.1,
      genres: const ['奇幻', '冒险'],
    );
    seed(
      path: '/Anime/Bocchi',
      extId: '2',
      title: '孤独摇滚！',
      year: 2022,
      rating: 8.8,
      genres: const ['音乐', '日常'],
    );
    seed(
      path: '/Anime/Eva',
      extId: '3',
      title: '新世纪福音战士',
      year: 1995,
      rating: 9.4,
      genres: const ['科幻', '奇幻'],
    );
    // Out-of-scope binding in another directory should NOT leak into /Anime.
    seed(
      path: '/Movies/Other',
      extId: '99',
      title: 'Other',
      year: 2010,
      rating: 7.0,
      genres: const ['惊悚'],
    );
  });

  tearDown(() => db.dispose());

  test('disables library filter & sort when metadata scraping is off', () async {
    const server = ServerProfile(
      id: 'srv-1',
      name: 'WebDAV',
      type: MediaServerType.webdav,
      baseUrl: 'http://127.0.0.1:18080/dav',
      webDavMetadataMode: WebDavMetadataMode.off,
    );
    expect(server.supportsLibraryOptions, isFalse);
    expect(server.supportsLibraryGenreFilter, isFalse);

    final client = _FakeDirectoryClient(
      server: server,
      tree: tree,
      metadataStore: store,
    );
    final animeId = client.codec.encode('/Anime', isDirectory: true);
    expect(await client.genres('local', animeId), isEmpty);
    expect(await client.years('local', animeId), isEmpty);

    // Passing filter/sort does not alter directory order when scraping is off.
    final page = await client.items(
      'local',
      animeId,
      genre: '奇幻',
      sort: MediaSort.rating,
      descending: true,
    );
    expect(page.items, hasLength(4));
  });

  test('aggregates genres & years only from direct children (Option A)', () async {
    const server = ServerProfile(
      id: 'srv-1',
      name: 'WebDAV',
      type: MediaServerType.webdav,
      baseUrl: 'http://127.0.0.1:18080/dav',
      webDavMetadataMode: WebDavMetadataMode.auto,
    );
    expect(server.supportsLibraryOptions, isTrue);
    expect(server.supportsLibraryGenreFilter, isTrue);

    final client = _FakeDirectoryClient(
      server: server,
      tree: tree,
      metadataStore: store,
    );
    final animeId = client.codec.encode('/Anime', isDirectory: true);

    final genres = await client.genres('local', animeId);
    expect(genres, containsAll(['冒险', '奇幻', '日常', '科幻', '音乐']));
    expect(genres, isNot(contains('惊悚')));

    final years = await client.years('local', animeId);
    expect(years, [2023, 2022, 1995]);
  });

  test('filters by genre, year, and played status before probing subfolders', () async {
    const server = ServerProfile(
      id: 'srv-1',
      name: 'WebDAV',
      type: MediaServerType.webdav,
      baseUrl: 'http://127.0.0.1:18080/dav',
      webDavMetadataMode: WebDavMetadataMode.auto,
    );
    final codec = WebDavPathCodec();
    final frierenId = codec.encode('/Anime/Frieren', isDirectory: true);
    final client = _FakeDirectoryClient(
      server: server,
      tree: tree,
      metadataStore: store,
      playedItemIdsLoader: (_) async => {frierenId},
    );
    final animeId = codec.encode('/Anime', isDirectory: true);

    client.listedPaths.clear();
    final fantasy = await client.items('local', animeId, genre: '奇幻');
    expect(fantasy.totalRecordCount, 2);
    expect(fantasy.items.map((e) => e.name).toSet(), {'葬送的芙莉莲', '新世纪福音战士'});
    // Only /Anime and the 2 matched subfolders were listed — zero IO for Bocchi/Unscraped.
    expect(
      client.listedPaths.toSet(),
      {'/Anime', '/Anime/Frieren', '/Anime/Eva'},
    );

    final playedFantasy = await client.items(
      'local',
      animeId,
      genre: '奇幻',
      isPlayed: true,
    );
    expect(playedFantasy.items.map((e) => e.name).toList(), ['葬送的芙莉莲']);

    final unwatchedFantasy = await client.items(
      'local',
      animeId,
      genre: '奇幻',
      isPlayed: false,
    );
    expect(unwatchedFantasy.items.map((e) => e.name).toList(), ['新世纪福音战士']);

    final byYear = await client.items('local', animeId, year: 2022);
    expect(byYear.items.map((e) => e.name).toList(), ['孤独摇滚！']);
  });

  test('sorts by rating, year, dateAdded, and name with nulls last', () async {
    const server = ServerProfile(
      id: 'srv-1',
      name: 'WebDAV',
      type: MediaServerType.webdav,
      baseUrl: 'http://127.0.0.1:18080/dav',
      webDavMetadataMode: WebDavMetadataMode.auto,
    );
    final client = _FakeDirectoryClient(
      server: server,
      tree: tree,
      metadataStore: store,
    );
    final animeId = client.codec.encode('/Anime', isDirectory: true);

    final byRatingDesc = await client.items(
      'local',
      animeId,
      sort: MediaSort.rating,
      descending: true,
    );
    expect(
      byRatingDesc.items.map((e) => e.name).toList(),
      ['新世纪福音战士', '葬送的芙莉莲', '孤独摇滚！', 'Unscraped'],
    );

    final byYearAsc = await client.items(
      'local',
      animeId,
      sort: MediaSort.year,
      descending: false,
    );
    expect(
      byYearAsc.items.map((e) => e.name).toList(),
      ['新世纪福音战士', '孤独摇滚！', '葬送的芙莉莲', 'Unscraped'],
    );

    final byDateDesc = await client.items(
      'local',
      animeId,
      sort: MediaSort.dateAdded,
      descending: true,
    );
    expect(
      byDateDesc.items.map((e) => e.name).toList(),
      ['孤独摇滚！', '新世纪福音战士', '葬送的芙莉莲', 'Unscraped'],
    );
  });

  test(
    'resolves genres, years, filters, isPlayed, and sorting for single-video movie subfolders',
    () async {
      final now = DateTime.now().toUtc();
      final expires = now.add(const Duration(days: 30));
      void seedMovie({
        required String videoPath,
        required String extId,
        required String title,
        required int year,
        required double rating,
        required List<String> genres,
      }) {
        store.saveBinding(
          MetadataBinding(
            serverId: 'srv-1',
            normalizedPath: videoPath,
            provider: MetadataProviderKind.tmdb,
            externalId: extId,
            mediaKind: MetadataMediaKind.movie,
            matchSource: MetadataMatchSource.auto,
            updatedAt: now,
            expiresAt: expires,
          ),
        );
        store.saveEntity(
          ScrapedEntity(
            provider: MetadataProviderKind.tmdb,
            externalId: extId,
            language: 'zh-CN',
            title: title,
            year: year,
            rating: rating,
            genres: genres,
            fetchedAt: now,
            expiresAt: expires,
          ),
        );
      }

      tree['/Movies'] = [
        entry('/Movies/Dune.Part.Two', isDirectory: true),
        entry('/Movies/Interstellar', isDirectory: true),
        entry('/Movies/Your.Name', isDirectory: true),
      ];
      tree['/Movies/Dune.Part.Two'] = [
        entry('/Movies/Dune.Part.Two/Dune.Part.Two.mkv'),
      ];
      tree['/Movies/Interstellar'] = [
        entry('/Movies/Interstellar/Interstellar.mkv'),
      ];
      tree['/Movies/Your.Name'] = [
        entry('/Movies/Your.Name/Your.Name.mkv'),
      ];

      seedMovie(
        videoPath: '/Movies/Dune.Part.Two/Dune.Part.Two.mkv',
        extId: 'm1',
        title: '沙丘2',
        year: 2024,
        rating: 8.1,
        genres: const ['科幻', '冒险'],
      );
      seedMovie(
        videoPath: '/Movies/Interstellar/Interstellar.mkv',
        extId: 'm2',
        title: '星际穿越',
        year: 2014,
        rating: 8.5,
        genres: const ['科幻', '剧情'],
      );
      seedMovie(
        videoPath: '/Movies/Your.Name/Your.Name.mkv',
        extId: 'm3',
        title: '你的名字。',
        year: 2016,
        rating: 8.5,
        genres: const ['动画', '爱情'],
      );

      const server = ServerProfile(
        id: 'srv-1',
        name: 'WebDAV',
        type: MediaServerType.webdav,
        baseUrl: 'http://127.0.0.1:18080/dav',
        webDavMetadataMode: WebDavMetadataMode.auto,
      );
      final codec = WebDavPathCodec();
      final duneVideoId = codec.encode(
        '/Movies/Dune.Part.Two/Dune.Part.Two.mkv',
        isDirectory: false,
      );
      final client = _FakeDirectoryClient(
        server: server,
        tree: tree,
        metadataStore: store,
        playedItemIdsLoader: (_) async => {duneVideoId},
      );
      final moviesId = client.codec.encode('/Movies', isDirectory: true);

      expect(
        await client.genres('local', moviesId),
        ['冒险', '剧情', '动画', '爱情', '科幻'],
      );
      expect(await client.years('local', moviesId), [2024, 2016, 2014]);

      // Filtering by genre only inspects matched movie subfolders.
      client.listedPaths.clear();
      final sciFi = await client.items('local', moviesId, genre: '科幻');
      expect(sciFi.items.map((e) => e.name).toList(), ['星际穿越', '沙丘2']);
      expect(client.listedPaths, isNot(contains('/Movies/Your.Name')));

      // isPlayed matches the child video's item ID.
      final played = await client.items('local', moviesId, isPlayed: true);
      expect(played.items.map((e) => e.name).toList(), ['沙丘2']);

      // Sorting by year descending.
      final byYearDesc = await client.items(
        'local',
        moviesId,
        sort: MediaSort.year,
        descending: true,
      );
      expect(
        byYearDesc.items.map((e) => e.name).toList(),
        ['沙丘2', '你的名字。', '星际穿越'],
      );
    },
  );
}
