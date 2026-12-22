import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sakuga_media/data/metadata/metadata_models.dart';
import 'package:sakuga_media/data/webdav/webdav_protocol.dart';

import '../../core/app_exception.dart';
import '../../data/media_server/media_models.dart';
import '../../data/media_server/media_server_factory.dart';
import '../../data/media_server/server_profile.dart';
import '../library/library_providers.dart';
import '../metadata/metadata_providers.dart';
import '../metadata/metadata_scrape_queue.dart';
import '../player/playback_progress_repository.dart';

typedef ItemQuery = ({String userId, String itemId});
typedef SeriesQuery = ({String userId, String seriesId});
typedef EpisodesQuery = ({String userId, String seriesId, String? seasonId});

/// The episode the primary detail action should open, and whether it resumes
/// a partially watched episode.
typedef NextEpisode = ({MediaItem episode, bool resume});

/// Picks the episode to play from an ordered episode list: the most recently
/// resumed episode, otherwise the first unwatched episode after the last
/// watched one, otherwise the first regular episode.
NextEpisode? resolveNextEpisode(List<MediaItem> episodes) {
  if (episodes.isEmpty) return null;
  final regular = episodes.where((e) => e.parentIndexNumber != 0).toList();
  final candidates = regular.isEmpty ? episodes : regular;
  MediaItem? resumed;
  for (final episode in candidates) {
    final position = episode.playbackPosition;
    if (episode.played || position == null || position <= Duration.zero) {
      continue;
    }
    final current = resumed;
    if (current == null) {
      resumed = episode;
      continue;
    }
    final a = current.lastPlayedAt;
    final b = episode.lastPlayedAt;
    if (b != null && (a == null || b.isAfter(a))) {
      resumed = episode;
    } else if (a == null && b == null) {
      resumed = episode;
    }
  }
  if (resumed != null) return (episode: resumed, resume: true);
  final lastPlayed = candidates.lastIndexWhere((e) => e.played);
  if (lastPlayed >= 0) {
    for (final episode in candidates.skip(lastPlayed + 1)) {
      if (!episode.played) return (episode: episode, resume: false);
    }
  }
  return (episode: candidates.first, resume: false);
}

final libraryItemProvider = FutureProvider.autoDispose
    .family<MediaItem, ItemQuery>((ref, query) async {
      ref.watch(metadataCacheRevisionProvider);
      final activeServer = ref.watch(activeServerProvider);
      final scrapingEnabled = activeServer?.isWebDavMetadataEnabled == true;
      final queue = scrapingEnabled
          ? ref.watch(metadataScrapeQueueProvider)
          : null;
      final library = await ref.watch(libraryViewsProvider.future);
      final item = await library.client.item(query.userId, query.itemId);
      if (!ref.mounted) return item;
      if (queue != null && library.client.server.isWebDavMetadataEnabled) {
        final codec = WebDavPathCodec();
        final path = codec.decode(query.itemId);
        if (path != null &&
            path != '/' &&
            (item.type == MediaType.series || item.type == MediaType.movie)) {
          final scopeToken = Object();
          final norm = WebDavPathCodec.normalizeRelativePath(path);
          late final StreamSubscription<MetadataUpdateEvent> sub;
          sub = queue.updates.listen((event) {
            if (!ref.mounted) {
              sub.cancel();
              return;
            }
            if (event.serverId == library.client.server.id &&
                event.normalizedPath == norm) {
              sub.cancel();
              ref.invalidateSelf();
            }
          });
          ref.onDispose(() {
            sub.cancel();
            queue.cancelScope(scopeToken);
          });
          if (item.overview == null ||
              item.overview!.isEmpty ||
              item.poster == null) {
            queue.enqueue(
              serverId: library.client.server.id,
              normalizedPath: norm,
              isDirectory: codec.isFolderId(query.itemId),
              mediaKind: item.type == MediaType.series
                  ? MetadataMediaKind.series
                  : MetadataMediaKind.movie,
              displayName: item.name,
              enabledOverride: true,
              sourceModeOverride: metadataSourceModeFor(
                library.client.server.webDavMetadataMode,
              ),
              fetchEpisodes: item.type == MediaType.series,
              scopeToken: scopeToken,
            );
          }
        }
      }
      return ref
          .watch(playbackProgressRepositoryProvider)
          .overlayItem(
            item,
            serverId: library.client.server.id,
            userId: query.userId,
          );
    });

final seriesSeasonsProvider = FutureProvider.autoDispose
    .family<List<MediaItem>, SeriesQuery>((ref, query) async {
      ref.watch(metadataCacheRevisionProvider);
      final library = await ref.watch(libraryViewsProvider.future);
      final seasons = await library.client.seasons(
        query.userId,
        query.seriesId,
      );
      return ref
          .watch(playbackProgressRepositoryProvider)
          .overlayItems(
            seasons,
            serverId: library.client.server.id,
            userId: query.userId,
          );
    });

final seriesEpisodesProvider = FutureProvider.autoDispose
    .family<List<MediaItem>, EpisodesQuery>((ref, query) async {
      ref.watch(metadataCacheRevisionProvider);
      final server = ref.watch(activeServerProvider);
      final scrapingEnabled = server?.isWebDavMetadataEnabled == true;
      final queue = scrapingEnabled
          ? ref.watch(metadataScrapeQueueProvider)
          : null;
      final progress = ref.watch(playbackProgressRepositoryProvider);
      final client =
          server?.type == MediaServerType.ugreen &&
              server?.userId == query.userId
          ? ref.watch(mediaServerClientProvider(server!))
          : (await ref.watch(libraryViewsProvider.future)).client;
      if (!ref.mounted) return const [];
      if (queue != null && client.server.isWebDavMetadataEnabled) {
        final codec = WebDavPathCodec();
        final path = codec.decode(query.seriesId);
        if (path != null && path != '/') {
          final scopeToken = Object();
          final norm = WebDavPathCodec.normalizeRelativePath(path);
          late final StreamSubscription<MetadataUpdateEvent> sub;
          sub = queue.updates.listen((event) {
            if (!ref.mounted) {
              sub.cancel();
              return;
            }
            if (event.serverId == client.server.id &&
                event.normalizedPath == norm) {
              sub.cancel();
              ref.invalidateSelf();
            }
          });
          ref.onDispose(() {
            sub.cancel();
            queue.cancelScope(scopeToken);
          });
          queue.enqueue(
            serverId: client.server.id,
            normalizedPath: norm,
            isDirectory: true,
            mediaKind: MetadataMediaKind.series,
            enabledOverride: true,
            sourceModeOverride: metadataSourceModeFor(
              client.server.webDavMetadataMode,
            ),
            fetchEpisodes: true,
            scopeToken: scopeToken,
          );
        }
      }
      final episodes = await client
          .episodes(query.userId, query.seriesId, seasonId: query.seasonId)
          .timeout(
            const Duration(seconds: 22),
            onTimeout: () {
              throw const AppException(FailureKind.timeout);
            },
          );
      // Local resume data must not keep otherwise available episodes hidden.
      return progress
          .overlayItems(
            episodes,
            serverId: client.server.id,
            userId: query.userId,
          )
          .timeout(const Duration(seconds: 2), onTimeout: () => episodes);
    }, retry: (_, _) => null);
