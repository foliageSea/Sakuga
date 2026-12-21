import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';

import '../../data/media_server/media_models.dart';
import '../../shared/localization.dart';
import '../../shared/widgets.dart';
import '../detail/detail_providers.dart';
import '../player/playback_progress_repository.dart';
import '../player/player_route.dart';
import 'download_config_sheet.dart';
import 'download_manager.dart';
import 'download_models.dart';
import 'offline_poster_image.dart';
import 'offline_progress_sync.dart';

const _kManageTransitionDuration = Duration(milliseconds: 220);
const _kManageTransitionCurve = Curves.easeOutCubic;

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

    final isEmptyTab =
        (_tab == 0 && completed.isEmpty) || (_tab == 1 && queued.isEmpty);

    return Stack(
      children: [
        PageContent(
          fill: isEmptyTab,
          children: [
            Row(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      _SegmentPill(
                        key: const ValueKey('downloads-tab-completed'),
                        label: '${l.downloadTabCompleted} (${completed.length})',
                        selected: _tab == 0,
                        onTap: () => setState(() {
                          _tab = 0;
                          _selectedIds.clear();
                        }),
                      ),
                      const SizedBox(width: 8),
                      _SegmentPill(
                        key: const ValueKey('downloads-tab-queue'),
                        label: '${l.downloadTabQueue} (${queued.length})',
                        selected: _tab == 1,
                        onTap: () => setState(() {
                          _tab = 1;
                          _selectedIds.clear();
                        }),
                      ),
                    ],
                  ),
                ),
                if ((_tab == 0 && completed.isNotEmpty) ||
                    (_tab == 1 && queued.isNotEmpty))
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
                          : () => ref
                              .read(offlineProgressSyncProvider.notifier)
                              .syncPending(),
                      child: Text(l.downloadSyncRetry),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 16),
            if (_tab == 0)
              if (completed.isEmpty)
                Expanded(child: EmptyNotice(l.emptyDownloads))
              else
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final group in seriesGroups)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: _OfflineSeriesCard(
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
                      ),
                    for (final movie in standaloneMovies)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: _OfflineMovieCard(
                          record: movie,
                          hasPendingSync:
                              syncState.pendingItemIds.contains(movie.itemId),
                          managing: _managing,
                          selected: _selectedIds.contains(movie.id),
                          onToggleSelect: () => setState(() {
                            if (!_selectedIds.add(movie.id)) {
                              _selectedIds.remove(movie.id);
                            }
                          }),
                          onPlay: () =>
                              context.push(playerLocation(movie.itemId)),
                        ),
                      ),
                  ],
                )
            else if (queued.isEmpty)
              Expanded(child: EmptyNotice(l.emptyDownloads))
            else
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          dlState.totalSpeedBytesPerSec > 0
                              ? formatTransferSpeed(
                                  dlState.totalSpeedBytesPerSec,
                                )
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
                        onPress: () => ref
                            .read(downloadManagerProvider.notifier)
                            .pauseAll(),
                        child: Text(l.downloadPauseAll),
                      ),
                      const SizedBox(width: 8),
                      FButton(
                        size: .sm,
                        variant: .outline,
                        mainAxisSize: MainAxisSize.min,
                        onPress: () => ref
                            .read(downloadManagerProvider.notifier)
                            .resumeAll(),
                        child: Text(l.downloadResumeAll),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  for (final task in queued)
                    Padding(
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
                    ),
                ],
              ),
            AnimatedContainer(
              duration: _kManageTransitionDuration,
              curve: _kManageTransitionCurve,
              height: _managing ? 76 : 0,
            ),
          ],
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
  }
}

class _ManageAnimatedSlot extends StatelessWidget {
  const _ManageAnimatedSlot({
    required this.visible,
    required this.alignment,
    required this.child,
  });

  final bool visible;
  final AlignmentGeometry alignment;
  final Widget child;

  @override
  Widget build(BuildContext context) => ClipRect(
    child: AnimatedAlign(
      duration: _kManageTransitionDuration,
      curve: _kManageTransitionCurve,
      alignment: alignment,
      widthFactor: visible ? 1 : 0,
      child: AnimatedOpacity(
        duration: _kManageTransitionDuration,
        curve: _kManageTransitionCurve,
        opacity: visible ? 1 : 0,
        child: ExcludeSemantics(
          excluding: !visible,
          child: IgnorePointer(ignoring: !visible, child: child),
        ),
      ),
    ),
  );
}

class _SelectionIndicator extends StatelessWidget {
  const _SelectionIndicator({
    required this.visible,
    required this.selected,
  });

  final bool visible;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return _ManageAnimatedSlot(
      visible: visible,
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.only(right: 10),
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 150),
          transitionBuilder: (child, animation) =>
              ScaleTransition(scale: animation, child: child),
          child: Icon(
            selected ? FLucideIcons.circleCheck : FLucideIcons.circle,
            key: ValueKey(selected),
            size: 20,
            color: selected ? colors.primary : colors.mutedForeground,
          ),
        ),
      ),
    );
  }
}

class _SegmentPill extends StatelessWidget {
  const _SegmentPill({
    required this.label,
    required this.selected,
    required this.onTap,
    super.key,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final colors = theme.colors;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? colors.primary : colors.card,
          borderRadius: theme.style.borderRadius.md,
          border: Border.all(
            color: selected ? colors.primary : colors.border,
          ),
        ),
        child: Text(
          label,
          style: theme.typography.body.sm.copyWith(
            fontWeight: FontWeight.w600,
            color: selected ? colors.primaryForeground : colors.foreground,
          ),
        ),
      ),
    );
  }
}

class _StorageBar extends StatelessWidget {
  const _StorageBar({
    required this.usedBytes,
    required this.availableBytes,
  });

  final int usedBytes;
  final int? availableBytes;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = context.theme;
    final colors = theme.colors;
    return Row(
      children: [
        Text(
          l.downloadUsedSpace(formatByteSize(usedBytes)),
          style: theme.typography.body.xs.copyWith(
            color: colors.mutedForeground,
          ),
        ),
        const Spacer(),
        if (availableBytes != null)
          Text(
            l.downloadStorageAvailable(formatByteSize(availableBytes!)),
            style: theme.typography.body.xs.copyWith(
              color: colors.mutedForeground,
            ),
          ),
      ],
    );
  }
}

class _OfflineSeriesCard extends ConsumerWidget {
  const _OfflineSeriesCard({
    required this.group,
    required this.hasPendingSync,
    required this.managing,
    required this.selected,
    required this.onToggleSelect,
    required this.onOpen,
  });

  final OfflineSeriesGroup group;
  final bool hasPendingSync;
  final bool managing;
  final bool selected;
  final VoidCallback onToggleSelect;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final theme = context.theme;
    final colors = theme.colors;
    final posterRecord = group.posterRecord;
    final posterPath = ref
        .watch(
          _recordPosterPathProvider((
            recordId: posterRecord.id,
            posterFileName: posterRecord.posterFileName,
          )),
        )
        .value;

    return GestureDetector(
      key: ValueKey('offline-series-${group.seriesId}'),
      onTap: managing ? onToggleSelect : onOpen,
      onLongPress: managing ? null : onToggleSelect,
      child: AnimatedContainer(
        duration: _kManageTransitionDuration,
        curve: _kManageTransitionCurve,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: colors.card,
          borderRadius: theme.style.borderRadius.lg,
          border: Border.all(
            color: selected ? colors.primary : colors.border,
          ),
        ),
        child: Row(
          children: [
            _SelectionIndicator(visible: managing, selected: selected),
            OfflinePosterImage(
              filePath: posterPath,
              width: 56,
              height: 80,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    group.seriesName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.typography.body.md.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${l.downloadCachedCount(group.episodes.length)} · ${formatByteSize(group.totalBytes)}',
                    style: theme.typography.body.xs.copyWith(
                      color: colors.mutedForeground,
                    ),
                  ),
                ],
              ),
            ),
            if (hasPendingSync) ...[
              Icon(
                FLucideIcons.cloudUpload,
                size: 16,
                color: colors.mutedForeground,
              ),
              const SizedBox(width: 6),
            ],
            _ManageAnimatedSlot(
              visible: !managing,
              alignment: Alignment.centerRight,
              child: Icon(
                FLucideIcons.chevronRight,
                size: 18,
                color: colors.mutedForeground,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OfflineMovieCard extends ConsumerWidget {
  const _OfflineMovieCard({
    required this.record,
    required this.hasPendingSync,
    required this.managing,
    required this.selected,
    required this.onToggleSelect,
    required this.onPlay,
  });

  final DownloadRecord record;
  final bool hasPendingSync;
  final bool managing;
  final bool selected;
  final VoidCallback onToggleSelect;
  final VoidCallback onPlay;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = context.theme;
    final colors = theme.colors;
    final posterPath = ref
        .watch(
          _recordPosterPathProvider((
            recordId: record.id,
            posterFileName: record.posterFileName,
          )),
        )
        .value;
    final localTicks = ref
        .watch(
          localPlaybackProgressTicksProvider((
            serverId: record.serverId,
            userId: record.userId,
            itemId: record.itemId,
          )),
        )
        .value;
    final runtimeTicks = record.snapshot.runtimeTicks ?? 0;
    final progress = localTicks != null && runtimeTicks > 0
        ? (localTicks / runtimeTicks).clamp(0.0, 1.0)
        : null;

    return GestureDetector(
      key: ValueKey('offline-movie-${record.itemId}'),
      onTap: managing ? onToggleSelect : onPlay,
      child: AnimatedContainer(
        duration: _kManageTransitionDuration,
        curve: _kManageTransitionCurve,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: colors.card,
          borderRadius: theme.style.borderRadius.lg,
          border: Border.all(
            color: selected ? colors.primary : colors.border,
          ),
        ),
        child: Row(
          children: [
            _SelectionIndicator(visible: managing, selected: selected),
            OfflinePosterImage(
              filePath: posterPath,
              width: 56,
              height: 80,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    record.snapshot.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.typography.body.md.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${downloadQualityLabel(context, record.quality)} · ${formatByteSize(record.totalBytes)}',
                    style: theme.typography.body.xs.copyWith(
                      color: colors.mutedForeground,
                    ),
                  ),
                  if (progress != null && progress > 0) ...[
                    const SizedBox(height: 6),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(2),
                      child: SizedBox(
                        height: 3,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            ColoredBox(color: colors.muted),
                            FractionallySizedBox(
                              alignment: Alignment.centerLeft,
                              widthFactor: progress,
                              child: ColoredBox(color: colors.primary),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (hasPendingSync) ...[
              Icon(
                FLucideIcons.cloudUpload,
                size: 16,
                color: colors.mutedForeground,
              ),
              const SizedBox(width: 6),
            ],
            _ManageAnimatedSlot(
              visible: !managing,
              alignment: Alignment.centerRight,
              child: FButton.icon(
                variant: .ghost,
                size: .sm,
                onPress: onPlay,
                child: const Icon(FLucideIcons.play),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _QueueTaskCard extends ConsumerWidget {
  const _QueueTaskCard({
    required this.record,
    required this.managing,
    required this.selected,
    required this.onToggleSelect,
  });

  final DownloadRecord record;
  final bool managing;
  final bool selected;
  final VoidCallback onToggleSelect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final theme = context.theme;
    final colors = theme.colors;
    final notifier = ref.read(downloadManagerProvider.notifier);
    final posterPath = ref
        .watch(
          _recordPosterPathProvider((
            recordId: record.id,
            posterFileName: record.posterFileName,
          )),
        )
        .value;

    final statusText = switch (record.status) {
      DownloadStatus.queued => l.downloadStatusQueued,
      DownloadStatus.preparing => l.downloadStatusPreparing,
      DownloadStatus.downloading => record.progress != null
          ? '${(record.progress! * 100).round()}% · ${formatByteSize(record.bytesDownloaded)} / ${formatByteSize(record.totalBytes)} · ${formatTransferSpeed(record.speedBytesPerSec)}'
          : '${formatByteSize(record.bytesDownloaded)} · ${formatTransferSpeed(record.speedBytesPerSec)}',
      DownloadStatus.paused => l.downloadStatusPaused,
      DownloadStatus.pausedWaitingWifi => l.downloadStatusWaitingWifi,
      DownloadStatus.failed => l.downloadStatusFailed,
      DownloadStatus.completed => l.downloadCached,
    };

    final title = record.snapshot.seriesName != null &&
            record.snapshot.indexNumber != null
        ? '${record.snapshot.seriesName} · E${record.snapshot.indexNumber} ${record.snapshot.name}'
        : record.snapshot.name;

    final progress = record.progress;
    final barColor = record.status == DownloadStatus.failed
        ? colors.destructive
        : record.status == DownloadStatus.paused ||
                record.status == DownloadStatus.pausedWaitingWifi
            ? colors.mutedForeground
            : colors.primary;

    return GestureDetector(
      key: ValueKey('queue-task-${record.itemId}'),
      onTap: managing ? onToggleSelect : null,
      child: AnimatedContainer(
        duration: _kManageTransitionDuration,
        curve: _kManageTransitionCurve,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: colors.card,
          borderRadius: theme.style.borderRadius.lg,
          border: Border.all(
            color: selected ? colors.primary : colors.border,
          ),
        ),
        child: Row(
          children: [
            _SelectionIndicator(visible: managing, selected: selected),
            OfflinePosterImage(
              filePath: posterPath,
              width: 44,
              height: 62,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.typography.body.sm.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      FBadge(
                        variant: .secondary,
                        child: Text(
                          downloadQualityLabel(context, record.quality),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: SizedBox(
                      height: 4,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          ColoredBox(color: colors.muted),
                          if (progress != null)
                            FractionallySizedBox(
                              alignment: Alignment.centerLeft,
                              widthFactor: progress,
                              child: ColoredBox(color: barColor),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    statusText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.typography.body.xs.copyWith(
                      color: record.status == DownloadStatus.failed
                          ? colors.destructive
                          : colors.mutedForeground,
                    ),
                  ),
                ],
              ),
            ),
            _ManageAnimatedSlot(
              visible: !managing,
              alignment: Alignment.centerRight,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(width: 8),
                  if (record.status.isActive)
                    FButton.icon(
                      variant: .ghost,
                      size: .sm,
                      onPress: () => notifier.pauseTask(record.id),
                      child: const Icon(FLucideIcons.pause),
                    )
                  else if (record.status == DownloadStatus.failed)
                    FButton.icon(
                      variant: .ghost,
                      size: .sm,
                      onPress: () => notifier.retryTask(record.id),
                      child: const Icon(FLucideIcons.rotateCw),
                    )
                  else
                    FButton.icon(
                      variant: .ghost,
                      size: .sm,
                      onPress: () => notifier.resumeTask(
                        record.id,
                        allowCellularOnce:
                            record.status == DownloadStatus.pausedWaitingWifi,
                      ),
                      child: const Icon(FLucideIcons.play),
                    ),
                  FButton.icon(
                    variant: .ghost,
                    size: .sm,
                    onPress: () => notifier.cancelTask(record.id),
                    child: const Icon(FLucideIcons.x),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Completely offline-capable detail page for a downloaded series.
class OfflineSeriesDetailPage extends ConsumerWidget {
  const OfflineSeriesDetailPage({required this.seriesId, super.key});

  final String seriesId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final theme = context.theme;
    final colors = theme.colors;
    final dlState = ref.watch(downloadManagerProvider);
    final syncState = ref.watch(offlineProgressSyncProvider);

    final episodes = dlState.completedRecords
        .where(
          (r) =>
              (r.seriesId ?? r.snapshot.seriesId) == seriesId,
        )
        .toList()
      ..sort((a, b) {
        final sA = a.snapshot.parentIndexNumber ?? 0;
        final sB = b.snapshot.parentIndexNumber ?? 0;
        if (sA != sB) return sA.compareTo(sB);
        return (a.snapshot.indexNumber ?? 0)
            .compareTo(b.snapshot.indexNumber ?? 0);
      });

    if (episodes.isEmpty) {
      return PageContent(
        fill: true,
        children: [Expanded(child: EmptyNotice(l.emptyDownloads))],
      );
    }

    final first = episodes.first;
    final posterRecord = episodes.firstWhere(
      (e) => e.posterFileName != null && e.posterFileName!.isNotEmpty,
      orElse: () => first,
    );
    final seriesName = first.snapshot.seriesName ?? first.snapshot.name;
    final totalBytes = episodes.fold(0, (s, e) => s + e.totalBytes);
    final posterPath = ref
        .watch(
          _recordPosterPathProvider((
            recordId: posterRecord.id,
            posterFileName: posterRecord.posterFileName,
          )),
        )
        .value;
    final progressEntries =
        ref
            .watch(
              localPlaybackProgressEntriesProvider((
                serverId: first.serverId,
                userId: first.userId,
              )),
            )
            .value ??
        const {};
    final next = resolveNextEpisode([
      for (final ep in episodes)
        ep.snapshot.toMediaItem(
          playbackPosition: switch (progressEntries[ep.itemId]?.positionTicks) {
            final ticks? when ticks > 0 => Duration(microseconds: ticks ~/ 10),
            _ => null,
          },
          played:
              progressEntries[ep.itemId]?.positionTicks == 0 &&
              progressEntries[ep.itemId]?.lastPlayedAt != null,
          lastPlayedAt: progressEntries[ep.itemId]?.lastPlayedAt,
        ),
    ]);
    final primaryEpisode = next?.episode ?? first.snapshot.toMediaItem();
    final primaryNumber = primaryEpisode.indexNumber;
    final primaryLabel = primaryNumber == null
        ? l.playPlayback
        : (next?.resume ?? false)
        ? l.resumeEpisodeNumber(primaryNumber)
        : l.playEpisodeNumber(primaryNumber);

    return PageContent(
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            OfflinePosterImage(
              filePath: posterPath,
              width: 84,
              height: 122,
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    seriesName,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.typography.display.sm.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '${l.downloadCachedCount(episodes.length)} · ${formatByteSize(totalBytes)}',
                    style: theme.typography.body.sm.copyWith(
                      color: colors.mutedForeground,
                    ),
                  ),
                  const SizedBox(height: 12),
                  FButton(
                    size: .sm,
                    prefix: const Icon(FLucideIcons.play),
                    onPress: () =>
                        context.push(playerLocation(primaryEpisode.id)),
                    child: Text(primaryLabel),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),
        for (final ep in episodes)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: _OfflineEpisodeRow(
              record: ep,
              hasPendingSync: syncState.pendingItemIds.contains(ep.itemId),
              onPlay: () => context.push(playerLocation(ep.itemId)),
              onDelete: () async {
                final epNum = ep.snapshot.indexNumber;
                final title = epNum != null
                    ? l.episodeTitle(epNum, ep.snapshot.name)
                    : ep.snapshot.name;
                final confirmed = await _confirmDeleteDownloads(
                  context,
                  body: l.downloadDeleteItemConfirmBody(
                    title,
                    formatByteSize(ep.totalBytes),
                  ),
                );
                if (!confirmed || !context.mounted) return;
                await ref
                    .read(downloadManagerProvider.notifier)
                    .deleteRecords([ep.id]);
              },
            ),
          ),
      ],
    );
  }
}

class _OfflineEpisodeRow extends ConsumerWidget {
  const _OfflineEpisodeRow({
    required this.record,
    required this.hasPendingSync,
    required this.onPlay,
    required this.onDelete,
  });

  final DownloadRecord record;
  final bool hasPendingSync;
  final VoidCallback onPlay;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final theme = context.theme;
    final colors = theme.colors;
    final localTicks = ref
        .watch(
          localPlaybackProgressTicksProvider((
            serverId: record.serverId,
            userId: record.userId,
            itemId: record.itemId,
          )),
        )
        .value;
    final runtimeTicks = record.snapshot.runtimeTicks ?? 0;
    final progress = localTicks != null && runtimeTicks > 0
        ? (localTicks / runtimeTicks).clamp(0.0, 1.0)
        : null;
    final epNum = record.snapshot.indexNumber;
    final title = epNum != null
        ? l.episodeTitle(epNum, record.snapshot.name)
        : record.snapshot.name;

    return GestureDetector(
      onTap: onPlay,
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: colors.card,
          borderRadius: theme.style.borderRadius.lg,
          border: Border.all(color: colors.border),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.typography.body.sm.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${downloadQualityLabel(context, record.quality)} · ${formatByteSize(record.totalBytes)}',
                    style: theme.typography.body.xs.copyWith(
                      color: colors.mutedForeground,
                    ),
                  ),
                  if (progress != null && progress > 0) ...[
                    const SizedBox(height: 6),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(2),
                      child: SizedBox(
                        height: 3,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            ColoredBox(color: colors.muted),
                            FractionallySizedBox(
                              alignment: Alignment.centerLeft,
                              widthFactor: progress,
                              child: ColoredBox(color: colors.primary),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (hasPendingSync) ...[
              Icon(
                FLucideIcons.cloudUpload,
                size: 15,
                color: colors.mutedForeground,
              ),
              const SizedBox(width: 6),
            ],
            FButton.icon(
              variant: .ghost,
              size: .sm,
              onPress: onPlay,
              child: const Icon(FLucideIcons.play),
            ),
            FButton.icon(
              variant: .ghost,
              size: .sm,
              semanticsLabel: l.delete,
              onPress: onDelete,
              child: Icon(FLucideIcons.trash2, color: colors.destructive),
            ),
          ],
        ),
      ),
    );
  }
}
