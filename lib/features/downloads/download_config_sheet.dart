import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';

import '../../core/settings/settings.dart';
import '../../data/media_server/media_models.dart';
import '../../data/media_server/server_profile.dart';
import '../../shared/app_toast.dart';
import '../../shared/localization.dart';
import '../../shared/responsive_button.dart';
import '../../shared/widgets.dart' show isMobileLayout;
import '../player/controls/player_quality.dart' show formatBitrate;
import 'download_manager.dart';
import 'download_models.dart';
import 'download_platform.dart';
import 'download_source_resolver.dart';

String downloadQualityLabel(BuildContext context, DownloadQuality quality) {
  final l = context.l10n;
  return switch (quality) {
    DownloadQuality.original => l.downloadQualityOriginal,
    DownloadQuality.p1080 => '1080p',
    DownloadQuality.p720 => '720p',
    DownloadQuality.p480 => '480p',
  };
}

/// Checks Wi-Fi-only policy on cellular networks and prompts once if needed.
/// Returns `null` if cancelled, `true` to allow cellular once, or `false` to
/// queue waiting for Wi-Fi.
Future<bool?> confirmCellularIfNeeded({
  required BuildContext context,
  required WidgetRef ref,
  required int estimatedBytes,
}) async {
  final settings = ref.read(settingsProvider);
  if (!settings.downloadWifiOnly) return true;
  final network =
      await ref.read(downloadPlatformBridgeProvider).currentNetworkType();
  if (network != DownloadNetworkType.cellular) return false;
  if (!context.mounted) return null;
  final l = context.l10n;
  return showFDialog<bool>(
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
              l.downloadUseCellularTitle,
              style: context.theme.typography.body.lg.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              l.downloadUseCellularBody(formatByteSize(estimatedBytes)),
              style: context.theme.typography.body.sm.copyWith(
                color: context.theme.colors.mutedForeground,
              ),
            ),
            const SizedBox(height: 20),
            FButton(
              onPress: () => Navigator.of(context).pop(false),
              child: Text(l.downloadWaitForWifi),
            ),
            const SizedBox(height: 8),
            FButton(
              variant: .outline,
              onPress: () => Navigator.of(context).pop(true),
              child: Text(l.downloadUseCellularOnce),
            ),
          ],
        ),
      ),
    ),
  );
}

/// One-tap silent enqueue using the user's default quality setting.
Future<void> quickEnqueueItem({
  required BuildContext context,
  required WidgetRef ref,
  required ServerProfile server,
  required String userId,
  required MediaItem item,
  String? seriesId,
  String? seasonId,
}) async {
  final settings = ref.read(settingsProvider);
  final defaultQuality = supportsTranscodeDownload(server)
      ? DownloadQuality.fromId(settings.downloadQuality)
      : DownloadQuality.original;
  final estBytes = defaultQuality.estimateBytes(
    runtime: item.runtime,
    type: item.type,
  );
  final allowCellular = await confirmCellularIfNeeded(
    context: context,
    ref: ref,
    estimatedBytes: estBytes,
  );
  if (allowCellular == null || !context.mounted) return;
  await ref.read(downloadManagerProvider.notifier).enqueueItem(
        serverId: server.id,
        userId: userId,
        item: item,
        quality: defaultQuality,
        allowCellularOnce: allowCellular,
        seriesId: seriesId ?? item.seriesId,
        seasonId: seasonId ?? item.seasonId,
      );
  if (context.mounted) {
    showAppToast(
      context,
      context.l10n.downloadQueuedToast(
        downloadQualityLabel(context, defaultQuality),
      ),
    );
  }
}

/// Opens a bottom sheet on mobile or a centered dialog on wider screens to
/// select episodes (if batch) and quality before enqueuing downloads.
Future<void> showDownloadConfigSheet({
  required BuildContext context,
  required ServerProfile server,
  required String userId,
  required String title,
  required List<MediaItem> items,
  String? seriesId,
  String? seasonId,
  Set<String>? initialSelectedIds,
}) {
  if (!isMobileLayout(context)) {
    final isBatch = items.length > 1;
    return showFDialog<void>(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      builder: (context, style, animation) => FDialog(
        constraints: BoxConstraints(
          maxWidth: isBatch ? 760 : 460,
          maxHeight: 620,
        ),
        animation: animation,
        builder: (context, style) => _DownloadConfigSheetContent(
          server: server,
          userId: userId,
          title: title,
          items: items,
          seriesId: seriesId,
          seasonId: seasonId,
          initialSelectedIds: initialSelectedIds,
          asDialog: true,
        ),
      ),
    );
  }
  return showFSheet<void>(
    context: context,
    side: FLayout.btt,
    useRootNavigator: true,
    mainAxisMaxRatio: 0.86,
    builder: (context) => _DownloadConfigSheetContent(
      server: server,
      userId: userId,
      title: title,
      items: items,
      seriesId: seriesId,
      seasonId: seasonId,
      initialSelectedIds: initialSelectedIds,
      asDialog: false,
    ),
  );
}

class _DownloadConfigSheetContent extends ConsumerStatefulWidget {
  const _DownloadConfigSheetContent({
    required this.server,
    required this.userId,
    required this.title,
    required this.items,
    required this.asDialog,
    this.seriesId,
    this.seasonId,
    this.initialSelectedIds,
  });

  final ServerProfile server;
  final String userId;
  final String title;
  final List<MediaItem> items;
  final bool asDialog;
  final String? seriesId;
  final String? seasonId;
  final Set<String>? initialSelectedIds;

  @override
  ConsumerState<_DownloadConfigSheetContent> createState() =>
      _DownloadConfigSheetContentState();
}

class _DownloadConfigSheetContentState
    extends ConsumerState<_DownloadConfigSheetContent> {
  late final Set<String> _selectedIds;
  late DownloadQuality _quality;
  bool _submitting = false;

  bool get _isBatch => widget.items.length > 1;
  bool get _supportsTranscode => supportsTranscodeDownload(widget.server);

  @override
  void initState() {
    super.initState();
    final settings = ref.read(settingsProvider);
    _quality = _supportsTranscode
        ? DownloadQuality.fromId(settings.downloadQuality)
        : DownloadQuality.original;
    final state = ref.read(downloadManagerProvider);
    if (widget.initialSelectedIds != null) {
      _selectedIds = Set<String>.of(widget.initialSelectedIds!);
    } else if (!_isBatch && widget.items.isNotEmpty) {
      _selectedIds = {widget.items.first.id};
    } else {
      // Pre-select unwatched, non-cached episodes for quick commuting setup.
      _selectedIds = {
        for (final item in widget.items)
          if (!item.played && !_isAlreadyCachedOrActive(state, item.id))
            item.id,
      };
    }
  }

  bool _isAlreadyCachedOrActive(DownloadManagerState state, String itemId) {
    final record = state.findByItemId(
      itemId,
      serverId: widget.server.id,
      userId: widget.userId,
    );
    return record != null && (record.isCompleted || record.status.isActive);
  }

  int _estimatedBytes() {
    var total = 0;
    for (final item in widget.items) {
      if (_selectedIds.contains(item.id)) {
        total += _quality.estimateBytes(runtime: item.runtime, type: item.type);
      }
    }
    return total;
  }

  Future<void> _startDownload() async {
    if (_submitting || _selectedIds.isEmpty) return;
    setState(() => _submitting = true);
    try {
      final selectedItems = [
        for (final item in widget.items)
          if (_selectedIds.contains(item.id)) item,
      ];
      final allowCellular = await confirmCellularIfNeeded(
        context: context,
        ref: ref,
        estimatedBytes: _estimatedBytes(),
      );
      if (allowCellular == null || !mounted) return;
      final added = await ref.read(downloadManagerProvider.notifier).enqueueBatch(
            serverId: widget.server.id,
            userId: widget.userId,
            items: selectedItems,
            quality: _quality,
            allowCellularOnce: allowCellular,
            seriesId: widget.seriesId,
            seasonId: widget.seasonId,
          );
      if (!mounted) return;
      Navigator.of(context).pop();
      if (added > 0) {
        showAppToast(
          context,
          context.l10n.downloadQueuedToast(
            downloadQualityLabel(context, _quality),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Widget _buildHeader(BuildContext context) {
    final l = context.l10n;
    final theme = context.theme;
    return Row(
      children: [
        Expanded(
          child: Text(
            _isBatch
                ? '${l.downloadEpisodesTitle} · ${widget.title}'
                : widget.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.typography.body.lg.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        FButton.icon(
          variant: .ghost,
          size: .sm,
          onPress: () => Navigator.of(context).pop(),
          child: const Icon(FLucideIcons.x),
        ),
      ],
    );
  }

  Widget _buildBatchActions(
    BuildContext context,
    DownloadManagerState dlState,
  ) {
    final l = context.l10n;
    return Wrap(
      spacing: 8,
      runSpacing: 6,
      children: [
        FButton(
          size: .sm,
          variant: .outline,
          mainAxisSize: MainAxisSize.min,
          onPress: () => setState(() {
            _selectedIds
              ..clear()
              ..addAll([
                for (final item in widget.items)
                  if (!item.played &&
                      !_isAlreadyCachedOrActive(dlState, item.id))
                    item.id,
              ]);
          }),
          child: Text(l.downloadSelectUnwatched),
        ),
        FButton(
          size: .sm,
          variant: .outline,
          mainAxisSize: MainAxisSize.min,
          onPress: () => setState(() {
            _selectedIds
              ..clear()
              ..addAll([
                for (final item in widget.items)
                  if (!_isAlreadyCachedOrActive(dlState, item.id)) item.id,
              ]);
          }),
          child: Text(l.downloadSelectAll),
        ),
        if (_selectedIds.isNotEmpty)
          FButton(
            size: .sm,
            variant: .ghost,
            mainAxisSize: MainAxisSize.min,
            onPress: () => setState(_selectedIds.clear),
            child: Text(l.downloadClearSelection),
          ),
      ],
    );
  }

  Widget _buildEpisodeGrid(
    BuildContext context,
    DownloadManagerState dlState, {
    required double maxCrossAxisExtent,
  }) {
    final theme = context.theme;
    final colors = theme.colors;
    return GridView.builder(
      shrinkWrap: true,
      itemCount: widget.items.length,
      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: maxCrossAxisExtent,
        mainAxisExtent: 48,
        mainAxisSpacing: 8,
        crossAxisSpacing: 8,
      ),
      itemBuilder: (context, index) {
        final item = widget.items[index];
        final record = dlState.findByItemId(
          item.id,
          serverId: widget.server.id,
          userId: widget.userId,
        );
        final cached = record?.isCompleted ?? false;
        final active = record?.status.isActive ?? false;
        final disabled = cached || active;
        final selected = _selectedIds.contains(item.id);
        final number = item.indexNumber ?? (index + 1);
        return MouseRegion(
          cursor: disabled
              ? SystemMouseCursors.basic
              : SystemMouseCursors.click,
          child: GestureDetector(
            onTap: disabled
                ? null
                : () => setState(() {
                    if (selected) {
                      _selectedIds.remove(item.id);
                    } else {
                      _selectedIds.add(item.id);
                    }
                  }),
            child: Container(
              decoration: BoxDecoration(
                color: disabled
                    ? colors.muted
                    : selected
                        ? colors.primary.withValues(alpha: 0.16)
                        : colors.card,
                borderRadius: theme.style.borderRadius.md,
                border: Border.all(
                  color: selected ? colors.primary : colors.border,
                  width: selected ? 1.5 : 1,
                ),
              ),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        number.toString().padLeft(2, '0'),
                        style: theme.typography.body.sm.copyWith(
                          fontWeight: FontWeight.w600,
                          color: disabled
                              ? colors.mutedForeground
                              : selected
                                  ? colors.primary
                                  : colors.foreground,
                        ),
                      ),
                      if (cached)
                        Icon(
                          FLucideIcons.check,
                          size: 12,
                          color: colors.primary,
                        )
                      else if (active)
                        Icon(
                          FLucideIcons.arrowDown,
                          size: 12,
                          color: colors.primary,
                        ),
                    ],
                  ),
                  if (item.played && !disabled)
                    Positioned(
                      top: 4,
                      right: 4,
                      child: Container(
                        width: 5,
                        height: 5,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: colors.mutedForeground,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildQualitySection(
    BuildContext context,
    List<DownloadQuality> qualities,
  ) {
    final l = context.l10n;
    final theme = context.theme;
    final colors = theme.colors;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l.downloadQualityLabel,
          style: theme.typography.body.sm.copyWith(
            fontWeight: FontWeight.w600,
            color: colors.mutedForeground,
          ),
        ),
        const SizedBox(height: 8),
        for (final quality in qualities)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                onTap: () => setState(() => _quality = quality),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: _quality == quality
                        ? colors.primary.withValues(alpha: 0.1)
                        : colors.card,
                    borderRadius: theme.style.borderRadius.md,
                    border: Border.all(
                      color: _quality == quality
                          ? colors.primary
                          : colors.border,
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        _quality == quality
                            ? FLucideIcons.circleCheck
                            : FLucideIcons.circle,
                        size: 18,
                        color: _quality == quality
                            ? colors.primary
                            : colors.mutedForeground,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              downloadQualityLabel(context, quality),
                              style: theme.typography.body.sm.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              quality == DownloadQuality.original
                                  ? l.downloadQualityOriginalDesc
                                  : l.downloadQualityTranscodeDesc(
                                      formatBitrate(quality.bitrate!),
                                    ),
                              style: theme.typography.body.xs.copyWith(
                                color: colors.mutedForeground,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        if (!_supportsTranscode)
          Padding(
            padding: const EdgeInsets.only(top: 2, bottom: 4),
            child: Text(
              l.downloadServerOriginalOnly,
              style: theme.typography.body.xs.copyWith(
                color: colors.mutedForeground,
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildSummaryText(
    BuildContext context, {
    required bool insufficient,
    required int estBytes,
    required int? availableBytes,
    required bool stackAvailable,
  }) {
    final l = context.l10n;
    final theme = context.theme;
    final colors = theme.colors;
    final summary = Text(
      insufficient
          ? l.downloadStorageInsufficient
          : l.downloadEstimatedSummary(
              _selectedIds.length,
              formatByteSize(estBytes),
            ),
      style: theme.typography.body.xs.copyWith(
        color: insufficient ? colors.destructive : colors.mutedForeground,
        fontWeight: insufficient ? FontWeight.w600 : FontWeight.w400,
      ),
    );
    if (availableBytes == null) return summary;
    final available = Text(
      l.downloadStorageAvailable(formatByteSize(availableBytes)),
      style: theme.typography.body.xs.copyWith(
        color: colors.mutedForeground,
      ),
    );
    if (stackAvailable) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          summary,
          const SizedBox(height: 2),
          available,
        ],
      );
    }
    return Row(
      children: [
        Expanded(child: summary),
        available,
      ],
    );
  }

  Widget _buildStartButton(
    BuildContext context, {
    required bool insufficient,
    required bool compact,
  }) {
    final l = context.l10n;
    return LoadingButton(
      key: const ValueKey('download-sheet-start'),
      size: compact ? .md : .lg,
      mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
      loading: _submitting,
      onPress: _selectedIds.isEmpty || insufficient ? null : _startDownload,
      child: Text(l.downloadStartCount(_selectedIds.length)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final colors = theme.colors;
    final dlState = ref.watch(downloadManagerProvider);
    final availableBytes = ref.watch(availableStorageBytesProvider).value;
    final estBytes = _estimatedBytes();
    final insufficient = availableBytes != null && estBytes > availableBytes;

    final qualities = _supportsTranscode
        ? DownloadQuality.values
        : const [DownloadQuality.original];

    final content = LayoutBuilder(
      builder: (context, constraints) {
        final useTwoColumn =
            widget.asDialog && _isBatch && constraints.maxWidth >= 560;

        if (useTwoColumn) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildHeader(context),
              const SizedBox(height: 16),
              Flexible(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _buildBatchActions(context, dlState),
                          const SizedBox(height: 12),
                          Flexible(
                            child: _buildEpisodeGrid(
                              context,
                              dlState,
                              maxCrossAxisExtent: 66,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 24),
                    SizedBox(
                      width: 296,
                      child: SingleChildScrollView(
                        child: _buildQualitySection(context, qualities),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Container(height: 1, color: colors.border),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: _buildSummaryText(
                      context,
                      insufficient: insufficient,
                      estBytes: estBytes,
                      availableBytes: availableBytes,
                      stackAvailable: true,
                    ),
                  ),
                  const SizedBox(width: 16),
                  _buildStartButton(
                    context,
                    insufficient: insufficient,
                    compact: true,
                  ),
                ],
              ),
            ],
          );
        }

        if (widget.asDialog) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildHeader(context),
              const SizedBox(height: 14),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_isBatch) ...[
                        _buildBatchActions(context, dlState),
                        const SizedBox(height: 12),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxHeight: 220),
                          child: _buildEpisodeGrid(
                            context,
                            dlState,
                            maxCrossAxisExtent: 68,
                          ),
                        ),
                        const SizedBox(height: 16),
                      ],
                      _buildQualitySection(context, qualities),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Container(height: 1, color: colors.border),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: _buildSummaryText(
                      context,
                      insufficient: insufficient,
                      estBytes: estBytes,
                      availableBytes: availableBytes,
                      stackAvailable: true,
                    ),
                  ),
                  const SizedBox(width: 16),
                  _buildStartButton(
                    context,
                    insufficient: insufficient,
                    compact: true,
                  ),
                ],
              ),
            ],
          );
        }

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: colors.border,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 12),
            _buildHeader(context),
            const SizedBox(height: 12),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_isBatch) ...[
                      _buildBatchActions(context, dlState),
                      const SizedBox(height: 12),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 210),
                        child: _buildEpisodeGrid(
                          context,
                          dlState,
                          maxCrossAxisExtent: 72,
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],
                    _buildQualitySection(context, qualities),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            _buildSummaryText(
              context,
              insufficient: insufficient,
              estBytes: estBytes,
              availableBytes: availableBytes,
              stackAvailable: false,
            ),
            const SizedBox(height: 10),
            _buildStartButton(
              context,
              insufficient: insufficient,
              compact: false,
            ),
          ],
        );
      },
    );

    if (widget.asDialog) {
      return Padding(
        padding: const EdgeInsets.all(20),
        child: content,
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: colors.background,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        border: Border(top: BorderSide(color: colors.border)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
          child: content,
        ),
      ),
    );
  }
}

/// Compact overlay icon placed on episode cards (`MediaPreviewCard.posterAction`).
/// Tapping enqueues silently with default quality; long-pressing opens the
/// quality configuration sheet.
class EpisodeDownloadBadge extends ConsumerWidget {
  const EpisodeDownloadBadge({
    required this.server,
    required this.userId,
    required this.item,
    this.seriesId,
    this.seasonId,
    super.key,
  });

  final ServerProfile server;
  final String userId;
  final MediaItem item;
  final String? seriesId;
  final String? seasonId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final record = ref.watch(
      downloadManagerProvider.select(
        (s) => s.findByItemId(
          item.id,
          serverId: server.id,
          userId: userId,
        ),
      ),
    );
    final status = record?.status;
    final colors = context.theme.colors;

    Widget icon;
    if (status == DownloadStatus.completed) {
      icon = Icon(
        FLucideIcons.check,
        size: 16,
        color: colors.primary,
      );
    } else if (status == DownloadStatus.downloading ||
        status == DownloadStatus.preparing ||
        status == DownloadStatus.queued) {
      final pct = record?.progress;
      icon = SizedBox(
        width: 18,
        height: 18,
        child: pct != null
            ? Center(
                child: Text(
                  '${(pct * 100).round()}%',
                  style: const TextStyle(
                    color: Color(0xFFFFFFFF),
                    fontSize: 9,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              )
            : const FCircularProgress(),
      );
    } else if (status == DownloadStatus.failed) {
      icon = Icon(
        FLucideIcons.circleAlert,
        size: 18,
        color: colors.destructive,
      );
    } else {
      icon = const Icon(
        FLucideIcons.download,
        size: 16,
        color: Color(0xFFFFFFFF),
      );
    }

    return GestureDetector(
      key: ValueKey('episode-download-${item.id}'),
      behavior: HitTestBehavior.opaque,
      onTap: () {
        if (record == null) {
          unawaited(
            quickEnqueueItem(
              context: context,
              ref: ref,
              server: server,
              userId: userId,
              item: item,
              seriesId: seriesId,
              seasonId: seasonId,
            ),
          );
        } else if (status == DownloadStatus.downloading ||
            status == DownloadStatus.preparing ||
            status == DownloadStatus.queued) {
          unawaited(
            ref.read(downloadManagerProvider.notifier).pauseTask(record.id),
          );
        } else if (status == DownloadStatus.paused ||
            status == DownloadStatus.pausedWaitingWifi ||
            status == DownloadStatus.failed) {
          unawaited(
            ref.read(downloadManagerProvider.notifier).resumeTask(record.id),
          );
        }
      },
      onLongPress: () => showDownloadConfigSheet(
        context: context,
        server: server,
        userId: userId,
        title: item.name,
        items: [item],
        seriesId: seriesId ?? item.seriesId,
        seasonId: seasonId ?? item.seasonId,
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: const Color(0x99000000),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Padding(
          padding: const EdgeInsets.all(5),
          child: icon,
        ),
      ),
    );
  }
}
