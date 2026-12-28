part of 'downloads_page.dart';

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
    final posterRecord = group.posterRecord;
    final posterPath = ref
        .watch(
          _recordPosterPathProvider((
            recordId: posterRecord.id,
            posterFileName: posterRecord.posterFileName,
          )),
        )
        .value;

    return _OfflinePosterCard(
      key: ValueKey('offline-series-${group.seriesId}'),
      posterPath: posterPath,
      title: group.seriesName,
      subtitle:
          '${l.downloadCachedCount(group.episodes.length)} · ${formatByteSize(group.totalBytes)}',
      heroTag: _offlineSeriesHeroTag(group.seriesId),
      badgeText: l.downloadCachedCount(group.episodes.length),
      hasPendingSync: hasPendingSync,
      managing: managing,
      selected: selected,
      onTap: managing ? onToggleSelect : onOpen,
      onLongPress: managing ? null : onToggleSelect,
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

    return _OfflinePosterCard(
      key: ValueKey('offline-movie-${record.itemId}'),
      posterPath: posterPath,
      title: record.snapshot.name,
      subtitle:
          '${downloadQualityLabel(context, record.quality)} · ${formatByteSize(record.totalBytes)}',
      heroTag: _offlineItemHeroTag(record.itemId),
      hasPendingSync: hasPendingSync,
      managing: managing,
      selected: selected,
      progress: progress,
      onTap: managing ? onToggleSelect : onPlay,
      onLongPress: managing ? null : onToggleSelect,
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
