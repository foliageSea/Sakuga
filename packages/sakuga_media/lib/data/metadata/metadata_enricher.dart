import 'dart:async';

import '../webdav/webdav_protocol.dart';
import 'filename_parser.dart';
import 'metadata_models.dart';
import 'metadata_provider.dart';
import 'metadata_store.dart';
import 'tmdb_provider.dart';

/// Orchestrates dual-source metadata lookup (Bangumi + optional TMDB),
/// rate limiting, negative caching, and manual overrides.
class MetadataEnricher {
  MetadataEnricher({
    required this.store,
    required this.config,
    this.bangumi,
    this.tmdb,
    this.minConfidence = 0.60,
    this.negativeCacheTtl = const Duration(days: 7),
    this.bangumiMinInterval = const Duration(milliseconds: 500),
    this.tmdbMinInterval = const Duration(milliseconds: 250),
    DateTime Function()? clock,
  }) : _clock = clock ?? _defaultClock;

  static DateTime _defaultClock() => DateTime.now().toUtc();

  final MetadataStore store;
  final MetadataConfig config;
  final MetadataProvider? bangumi;
  final MetadataProvider? tmdb;
  final double minConfidence;
  final Duration negativeCacheTtl;
  final Duration bangumiMinInterval;
  final Duration tmdbMinInterval;
  final DateTime Function() _clock;

  final _inflight = <String, Future<ResolvedMetadata?>>{};
  final _lastCallByProvider = <MetadataProviderKind, DateTime>{};
  final _providerChains = <MetadataProviderKind, Future<void>>{};

  /// Resolves or enriches metadata for a normalized WebDAV/SMB path.
  ///
  /// When [config.enabled] is `false` and [forceRefresh] is `false`, this makes
  /// zero outbound HTTP requests and only returns cached manual overrides.
  Future<ResolvedMetadata?> enrichPath({
    required String serverId,
    required String normalizedPath,
    required bool isDirectory,
    required MetadataMediaKind mediaKind,
    String? displayName,
    List<String> childNames = const [],
    bool? enabledOverride,
    MetadataSourceMode? sourceModeOverride,
    bool fetchEpisodes = false,
    bool forceRefresh = false,
  }) {
    final norm = WebDavPathCodec.normalizeRelativePath(normalizedPath);
    final inflightKey = '$serverId\u0000$norm\u0000$fetchEpisodes\u0000$forceRefresh';
    final existing = _inflight[inflightKey];
    if (existing != null) return existing;

    final future = _runEnrich(
      serverId: serverId,
      normalizedPath: norm,
      isDirectory: isDirectory,
      mediaKind: mediaKind,
      displayName: displayName,
      childNames: childNames,
      enabledOverride: enabledOverride,
      sourceModeOverride: sourceModeOverride,
      fetchEpisodes: fetchEpisodes,
      forceRefresh: forceRefresh,
    ).whenComplete(() {
      _inflight.remove(inflightKey);
    });
    _inflight[inflightKey] = future;
    return future;
  }

  Future<ResolvedMetadata?> _runEnrich({
    required String serverId,
    required String normalizedPath,
    required bool isDirectory,
    required MetadataMediaKind mediaKind,
    String? displayName,
    List<String> childNames = const [],
    bool? enabledOverride,
    MetadataSourceMode? sourceModeOverride,
    required bool fetchEpisodes,
    required bool forceRefresh,
  }) async {
    final now = _clock();
    final binding = store.getBinding(serverId, normalizedPath);
    final effectiveEnabled = enabledOverride ?? config.enabled;

    // Respect opt-in default: never hit the network while disabled unless
    // explicitly requested (e.g. user triggered manual refresh).
    if (!effectiveEnabled && !forceRefresh) {
      if (binding != null && binding.isManual && binding.hasTarget) {
        return store.resolveCached(
          serverId,
          normalizedPath,
          language: config.language,
          includeEpisodes: fetchEpisodes,
          now: now,
        );
      }
      return null;
    }

    // 1. Existing valid binding fast path.
    if (binding != null && !forceRefresh) {
      if (binding.isNegative && !binding.isExpiredAt(now)) {
        return null;
      }
      if (binding.hasTarget && !binding.isExpiredAt(now)) {
        final providerKind = binding.provider!;
        final externalId = binding.externalId!;
        var entity = store.getEntity(providerKind, externalId, config.language);
        if (entity == null || (!binding.isManual && entity.isExpiredAt(now))) {
          final fetched = await _fetchEntityRateLimited(
            providerKind,
            externalId,
            kind: binding.mediaKind,
          );
          if (fetched != null) {
            store.saveEntity(fetched);
            entity = fetched;
          }
        }
        if (entity != null) {
          var episodes = fetchEpisodes
              ? store.getEpisodes(providerKind, externalId)
              : const <(int, int), ScrapedEpisode>{};
          if (fetchEpisodes &&
              episodes.isEmpty &&
              binding.mediaKind == MetadataMediaKind.series) {
            final fetchedEps = await _fetchEpisodesRateLimited(
              providerKind,
              externalId,
              kind: binding.mediaKind,
              seasonNumber: binding.seasonNumber,
            );
            if (fetchedEps.isNotEmpty) {
              store.saveEpisodes(fetchedEps);
              episodes = store.getEpisodes(providerKind, externalId);
            }
          }
          return ResolvedMetadata(
            binding: binding,
            entity: entity,
            episodes: episodes,
          );
        }
      }
    }

    // 2. Parse filename/path and route across available providers.
    final parsed = parseMediaPath(
      normalizedPath: normalizedPath,
      isDirectory: isDirectory,
      displayName: displayName,
      childNames: childNames,
    );
    if (parsed.cleanTitle.trim().isEmpty) return null;

    final effectiveMode = sourceModeOverride ?? config.sourceMode;
    final route = _resolveProviderOrder(effectiveMode, parsed);
    if (route.isEmpty) return null;

    MetadataSearchCandidate? bestCandidate;
    for (final provider in route) {
      final results = await _searchRateLimited(
        provider,
        parsed.cleanTitle,
        kind: mediaKind,
        year: parsed.year,
      );
      for (final raw in results) {
        final scored = raw.withScore(
          scoreMetadataCandidate(
            parsed: parsed,
            candidate: raw,
            targetKind: mediaKind,
          ),
        );
        if (bestCandidate == null || scored.score > bestCandidate.score) {
          bestCandidate = scored;
        }
      }
      if (bestCandidate != null && bestCandidate.score >= minConfidence) {
        break;
      }
    }

    // Below threshold -> negative cache to avoid hammering providers.
    if (bestCandidate == null || bestCandidate.score < minConfidence) {
      store.saveBinding(
        MetadataBinding(
          serverId: serverId,
          normalizedPath: normalizedPath,
          mediaKind: mediaKind,
          seasonNumber: parsed.season,
          matchSource: MetadataMatchSource.none,
          updatedAt: now,
          expiresAt: now.add(negativeCacheTtl),
        ),
      );
      return null;
    }

    var entity = await _fetchEntityRateLimited(
      bestCandidate.provider,
      bestCandidate.externalId,
      kind: bestCandidate.mediaKind,
    );
    if (entity == null) return null;

    // Optional artwork enrichment: when Bangumi won and TMDB is configured,
    // supplement a high-res landscape backdrop and transparent Clearlogo.
    String? extraBackdrop;
    if (bestCandidate.provider == MetadataProviderKind.bangumi &&
        tmdb != null &&
        config.hasTmdbToken) {
      final supplement = await _lookupTmdbArtwork(
        entity: entity,
        parsed: parsed,
        mediaKind: bestCandidate.mediaKind,
      );
      extraBackdrop = supplement.backdropUrl;
      if ((entity.logoUrl == null || entity.logoUrl!.isEmpty) &&
          supplement.logoUrl != null &&
          supplement.logoUrl!.isNotEmpty) {
        entity = ScrapedEntity(
          provider: entity.provider,
          externalId: entity.externalId,
          language: entity.language,
          title: entity.title,
          originalTitle: entity.originalTitle,
          overview: entity.overview,
          year: entity.year,
          rating: entity.rating,
          officialRating: entity.officialRating,
          posterUrl: entity.posterUrl,
          backdropUrl: entity.backdropUrl ?? supplement.backdropUrl,
          logoUrl: supplement.logoUrl,
          genres: entity.genres,
          studios: entity.studios,
          people: entity.people,
          isOngoing: entity.isOngoing,
          fetchedAt: entity.fetchedAt,
          expiresAt: entity.expiresAt,
        );
      }
    }
    store.saveEntity(entity);

    final newBinding = MetadataBinding(
      serverId: serverId,
      normalizedPath: normalizedPath,
      provider: entity.provider,
      externalId: entity.externalId,
      mediaKind: bestCandidate.mediaKind,
      seasonNumber: parsed.season,
      matchSource: MetadataMatchSource.auto,
      backdropUrl: extraBackdrop,
      updatedAt: now,
      expiresAt: entity.expiresAt,
    );
    store.saveBinding(newBinding);

    var episodes = const <(int, int), ScrapedEpisode>{};
    if (fetchEpisodes && bestCandidate.mediaKind == MetadataMediaKind.series) {
      final fetchedEps = await _fetchEpisodesRateLimited(
        entity.provider,
        entity.externalId,
        kind: bestCandidate.mediaKind,
        seasonNumber: parsed.season,
      );
      if (fetchedEps.isNotEmpty) {
        store.saveEpisodes(fetchedEps);
        episodes = store.getEpisodes(entity.provider, entity.externalId);
      }
    }

    return ResolvedMetadata(
      binding: newBinding,
      entity: entity,
      episodes: episodes,
    );
  }

  /// Searches candidates for the manual "Fix Match" UI.
  Future<List<MetadataSearchCandidate>> searchManual(
    String query, {
    required MetadataMediaKind kind,
    MetadataProviderKind? provider,
    int? year,
    int limit = 10,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];

    final targets = <MetadataProvider>[
      if (provider == MetadataProviderKind.bangumi && bangumi != null)
        bangumi!
      else if (provider == MetadataProviderKind.tmdb && tmdb != null)
        tmdb!
      else ...[
        if (bangumi != null) bangumi!,
        if (tmdb != null && config.hasTmdbToken) tmdb!,
      ],
    ];
    if (targets.isEmpty) return const [];

    final parsed = ParsedMediaName(
      cleanTitle: trimmed,
      rawName: trimmed,
      year: year,
      animeScore: 0.5,
    );
    final results = <MetadataSearchCandidate>[];
    for (final p in targets) {
      final found = await _searchRateLimited(
        p,
        trimmed,
        kind: kind,
        year: year,
        limit: limit,
      );
      for (final cand in found) {
        results.add(
          cand.withScore(
            scoreMetadataCandidate(
              parsed: parsed,
              candidate: cand,
              targetKind: kind,
            ),
          ),
        );
      }
    }
    results.sort((a, b) => b.score.compareTo(a.score));
    return results;
  }

  /// Locks a path to a user-selected provider entry (`matchSource = manual`).
  Future<ResolvedMetadata?> applyManualMatch({
    required String serverId,
    required String normalizedPath,
    required MetadataProviderKind provider,
    required String externalId,
    required MetadataMediaKind mediaKind,
    int? seasonNumber,
  }) async {
    final norm = WebDavPathCodec.normalizeRelativePath(normalizedPath);
    var entity = await _fetchEntityRateLimited(
      provider,
      externalId,
      kind: mediaKind,
    );
    if (entity == null) return null;

    String? extraBackdrop;
    if (provider == MetadataProviderKind.bangumi &&
        tmdb != null &&
        config.hasTmdbToken) {
      final supplement = await _lookupTmdbArtwork(
        entity: entity,
        parsed: ParsedMediaName(
          cleanTitle: entity.title,
          rawName: entity.title,
          year: entity.year,
          animeScore: 1,
        ),
        mediaKind: mediaKind,
      );
      extraBackdrop = supplement.backdropUrl;
      if ((entity.logoUrl == null || entity.logoUrl!.isEmpty) &&
          supplement.logoUrl != null &&
          supplement.logoUrl!.isNotEmpty) {
        entity = ScrapedEntity(
          provider: entity.provider,
          externalId: entity.externalId,
          language: entity.language,
          title: entity.title,
          originalTitle: entity.originalTitle,
          overview: entity.overview,
          year: entity.year,
          rating: entity.rating,
          officialRating: entity.officialRating,
          posterUrl: entity.posterUrl,
          backdropUrl: entity.backdropUrl ?? supplement.backdropUrl,
          logoUrl: supplement.logoUrl,
          genres: entity.genres,
          studios: entity.studios,
          people: entity.people,
          isOngoing: entity.isOngoing,
          fetchedAt: entity.fetchedAt,
          expiresAt: entity.expiresAt,
        );
      }
    }
    store.saveEntity(entity);

    final binding = MetadataBinding(
      serverId: serverId,
      normalizedPath: norm,
      provider: provider,
      externalId: externalId,
      mediaKind: mediaKind,
      seasonNumber: seasonNumber,
      matchSource: MetadataMatchSource.manual,
      backdropUrl: extraBackdrop,
      updatedAt: _clock(),
      expiresAt: null,
    );
    store.saveBinding(binding);

    var episodes = const <(int, int), ScrapedEpisode>{};
    if (mediaKind == MetadataMediaKind.series) {
      final fetchedEps = await _fetchEpisodesRateLimited(
        provider,
        externalId,
        kind: mediaKind,
        seasonNumber: seasonNumber,
      );
      if (fetchedEps.isNotEmpty) {
        store.saveEpisodes(fetchedEps);
        episodes = store.getEpisodes(provider, externalId);
      }
    }

    return ResolvedMetadata(
      binding: binding,
      entity: entity,
      episodes: episodes,
    );
  }

  void clearMatch(String serverId, String normalizedPath) {
    store.deleteBinding(
      serverId,
      WebDavPathCodec.normalizeRelativePath(normalizedPath),
    );
  }

  List<MetadataProvider> _resolveProviderOrder(
    MetadataSourceMode mode,
    ParsedMediaName parsed,
  ) {
    final bgm = bangumi;
    final tm = config.hasTmdbToken ? tmdb : null;
    return switch (mode) {
      MetadataSourceMode.bangumi => [if (bgm != null) bgm],
      MetadataSourceMode.tmdb => [if (tm != null) tm],
      MetadataSourceMode.auto => parsed.isLikelyAnime
          ? [if (bgm != null) bgm, if (tm != null) tm]
          : [if (tm != null) tm, if (bgm != null) bgm],
    };
  }

  Future<({String? backdropUrl, String? logoUrl})> _lookupTmdbArtwork({
    required ScrapedEntity entity,
    required ParsedMediaName parsed,
    required MetadataMediaKind mediaKind,
  }) async {
    final provider = tmdb;
    if (provider == null) return (backdropUrl: null, logoUrl: null);
    try {
      final queries = <String>[
        if (entity.originalTitle != null && entity.originalTitle!.isNotEmpty)
          entity.originalTitle!,
        if (entity.title.isNotEmpty && entity.title != entity.originalTitle)
          entity.title,
      ];
      MetadataSearchCandidate? best;
      for (final query in queries) {
        final candidates = await _searchRateLimited(
          provider,
          query,
          kind: mediaKind,
          year: entity.year ?? parsed.year,
          limit: 5,
        );
        final ref = ParsedMediaName(
          cleanTitle: query,
          rawName: query,
          year: entity.year ?? parsed.year,
          animeScore: 1,
        );
        for (final c in candidates) {
          final scored = c.withScore(
            scoreMetadataCandidate(
              parsed: ref,
              candidate: c,
              targetKind: mediaKind,
            ),
          );
          if (best == null || scored.score > best.score) best = scored;
        }
        if (best != null && best.score >= 0.65) break;
      }
      if (best != null && best.score >= 0.65) {
        String? logoUrl;
        if (provider is TmdbProvider) {
          try {
            logoUrl = await _rateLimited(
              MetadataProviderKind.tmdb,
              () => provider.fetchLogoUrl(
                best!.externalId,
                kind: best.mediaKind,
                language: config.language,
              ),
            );
          } catch (_) {}
        }
        return (backdropUrl: best.backdropUrl, logoUrl: logoUrl);
      }
    } catch (_) {
      // Best-effort artwork supplement; never fail primary enrichment.
    }
    return (backdropUrl: null, logoUrl: null);
  }

  MetadataProvider? _providerByKind(MetadataProviderKind kind) => switch (kind) {
    MetadataProviderKind.bangumi => bangumi,
    MetadataProviderKind.tmdb => tmdb,
  };

  Future<T> _rateLimited<T>(
    MetadataProviderKind kind,
    Future<T> Function() action,
  ) {
    final minGap = kind == MetadataProviderKind.bangumi
        ? bangumiMinInterval
        : tmdbMinInterval;
    final previous = _providerChains[kind] ?? Future<void>.value();
    final completer = Completer<T>();

    final next = previous.catchError((_) {}).then((_) async {
      final last = _lastCallByProvider[kind];
      if (last != null && minGap > Duration.zero) {
        final elapsed = _clock().difference(last);
        if (elapsed < minGap) {
          await Future<void>.delayed(minGap - elapsed);
        }
      }
      _lastCallByProvider[kind] = _clock();
      try {
        completer.complete(await action());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    _providerChains[kind] = next;
    return completer.future;
  }

  Future<List<MetadataSearchCandidate>> _searchRateLimited(
    MetadataProvider provider,
    String query, {
    required MetadataMediaKind kind,
    int? year,
    int limit = 8,
  }) async {
    try {
      return await _rateLimited(
        provider.kind,
        () => provider.search(
          query,
          kind: kind,
          year: year,
          language: config.language,
          limit: limit,
        ),
      );
    } catch (_) {
      return const [];
    }
  }

  Future<ScrapedEntity?> _fetchEntityRateLimited(
    MetadataProviderKind providerKind,
    String externalId, {
    required MetadataMediaKind kind,
  }) async {
    final provider = _providerByKind(providerKind);
    if (provider == null) return null;
    try {
      return await _rateLimited(
        providerKind,
        () => provider.fetchEntity(
          externalId,
          kind: kind,
          language: config.language,
        ),
      );
    } catch (_) {
      return null;
    }
  }

  Future<List<ScrapedEpisode>> _fetchEpisodesRateLimited(
    MetadataProviderKind providerKind,
    String externalId, {
    required MetadataMediaKind kind,
    int? seasonNumber,
  }) async {
    final provider = _providerByKind(providerKind);
    if (provider == null) return const [];
    try {
      return await _rateLimited(
        providerKind,
        () => provider.fetchEpisodes(
          externalId,
          kind: kind,
          seasonNumber: seasonNumber,
          language: config.language,
        ),
      );
    } catch (_) {
      return const [];
    }
  }
}
