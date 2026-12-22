import 'package:dio/dio.dart';

import 'metadata_models.dart';
import 'metadata_provider.dart';

/// Bangumi v0 metadata provider (`https://api.bgm.tv`).
/// Works out-of-the-box without an API key; only requires a descriptive
/// `User-Agent` header. An optional personal access token can be supplied.
class BangumiProvider implements MetadataProvider {
  BangumiProvider({
    Dio? dio,
    this.baseUrl = MetadataConfig.defaultBangumiApiBaseUrl,
    this.accessToken = '',
    this.userAgent = MetadataConfig.defaultUserAgent,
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

  final Dio _dio;
  final String baseUrl;
  final String accessToken;
  final String userAgent;
  final DateTime Function() _clock;

  @override
  MetadataProviderKind get kind => MetadataProviderKind.bangumi;

  String get _normalizedBase => baseUrl.endsWith('/')
      ? baseUrl.substring(0, baseUrl.length - 1)
      : baseUrl;

  Map<String, String> get _headers => {
    'User-Agent': userAgent.trim().isEmpty
        ? MetadataConfig.defaultUserAgent
        : userAgent.trim(),
    'Accept': 'application/json',
    if (accessToken.trim().isNotEmpty)
      'Authorization': 'Bearer ${accessToken.trim()}',
  };

  @override
  Future<List<MetadataSearchCandidate>> search(
    String query, {
    required MetadataMediaKind kind,
    int? year,
    String language = 'zh-CN',
    int limit = 8,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];

    // Bangumi subject types: 2 = Anime, 6 = Real (live-action TV/movies).
    final filter = <String, Object>{
      'type': kind == MetadataMediaKind.series ? [2, 6] : [2, 6],
    };
    if (year != null && year >= 1950 && year <= 2035) {
      filter['air_date'] = ['>=${year - 1}-01-01', '<=${year + 1}-12-31'];
    }

    final response = await _dio.post<dynamic>(
      '$_normalizedBase/v0/search/subjects',
      queryParameters: {'limit': limit.clamp(1, 20), 'offset': 0},
      data: {'keyword': trimmed, 'filter': filter},
      options: Options(headers: _headers),
    );

    final body = response.data;
    if (body is! Map) return const [];
    final data = body['data'];
    if (data is! List) return const [];

    final candidates = <MetadataSearchCandidate>[];
    for (final raw in data) {
      if (raw is! Map) continue;
      final id = raw['id']?.toString();
      if (id == null || id.isEmpty) continue;
      final nameCn = _nonEmpty(raw['name_cn']?.toString());
      final name = _nonEmpty(raw['name']?.toString());
      final title = nameCn ?? name;
      if (title == null) continue;
      final images = raw['images'] is Map ? raw['images'] as Map : null;
      final poster = _nonEmpty(
        images?['large']?.toString() ?? images?['common']?.toString(),
      );
      final ratingMap = raw['rating'] is Map ? raw['rating'] as Map : null;
      final rawScore = ratingMap?['score'];
      final rating = rawScore is num && rawScore > 0
          ? rawScore.toDouble()
          : null;
      final platform = raw['platform']?.toString().toLowerCase() ?? '';
      final candKind = platform.contains('剧场') || platform.contains('movie')
          ? MetadataMediaKind.movie
          : MetadataMediaKind.series;

      candidates.add(
        MetadataSearchCandidate(
          provider: MetadataProviderKind.bangumi,
          externalId: id,
          mediaKind: candKind,
          title: title,
          originalTitle: name != title ? name : null,
          year: _extractYear(raw['date']?.toString()),
          posterUrl: poster,
          overview: _nonEmpty(raw['summary']?.toString()),
          rating: rating,
        ),
      );
    }
    return candidates;
  }

  @override
  Future<ScrapedEntity?> fetchEntity(
    String externalId, {
    required MetadataMediaKind kind,
    String language = 'zh-CN',
  }) async {
    final response = await _dio.get<dynamic>(
      '$_normalizedBase/v0/subjects/$externalId',
      options: Options(headers: _headers),
    );
    final body = response.data;
    if (body is! Map) return null;

    final nameCn = _nonEmpty(body['name_cn']?.toString());
    final name = _nonEmpty(body['name']?.toString());
    final title = nameCn ?? name;
    if (title == null) return null;

    final images = body['images'] is Map ? body['images'] as Map : null;
    final poster = _nonEmpty(
      images?['large']?.toString() ?? images?['common']?.toString(),
    );
    final ratingMap = body['rating'] is Map ? body['rating'] as Map : null;
    final rawScore = ratingMap?['score'];
    final rating = rawScore is num && rawScore > 0 ? rawScore.toDouble() : null;

    final dateStr = body['date']?.toString();
    final year = _extractYear(dateStr);
    final now = _clock();
    final isOngoing = _isLikelyOngoing(dateStr, now);
    final ttl = isOngoing ? const Duration(hours: 48) : const Duration(days: 30);

    final genres = <String>[];
    final rawTags = body['tags'];
    if (rawTags is List) {
      for (final tag in rawTags.take(8)) {
        if (tag is Map) {
          final tagName = _nonEmpty(tag['name']?.toString());
          if (tagName != null && !genres.contains(tagName)) {
            genres.add(tagName);
          }
        }
      }
    }

    final studios = _extractStudios(body['infobox']);

    return ScrapedEntity(
      provider: MetadataProviderKind.bangumi,
      externalId: externalId,
      language: language,
      title: title,
      originalTitle: name != title ? name : null,
      overview: _nonEmpty(body['summary']?.toString()),
      year: year,
      rating: rating,
      posterUrl: poster,
      genres: genres,
      studios: studios,
      isOngoing: isOngoing,
      fetchedAt: now,
      expiresAt: now.add(ttl),
    );
  }

  @override
  Future<List<ScrapedEpisode>> fetchEpisodes(
    String externalId, {
    required MetadataMediaKind kind,
    int? seasonNumber,
    String language = 'zh-CN',
  }) async {
    final subjectId = int.tryParse(externalId);
    if (subjectId == null) return const [];

    final response = await _dio.get<dynamic>(
      '$_normalizedBase/v0/episodes',
      queryParameters: {
        'subject_id': subjectId,
        'limit': 100,
        'offset': 0,
      },
      options: Options(headers: _headers),
    );
    final body = response.data;
    if (body is! Map) return const [];
    final data = body['data'];
    if (data is! List) return const [];

    final now = _clock();
    final episodes = <ScrapedEpisode>[];
    for (final raw in data) {
      if (raw is! Map) continue;
      final type = raw['type'] is int ? raw['type'] as int : 0;
      // 0 = Mainline episode, 1 = Special (SP). Skip OP/ED/PV (2/3/4).
      if (type != 0 && type != 1) continue;
      final epNumRaw = raw['ep'] ?? raw['sort'];
      final epNum = epNumRaw is num ? epNumRaw.round() : null;
      if (epNum == null || epNum <= 0) continue;

      final mappedSeason = type == 1 ? 0 : (seasonNumber ?? 1);
      final nameCn = _nonEmpty(raw['name_cn']?.toString());
      final name = _nonEmpty(raw['name']?.toString());
      final durationSec = raw['duration_seconds'] is num
          ? (raw['duration_seconds'] as num).toInt()
          : null;
      final runtimeMinutes = durationSec != null && durationSec > 0
          ? (durationSec / 60).round()
          : null;

      episodes.add(
        ScrapedEpisode(
          provider: MetadataProviderKind.bangumi,
          externalId: externalId,
          seasonNumber: mappedSeason,
          episodeNumber: epNum,
          title: nameCn ?? name,
          overview: _nonEmpty(raw['desc']?.toString()),
          runtimeMinutes: runtimeMinutes,
          airDate: _nonEmpty(raw['airdate']?.toString()),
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

  static bool _isLikelyOngoing(String? dateStr, DateTime now) {
    if (dateStr == null) return false;
    final parsed = DateTime.tryParse(dateStr);
    if (parsed == null) return false;
    final age = now.difference(parsed.toUtc());
    return age.inDays >= -30 && age.inDays <= 180;
  }

  static List<String> _extractStudios(Object? infobox) {
    if (infobox is! List) return const [];
    const studioKeys = {'动画制作', '制作', '製作', '制作公司', 'studio'};
    final studios = <String>[];
    for (final item in infobox) {
      if (item is! Map) continue;
      final key = item['key']?.toString().trim().toLowerCase() ?? '';
      if (!studioKeys.any((k) => key == k)) continue;
      final value = item['value'];
      if (value is String) {
        for (final part in value.split(RegExp(r'[,，、/]'))) {
          final clean = part.trim();
          if (clean.isNotEmpty && !studios.contains(clean)) {
            studios.add(clean);
          }
        }
      } else if (value is List) {
        for (final entry in value) {
          if (entry is Map) {
            final v = _nonEmpty(entry['v']?.toString());
            if (v != null && !studios.contains(v)) studios.add(v);
          }
        }
      }
    }
    return studios;
  }
}
