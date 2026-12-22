import 'package:dio/dio.dart';

import '../media_server/media_models.dart';
import 'metadata_models.dart';
import 'metadata_provider.dart';

/// TMDB v3 metadata provider using a user-supplied Read Access Token (v4 Bearer).
/// Supports custom API and image proxy base URLs for regions where TMDB is
/// accessed through a mirror.
class TmdbProvider implements MetadataProvider {
  TmdbProvider({
    required this.readAccessToken,
    Dio? dio,
    this.apiBaseUrl = MetadataConfig.defaultTmdbApiBaseUrl,
    this.imageBaseUrl = MetadataConfig.defaultTmdbImageBaseUrl,
    DateTime Function()? clock,
  }) : _dio = dio ??
           Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 10),
               receiveTimeout: const Duration(seconds: 15),
             ),
           ),
       _clock = clock ?? _defaultClock;

  static DateTime _defaultClock() => DateTime.now().toUtc();

  final String readAccessToken;
  final Dio _dio;
  final String apiBaseUrl;
  final String imageBaseUrl;
  final DateTime Function() _clock;

  @override
  MetadataProviderKind get kind => MetadataProviderKind.tmdb;

  String get _apiBase {
    final trimmed = apiBaseUrl.trim().isEmpty
        ? MetadataConfig.defaultTmdbApiBaseUrl
        : apiBaseUrl.trim();
    final noSlash = trimmed.endsWith('/')
        ? trimmed.substring(0, trimmed.length - 1)
        : trimmed;
    final uri = Uri.tryParse(noSlash);
    if (uri != null && (uri.path.isEmpty || uri.path == '/')) {
      return '$noSlash/3';
    }
    return noSlash;
  }

  String get _imageBase {
    final trimmed = imageBaseUrl.trim().isEmpty
        ? MetadataConfig.defaultTmdbImageBaseUrl
        : imageBaseUrl.trim();
    return trimmed.endsWith('/')
        ? trimmed.substring(0, trimmed.length - 1)
        : trimmed;
  }

  /// v4 Read Access Tokens are JWTs containing `.`; v3 API Keys are 32-char
  /// hex strings passed via `api_key` query parameter.
  bool get _isV4BearerToken => readAccessToken.trim().contains('.');

  Map<String, String> get _headers => {
    if (_isV4BearerToken) 'Authorization': 'Bearer ${readAccessToken.trim()}',
    'Accept': 'application/json',
  };

  Map<String, Object> _withAuthQuery(Map<String, Object> params) => {
    if (!_isV4BearerToken && readAccessToken.trim().isNotEmpty)
      'api_key': readAccessToken.trim(),
    ...params,
  };

  String? _imageUrl(String? path, String size) {
    final clean = path?.trim();
    if (clean == null || clean.isEmpty) return null;
    final normalized = clean.startsWith('/') ? clean : '/$clean';
    return '$_imageBase/$size$normalized';
  }

  static ({bool isTv, String rawId}) parseExternalId(
    String externalId,
    MetadataMediaKind fallbackKind,
  ) {
    if (externalId.startsWith('tv:')) {
      return (isTv: true, rawId: externalId.substring(3));
    }
    if (externalId.startsWith('movie:')) {
      return (isTv: false, rawId: externalId.substring(6));
    }
    return (isTv: fallbackKind == MetadataMediaKind.series, rawId: externalId);
  }

  @override
  Future<List<MetadataSearchCandidate>> search(
    String query, {
    required MetadataMediaKind kind,
    int? year,
    String language = 'zh-CN',
    int limit = 8,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty || readAccessToken.trim().isEmpty) return const [];

    final isTv = kind == MetadataMediaKind.series;
    final endpoint = isTv ? '/search/tv' : '/search/movie';
    final hasValidYear = year != null && year >= 1900 && year <= 2035;

    Future<List<MetadataSearchCandidate>> runQuery(bool includeYear) async {
      final params = _withAuthQuery({
        'query': trimmed,
        'language': language,
        'include_adult': false,
        if (includeYear && hasValidYear)
          (isTv ? 'first_air_date_year' : 'year'): year,
      });
      final response = await _dio.get<dynamic>(
        '$_apiBase$endpoint',
        queryParameters: params,
        options: Options(headers: _headers),
      );
      final body = response.data;
      if (body is! Map) return const [];
      final results = body['results'];
      if (results is! List) return const [];

      final candidates = <MetadataSearchCandidate>[];
      for (final raw in results.take(limit.clamp(1, 20))) {
        if (raw is! Map) continue;
        final id = raw['id']?.toString();
        if (id == null || id.isEmpty) continue;
        final title = _nonEmpty(
          (isTv ? raw['name'] : raw['title'])?.toString(),
        );
        if (title == null) continue;
        final original = _nonEmpty(
          (isTv ? raw['original_name'] : raw['original_title'])?.toString(),
        );
        final dateStr = (isTv ? raw['first_air_date'] : raw['release_date'])
            ?.toString();
        final rawVote = raw['vote_average'];
        final rating = rawVote is num && rawVote > 0
            ? rawVote.toDouble()
            : null;

        candidates.add(
          MetadataSearchCandidate(
            provider: MetadataProviderKind.tmdb,
            externalId: '${isTv ? 'tv' : 'movie'}:$id',
            mediaKind: isTv ? MetadataMediaKind.series : MetadataMediaKind.movie,
            title: title,
            originalTitle: original != title ? original : null,
            year: _extractYear(dateStr),
            posterUrl: _imageUrl(raw['poster_path']?.toString(), 'w500'),
            backdropUrl: _imageUrl(raw['backdrop_path']?.toString(), 'w1280'),
            overview: _nonEmpty(raw['overview']?.toString()),
            rating: rating,
          ),
        );
      }
      return candidates;
    }

    final initial = await runQuery(true);
    if (initial.isNotEmpty || !hasValidYear) return initial;
    // Season folders or regional releases often carry a different year from
    // TMDB's first_air_date; retry without the year filter on empty results.
    return runQuery(false);
  }

  @override
  Future<ScrapedEntity?> fetchEntity(
    String externalId, {
    required MetadataMediaKind kind,
    String language = 'zh-CN',
  }) async {
    if (readAccessToken.trim().isEmpty) return null;
    final parsed = parseExternalId(externalId, kind);
    final endpoint = parsed.isTv
        ? '/tv/${parsed.rawId}'
        : '/movie/${parsed.rawId}';

    final langPrefix = language.split('-').first.toLowerCase();
    final response = await _dio.get<dynamic>(
      '$_apiBase$endpoint',
      queryParameters: _withAuthQuery({
        'language': language,
        'append_to_response': 'credits,images',
        'include_image_language': '$langPrefix,zh,en,ja,null',
      }),
      options: Options(headers: _headers),
    );
    final body = response.data;
    if (body is! Map) return null;

    final title = _nonEmpty(
      (parsed.isTv ? body['name'] : body['title'])?.toString(),
    );
    if (title == null) return null;
    final original = _nonEmpty(
      (parsed.isTv ? body['original_name'] : body['original_title'])
          ?.toString(),
    );
    final dateStr = (parsed.isTv ? body['first_air_date'] : body['release_date'])
        ?.toString();
    final rawVote = body['vote_average'];
    final rating = rawVote is num && rawVote > 0 ? rawVote.toDouble() : null;

    final status = body['status']?.toString().toLowerCase() ?? '';
    final isOngoing =
        parsed.isTv &&
        (status.contains('returning') || status.contains('in production'));
    final now = _clock();
    final ttl = isOngoing ? const Duration(hours: 48) : const Duration(days: 30);

    final genres = <String>[];
    if (body['genres'] is List) {
      for (final g in body['genres'] as List) {
        if (g is Map) {
          final name = _nonEmpty(g['name']?.toString());
          if (name != null && !genres.contains(name)) genres.add(name);
        }
      }
    }

    final studios = <String>[];
    final studioSources = [
      if (body['production_companies'] is List)
        ...(body['production_companies'] as List),
      if (body['networks'] is List) ...(body['networks'] as List),
    ];
    for (final s in studioSources.take(6)) {
      if (s is Map) {
        final name = _nonEmpty(s['name']?.toString());
        if (name != null && !studios.contains(name)) studios.add(name);
      }
    }

    final people = <MediaPerson>[];
    final credits = body['credits'];
    if (credits is Map && credits['cast'] is List) {
      for (final c in (credits['cast'] as List).take(12)) {
        if (c is! Map) continue;
        final name = _nonEmpty(c['name']?.toString());
        if (name == null) continue;
        final profileUrl = _imageUrl(c['profile_path']?.toString(), 'w185');
        people.add(
          MediaPerson(
            id: 'tmdb_${c['id'] ?? people.length}',
            name: name,
            role: c['character']?.toString() ?? '',
            type: 'Actor',
            image: profileUrl != null
                ? MediaImageResource(
                    urlTemplate: profileUrl,
                    cacheKey: 'meta:tmdb:person:$profileUrl',
                  )
                : null,
          ),
        );
      }
    }

    final logoUrl = _pickBestLogoUrl(
      body['images'],
      preferredLanguage: langPrefix,
    );

    return ScrapedEntity(
      provider: MetadataProviderKind.tmdb,
      externalId: '${parsed.isTv ? 'tv' : 'movie'}:${parsed.rawId}',
      language: language,
      title: title,
      originalTitle: original != title ? original : null,
      overview: _nonEmpty(body['overview']?.toString()),
      year: _extractYear(dateStr),
      rating: rating,
      posterUrl: _imageUrl(body['poster_path']?.toString(), 'w500'),
      backdropUrl: _imageUrl(body['backdrop_path']?.toString(), 'w1280'),
      logoUrl: logoUrl,
      genres: genres,
      studios: studios,
      people: people,
      isOngoing: isOngoing,
      fetchedAt: now,
      expiresAt: now.add(ttl),
    );
  }

  /// Fetches the best PNG/JPG Clearlogo URL for [externalId] from TMDB `/images`.
  Future<String?> fetchLogoUrl(
    String externalId, {
    required MetadataMediaKind kind,
    String language = 'zh-CN',
  }) async {
    if (readAccessToken.trim().isEmpty) return null;
    final parsed = parseExternalId(externalId, kind);
    final langPrefix = language.split('-').first.toLowerCase();
    final endpoint = parsed.isTv
        ? '/tv/${parsed.rawId}/images'
        : '/movie/${parsed.rawId}/images';
    final response = await _dio.get<dynamic>(
      '$_apiBase$endpoint',
      queryParameters: _withAuthQuery({
        'include_image_language': '$langPrefix,zh,en,ja,null',
      }),
      options: Options(headers: _headers),
    );
    return _pickBestLogoUrl(response.data, preferredLanguage: langPrefix);
  }

  String? _pickBestLogoUrl(
    Object? imagesBody, {
    required String preferredLanguage,
  }) {
    if (imagesBody is! Map) return null;
    final rawLogos = imagesBody['logos'];
    if (rawLogos is! List || rawLogos.isEmpty) return null;

    int langRank(String? iso) {
      final clean = iso?.trim().toLowerCase();
      if (clean == preferredLanguage) return 0;
      if (clean == 'zh') return 1;
      if (clean == 'en') return 2;
      if (clean == 'ja') return 3;
      if (clean == null || clean.isEmpty) return 4;
      return 5;
    }

    String? bestPath;
    var bestRank = 999;
    var bestScore = -1.0;

    for (final raw in rawLogos) {
      if (raw is! Map) continue;
      final filePath = _nonEmpty(raw['file_path']?.toString());
      if (filePath == null) continue;
      // Flutter's Image.network does not decode SVG files; prefer raster PNG/WebP/JPG.
      if (filePath.toLowerCase().endsWith('.svg')) continue;
      final rank = langRank(raw['iso_639_1']?.toString());
      final votes = raw['vote_average'] is num
          ? (raw['vote_average'] as num).toDouble()
          : 0.0;
      final width = raw['width'] is num ? (raw['width'] as num).toDouble() : 0.0;
      final score = votes * 1000 + width;
      if (rank < bestRank || (rank == bestRank && score > bestScore)) {
        bestRank = rank;
        bestScore = score;
        bestPath = filePath;
      }
    }
    return _imageUrl(bestPath, 'w500');
  }

  @override
  Future<List<ScrapedEpisode>> fetchEpisodes(
    String externalId, {
    required MetadataMediaKind kind,
    int? seasonNumber,
    String language = 'zh-CN',
  }) async {
    if (readAccessToken.trim().isEmpty) return const [];
    final parsed = parseExternalId(externalId, kind);
    if (!parsed.isTv) return const [];

    final season = seasonNumber ?? 1;
    final response = await _dio.get<dynamic>(
      '$_apiBase/tv/${parsed.rawId}/season/$season',
      queryParameters: _withAuthQuery({'language': language}),
      options: Options(headers: _headers),
    );
    final body = response.data;
    if (body is! Map) return const [];
    final rawEpisodes = body['episodes'];
    if (rawEpisodes is! List) return const [];

    final now = _clock();
    final canonicalId = 'tv:${parsed.rawId}';
    final episodes = <ScrapedEpisode>[];
    for (final raw in rawEpisodes) {
      if (raw is! Map) continue;
      final epNum = raw['episode_number'] is num
          ? (raw['episode_number'] as num).toInt()
          : null;
      if (epNum == null || epNum <= 0) continue;
      final runtime = raw['runtime'] is num
          ? (raw['runtime'] as num).toInt()
          : null;
      episodes.add(
        ScrapedEpisode(
          provider: MetadataProviderKind.tmdb,
          externalId: canonicalId,
          seasonNumber: season,
          episodeNumber: epNum,
          title: _nonEmpty(raw['name']?.toString()),
          overview: _nonEmpty(raw['overview']?.toString()),
          stillUrl: _imageUrl(raw['still_path']?.toString(), 'w780'),
          runtimeMinutes: runtime != null && runtime > 0 ? runtime : null,
          airDate: _nonEmpty(raw['air_date']?.toString()),
          fetchedAt: now,
        ),
      );
    }
    return episodes;
  }

  static String? _nonEmpty(String? raw) {
    final trimmed = raw?.trim();
    return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
  }

  static int? _extractYear(String? dateStr) {
    if (dateStr == null || dateStr.length < 4) return null;
    return int.tryParse(dateStr.substring(0, 4));
  }
}
