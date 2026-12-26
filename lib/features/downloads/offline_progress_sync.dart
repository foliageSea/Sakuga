import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logging.dart';
import '../../data/media_server/media_server_factory.dart';
import '../../data/media_server/server_profile.dart';
import '../../data/media_server/server_repository.dart';
import '../detail/detail_providers.dart';
import '../home/home_providers.dart';
import '../library/library_providers.dart';
import '../player/playback_progress_repository.dart';
import 'download_manager.dart';
import 'download_platform.dart';

class OfflineProgressSyncState {
  const OfflineProgressSyncState({
    this.pendingEntries = const [],
    this.syncing = false,
    this.lastFailedCount = 0,
  });

  final List<PendingProgressSyncEntry> pendingEntries;
  final bool syncing;
  final int lastFailedCount;

  Set<String> get pendingItemIds => {
        for (final entry in pendingEntries) entry.itemId,
      };

  int get pendingCount => pendingEntries.length;

  OfflineProgressSyncState copyWith({
    List<PendingProgressSyncEntry>? pendingEntries,
    bool? syncing,
    int? lastFailedCount,
  }) =>
      OfflineProgressSyncState(
        pendingEntries: pendingEntries ?? this.pendingEntries,
        syncing: syncing ?? this.syncing,
        lastFailedCount: lastFailedCount ?? this.lastFailedCount,
      );
}

final offlineProgressSyncProvider =
    NotifierProvider<OfflineProgressSyncNotifier, OfflineProgressSyncState>(
      OfflineProgressSyncNotifier.new,
    );

/// Automatically writes back offline playback progress and played flags to the
/// server whenever network connectivity returns.
class OfflineProgressSyncNotifier extends Notifier<OfflineProgressSyncState>
    with LoggingMixin {
  StreamSubscription<DownloadNetworkType>? _networkSub;

  @override
  OfflineProgressSyncState build() {
    final bridge = ref.watch(downloadPlatformBridgeProvider);
    _networkSub?.cancel();
    _networkSub = bridge.networkChanges.listen((network) {
      if (network == DownloadNetworkType.wifi ||
          network == DownloadNetworkType.cellular) {
        unawaited(syncPending());
      }
    });
    ref.onDispose(() {
      _networkSub?.cancel();
    });
    unawaited(refreshPending());
    return const OfflineProgressSyncState();
  }

  Future<void> refreshPending() async {
    try {
      final repo = ref.read(playbackProgressRepositoryProvider);
      final pending = await repo.loadPendingSync();
      if (!ref.mounted) return;
      state = state.copyWith(pendingEntries: pending);
    } catch (_) {
      // Ignore when platform preferences binding is unavailable (e.g. unit tests).
    }
  }

  Future<({int synced, int failed, bool offline})> syncPending() async {
    if (state.syncing) return (synced: 0, failed: 0, offline: false);
    final PlaybackProgressRepository repo;
    final List<PendingProgressSyncEntry> pending;
    try {
      repo = ref.read(playbackProgressRepositoryProvider);
      pending = await repo.loadPendingSync();
    } catch (_) {
      return (synced: 0, failed: 0, offline: false);
    }
    if (!ref.mounted) return (synced: 0, failed: 0, offline: false);
    if (pending.isEmpty) {
      state = state.copyWith(pendingEntries: const [], lastFailedCount: 0);
      return (synced: 0, failed: 0, offline: false);
    }

    final network = await ref
        .read(downloadPlatformBridgeProvider)
        .currentNetworkType();
    if (network == DownloadNetworkType.none) {
      state = state.copyWith(pendingEntries: pending);
      return (synced: 0, failed: 0, offline: true);
    }

    state = state.copyWith(pendingEntries: pending, syncing: true);
    final servers =
        ref.read(serversProvider).value ??
        await ref
            .read(serversProvider.future)
            .catchError((_) => const <ServerProfile>[]);
    if (!ref.mounted) return (synced: 0, failed: 0, offline: false);
    final byId = {for (final s in servers) s.id: s};
    var synced = 0;
    var failed = 0;
    var syncedAny = false;

    for (final entry in pending) {
      var server = byId[entry.serverId];
      if (server == null && entry.userId.isNotEmpty) {
        final byUser = servers
            .where((s) => s.userId == entry.userId)
            .toList(growable: false);
        if (byUser.length == 1) {
          server = byUser.first;
        }
      }
      if (server == null) {
        // Server was deleted; clear the orphaned pending flag so the banner
        // does not stay permanently stuck.
        await repo.markSyncedIfMatches(
          serverId: entry.serverId,
          userId: entry.userId,
          itemId: entry.itemId,
          positionTicks: entry.positionTicks,
        );
        synced++;
        continue;
      }
      try {
        final client = ref.read(mediaServerClientProvider(server));
        // Protect newer remote progress from being overwritten by older offline
        // timestamps when the server exposes `lastPlayedAt`.
        var shouldWrite = true;
        try {
          final remote = await client.item(entry.userId, entry.itemId);
          final remotePlayedAt = remote.lastPlayedAt;
          if (remotePlayedAt != null &&
              remotePlayedAt.isAfter(entry.updatedAt)) {
            shouldWrite = false;
          }
        } catch (_) {
          // Proceed with writeback if metadata probe isn't supported.
        }

        if (shouldWrite) {
          final position = Duration(microseconds: entry.positionTicks ~/ 10);
          await client.updatePlaybackPosition(
            entry.userId,
            entry.itemId,
            position: position,
            played: entry.played ? true : null,
          );
          if (entry.played && server.type.supportsRemotePlayed) {
            await client.setPlayed(entry.userId, entry.itemId, played: true);
          }
        }

        await repo.markSyncedIfMatches(
          serverId: entry.serverId,
          userId: entry.userId,
          itemId: entry.itemId,
          positionTicks: entry.positionTicks,
        );
        synced++;
        syncedAny = true;
      } catch (error, stack) {
        failed++;
        log.warning(
          'Offline progress sync failed for ${entry.itemId}',
          error,
          stack,
        );
      }
    }

    final remaining = await repo.loadPendingSync();
    if (!ref.mounted) return (synced: synced, failed: failed, offline: false);
    state = OfflineProgressSyncState(
      pendingEntries: remaining,
      syncing: false,
      lastFailedCount: failed,
    );
    if (syncedAny) {
      ref.invalidate(resumeItemsProvider);
      ref.invalidate(seriesEpisodesProvider);
      ref.invalidate(libraryItemsProvider);
    }
    return (synced: synced, failed: failed, offline: false);
  }
}
