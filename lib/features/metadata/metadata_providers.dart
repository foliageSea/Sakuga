import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sakuga_media/data/metadata/bangumi_provider.dart';
import 'package:sakuga_media/data/metadata/metadata_enricher.dart';
import 'package:sakuga_media/data/metadata/metadata_http.dart';
import 'package:sakuga_media/data/metadata/metadata_models.dart';
import 'package:sakuga_media/data/metadata/metadata_store.dart';
import 'package:sakuga_media/data/metadata/tmdb_provider.dart';

import '../../core/database/sakuga_database.dart';
import '../../core/images/artwork_cache.dart';
import '../../core/settings/settings.dart';
import 'metadata_scrape_queue.dart';
import 'metadata_store_stub.dart'
    if (dart.library.io) 'metadata_store_io.dart'
    as store_impl;

/// Derives [MetadataConfig] from [AppSettings]. Defaults to disabled.
final metadataConfigProvider = Provider<MetadataConfig>((ref) {
  final settings = ref.watch(settingsProvider);
  final mode = switch (settings.metadataSourceMode) {
    'bangumi' => MetadataSourceMode.bangumi,
    'tmdb' => MetadataSourceMode.tmdb,
    _ => MetadataSourceMode.auto,
  };
  final lang = settings.language == 'en' ? 'en-US' : 'zh-CN';
  if (!kIsWeb) {
    ArtworkFileService.configureMetadataProxy(
      settings.metadataProxyUrl,
      tmdbImageBaseUrl: settings.tmdbImageBaseUrl,
    );
  }
  return MetadataConfig(
    enabled: settings.metadataScrapingEnabled,
    sourceMode: mode,
    language: lang,
    tmdbReadAccessToken: settings.tmdbReadAccessToken,
    tmdbApiBaseUrl: settings.tmdbApiBaseUrl,
    tmdbImageBaseUrl: settings.tmdbImageBaseUrl,
    bangumiAccessToken: settings.bangumiAccessToken,
    proxyUrl: settings.metadataProxyUrl,
  );
});

/// Opens the native SQLite [MetadataStore] asynchronously; returns `null` on Web.
final metadataStoreFutureProvider = FutureProvider<MetadataStore?>((ref) async {
  if (kIsWeb) return null;
  final db = await ref.watch(sakugaDatabaseProvider)();
  return store_impl.createSqliteMetadataStore(db);
});

/// Synchronous snapshot of the opened [MetadataStore], `null` while initializing
/// or on Web.
final metadataStoreProvider = Provider<MetadataStore?>(
  (ref) => ref.watch(metadataStoreFutureProvider).value,
);

/// Native metadata enricher backed by Bangumi (and TMDB when configured).
final metadataEnricherProvider = Provider<MetadataEnricher?>((ref) {
  if (kIsWeb) return null;
  final store = ref.watch(metadataStoreProvider);
  if (store == null) return null;
  final config = ref.watch(metadataConfigProvider);
  ArtworkFileService.configureMetadataProxy(
    config.proxyUrl,
    tmdbImageBaseUrl: config.tmdbImageBaseUrl,
  );
  final dio = createMetadataDio(proxyUrl: config.proxyUrl);
  ref.onDispose(() => dio.close(force: true));
  return MetadataEnricher(
    store: store,
    config: config,
    bangumi: BangumiProvider(
      dio: dio,
      accessToken: config.bangumiAccessToken,
      userAgent: config.userAgent,
    ),
    tmdb: config.hasTmdbToken
        ? TmdbProvider(
            dio: dio,
            readAccessToken: config.tmdbReadAccessToken,
            apiBaseUrl: config.effectiveTmdbApiBaseUrl,
            imageBaseUrl: config.effectiveTmdbImageBaseUrl,
          )
        : null,
  );
});

/// Bounded async enrichment queue for Stage-2 progressive updates.
final metadataScrapeQueueProvider = Provider<MetadataScrapeQueue>((ref) {
  final queue = MetadataScrapeQueue(
    enricher: ref.watch(metadataEnricherProvider),
  );
  ref.onDispose(queue.dispose);
  return queue;
});

/// Revision counter bumped when metadata cache is cleared or manually modified.
final metadataCacheRevisionProvider =
    NotifierProvider<MetadataCacheRevisionNotifier, int>(
      MetadataCacheRevisionNotifier.new,
    );

class MetadataCacheRevisionNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state++;
}

final metadataCacheStatsProvider =
    NotifierProvider<MetadataCacheStatsNotifier, MetadataCacheStats>(
      MetadataCacheStatsNotifier.new,
    );

class MetadataCacheStatsNotifier extends Notifier<MetadataCacheStats> {
  @override
  MetadataCacheStats build() {
    ref.watch(metadataCacheRevisionProvider);
    final store = ref.watch(metadataStoreProvider);
    final queue = ref.watch(metadataScrapeQueueProvider);
    final sub = queue.statsChanged.listen((_) {
      if (!ref.mounted) return;
      state = _readStats(store);
    });
    ref.onDispose(sub.cancel);
    return _readStats(store);
  }

  static MetadataCacheStats _readStats(MetadataStore? store) {
    if (store == null) return MetadataCacheStats.empty;
    try {
      return store.stats();
    } catch (_) {
      return MetadataCacheStats.empty;
    }
  }
}
