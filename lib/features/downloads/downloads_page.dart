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

class _DownloadsTabSwitcher extends StatelessWidget {
  const _DownloadsTabSwitcher({
    required this.selectedIndex,
    required this.completedLabel,
    required this.queueLabel,
    required this.onSelect,
  });

  final int selectedIndex;
  final String completedLabel;
  final String queueLabel;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    const radius = BorderRadius.all(Radius.circular(999));
    const shape = StadiumBorder();
    const inset = 4.0;
    final colors = context.theme.colors;
    final selectedColor = colors.brightness == Brightness.dark
        ? colors.hover(colors.secondary)
        : colors.background;
    final buttonStyle = FButtonStyleDelta.delta(
      contentStyle: const .delta(
        padding: .add(EdgeInsets.symmetric(horizontal: 8)),
      ),
      decoration: FVariants.from(
        const ShapeDecoration(shape: shape),
        variants: {
          [.hovered, .pressed]: .shapeDelta(color: colors.hover(colors.muted)),
          [.selected]: .shapeDelta(
            color: selectedColor,
            shape: StadiumBorder(side: BorderSide(color: colors.border)),
          ),
        },
      ),
      focusedOutlineStyle: const .delta(borderRadius: radius),
    );
    final scrollBehavior = ScrollConfiguration.of(context);
    final tabs = [
      (
        key: const ValueKey('downloads-tab-completed'),
        index: 0,
        label: completedLabel,
      ),
      (
        key: const ValueKey('downloads-tab-queue'),
        index: 1,
        label: queueLabel,
      ),
    ];
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: LayoutBuilder(
        builder: (context, constraints) => Container(
          key: const ValueKey('downloads-tab-switcher'),
          decoration: ShapeDecoration(
            shape: StadiumBorder(side: BorderSide(color: colors.border)),
          ),
          clipBehavior: Clip.antiAlias,
          child: ScrollConfiguration(
            behavior: scrollBehavior.copyWith(
              scrollbars: false,
              dragDevices: {
                ...scrollBehavior.dragDevices,
                PointerDeviceKind.mouse,
              },
            ),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.all(inset),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 2,
                children: [
                  for (final tab in tabs)
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: math.max(0, constraints.maxWidth - 2 * inset),
                      ),
                      child: FButton(
                        key: tab.key,
                        builder: responsiveButtonContent,
                        mainAxisSize: MainAxisSize.min,
                        size: .sm,
                        variant: .ghost,
                        style: buttonStyle,
                        selected: tab.index == selectedIndex,
                        semanticsLabel: tab.label,
                        onPress: () => onSelect(tab.index),
                        child: Text(
                          tab.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: tab.index == selectedIndex
                              ? const TextStyle(fontWeight: FontWeight.w600)
                              : null,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _OfflineMediaGrid extends StatelessWidget {
  const _OfflineMediaGrid({required this.cards});

  final List<Widget> cards;

  @override
  Widget build(BuildContext context) {
    final mobile = isMobileLayout(context);
    final spacing = mobile ? 12.0 : 20.0;
    return SliverLayoutBuilder(
      builder: (context, constraints) {
        final columns = mobile
            ? 2
            : ((constraints.crossAxisExtent + spacing) / 240).floor().clamp(
                2,
                6,
              );
        final rows = (cards.length / columns).ceil();
        return SliverList(
          delegate: SliverChildBuilderDelegate((context, row) {
            final start = row * columns;
            final end = math.min(start + columns, cards.length);
            return Padding(
              padding: EdgeInsets.only(bottom: mobile ? 12 : 24),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var column = 0; column < columns; column++) ...[
                    if (column > 0) SizedBox(width: spacing),
                    Expanded(
                      child: start + column < end
                          ? cards[start + column]
                          : const SizedBox.shrink(),
                    ),
                  ],
                ],
              ),
            );
          }, childCount: rows),
        );
      },
    );
  }
}

class _OfflinePosterCard extends StatelessWidget {
  const _OfflinePosterCard({
    required this.posterPath,
    required this.title,
    required this.subtitle,
    required this.hasPendingSync,
    required this.managing,
    required this.selected,
    required this.onTap,
    this.onLongPress,
    this.heroTag,
    this.badgeText,
    this.progress,
    super.key,
  });

  final String? posterPath;
  final String title;
  final String subtitle;
  final bool hasPendingSync;
  final bool managing;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final Object? heroTag;
  final String? badgeText;
  final double? progress;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final colors = theme.colors;
    final radius = theme.style.borderRadius.md;

    Widget posterFace(BuildContext context, Widget poster) => Stack(
      fit: StackFit.expand,
      children: [
        poster,
        AnimatedOpacity(
          duration: _kManageTransitionDuration,
          curve: _kManageTransitionCurve,
          opacity: managing && selected ? 1 : 0,
          child: const IgnorePointer(
            child: ColoredBox(color: Color(0x33000000)),
          ),
        ),
        if (badgeText != null && badgeText!.isNotEmpty)
          Positioned(
            top: 8,
            right: 8,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: const Color(0x99000000),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                child: Text(
                  badgeText!,
                  style: theme.typography.body.xs.copyWith(
                    color: const Color(0xFFFFFFFF),
                  ),
                ),
              ),
            ),
          ),
        if (hasPendingSync)
          Positioned(
            top: 8,
            left: 8,
            child: AnimatedOpacity(
              duration: _kManageTransitionDuration,
              curve: _kManageTransitionCurve,
              opacity: managing ? 0 : 1,
              child: Container(
                padding: const EdgeInsets.all(4),
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: Color(0x99000000),
                ),
                child: const Icon(
                  FLucideIcons.cloudUpload,
                  size: 13,
                  color: Color(0xFFFFFFFF),
                ),
              ),
            ),
          ),
        Positioned(
          top: 8,
          left: 8,
          child: IgnorePointer(
            ignoring: !managing,
            child: AnimatedOpacity(
              duration: _kManageTransitionDuration,
              curve: _kManageTransitionCurve,
              opacity: managing ? 1 : 0,
              child: AnimatedScale(
                duration: _kManageTransitionDuration,
                curve: _kManageTransitionCurve,
                scale: managing ? 1 : 0.7,
                child: Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: selected ? colors.primary : const Color(0x99000000),
                    border: Border.all(
                      color: selected
                          ? colors.primary
                          : const Color(0xCCFFFFFF),
                      width: 1.5,
                    ),
                  ),
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 150),
                    child: selected
                        ? Icon(
                            FLucideIcons.check,
                            key: const ValueKey(true),
                            size: 14,
                            color: colors.primaryForeground,
                          )
                        : const SizedBox.shrink(key: ValueKey(false)),
                  ),
                ),
              ),
            ),
          ),
        ),
        if (progress != null && progress! > 0)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: MediaProgressBar(value: progress!),
          ),
        IgnorePointer(
          child: AnimatedContainer(
            duration: _kManageTransitionDuration,
            curve: _kManageTransitionCurve,
            decoration: BoxDecoration(
              borderRadius: radius,
              border: Border.all(
                color: managing && selected
                    ? colors.primary
                    : const Color(0x00000000),
                width: 2,
              ),
            ),
          ),
        ),
      ],
    );

    final thumbnail = AspectRatio(
      aspectRatio: 2 / 3,
      child: PosterHoverFrame(
        effect: managing
            ? PosterHoverEffect.none
            : PosterHoverEffectScope.of(context),
        borderRadius: radius,
        heroTag: heroTag,
        faceBuilder: posterFace,
        child: OfflinePosterImage(
          filePath: posterPath,
          borderRadius: BorderRadius.zero,
        ),
      ),
    );

    return Semantics(
      button: true,
      label: title,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          onLongPress: onLongPress,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              thumbnail,
              const SizedBox(height: 10),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.typography.body.md.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.typography.body.sm.copyWith(
                  color: colors.mutedForeground,
                ),
              ),
            ],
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

/// Completely offline-capable detail page for a downloaded movie or standalone
/// video item.
class OfflineMovieDetailPage extends ConsumerWidget {
  const OfflineMovieDetailPage({required this.itemId, super.key});

  final String itemId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (itemId.isNotEmpty) {
      ref.listen(
        immersiveScrolledProvider('/downloads/item/$itemId'),
        (_, _) {},
      );
    }
    final l = context.l10n;
    final colors = context.theme.colors;
    final dlState = ref.watch(downloadManagerProvider);
    final record = dlState.completedRecords
        .where((r) => r.itemId == itemId)
        .firstOrNull;

    if (record == null) {
      return PageContent(
        fill: true,
        children: [Expanded(child: EmptyNotice(l.emptyDownloads))],
      );
    }

    final posterPath = ref
        .watch(
          _recordPosterPathProvider((
            recordId: record.id,
            posterFileName: record.posterFileName,
          )),
        )
        .value;
    final backdropPath = ref
        .watch(
          _recordBackdropPathProvider((
            recordId: record.id,
            backdropFileName: record.backdropFileName,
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
    final hasResume = localTicks != null && localTicks > 0;
    final movieItem = record.snapshot.toMediaItem(
      playbackPosition: hasResume
          ? Duration(microseconds: localTicks ~/ 10)
          : null,
    );
    final metaText =
        '${downloadQualityLabel(context, record.quality)} · ${formatByteSize(record.totalBytes)}';

    final actionRow = Row(
      children: [
        Expanded(
          child: FButton(
            builder: responsiveButtonContent,
            prefix: const Icon(FLucideIcons.play),
            onPress: () => context.push(playerLocation(record.itemId)),
            child: Text(
              hasResume ? l.continueWatching : l.playPlayback,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
        const SizedBox(width: 8),
        FButton.icon(
          variant: .outline,
          semanticsLabel: l.delete,
          onPress: () async {
            final confirmed = await _confirmDeleteDownloads(
              context,
              body: l.downloadDeleteItemConfirmBody(
                record.snapshot.name,
                formatByteSize(record.totalBytes),
              ),
            );
            if (!confirmed || !context.mounted) return;
            await ref
                .read(downloadManagerProvider.notifier)
                .deleteRecords([record.id]);
            if (context.mounted && context.canPop()) {
              context.pop();
            }
          },
          child: Icon(FLucideIcons.trash2, color: colors.destructive),
        ),
      ],
    );

    final inset = ImmersiveScope.insetOf(context);
    return PageScrollView(
      scrollbars: false,
      flushTop: inset != null,
      maxWidth: inset == null ? 1440 : double.infinity,
      animate: false,
      slivers: [
        SliverToBoxAdapter(
          child: _OfflineSeriesHero(
            seriesItem: movieItem,
            posterPath: posterPath,
            backdropPath: backdropPath,
            heroTag: _offlineItemHeroTag(record.itemId),
            metaText: metaText,
            playButton: actionRow,
          ),
        ),
      ],
    );
  }
}

/// Completely offline-capable detail page for a downloaded series.
class OfflineSeriesDetailPage extends ConsumerWidget {
  const OfflineSeriesDetailPage({required this.seriesId, super.key});

  final String seriesId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (seriesId.isNotEmpty) {
      ref.listen(
        immersiveScrolledProvider('/downloads/series/$seriesId'),
        (_, _) {},
      );
    }
    final l = context.l10n;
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
    final backdropRecord = episodes.firstWhere(
      (e) => e.backdropFileName != null && e.backdropFileName!.isNotEmpty,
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
    final backdropPath = ref
        .watch(
          _recordBackdropPathProvider((
            recordId: backdropRecord.id,
            backdropFileName: backdropRecord.backdropFileName,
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
          played: progressEntries[ep.itemId]?.played ?? false,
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

    final metaText =
        '${l.downloadCachedCount(episodes.length)} · ${formatByteSize(totalBytes)}';
    final seriesItem = MediaItem(
      id: seriesId,
      name: seriesName,
      type: MediaType.series,
      productionYear: first.snapshot.productionYear,
      communityRating: first.snapshot.communityRating,
      officialRating: first.snapshot.officialRating,
      genres: first.snapshot.genres,
      overview: first.snapshot.overview,
    );
    final playButton = FButton(
      builder: responsiveButtonContent,
      prefix: const Icon(FLucideIcons.play),
      onPress: () => context.push(playerLocation(primaryEpisode.id)),
      child: Text(
        primaryLabel,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );

    final inset = ImmersiveScope.insetOf(context);
    return PageScrollView(
      scrollbars: false,
      flushTop: inset != null,
      maxWidth: inset == null ? 1440 : double.infinity,
      animate: false,
      slivers: [
        SliverToBoxAdapter(
          child: _OfflineSeriesHero(
            seriesItem: seriesItem,
            posterPath: posterPath,
            backdropPath: backdropPath,
            heroTag: _offlineSeriesHeroTag(seriesId),
            metaText: metaText,
            playButton: playButton,
          ),
        ),
        SliverToBoxAdapter(
          child: _OfflineEpisodesSection(
            episodes: episodes,
            nextItemId: primaryEpisode.id,
            progressEntries: progressEntries,
            pendingItemIds: syncState.pendingItemIds,
            onPlay: (ep) => context.push(playerLocation(ep.itemId)),
            onDelete: (ep) async {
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

class _OfflineSeriesHero extends StatelessWidget {
  const _OfflineSeriesHero({
    required this.seriesItem,
    required this.posterPath,
    required this.backdropPath,
    required this.metaText,
    required this.playButton,
    this.heroTag,
  });

  final MediaItem seriesItem;
  final String? posterPath;
  final String? backdropPath;
  final String metaText;
  final Widget playButton;
  final Object? heroTag;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final colors = theme.colors;
    final mobile = isMobileLayout(context);
    final inset = ImmersiveScope.insetOf(context);
    final pageInset = pagePadding(context);
    final artHeight = headerArtworkHeight(context);
    final radius = theme.style.borderRadius.md;
    final overview = seriesItem.overview?.trim() ?? '';

    Widget heroBackdrop() {
      if (backdropPath != null && backdropPath!.isNotEmpty) {
        return OfflinePosterImage(
          filePath: backdropPath,
          borderRadius: BorderRadius.zero,
        );
      }
      if (posterPath == null) return const SizedBox.shrink();
      return ClipRect(
        child: ImageFiltered(
          imageFilter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
          child: Opacity(
            opacity: colors.brightness == Brightness.dark ? 0.55 : 0.32,
            child: OfflinePosterImage(
              filePath: posterPath,
              borderRadius: BorderRadius.zero,
            ),
          ),
        ),
      );
    }

    final posterImage = OfflinePosterImage(
      filePath: posterPath,
      borderRadius: heroTag == null ? radius : BorderRadius.zero,
    );
    final poster = AspectRatio(
      aspectRatio: 2 / 3,
      child: heroTag == null
          ? posterImage
          : PosterHero(
              tag: heroTag!,
              borderRadius: radius,
              child: posterImage,
            ),
    );

    if (mobile) {
      const posterBottom = 88.0;
      final posterWidth = ((artHeight - posterBottom - 96) * 2 / 3).clamp(
        36.0,
        80.0,
      );
      final topBleed = inset == null ? pageInset : 0.0;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: artHeight - topBleed,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned(
                  top: -topBleed,
                  left: -pageInset,
                  right: -pageInset,
                  bottom: 0,
                  child: BannerBottomFade(child: heroBackdrop()),
                ),
                if (inset != null)
                  BannerChromeScrim(inset: inset, horizontalBleed: pageInset),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: posterBottom,
                  child: Center(
                    child: SizedBox(width: posterWidth, child: poster),
                  ),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: MediaTitleArt(
                    item: seriesItem,
                    onDark: false,
                    center: true,
                    keyPrefix: 'offline-detail',
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          MediaMetaRow(item: seriesItem, center: true),
          const SizedBox(height: 4),
          Text(
            metaText,
            textAlign: TextAlign.center,
            style: theme.typography.body.sm.copyWith(
              color: colors.mutedForeground,
            ),
          ),
          const SizedBox(height: 18),
          playButton,
          if (overview.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text(
              overview,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.typography.body.sm.copyWith(
                color: colors.foreground,
                height: 1.6,
              ),
            ),
          ],
        ],
      );
    }

    final bleed = inset == null ? 0.0 : pageInset;
    final background = Stack(
      fit: StackFit.expand,
      children: [
        heroBackdrop(),
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
              colors: [Color(0x99000000), Color(0x00000000)],
              stops: [0, 0.6],
            ),
          ),
        ),
        if (inset != null) BannerChromeScrim(inset: inset),
      ],
    );

    return ClipRRect(
      borderRadius: theme.style.borderRadius.lg,
      clipBehavior: inset == null ? Clip.antiAlias : Clip.none,
      child: SizedBox(
        height: artHeight,
        child: Stack(
          clipBehavior: Clip.none,
          fit: StackFit.expand,
          children: [
            Positioned.fill(
              left: -bleed,
              right: -bleed,
              child: BannerBottomFade(child: background),
            ),
            Positioned(
              left: 32,
              right: 32,
              bottom: 28,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  SizedBox(width: 150, child: poster),
                  const SizedBox(width: 28),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final title = MediaTitleArt(
                          item: seriesItem,
                          onDark: true,
                          keyPrefix: 'offline-detail',
                        );
                        final details = [
                          MediaMetaRow(item: seriesItem, wideBanner: true),
                          const SizedBox(height: 6),
                          Text(
                            metaText,
                            style: theme.typography.body.sm.copyWith(
                              color: colors.brightness == Brightness.dark
                                  ? const Color(0xCCFFFFFF)
                                  : colors.mutedForeground,
                            ),
                          ),
                          if (overview.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            Text(
                              overview,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: theme.typography.body.sm.copyWith(
                                color: colors.brightness == Brightness.dark
                                    ? const Color(0xE6FFFFFF)
                                    : colors.foreground,
                                height: 1.6,
                              ),
                            ),
                          ],
                        ];
                        if (constraints.maxWidth < 720) {
                          return Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              title,
                              const SizedBox(height: 12),
                              ...details,
                              const SizedBox(height: 20),
                              ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: 360,
                                ),
                                child: playButton,
                              ),
                            ],
                          );
                        }
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            SizedBox(
                              width: 320,
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Align(
                                    alignment: Alignment.bottomLeft,
                                    child: title,
                                  ),
                                  const SizedBox(height: 20),
                                  playButton,
                                ],
                              ),
                            ),
                            const SizedBox(width: 40),
                            Expanded(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: details,
                              ),
                            ),
                          ],
                        );
                      },
                    ),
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

class _OfflineEpisodesSection extends StatefulWidget {
  const _OfflineEpisodesSection({
    required this.episodes,
    required this.nextItemId,
    required this.progressEntries,
    required this.pendingItemIds,
    required this.onPlay,
    required this.onDelete,
  });

  final List<DownloadRecord> episodes;
  final String nextItemId;
  final Map<String, SavedPlaybackProgress> progressEntries;
  final Set<String> pendingItemIds;
  final ValueChanged<DownloadRecord> onPlay;
  final ValueChanged<DownloadRecord> onDelete;

  @override
  State<_OfflineEpisodesSection> createState() =>
      _OfflineEpisodesSectionState();
}

class _OfflineEpisodesSectionState extends State<_OfflineEpisodesSection> {
  final _scroll = ScrollController();
  String? _revealed;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  double _itemWidth(BuildContext context) =>
      isMobileLayout(context) ? 200 : 300;

  double _itemGap(BuildContext context) => isMobileLayout(context) ? 10 : 16;

  void _revealNext() {
    final key = '${widget.episodes.length}:${widget.nextItemId}';
    if (_revealed == key) return;
    _revealed = key;
    final index = widget.episodes.indexWhere(
      (e) => e.itemId == widget.nextItemId,
    );
    if (index <= 0) return;
    final width = _itemWidth(context);
    final gap = _itemGap(context);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final position = _scroll.position;
      final target = (index * (width + gap) - gap * 2).clamp(
        0.0,
        position.maxScrollExtent,
      );
      _scroll.jumpTo(target);
    });
  }

  void _page(int direction) {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    final target =
        (position.pixels + direction * position.viewportDimension * 0.9).clamp(
          0.0,
          position.maxScrollExtent,
        );
    _scroll.animateTo(
      target,
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = context.theme;
    final mobile = isMobileLayout(context);
    final width = _itemWidth(context);
    final gap = _itemGap(context);
    _revealNext();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.only(top: mobile ? 28 : 24, bottom: 12),
          child: Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 12,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      l.episodes,
                      style: theme.typography.body.lg.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      l.libraryEpisodeCount(widget.episodes.length),
                      style: theme.typography.body.sm.copyWith(
                        color: theme.colors.mutedForeground,
                      ),
                    ),
                  ],
                ),
              ),
              if (!mobile && widget.episodes.isNotEmpty) ...[
                FButton.icon(
                  variant: .ghost,
                  size: .sm,
                  semanticsLabel: l.back,
                  onPress: () => _page(-1),
                  child: const Icon(FLucideIcons.chevronLeft),
                ),
                const SizedBox(width: 2),
                FButton.icon(
                  variant: .ghost,
                  size: .sm,
                  semanticsLabel: l.nextEpisode,
                  onPress: () => _page(1),
                  child: const Icon(FLucideIcons.chevronRight),
                ),
              ],
            ],
          ),
        ),
        ScrollConfiguration(
          behavior: ScrollConfiguration.of(
            context,
          ).copyWith(dragDevices: PointerDeviceKind.values.toSet()),
          child: SingleChildScrollView(
            controller: _scroll,
            scrollDirection: Axis.horizontal,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (index, ep) in widget.episodes.indexed) ...[
                  if (index > 0) SizedBox(width: gap),
                  SizedBox(
                    width: width,
                    child: _OfflineEpisodeCard(
                      record: ep,
                      isNext: ep.itemId == widget.nextItemId,
                      savedProgress: widget.progressEntries[ep.itemId],
                      hasPendingSync: widget.pendingItemIds.contains(ep.itemId),
                      onPlay: () => widget.onPlay(ep),
                      onDelete: () => widget.onDelete(ep),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _OfflineEpisodeCard extends ConsumerStatefulWidget {
  const _OfflineEpisodeCard({
    required this.record,
    required this.isNext,
    required this.savedProgress,
    required this.hasPendingSync,
    required this.onPlay,
    required this.onDelete,
  });

  final DownloadRecord record;
  final bool isNext;
  final SavedPlaybackProgress? savedProgress;
  final bool hasPendingSync;
  final VoidCallback onPlay;
  final VoidCallback onDelete;

  @override
  ConsumerState<_OfflineEpisodeCard> createState() =>
      _OfflineEpisodeCardState();
}

class _OfflineEpisodeCardState extends ConsumerState<_OfflineEpisodeCard> {
  bool _hovered = false;

  static String _clock(Duration duration) {
    String two(int value) => value.toString().padLeft(2, '0');
    return '${two(duration.inHours)}:${two(duration.inMinutes % 60)}:'
        '${two(duration.inSeconds % 60)}';
  }

  @override
  Widget build(BuildContext context) {
    final record = widget.record;
    final l = context.l10n;
    final theme = context.theme;
    final colors = theme.colors;
    final radius = theme.style.borderRadius.md;
    final thumbnailPath = ref
        .watch(
          _recordThumbnailPathProvider((
            recordId: record.id,
            thumbnailFileName: record.thumbnailFileName,
          )),
        )
        .value;
    final posterPath = ref
        .watch(
          _recordPosterPathProvider((
            recordId: record.id,
            posterFileName: record.posterFileName,
          )),
        )
        .value;
    final cardImagePath = thumbnailPath ?? posterPath;
    final localTicks = widget.savedProgress?.positionTicks;
    final runtimeTicks = record.snapshot.runtimeTicks ?? 0;
    final runtime = record.snapshot.runtime;
    final progress = localTicks != null && runtimeTicks > 0
        ? (localTicks / runtimeTicks).clamp(0.0, 1.0)
        : null;
    final played = widget.savedProgress?.played ?? false;
    final epNum = record.snapshot.indexNumber;
    final title = epNum != null
        ? l.episodeTitle(epNum, record.snapshot.name)
        : record.snapshot.name;
    final muted = theme.typography.body.sm.copyWith(
      color: colors.mutedForeground,
    );
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final hoverDuration = reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 160);

    Widget posterFace(BuildContext context, Widget poster) => Stack(
      fit: StackFit.expand,
      children: [
        poster,
        AnimatedOpacity(
          opacity: _hovered ? 1 : 0,
          duration: hoverDuration,
          child: const Center(
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Color(0x80000000),
              ),
              child: Padding(
                padding: EdgeInsets.all(10),
                child: Icon(
                  FLucideIcons.play,
                  size: 22,
                  color: Color(0xFFFFFFFF),
                ),
              ),
            ),
          ),
        ),
        if (runtime != null && runtime > Duration.zero)
          Positioned(
            top: 8,
            right: 8,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: const Color(0x99000000),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                child: Text(
                  _clock(runtime),
                  style: theme.typography.body.xs.copyWith(
                    color: const Color(0xFFFFFFFF),
                  ),
                ),
              ),
            ),
          ),
        if (played)
          Positioned(
            top: 8,
            left: 8,
            child: Container(
              padding: const EdgeInsets.all(3),
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                color: Color(0x99000000),
              ),
              child: const Icon(
                FLucideIcons.check,
                size: 14,
                color: Color(0xFFFFFFFF),
              ),
            ),
          ),
        Positioned(
          left: 6,
          right: 6,
          bottom: progress != null && progress > 0 ? 10 : 6,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              if (widget.hasPendingSync) ...[
                Container(
                  padding: const EdgeInsets.all(5),
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    color: Color(0x99000000),
                  ),
                  child: const Icon(
                    FLucideIcons.cloudUpload,
                    size: 13,
                    color: Color(0xFFFFFFFF),
                  ),
                ),
                const SizedBox(width: 6),
              ],
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: widget.onDelete,
                child: Semantics(
                  button: true,
                  label: l.delete,
                  child: Container(
                    padding: const EdgeInsets.all(6),
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      color: Color(0x99000000),
                    ),
                    child: Icon(
                      FLucideIcons.trash2,
                      size: 14,
                      color: colors.destructive,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (progress != null && progress > 0)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: MediaProgressBar(value: progress),
          ),
        if (widget.isNext)
          IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border.all(color: colors.primary, width: 2),
                borderRadius: radius,
              ),
            ),
          ),
      ],
    );

    final thumbnail = AspectRatio(
      aspectRatio: 16 / 9,
      child: PosterHoverFrame(
        effect: PosterHoverEffect.none,
        borderRadius: radius,
        faceBuilder: posterFace,
        child: OfflinePosterImage(
          filePath: cardImagePath,
          borderRadius: BorderRadius.zero,
        ),
      ),
    );

    return Semantics(
      button: true,
      label: title,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onPlay,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              thumbnail,
              const SizedBox(height: 10),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.typography.body.md.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '${downloadQualityLabel(context, record.quality)} · ${formatByteSize(record.totalBytes)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: muted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
