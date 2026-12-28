import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter, PointerDeviceKind;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';

import '../../core/settings/settings.dart';
import '../../data/media_server/media_models.dart';
import '../../shared/immersive.dart';
import '../../shared/app_toast.dart';
import '../../shared/localization.dart';
import '../../shared/media_widgets.dart';
import '../../shared/poster_background.dart';
import '../../shared/poster_hover_frame.dart';
import '../../shared/responsive_button.dart';
import '../../shared/widgets.dart';
import '../detail/detail_providers.dart';
import '../detail/media_header.dart';
import '../library/library_server_picker.dart';
import '../player/playback_progress_repository.dart';
import '../player/player_route.dart';
import 'download_config_sheet.dart';
import 'download_manager.dart';
import 'download_models.dart';
import 'offline_poster_image.dart';
import 'offline_progress_sync.dart';

part 'downloads_library_widgets.dart';
part 'downloads_task_cards.dart';
part 'offline_detail_pages.dart';
part 'offline_episodes_section.dart';

const _kManageTransitionDuration = Duration(milliseconds: 220);
const _kManageTransitionCurve = Curves.easeOutCubic;

Object _offlineSeriesHeroTag(String seriesId) =>
    'offline-series-poster-$seriesId';

Object _offlineItemHeroTag(String itemId) => 'offline-item-poster-$itemId';

final _recordPosterPathProvider = FutureProvider.family<
    String?,
    ({String recordId, String? posterFileName})>((ref, args) {
  if (args.posterFileName == null || args.posterFileName!.isEmpty) {
    return Future.value(null);
  }
  final record = ref.read(downloadManagerProvider).records[args.recordId];
  if (record == null) return Future.value(null);
  return ref.watch(downloadStorageProvider).resolvePosterPath(record);
});

final _recordThumbnailPathProvider = FutureProvider.family<
    String?,
    ({String recordId, String? thumbnailFileName})>((ref, args) {
  if (args.thumbnailFileName == null || args.thumbnailFileName!.isEmpty) {
    return Future.value(null);
  }
  final record = ref.read(downloadManagerProvider).records[args.recordId];
  if (record == null) return Future.value(null);
  return ref.watch(downloadStorageProvider).resolveThumbnailPath(record);
});

final _recordBackdropPathProvider = FutureProvider.family<
    String?,
    ({String recordId, String? backdropFileName})>((ref, args) {
  if (args.backdropFileName == null || args.backdropFileName!.isEmpty) {
    return Future.value(null);
  }
  final record = ref.read(downloadManagerProvider).records[args.recordId];
  if (record == null) return Future.value(null);
  return ref.watch(downloadStorageProvider).resolveBackdropPath(record);
});

/// Resolves the ambient window poster background for an offline detail route
/// (`/downloads/series/:seriesId` or `/downloads/item/:itemId`).
PosterBackground? watchOfflineDetailPosterBackground(
  WidgetRef ref,
  String? routePath,
) {
  if (routePath == null) return null;
  final completed = ref.watch(downloadManagerProvider).completedRecords;
  DownloadRecord? record;
  const seriesPrefix = '/downloads/series/';
  const itemPrefix = '/downloads/item/';
  if (routePath.startsWith(seriesPrefix)) {
    final seriesId = Uri.decodeComponent(
      routePath.substring(seriesPrefix.length),
    );
    final matches = completed.where(
      (r) => (r.seriesId ?? r.snapshot.seriesId) == seriesId,
    );
    record =
        matches
            .where((r) => r.posterFileName != null && r.posterFileName!.isNotEmpty)
            .firstOrNull ??
        matches.firstOrNull;
  } else if (routePath.startsWith(itemPrefix)) {
    final itemId = Uri.decodeComponent(routePath.substring(itemPrefix.length));
    record = completed.where((r) => r.itemId == itemId).firstOrNull;
  }
  if (record == null) return null;
  final posterPath = ref
      .watch(
        _recordPosterPathProvider((
          recordId: record.id,
          posterFileName: record.posterFileName,
        )),
      )
      .value;
  if (posterPath != null && posterPath.isNotEmpty) {
    return PosterBackground.file(posterPath);
  }
  final backdropPath = ref
      .watch(
        _recordBackdropPathProvider((
          recordId: record.id,
          backdropFileName: record.backdropFileName,
        )),
      )
      .value;
  if (backdropPath != null && backdropPath.isNotEmpty) {
    return PosterBackground.file(backdropPath);
  }
  return null;
}

Future<bool> _confirmDeleteDownloads(
  BuildContext context, {
  required String body,
}) async {
  final l = context.l10n;
  final confirmed = await showFDialog<bool>(
    context: context,
    useRootNavigator: true,
    useSafeArea: true,
    builder: (context, style, animation) => FDialog(
      constraints: const BoxConstraints(maxWidth: 400),
      animation: animation,
      builder: (context, style) => Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              l.downloadDeleteConfirmTitle,
              style: context.theme.typography.body.lg.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              body,
              style: context.theme.typography.body.sm.copyWith(
                color: context.theme.colors.mutedForeground,
              ),
            ),
            const SizedBox(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                FButton(
                  variant: .ghost,
                  mainAxisSize: MainAxisSize.min,
                  onPress: () => Navigator.of(context).pop(false),
                  child: Text(l.cancel),
                ),
                const SizedBox(width: 8),
                FButton(
                  variant: .destructive,
                  mainAxisSize: MainAxisSize.min,
                  onPress: () => Navigator.of(context).pop(true),
                  child: Text(l.delete),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
  return confirmed == true;
}

class DownloadsPage extends ConsumerStatefulWidget {
  const DownloadsPage({super.key});

  @override
  ConsumerState<DownloadsPage> createState() => _DownloadsPageState();
}

class _DownloadsPageState extends ConsumerState<DownloadsPage> {
  int _tab = 0; // 0 = downloaded, 1 = queue
  bool _managing = false;
  final Set<String> _selectedIds = {};

  List<OfflineSeriesGroup> _buildSeriesGroups(List<DownloadRecord> completed) {
    final map = <String, List<DownloadRecord>>{};
    for (final record in completed) {
      if (record.snapshot.type == MediaType.episode &&
          (record.seriesId ?? record.snapshot.seriesId) != null) {
        final sid = record.seriesId ?? record.snapshot.seriesId!;
        final key = '${record.serverId}::${record.userId}::$sid';
        map.putIfAbsent(key, () => []).add(record);
      }
    }
    return [
      for (final entries in map.values)
        OfflineSeriesGroup(
          seriesId: entries.first.seriesId ?? entries.first.snapshot.seriesId!,
          seriesName:
              entries.first.snapshot.seriesName ?? entries.first.snapshot.name,
          serverId: entries.first.serverId,
          userId: entries.first.userId,
          episodes: entries
            ..sort((a, b) {
              final sA = a.snapshot.parentIndexNumber ?? 0;
              final sB = b.snapshot.parentIndexNumber ?? 0;
              if (sA != sB) return sA.compareTo(sB);
              return (a.snapshot.indexNumber ?? 0)
                  .compareTo(b.snapshot.indexNumber ?? 0);
            }),
        ),
    ];
  }

  Future<void> _confirmDeleteSelected(DownloadManagerState dlState) async {
    if (_selectedIds.isEmpty) return;
    var bytes = 0;
    for (final id in _selectedIds) {
      bytes += dlState.records[id]?.totalBytes ?? 0;
    }
    final confirmed = await _confirmDeleteDownloads(
      context,
      body: context.l10n.downloadDeleteConfirmBody(
        _selectedIds.length,
        formatByteSize(bytes),
      ),
    );
    if (!confirmed || !mounted) return;
    final ids = Set<String>.of(_selectedIds);
    setState(() {
      _selectedIds.clear();
      _managing = false;
    });
    await ref.read(downloadManagerProvider.notifier).deleteRecords(ids);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = context.theme;
    final colors = theme.colors;
    final dlState = ref.watch(downloadManagerProvider);
    final syncState = ref.watch(offlineProgressSyncProvider);
    final availableBytes = ref.watch(availableStorageBytesProvider).value;

    final completed = dlState.completedRecords;
    final queued = dlState.queuedRecords;
    final seriesGroups = _buildSeriesGroups(completed);
    final standaloneMovies = completed
        .where(
          (r) =>
              r.snapshot.type != MediaType.episode ||
              (r.seriesId ?? r.snapshot.seriesId) == null,
        )
        .toList();

    var selectedBytes = 0;
    for (final id in _selectedIds) {
      selectedBytes += dlState.records[id]?.totalBytes ?? 0;
    }

    final mobile = isMobileLayout(context);
    final canManage =
        (_tab == 0 && completed.isNotEmpty) || (_tab == 1 && queued.isNotEmpty);

    final slivers = <Widget>[
      if (_tab == 0)
        if (completed.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: EmptyNotice(l.emptyDownloads),
          )
        else
          _OfflineMediaGrid(
            cards: [
              for (final group in seriesGroups)
                _OfflineSeriesCard(
                  group: group,
                  hasPendingSync: group.episodes.any(
                    (e) => syncState.pendingItemIds.contains(e.itemId),
                  ),
                  managing: _managing,
                  selected: group.episodes.every(
                    (e) => _selectedIds.contains(e.id),
                  ),
                  onToggleSelect: () => setState(() {
                    final allSelected = group.episodes.every(
                      (e) => _selectedIds.contains(e.id),
                    );
                    if (allSelected) {
                      for (final e in group.episodes) {
                        _selectedIds.remove(e.id);
                      }
                    } else {
                      for (final e in group.episodes) {
                        _selectedIds.add(e.id);
                      }
                    }
                  }),
                  onOpen: () => context.push(
                    '/downloads/series/${Uri.encodeComponent(group.seriesId)}',
                  ),
                ),
              for (final movie in standaloneMovies)
                _OfflineMovieCard(
                  record: movie,
                  hasPendingSync: syncState.pendingItemIds.contains(
                    movie.itemId,
                  ),
                  managing: _managing,
                  selected: _selectedIds.contains(movie.id),
                  onToggleSelect: () => setState(() {
                    if (!_selectedIds.add(movie.id)) {
                      _selectedIds.remove(movie.id);
                    }
                  }),
                  onPlay: () => context.push(
                    '/downloads/item/${Uri.encodeComponent(movie.itemId)}',
                  ),
                ),
            ],
          )
      else if (queued.isEmpty)
        SliverFillRemaining(
          hasScrollBody: false,
          child: EmptyNotice(l.emptyDownloads),
        )
      else ...[
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    dlState.totalSpeedBytesPerSec > 0
                        ? formatTransferSpeed(dlState.totalSpeedBytesPerSec)
                        : '${queued.length}',
                    style: theme.typography.body.sm.copyWith(
                      color: colors.mutedForeground,
                    ),
                  ),
                ),
                FButton(
                  size: .sm,
                  variant: .outline,
                  mainAxisSize: MainAxisSize.min,
                  onPress: () =>
                      ref.read(downloadManagerProvider.notifier).pauseAll(),
                  child: Text(l.downloadPauseAll),
                ),
                const SizedBox(width: 8),
                FButton(
                  size: .sm,
                  variant: .outline,
                  mainAxisSize: MainAxisSize.min,
                  onPress: () =>
                      ref.read(downloadManagerProvider.notifier).resumeAll(),
                  child: Text(l.downloadResumeAll),
                ),
              ],
            ),
          ),
        ),
        SliverList(
          delegate: SliverChildBuilderDelegate((context, index) {
            final task = queued[index];
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _QueueTaskCard(
                record: task,
                managing: _managing,
                selected: _selectedIds.contains(task.id),
                onToggleSelect: () => setState(() {
                  if (!_selectedIds.add(task.id)) {
                    _selectedIds.remove(task.id);
                  }
                }),
              ),
            );
          }, childCount: queued.length),
        ),
      ],
      SliverToBoxAdapter(
        child: AnimatedContainer(
          duration: _kManageTransitionDuration,
          curve: _kManageTransitionCurve,
          height: _managing ? 76 : 0,
        ),
      ),
    ];

    final body = Stack(
      children: [
        PageScrollView(
          headerGap: 16,
          header: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!mobile)
                Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: Text(
                    l.downloads,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.typography.body.xl.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              Row(
                children: [
                  Expanded(
                    child: _DownloadsTabSwitcher(
                      selectedIndex: _tab,
                      completedLabel:
                          '${l.downloadTabCompleted} (${completed.length})',
                      queueLabel: '${l.downloadTabQueue} (${queued.length})',
                      onSelect: (index) => setState(() {
                        _tab = index;
                        _selectedIds.clear();
                      }),
                    ),
                  ),
                  if (canManage) ...[
                    const SizedBox(width: 8),
                    FButton(
                      key: const ValueKey('downloads-manage-toggle'),
                      size: .sm,
                      variant: .ghost,
                      mainAxisSize: MainAxisSize.min,
                      onPress: () => setState(() {
                        _managing = !_managing;
                        if (!_managing) _selectedIds.clear();
                      }),
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 150),
                        child: Text(
                          _managing ? l.downloadDone : l.downloadManage,
                          key: ValueKey(_managing),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 12),
              _StorageBar(
                usedBytes: dlState.totalUsedBytes,
                availableBytes: availableBytes,
              ),
              if (syncState.pendingCount > 0) ...[
                const SizedBox(height: 12),
                Container(
                  key: const ValueKey('downloads-sync-banner'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: colors.card,
                    borderRadius: theme.style.borderRadius.md,
                    border: Border.all(color: colors.border),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        FLucideIcons.cloudUpload,
                        size: 16,
                        color: colors.primary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          l.downloadSyncPendingBanner(syncState.pendingCount),
                          style: theme.typography.body.sm,
                        ),
                      ),
                      FButton(
                        size: .sm,
                        variant: .outline,
                        mainAxisSize: MainAxisSize.min,
                        onPress: syncState.syncing
                            ? null
                            : () async {
                                final result = await ref
                                    .read(offlineProgressSyncProvider.notifier)
                                    .syncPending();
                                if (!context.mounted) return;
                                if (result.offline) {
                                  showAppToast(
                                    context,
                                    l.downloadOfflineBanner,
                                    type: AppToastType.error,
                                  );
                                } else if (result.failed > 0) {
                                  showAppToast(
                                    context,
                                    l.networkError,
                                    type: AppToastType.error,
                                  );
                                }
                              },
                        child: Text(l.downloadSyncRetry),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
          slivers: slivers,
        ),
        Positioned(
          left: 16,
          right: 16,
          bottom: PageBottomOverlay.insetOf(context) + 12,
          child: AnimatedSwitcher(
            duration: _kManageTransitionDuration,
            switchInCurve: _kManageTransitionCurve,
            switchOutCurve: Curves.easeInCubic,
            transitionBuilder: (child, animation) => FadeTransition(
              opacity: animation,
              child: SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(0, 0.35),
                  end: Offset.zero,
                ).animate(animation),
                child: child,
              ),
            ),
            child: _managing && _selectedIds.isNotEmpty
                ? SizedBox(
                    key: const ValueKey('downloads-delete-selected-wrap'),
                    width: double.infinity,
                    child: FButton(
                      key: const ValueKey('downloads-delete-selected'),
                      variant: .destructive,
                      size: .lg,
                      onPress: () => _confirmDeleteSelected(dlState),
                      child: Text(
                        l.downloadDeleteSelected(formatByteSize(selectedBytes)),
                      ),
                    ),
                  )
                : const SizedBox.shrink(
                    key: ValueKey('downloads-delete-hidden'),
                  ),
          ),
        ),
      ],
    );
    final mobileHeader = LibraryHeaderScope.maybeOf(context)?.mobileHeaderBuilder;
    if (mobileHeader == null) return body;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        mobileHeader(null),
        Expanded(child: body),
      ],
    );
  }
}
