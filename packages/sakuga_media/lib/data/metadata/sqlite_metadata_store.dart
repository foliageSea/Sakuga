import 'dart:convert';

import 'package:sqlite3/sqlite3.dart';

import '../media_server/media_models.dart';
import 'metadata_models.dart';
import 'metadata_store.dart';

/// SQLite-backed [MetadataStore] shared by native clients and the self-hosted
/// Dart gateway backend. Do not import directly from Flutter Web code.
class SqliteMetadataStore implements MetadataStore {
  SqliteMetadataStore(this._db);

  final Database _db;

  /// Ensures all metadata cache tables exist in [db].
  static void ensureTables(Database db) {
    db.execute('''
      CREATE TABLE IF NOT EXISTS metadata_bindings (
        server_id        TEXT NOT NULL,
        normalized_path  TEXT NOT NULL,
        provider         TEXT,
        external_id      TEXT,
        media_kind       TEXT NOT NULL,
        season_number    INTEGER,
        match_source     TEXT NOT NULL,
        backdrop_url     TEXT,
        updated_at       INTEGER NOT NULL,
        expires_at       INTEGER,
        PRIMARY KEY (server_id, normalized_path)
      );
    ''');

    db.execute('''
      CREATE TABLE IF NOT EXISTS metadata_entities (
        provider         TEXT NOT NULL,
        external_id      TEXT NOT NULL,
        language         TEXT NOT NULL,
        title            TEXT NOT NULL,
        original_title   TEXT,
        overview         TEXT,
        year             INTEGER,
        rating           REAL,
        official_rating  TEXT,
        poster_url       TEXT,
        backdrop_url     TEXT,
        logo_url         TEXT,
        genres_json      TEXT NOT NULL DEFAULT '[]',
        studios_json     TEXT NOT NULL DEFAULT '[]',
        people_json      TEXT NOT NULL DEFAULT '[]',
        is_ongoing       INTEGER NOT NULL DEFAULT 0,
        fetched_at       INTEGER NOT NULL,
        expires_at       INTEGER NOT NULL,
        PRIMARY KEY (provider, external_id, language)
      );
    ''');

    db.execute('''
      CREATE TABLE IF NOT EXISTS metadata_episodes (
        provider         TEXT NOT NULL,
        external_id      TEXT NOT NULL,
        season_number    INTEGER NOT NULL,
        episode_number   INTEGER NOT NULL,
        title            TEXT,
        overview         TEXT,
        still_url        TEXT,
        runtime_minutes  INTEGER,
        air_date         TEXT,
        fetched_at       INTEGER NOT NULL,
        PRIMARY KEY (provider, external_id, season_number, episode_number)
      );
    ''');
  }

  @override
  MetadataBinding? getBinding(String serverId, String normalizedPath) {
    final rows = _db.select(
      '''
      SELECT *
      FROM metadata_bindings
      WHERE server_id = ? AND normalized_path = ?;
      ''',
      [serverId, normalizedPath],
    );
    if (rows.isEmpty) return null;
    return _rowToBinding(rows.first);
  }

  @override
  Map<String, MetadataBinding> getBindings(
    String serverId,
    Iterable<String> normalizedPaths,
  ) {
    final paths = normalizedPaths.toSet().toList();
    if (paths.isEmpty) return const {};
    final placeholders = List.filled(paths.length, '?').join(',');
    final rows = _db.select(
      '''
      SELECT *
      FROM metadata_bindings
      WHERE server_id = ? AND normalized_path IN ($placeholders);
      ''',
      [serverId, ...paths],
    );
    return {
      for (final row in rows)
        row['normalized_path'] as String: _rowToBinding(row),
    };
  }

  @override
  List<MetadataBinding> getBindingsWithPrefix(
    String serverId,
    String pathPrefix,
  ) {
    if (pathPrefix.isEmpty) return const [];
    final lastUnit = pathPrefix.codeUnitAt(pathPrefix.length - 1);
    final upperBound =
        pathPrefix.substring(0, pathPrefix.length - 1) +
        String.fromCharCode(lastUnit + 1);
    final rows = _db.select(
      '''
      SELECT *
      FROM metadata_bindings
      WHERE server_id = ?
        AND normalized_path >= ?
        AND normalized_path < ?;
      ''',
      [serverId, pathPrefix, upperBound],
    );
    return [for (final row in rows) _rowToBinding(row)];
  }

  @override
  void saveBinding(MetadataBinding binding) {
    _db.execute(
      '''
      INSERT INTO metadata_bindings (
        server_id,
        normalized_path,
        provider,
        external_id,
        media_kind,
        season_number,
        match_source,
        backdrop_url,
        updated_at,
        expires_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT(server_id, normalized_path) DO UPDATE SET
        provider      = excluded.provider,
        external_id   = excluded.external_id,
        media_kind    = excluded.media_kind,
        season_number = excluded.season_number,
        match_source  = excluded.match_source,
        backdrop_url  = excluded.backdrop_url,
        updated_at    = excluded.updated_at,
        expires_at    = excluded.expires_at;
      ''',
      [
        binding.serverId,
        binding.normalizedPath,
        binding.provider?.name,
        binding.externalId,
        binding.mediaKind.name,
        binding.seasonNumber,
        binding.matchSource.name,
        binding.backdropUrl,
        binding.updatedAt.toUtc().millisecondsSinceEpoch,
        binding.expiresAt?.toUtc().millisecondsSinceEpoch,
      ],
    );
  }

  @override
  void deleteBinding(String serverId, String normalizedPath) {
    _db.execute(
      '''
      DELETE FROM metadata_bindings
      WHERE server_id = ? AND normalized_path = ?;
      ''',
      [serverId, normalizedPath],
    );
  }

  @override
  List<MetadataBinding> listManualBindings({String? serverId}) {
    final rows = serverId == null
        ? _db.select(
            '''
            SELECT *
            FROM metadata_bindings
            WHERE match_source = ?
            ORDER BY updated_at ASC;
            ''',
            [MetadataMatchSource.manual.name],
          )
        : _db.select(
            '''
            SELECT *
            FROM metadata_bindings
            WHERE server_id = ? AND match_source = ?
            ORDER BY updated_at ASC;
            ''',
            [serverId, MetadataMatchSource.manual.name],
          );
    return [for (final row in rows) _rowToBinding(row)];
  }

  @override
  ScrapedEntity? getEntity(
    MetadataProviderKind provider,
    String externalId,
    String language,
  ) {
    final rows = _db.select(
      '''
      SELECT *
      FROM metadata_entities
      WHERE provider = ? AND external_id = ? AND language = ?;
      ''',
      [provider.name, externalId, language],
    );
    if (rows.isEmpty) return null;
    return _rowToEntity(rows.first);
  }

  @override
  void saveEntity(ScrapedEntity entity) {
    _db.execute(
      '''
      INSERT INTO metadata_entities (
        provider,
        external_id,
        language,
        title,
        original_title,
        overview,
        year,
        rating,
        official_rating,
        poster_url,
        backdrop_url,
        logo_url,
        genres_json,
        studios_json,
        people_json,
        is_ongoing,
        fetched_at,
        expires_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT(provider, external_id, language) DO UPDATE SET
        title           = excluded.title,
        original_title  = excluded.original_title,
        overview        = excluded.overview,
        year            = excluded.year,
        rating          = excluded.rating,
        official_rating = excluded.official_rating,
        poster_url      = excluded.poster_url,
        backdrop_url    = excluded.backdrop_url,
        logo_url        = excluded.logo_url,
        genres_json     = excluded.genres_json,
        studios_json    = excluded.studios_json,
        people_json     = excluded.people_json,
        is_ongoing      = excluded.is_ongoing,
        fetched_at      = excluded.fetched_at,
        expires_at      = excluded.expires_at;
      ''',
      [
        entity.provider.name,
        entity.externalId,
        entity.language,
        entity.title,
        entity.originalTitle,
        entity.overview,
        entity.year,
        entity.rating,
        entity.officialRating,
        entity.posterUrl,
        entity.backdropUrl,
        entity.logoUrl,
        jsonEncode(entity.genres),
        jsonEncode(entity.studios),
        jsonEncode([
          for (final p in entity.people)
            {
              'id': p.id,
              'name': p.name,
              'role': p.role,
              'type': p.type,
              if (p.image != null) 'imageUrl': p.image!.urlTemplate,
            },
        ]),
        entity.isOngoing ? 1 : 0,
        entity.fetchedAt.toUtc().millisecondsSinceEpoch,
        entity.expiresAt.toUtc().millisecondsSinceEpoch,
      ],
    );
  }

  @override
  Map<(int, int), ScrapedEpisode> getEpisodes(
    MetadataProviderKind provider,
    String externalId,
  ) {
    final rows = _db.select(
      '''
      SELECT *
      FROM metadata_episodes
      WHERE provider = ? AND external_id = ?;
      ''',
      [provider.name, externalId],
    );
    final result = <(int, int), ScrapedEpisode>{};
    for (final row in rows) {
      final ep = _rowToEpisode(row);
      result[(ep.seasonNumber, ep.episodeNumber)] = ep;
    }
    return result;
  }

  @override
  void saveEpisodes(List<ScrapedEpisode> episodes) {
    if (episodes.isEmpty) return;
    _db.execute('BEGIN IMMEDIATE;');
    try {
      final stmt = _db.prepare('''
        INSERT INTO metadata_episodes (
          provider,
          external_id,
          season_number,
          episode_number,
          title,
          overview,
          still_url,
          runtime_minutes,
          air_date,
          fetched_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(provider, external_id, season_number, episode_number)
        DO UPDATE SET
          title           = excluded.title,
          overview        = excluded.overview,
          still_url       = excluded.still_url,
          runtime_minutes = excluded.runtime_minutes,
          air_date        = excluded.air_date,
          fetched_at      = excluded.fetched_at;
      ''');
      try {
        for (final ep in episodes) {
          stmt.execute([
            ep.provider.name,
            ep.externalId,
            ep.seasonNumber,
            ep.episodeNumber,
            ep.title,
            ep.overview,
            ep.stillUrl,
            ep.runtimeMinutes,
            ep.airDate,
            ep.fetchedAt.toUtc().millisecondsSinceEpoch,
          ]);
        }
      } finally {
        stmt.dispose();
      }
      _db.execute('COMMIT;');
    } catch (_) {
      try {
        _db.execute('ROLLBACK;');
      } catch (_) {}
      rethrow;
    }
  }

  @override
  ResolvedMetadata? resolveCached(
    String serverId,
    String normalizedPath, {
    String language = 'zh-CN',
    bool includeEpisodes = false,
    DateTime? now,
  }) {
    final binding = getBinding(serverId, normalizedPath);
    if (binding == null || binding.isNegative || !binding.hasTarget) {
      return null;
    }
    final checkTime = now ?? DateTime.now().toUtc();
    if (binding.isExpiredAt(checkTime)) return null;
    final provider = binding.provider!;
    final externalId = binding.externalId!;
    final entity = getEntity(provider, externalId, language);
    if (entity == null) return null;
    final episodes = includeEpisodes
        ? getEpisodes(provider, externalId)
        : const <(int, int), ScrapedEpisode>{};
    return ResolvedMetadata(
      binding: binding,
      entity: entity,
      episodes: episodes,
    );
  }

  @override
  void clearAll({bool preserveManual = false}) {
    _db.execute('BEGIN IMMEDIATE;');
    try {
      if (preserveManual) {
        _db.execute(
          "DELETE FROM metadata_bindings WHERE match_source != 'manual';",
        );
      } else {
        _db.execute('DELETE FROM metadata_bindings;');
      }
      _db.execute('DELETE FROM metadata_entities;');
      _db.execute('DELETE FROM metadata_episodes;');
      _db.execute('COMMIT;');
    } catch (_) {
      try {
        _db.execute('ROLLBACK;');
      } catch (_) {}
      rethrow;
    }
  }

  @override
  void clearServer(String serverId, {bool preserveManual = false}) {
    _db.execute('BEGIN IMMEDIATE;');
    try {
      if (preserveManual) {
        _db.execute(
          '''
          DELETE FROM metadata_bindings
          WHERE server_id = ? AND match_source != 'manual';
          ''',
          [serverId],
        );
      } else {
        _db.execute(
          'DELETE FROM metadata_bindings WHERE server_id = ?;',
          [serverId],
        );
      }
      _db.execute('''
        DELETE FROM metadata_entities
        WHERE NOT EXISTS (
          SELECT 1 FROM metadata_bindings b
          WHERE b.provider = metadata_entities.provider
            AND b.external_id = metadata_entities.external_id
        );
      ''');
      _db.execute('''
        DELETE FROM metadata_episodes
        WHERE NOT EXISTS (
          SELECT 1 FROM metadata_bindings b
          WHERE b.provider = metadata_episodes.provider
            AND b.external_id = metadata_episodes.external_id
        );
      ''');
      _db.execute('COMMIT;');
    } catch (_) {
      try {
        _db.execute('ROLLBACK;');
      } catch (_) {}
      rethrow;
    }
  }

  @override
  MetadataCacheStats stats() {
    int count(String table) {
      final rows = _db.select('SELECT COUNT(*) AS c FROM $table;');
      if (rows.isEmpty) return 0;
      return (rows.first['c'] as int?) ?? 0;
    }

    return MetadataCacheStats(
      bindings: count('metadata_bindings'),
      entities: count('metadata_entities'),
      episodes: count('metadata_episodes'),
    );
  }

  @override
  MetadataCacheStats statsForServer(String serverId) {
    final bindingsRows = _db.select(
      'SELECT COUNT(*) AS c FROM metadata_bindings WHERE server_id = ?;',
      [serverId],
    );
    final entitiesRows = _db.select(
      '''
      SELECT COUNT(*) AS c FROM metadata_entities e
      WHERE EXISTS (
        SELECT 1 FROM metadata_bindings b
        WHERE b.server_id = ?
          AND b.provider = e.provider
          AND b.external_id = e.external_id
      );
      ''',
      [serverId],
    );
    final episodesRows = _db.select(
      '''
      SELECT COUNT(*) AS c FROM metadata_episodes ep
      WHERE EXISTS (
        SELECT 1 FROM metadata_bindings b
        WHERE b.server_id = ?
          AND b.provider = ep.provider
          AND b.external_id = ep.external_id
      );
      ''',
      [serverId],
    );
    return MetadataCacheStats(
      bindings: (bindingsRows.firstOrNull?['c'] as int?) ?? 0,
      entities: (entitiesRows.firstOrNull?['c'] as int?) ?? 0,
      episodes: (episodesRows.firstOrNull?['c'] as int?) ?? 0,
    );
  }

  static MetadataBinding _rowToBinding(Row row) {
    final providerName = row['provider'] as String?;
    final expiresMs = row['expires_at'] as int?;
    return MetadataBinding(
      serverId: row['server_id'] as String,
      normalizedPath: row['normalized_path'] as String,
      provider: providerName == null
          ? null
          : _parseEnum(MetadataProviderKind.values, providerName),
      externalId: row['external_id'] as String?,
      mediaKind:
          _parseEnum(MetadataMediaKind.values, row['media_kind'] as String) ??
          MetadataMediaKind.series,
      seasonNumber: row['season_number'] as int?,
      matchSource:
          _parseEnum(
            MetadataMatchSource.values,
            row['match_source'] as String,
          ) ??
          MetadataMatchSource.auto,
      backdropUrl: row['backdrop_url'] as String?,
      updatedAt: DateTime.fromMillisecondsSinceEpoch(
        row['updated_at'] as int,
        isUtc: true,
      ),
      expiresAt: expiresMs == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(expiresMs, isUtc: true),
    );
  }

  static ScrapedEntity _rowToEntity(Row row) {
    final genres = _decodeStringList(row['genres_json'] as String?);
    final studios = _decodeStringList(row['studios_json'] as String?);
    final people = _decodePeople(row['people_json'] as String?);
    final rawRating = row['rating'];
    return ScrapedEntity(
      provider:
          _parseEnum(MetadataProviderKind.values, row['provider'] as String) ??
          MetadataProviderKind.bangumi,
      externalId: row['external_id'] as String,
      language: row['language'] as String,
      title: row['title'] as String,
      originalTitle: row['original_title'] as String?,
      overview: row['overview'] as String?,
      year: row['year'] as int?,
      rating: rawRating is num ? rawRating.toDouble() : null,
      officialRating: row['official_rating'] as String?,
      posterUrl: row['poster_url'] as String?,
      backdropUrl: row['backdrop_url'] as String?,
      logoUrl: row['logo_url'] as String?,
      genres: genres,
      studios: studios,
      people: people,
      isOngoing: (row['is_ongoing'] as int?) == 1,
      fetchedAt: DateTime.fromMillisecondsSinceEpoch(
        row['fetched_at'] as int,
        isUtc: true,
      ),
      expiresAt: DateTime.fromMillisecondsSinceEpoch(
        row['expires_at'] as int,
        isUtc: true,
      ),
    );
  }

  static ScrapedEpisode _rowToEpisode(Row row) => ScrapedEpisode(
    provider:
        _parseEnum(MetadataProviderKind.values, row['provider'] as String) ??
        MetadataProviderKind.bangumi,
    externalId: row['external_id'] as String,
    seasonNumber: row['season_number'] as int,
    episodeNumber: row['episode_number'] as int,
    title: row['title'] as String?,
    overview: row['overview'] as String?,
    stillUrl: row['still_url'] as String?,
    runtimeMinutes: row['runtime_minutes'] as int?,
    airDate: row['air_date'] as String?,
    fetchedAt: DateTime.fromMillisecondsSinceEpoch(
      row['fetched_at'] as int,
      isUtc: true,
    ),
  );

  static T? _parseEnum<T extends Enum>(List<T> values, String name) {
    for (final v in values) {
      if (v.name == name) return v;
    }
    return null;
  }

  static List<String> _decodeStringList(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return [for (final item in decoded) if (item is String) item];
      }
    } catch (_) {}
    return const [];
  }

  static List<MediaPerson> _decodePeople(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        final people = <MediaPerson>[];
        for (final item in decoded) {
          if (item is! Map) continue;
          final id = item['id']?.toString() ?? '';
          final name = item['name']?.toString() ?? '';
          if (name.isEmpty) continue;
          final imageUrl = item['imageUrl']?.toString();
          people.add(
            MediaPerson(
              id: id,
              name: name,
              role: item['role']?.toString() ?? '',
              type: item['type']?.toString() ?? 'Actor',
              image: imageUrl != null && imageUrl.isNotEmpty
                  ? MediaImageResource(
                      urlTemplate: imageUrl,
                      cacheKey: 'meta:person:$imageUrl',
                    )
                  : null,
            ),
          );
        }
        return people;
      }
    } catch (_) {}
    return const [];
  }
}
