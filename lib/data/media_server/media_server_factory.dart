import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sakuga_media/data/metadata/metadata_store.dart';

import '../../core/app_exception.dart';
import '../../features/metadata/metadata_providers.dart';
import '../../features/player/playback_progress_repository.dart';
import '../gateway/gateway_api.dart';
import '../gateway/gateway_auth.dart';
import '../gateway/gateway_client.dart';
import 'media_server_native_stub.dart'
    if (dart.library.io) 'media_server_native.dart'
    as native;
import 'media_models.dart';
import 'media_server_client.dart';
import 'playback_models.dart';
import 'server_probe.dart';
import 'server_profile.dart';

class MediaServerFactory {
  const MediaServerFactory({
    this.metadataStore,
    this.metadataLanguage = 'zh-CN',
    this.syncGatewayApi,
    this.progressRepository,
  });

  final MetadataStore? metadataStore;
  final String metadataLanguage;
  final GatewayApi? syncGatewayApi;
  final PlaybackProgressRepository? progressRepository;

  MediaServerClient createClient(ServerProfile server) {
    if (server.isGatewayHostedLocal) {
      final api = syncGatewayApi;
      if (api == null) {
        return _DisconnectedGatewayLocalClient(server);
      }
      return GatewayMediaServerClient(api, server);
    }
    final progress = progressRepository;
    return native.createClient(
      server,
      metadataStore: metadataStore,
      metadataLanguage: metadataLanguage,
      playedItemIdsLoader:
          progress == null || !server.type.supportsDirectoryBrowsing
          ? null
          : (userId) async {
              final entries = await progress.loadAllEntries(
                serverId: server.id,
                userId: userId,
              );
              return {
                for (final entry in entries.entries)
                  if (entry.value.played) entry.key,
              };
            },
    );
  }

  ServerProbe createProbe(MediaServerType type) => native.createProbe(type);
}

class _DisconnectedGatewayLocalClient implements MediaServerClient {
  const _DisconnectedGatewayLocalClient(this.server);

  @override
  final ServerProfile server;

  @override
  bool get isConfigured => false;

  Never _fail() =>
      throw const AppException(FailureKind.auth, 'Gateway sync disconnected');

  @override
  Future<List<MediaUser>> users() => _fail();
  @override
  Future<List<MediaLibrary>> views(String userId) => _fail();
  @override
  Future<List<String>> genres(String userId, String parentId) => _fail();
  @override
  Future<List<int>> years(String userId, String parentId) => _fail();
  @override
  Future<MediaItemsPage> items(
    String userId,
    String parentId, {
    int startIndex = 0,
    int limit = 60,
    Set<MediaType> types = const {
      MediaType.movie,
      MediaType.series,
      MediaType.episode,
      MediaType.video,
      MediaType.musicVideo,
    },
    MediaSort sort = MediaSort.name,
    String? genre,
    bool? isPlayed,
    int? year,
    bool descending = false,
  }) => _fail();
  @override
  Future<MediaItem> item(String userId, String itemId) => _fail();
  @override
  Future<List<MediaItem>> seasons(String userId, String seriesId) => _fail();
  @override
  Future<List<MediaItem>> episodes(
    String userId,
    String seriesId, {
    String? seasonId,
  }) => _fail();
  @override
  Future<List<MediaItem>> resume(String userId, {int limit = 12}) => _fail();
  @override
  Future<List<MediaItem>> latest(String userId, {int limit = 12}) => _fail();
  @override
  Future<List<MediaItem>> randomItems(String userId, {int limit = 8}) =>
      _fail();
  @override
  Future<List<MediaItem>> search(
    String userId,
    String term, {
    int limit = 60,
  }) => _fail();
  @override
  Future<PlaybackSource> playbackSource(
    String userId,
    String itemId, {
    Duration? startPosition,
    int? maxStreamingBitrate,
    int? maxVideoHeight,
  }) => _fail();
  @override
  Future<void> stopTranscoding(PlaybackSession session) async {}
  @override
  Future<void> reportPlaybackStarted(
    PlaybackSession session, {
    required Duration position,
    required bool isPaused,
    double volume = 100,
  }) async {}
  @override
  Future<void> reportPlaybackProgress(
    PlaybackSession session, {
    required Duration position,
    required bool isPaused,
    double volume = 100,
  }) async {}
  @override
  Future<void> reportPlaybackStopped(
    PlaybackSession session, {
    required Duration position,
    required bool failed,
    double volume = 100,
  }) async {}
  @override
  Future<void> updatePlaybackPosition(
    String userId,
    String itemId, {
    required Duration position,
    bool? played,
    PlaybackSession? session,
  }) async {}
  @override
  Future<void> setPlayed(
    String userId,
    String itemId, {
    required bool played,
  }) async {}
}

class _GatewayFactory extends MediaServerFactory {
  const _GatewayFactory(this.api);
  final GatewayApi api;

  @override
  MediaServerClient createClient(ServerProfile server) =>
      GatewayMediaServerClient(api, server);
}

final mediaServerFactoryProvider = Provider<MediaServerFactory>((ref) {
  if (!kIsWeb) {
    final store = ref.watch(metadataStoreProvider);
    final language = ref.watch(
      metadataConfigProvider.select((c) => c.language),
    );
    final syncGatewayApi = ref.watch(nativeSyncGatewayApiProvider);
    final progressRepository = ref.watch(playbackProgressRepositoryProvider);
    return MediaServerFactory(
      metadataStore: store,
      metadataLanguage: language,
      syncGatewayApi: syncGatewayApi,
      progressRepository: progressRepository,
    );
  }
  ref.watch(gatewayAuthProvider.select((auth) => auth.value == true));
  return _GatewayFactory(ref.watch(gatewayApiProvider));
});

// Playback may still be saving progress after route disposal.
final mediaServerClientProvider =
    Provider.family<MediaServerClient, ServerProfile>(
      (ref, server) =>
          ref.watch(mediaServerFactoryProvider).createClient(server),
    );

final serverProbeProvider = Provider.family<ServerProbe, MediaServerType>(
  (ref, type) => ref.watch(mediaServerFactoryProvider).createProbe(type),
);
