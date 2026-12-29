import '../media_server/media_models.dart';

enum MetadataProviderKind { bangumi, tmdb }

enum MetadataSourceMode { auto, bangumi, tmdb }

enum MetadataMatchSource { auto, manual, none }

enum MetadataMediaKind { series, movie }

class MetadataConfig {
  const MetadataConfig({
    this.enabled = false,
    this.sourceMode = MetadataSourceMode.auto,
    this.language = 'zh-CN',
    this.tmdbReadAccessToken = '',
    this.tmdbApiBaseUrl = '',
    this.tmdbImageBaseUrl = '',
    this.bangumiAccessToken = '',
    this.proxyUrl = '',
    this.userAgent = defaultUserAgent,
  });

  static const defaultUserAgent =
      'foliageSea/sakuga (https://github.com/foliageSea/sakuga)';
  static const defaultTmdbApiBaseUrl = 'https://api.themoviedb.org/3';
  static const defaultTmdbImageBaseUrl = 'https://image.tmdb.org/t/p';
  static const defaultBangumiApiBaseUrl = 'https://api.bgm.tv';

  final bool enabled;
  final MetadataSourceMode sourceMode;
  final String language;
  final String tmdbReadAccessToken;
  final String tmdbApiBaseUrl;
  final String tmdbImageBaseUrl;
  final String bangumiAccessToken;
  final String proxyUrl;
  final String userAgent;

  bool get hasTmdbToken => tmdbReadAccessToken.trim().isNotEmpty;
  bool get hasProxy => proxyUrl.trim().isNotEmpty;

  String get effectiveTmdbApiBaseUrl {
    final trimmed = tmdbApiBaseUrl.trim();
    if (trimmed.isEmpty) return defaultTmdbApiBaseUrl;
    return trimmed.endsWith('/')
        ? trimmed.substring(0, trimmed.length - 1)
        : trimmed;
  }

  String get effectiveTmdbImageBaseUrl {
    final trimmed = tmdbImageBaseUrl.trim();
    if (trimmed.isEmpty) return defaultTmdbImageBaseUrl;
    return trimmed.endsWith('/')
        ? trimmed.substring(0, trimmed.length - 1)
        : trimmed;
  }

  MetadataConfig copyWith({
    bool? enabled,
    MetadataSourceMode? sourceMode,
    String? language,
    String? tmdbReadAccessToken,
    String? tmdbApiBaseUrl,
    String? tmdbImageBaseUrl,
    String? bangumiAccessToken,
    String? proxyUrl,
    String? userAgent,
  }) => MetadataConfig(
    enabled: enabled ?? this.enabled,
    sourceMode: sourceMode ?? this.sourceMode,
    language: language ?? this.language,
    tmdbReadAccessToken: tmdbReadAccessToken ?? this.tmdbReadAccessToken,
    tmdbApiBaseUrl: tmdbApiBaseUrl ?? this.tmdbApiBaseUrl,
    tmdbImageBaseUrl: tmdbImageBaseUrl ?? this.tmdbImageBaseUrl,
    bangumiAccessToken: bangumiAccessToken ?? this.bangumiAccessToken,
    proxyUrl: proxyUrl ?? this.proxyUrl,
    userAgent: userAgent ?? this.userAgent,
  );
}

class MetadataBinding {
  const MetadataBinding({
    required this.serverId,
    required this.normalizedPath,
    required this.mediaKind,
    required this.matchSource,
    required this.updatedAt,
    this.provider,
    this.externalId,
    this.seasonNumber,
    this.backdropUrl,
    this.expiresAt,
  });

  final String serverId;
  final String normalizedPath;
  final MetadataProviderKind? provider;
  final String? externalId;
  final MetadataMediaKind mediaKind;
  final int? seasonNumber;
  final MetadataMatchSource matchSource;
  final String? backdropUrl;
  final DateTime updatedAt;
  final DateTime? expiresAt;

  bool get isManual => matchSource == MetadataMatchSource.manual;
  bool get isNegative => matchSource == MetadataMatchSource.none;
  bool get hasTarget => provider != null && (externalId?.isNotEmpty ?? false);

  bool isExpiredAt(DateTime now) {
    if (isManual) return false;
    final exp = expiresAt;
    if (exp == null) return false;
    return !now.isBefore(exp);
  }
}

class ScrapedEntity {
  const ScrapedEntity({
    required this.provider,
    required this.externalId,
    required this.language,
    required this.title,
    required this.fetchedAt,
    required this.expiresAt,
    this.originalTitle,
    this.overview,
    this.year,
    this.rating,
    this.officialRating,
    this.posterUrl,
    this.backdropUrl,
    this.logoUrl,
    this.genres = const [],
    this.studios = const [],
    this.people = const [],
    this.isOngoing = false,
  });

  final MetadataProviderKind provider;
  final String externalId;
  final String language;
  final String title;
  final String? originalTitle;
  final String? overview;
  final int? year;
  final double? rating;
  final String? officialRating;
  final String? posterUrl;
  final String? backdropUrl;
  final String? logoUrl;
  final List<String> genres;
  final List<String> studios;
  final List<MediaPerson> people;
  final bool isOngoing;
  final DateTime fetchedAt;
  final DateTime expiresAt;

  bool isExpiredAt(DateTime now) => !now.isBefore(expiresAt);
}

class ScrapedEpisode {
  const ScrapedEpisode({
    required this.provider,
    required this.externalId,
    required this.seasonNumber,
    required this.episodeNumber,
    required this.fetchedAt,
    this.title,
    this.overview,
    this.stillUrl,
    this.runtimeMinutes,
    this.airDate,
  });

  final MetadataProviderKind provider;
  final String externalId;
  final int seasonNumber;
  final int episodeNumber;
  final String? title;
  final String? overview;
  final String? stillUrl;
  final int? runtimeMinutes;
  final String? airDate;
  final DateTime fetchedAt;
}

class MetadataSearchCandidate {
  const MetadataSearchCandidate({
    required this.provider,
    required this.externalId,
    required this.mediaKind,
    required this.title,
    this.originalTitle,
    this.year,
    this.posterUrl,
    this.backdropUrl,
    this.overview,
    this.rating,
    this.score = 0,
  });

  final MetadataProviderKind provider;
  final String externalId;
  final MetadataMediaKind mediaKind;
  final String title;
  final String? originalTitle;
  final int? year;
  final String? posterUrl;
  final String? backdropUrl;
  final String? overview;
  final double? rating;
  final double score;

  MetadataSearchCandidate withScore(double value) => MetadataSearchCandidate(
    provider: provider,
    externalId: externalId,
    mediaKind: mediaKind,
    title: title,
    originalTitle: originalTitle,
    year: year,
    posterUrl: posterUrl,
    backdropUrl: backdropUrl,
    overview: overview,
    rating: rating,
    score: value,
  );
}

class ResolvedMetadata {
  const ResolvedMetadata({
    required this.binding,
    required this.entity,
    this.episodes = const {},
  });

  final MetadataBinding binding;
  final ScrapedEntity entity;
  final Map<(int, int), ScrapedEpisode> episodes;

  bool get isManual => binding.isManual;

  String? get effectiveBackdropUrl {
    final override = binding.backdropUrl;
    if (override != null && override.isNotEmpty) return override;
    return entity.backdropUrl;
  }

  /// Resolves the canonical public web page for this scraped metadata entry.
  MediaExternalLink? get externalLink {
    final raw = entity.externalId.trim();
    if (raw.isEmpty) return null;
    switch (entity.provider) {
      case MetadataProviderKind.bangumi:
        if (!RegExp(r'^[0-9]+$').hasMatch(raw)) return null;
        return MediaExternalLink(
          source: MediaExternalLinkSource.bangumi,
          url: 'https://bgm.tv/subject/$raw',
        );
      case MetadataProviderKind.tmdb:
        final String segment;
        final String id;
        if (raw.startsWith('tv:')) {
          segment = 'tv';
          id = raw.substring(3);
        } else if (raw.startsWith('movie:')) {
          segment = 'movie';
          id = raw.substring(6);
        } else {
          segment = binding.mediaKind == MetadataMediaKind.series
              ? 'tv'
              : 'movie';
          id = raw;
        }
        if (!RegExp(r'^[0-9]+$').hasMatch(id)) return null;
        return MediaExternalLink(
          source: MediaExternalLinkSource.tmdb,
          url: 'https://www.themoviedb.org/$segment/$id',
        );
    }
  }

  List<MediaExternalLink> get externalLinks {
    final link = externalLink;
    return link == null ? const [] : [link];
  }

  ScrapedEpisode? episodeFor(int? season, int? episode) {
    if (episode == null) return null;
    final s = season ?? binding.seasonNumber ?? 1;
    return episodes[(s, episode)] ?? episodes[(1, episode)];
  }
}

class MetadataCacheStats {
  const MetadataCacheStats({
    required this.bindings,
    required this.entities,
    required this.episodes,
  });

  static const empty = MetadataCacheStats(
    bindings: 0,
    entities: 0,
    episodes: 0,
  );

  final int bindings;
  final int entities;
  final int episodes;

  int get totalRecords => bindings + entities + episodes;
}
