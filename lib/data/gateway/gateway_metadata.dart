import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sakuga_media/data/metadata/metadata_batch_scraper.dart';
import 'package:sakuga_media/data/metadata/metadata_models.dart';
import 'package:sakuga_media/data/metadata/metadata_probe.dart';

import 'gateway_api.dart';
import 'gateway_auth.dart';

class GatewayMetadataSettings {
  const GatewayMetadataSettings({
    this.enabled = false,
    this.sourceMode = 'auto',
    this.language = 'zh-CN',
    this.tmdbApiBaseUrl = '',
    this.tmdbImageBaseUrl = '',
    this.proxyUrl = '',
    this.envProxyConfigured = false,
    this.hasTmdbToken = false,
    this.hasBangumiToken = false,
    this.stats = MetadataCacheStats.empty,
  });

  final bool enabled;
  final String sourceMode;
  final String language;
  final String tmdbApiBaseUrl;
  final String tmdbImageBaseUrl;
  final String proxyUrl;
  final bool envProxyConfigured;
  final bool hasTmdbToken;
  final bool hasBangumiToken;
  final MetadataCacheStats stats;

  factory GatewayMetadataSettings.fromJson(Map<String, dynamic> json) {
    final rawStats = json['stats'];
    final stats = rawStats is Map
        ? MetadataCacheStats(
            bindings: (rawStats['bindings'] as num?)?.toInt() ?? 0,
            entities: (rawStats['entities'] as num?)?.toInt() ?? 0,
            episodes: (rawStats['episodes'] as num?)?.toInt() ?? 0,
          )
        : MetadataCacheStats.empty;
    return GatewayMetadataSettings(
      enabled: json['enabled'] == true,
      sourceMode: json['sourceMode'] is String
          ? json['sourceMode'] as String
          : 'auto',
      language: json['language'] is String
          ? json['language'] as String
          : 'zh-CN',
      tmdbApiBaseUrl: json['tmdbApiBaseUrl'] is String
          ? json['tmdbApiBaseUrl'] as String
          : '',
      tmdbImageBaseUrl: json['tmdbImageBaseUrl'] is String
          ? json['tmdbImageBaseUrl'] as String
          : '',
      proxyUrl: json['proxyUrl'] is String ? json['proxyUrl'] as String : '',
      envProxyConfigured: json['envProxyConfigured'] == true,
      hasTmdbToken: json['hasTmdbToken'] == true,
      hasBangumiToken: json['hasBangumiToken'] == true,
      stats: stats,
    );
  }
}

class GatewayMetadataClient {
  const GatewayMetadataClient(this._api);

  final GatewayApi _api;

  Future<GatewayMetadataSettings> fetchSettings() async {
    final raw = await _api.request('GET', const ['metadata', 'settings']);
    if (raw is! Map) return const GatewayMetadataSettings();
    return GatewayMetadataSettings.fromJson(raw.cast<String, dynamic>());
  }

  Future<GatewayMetadataSettings> updateSettings({
    bool? enabled,
    String? sourceMode,
    String? language,
    String? tmdbReadAccessToken,
    String? tmdbApiBaseUrl,
    String? tmdbImageBaseUrl,
    String? bangumiAccessToken,
    String? proxyUrl,
    bool clearTmdbToken = false,
    bool clearBangumiToken = false,
  }) async {
    final body = <String, Object?>{
      'enabled': ?enabled,
      'sourceMode': ?sourceMode,
      'language': ?language,
      'tmdbReadAccessToken': ?tmdbReadAccessToken,
      'tmdbApiBaseUrl': ?tmdbApiBaseUrl,
      'tmdbImageBaseUrl': ?tmdbImageBaseUrl,
      'bangumiAccessToken': ?bangumiAccessToken,
      'proxyUrl': ?proxyUrl,
      if (clearTmdbToken) 'clearTmdbToken': true,
      if (clearBangumiToken) 'clearBangumiToken': true,
    };
    final raw = await _api.request(
      'PUT',
      const ['metadata', 'settings'],
      body: body,
    );
    if (raw is! Map) return const GatewayMetadataSettings();
    return GatewayMetadataSettings.fromJson(raw.cast<String, dynamic>());
  }

  Future<MetadataConnectionTestResult> testConnection({
    String? tmdbReadAccessToken,
    String? tmdbApiBaseUrl,
    String? bangumiAccessToken,
    String? proxyUrl,
  }) async {
    final raw = await _api.request(
      'POST',
      const ['metadata', 'test'],
      body: {
        'tmdbReadAccessToken': ?tmdbReadAccessToken,
        'tmdbApiBaseUrl': ?tmdbApiBaseUrl,
        'bangumiAccessToken': ?bangumiAccessToken,
        'proxyUrl': ?proxyUrl,
      },
    );
    if (raw is! Map) {
      return const MetadataConnectionTestResult(bangumiOk: false, latencyMs: 0);
    }
    return MetadataConnectionTestResult.fromJson(raw.cast<String, dynamic>());
  }

  Future<void> clearCache({bool preserveManual = false}) async {
    await _api.request(
      'DELETE',
      const ['metadata', 'cache'],
      query: preserveManual ? const {'preserveManual': 'true'} : null,
    );
  }

  Future<void> clearServerCache(
    String serverId, {
    bool preserveManual = false,
  }) async {
    await _api.request(
      'DELETE',
      ['servers', serverId, 'metadata', 'cache'],
      query: preserveManual ? const {'preserveManual': 'true'} : null,
    );
  }

  Future<List<MetadataSearchCandidate>> search(
    String serverId,
    String query, {
    required MetadataMediaKind kind,
    MetadataProviderKind? provider,
    int? year,
  }) async {
    final raw = await _api.request(
      'POST',
      ['servers', serverId, 'metadata', 'search'],
      body: {
        'query': query,
        'mediaKind': kind.name,
        if (provider != null) 'provider': provider.name,
        'year': ?year,
      },
    );
    if (raw is! List) return const [];
    final results = <MetadataSearchCandidate>[];
    for (final entry in raw) {
      if (entry is! Map) continue;
      final providerName = entry['provider']?.toString();
      final p = MetadataProviderKind.values
          .where((v) => v.name == providerName)
          .firstOrNull;
      final externalId = entry['externalId']?.toString();
      final title = entry['title']?.toString();
      if (p == null || externalId == null || title == null) continue;
      final kindName = entry['mediaKind']?.toString();
      final k =
          MetadataMediaKind.values
              .where((v) => v.name == kindName)
              .firstOrNull ??
          kind;
      results.add(
        MetadataSearchCandidate(
          provider: p,
          externalId: externalId,
          mediaKind: k,
          title: title,
          originalTitle: entry['originalTitle']?.toString(),
          year: (entry['year'] as num?)?.toInt(),
          posterUrl: entry['posterUrl']?.toString(),
          backdropUrl: entry['backdropUrl']?.toString(),
          overview: entry['overview']?.toString(),
          rating: (entry['rating'] as num?)?.toDouble(),
          score: (entry['score'] as num?)?.toDouble() ?? 0,
        ),
      );
    }
    return results;
  }

  Future<void> setManualBinding(
    String serverId,
    String normalizedPath,
    MetadataSearchCandidate candidate, {
    int? seasonNumber,
  }) async {
    await _api.request(
      'PUT',
      ['servers', serverId, 'metadata', 'binding'],
      body: {
        'path': normalizedPath,
        'provider': candidate.provider.name,
        'externalId': candidate.externalId,
        'mediaKind': candidate.mediaKind.name,
        'seasonNumber': ?seasonNumber,
      },
    );
  }

  Future<void> clearBinding(String serverId, String normalizedPath) async {
    await _api.request(
      'DELETE',
      ['servers', serverId, 'metadata', 'binding'],
      query: {'path': normalizedPath},
    );
  }

  Future<MetadataScrapeProgress> startScrape(
    String serverId, {
    String? libraryId,
    bool forceRefresh = false,
  }) async {
    final raw = await _api.request(
      'POST',
      ['servers', serverId, 'metadata', 'scrape'],
      body: {
        'libraryId': ?libraryId,
        if (forceRefresh) 'forceRefresh': true,
      },
    );
    if (raw is! Map) {
      return MetadataScrapeProgress(serverId: serverId, running: false);
    }
    return MetadataScrapeProgress.fromJson(
      raw.cast<String, dynamic>(),
      fallbackServerId: serverId,
    );
  }

  Future<MetadataScrapeProgress> scrapeStatus(String serverId) async {
    final raw = await _api.request(
      'GET',
      ['servers', serverId, 'metadata', 'scrape'],
    );
    if (raw is! Map) {
      return MetadataScrapeProgress(serverId: serverId, running: false);
    }
    return MetadataScrapeProgress.fromJson(
      raw.cast<String, dynamic>(),
      fallbackServerId: serverId,
    );
  }

  Future<void> cancelScrape(String serverId) async {
    await _api.request('DELETE', ['servers', serverId, 'metadata', 'scrape']);
  }
}

final gatewayMetadataClientProvider = Provider<GatewayMetadataClient>(
  (ref) => GatewayMetadataClient(ref.watch(gatewayApiProvider)),
);

final gatewayMetadataSettingsProvider =
    AsyncNotifierProvider<GatewayMetadataSettingsNotifier, GatewayMetadataSettings>(
      GatewayMetadataSettingsNotifier.new,
    );

class GatewayMetadataSettingsNotifier
    extends AsyncNotifier<GatewayMetadataSettings> {
  @override
  Future<GatewayMetadataSettings> build() async {
    if (!kIsWeb) return const GatewayMetadataSettings();
    final authed = ref.watch(
      gatewayAuthProvider.select((auth) => auth.value == true),
    );
    if (!authed) return const GatewayMetadataSettings();
    return ref.watch(gatewayMetadataClientProvider).fetchSettings();
  }

  Future<void> updateSettings({
    bool? enabled,
    String? sourceMode,
    String? language,
    String? tmdbReadAccessToken,
    String? tmdbApiBaseUrl,
    String? tmdbImageBaseUrl,
    String? bangumiAccessToken,
    String? proxyUrl,
    bool clearTmdbToken = false,
    bool clearBangumiToken = false,
  }) async {
    final updated = await ref
        .read(gatewayMetadataClientProvider)
        .updateSettings(
          enabled: enabled,
          sourceMode: sourceMode,
          language: language,
          tmdbReadAccessToken: tmdbReadAccessToken,
          tmdbApiBaseUrl: tmdbApiBaseUrl,
          tmdbImageBaseUrl: tmdbImageBaseUrl,
          bangumiAccessToken: bangumiAccessToken,
          proxyUrl: proxyUrl,
          clearTmdbToken: clearTmdbToken,
          clearBangumiToken: clearBangumiToken,
        );
    if (ref.mounted) state = AsyncData(updated);
  }

  Future<void> clearCache({bool preserveManual = false}) async {
    await ref
        .read(gatewayMetadataClientProvider)
        .clearCache(preserveManual: preserveManual);
    ref.invalidateSelf();
  }
}
