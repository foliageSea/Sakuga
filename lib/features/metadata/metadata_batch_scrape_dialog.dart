import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:sakuga_media/data/metadata/metadata_batch_scraper.dart';

import '../../data/media_server/media_server_client.dart';
import '../../shared/localization.dart';
import '../../shared/responsive_button.dart';
import 'metadata_batch_scrape_controller.dart';
import 'metadata_scrape_icon.dart';

/// Opens a dialog to choose between missing-only or full rescrape and displays
/// real-time progress for the active batch metadata scrape job.
Future<void> showMetadataBatchScrapeDialog(
  BuildContext context, {
  required MediaServerClient client,
  required String userId,
  String? libraryId,
  String? scopeLabel,
}) => showFDialog<void>(
  context: context,
  useRootNavigator: true,
  useSafeArea: true,
  builder: (context, style, animation) => FDialog(
    constraints: const BoxConstraints(maxWidth: 460),
    animation: animation,
    builder: (context, style) => _MetadataBatchScrapeDialogBody(
      client: client,
      userId: userId,
      libraryId: libraryId,
      scopeLabel: scopeLabel,
    ),
  ),
);

class _MetadataBatchScrapeDialogBody extends ConsumerStatefulWidget {
  const _MetadataBatchScrapeDialogBody({
    required this.client,
    required this.userId,
    this.libraryId,
    this.scopeLabel,
  });

  final MediaServerClient client;
  final String userId;
  final String? libraryId;
  final String? scopeLabel;

  @override
  ConsumerState<_MetadataBatchScrapeDialogBody> createState() =>
      _MetadataBatchScrapeDialogBodyState();
}

class _MetadataBatchScrapeDialogBodyState
    extends ConsumerState<_MetadataBatchScrapeDialogBody> {
  bool _forceRefresh = false;
  bool _showProgressView = false;

  @override
  void initState() {
    super.initState();
    final existing = ref.read(metadataBatchScrapeProvider);
    if (existing != null &&
        existing.running &&
        existing.serverId == widget.client.server.id) {
      _showProgressView = true;
    }
  }

  void _startScrape() {
    setState(() => _showProgressView = true);
    unawaited(
      ref
          .read(metadataBatchScrapeProvider.notifier)
          .start(
            client: widget.client,
            userId: widget.userId,
            libraryId: widget.libraryId,
            forceRefresh: _forceRefresh,
          ),
    );
  }

  void _resetToSelection() {
    ref.read(metadataBatchScrapeProvider.notifier).clearFinished();
    setState(() => _showProgressView = false);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = context.theme;
    final colors = theme.colors;
    final progress = ref.watch(metadataBatchScrapeProvider);
    final serverId = widget.client.server.id;
    final currentProgress = progress != null && progress.serverId == serverId
        ? progress
        : null;
    final isRunning = currentProgress?.running == true;
    final showStatus = _showProgressView || isRunning;

    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            spacing: 8,
            children: [
              MetadataScrapeIcon(
                size: 18,
                color: colors.primary,
              ),
              Expanded(
                child: Text(
                  l.libraryScrapeMetadata,
                  style: theme.typography.body.lg.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (widget.scopeLabel != null &&
                  widget.scopeLabel!.trim().isNotEmpty)
                FBadge(
                  variant: .secondary,
                  child: Text(
                    widget.scopeLabel!.trim(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 16),
          if (!showStatus) ...[
            _ScrapeModeOption(
              key: const ValueKey('scrape-mode-missing'),
              title: l.libraryScrapeModeMissingTitle,
              description: l.libraryScrapeModeMissingDesc,
              selected: !_forceRefresh,
              onTap: () => setState(() => _forceRefresh = false),
            ),
            const SizedBox(height: 10),
            _ScrapeModeOption(
              key: const ValueKey('scrape-mode-full'),
              title: l.libraryScrapeModeFullTitle,
              description: l.libraryScrapeModeFullDesc,
              selected: _forceRefresh,
              onTap: () => setState(() => _forceRefresh = true),
            ),
            const SizedBox(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              spacing: 8,
              children: [
                FButton(
                  key: const ValueKey('scrape-dialog-cancel'),
                  builder: responsiveButtonContent,
                  variant: .outline,
                  mainAxisSize: MainAxisSize.min,
                  onPress: () => Navigator.of(context).pop(),
                  child: Text(l.cancel),
                ),
                FButton(
                  key: const ValueKey('scrape-dialog-start'),
                  builder: responsiveButtonContent,
                  variant: .primary,
                  mainAxisSize: MainAxisSize.min,
                  prefix: const MetadataScrapeIcon(size: 15),
                  onPress: _startScrape,
                  child: Text(l.libraryScrapeStartAction),
                ),
              ],
            ),
          ] else ...[
            _ScrapeStatusView(
              progress:
                  currentProgress ??
                  MetadataScrapeProgress(serverId: serverId, running: true),
            ),
            const SizedBox(height: 20),
            if (isRunning)
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                spacing: 8,
                children: [
                  FButton(
                    key: const ValueKey('scrape-dialog-background'),
                    builder: responsiveButtonContent,
                    variant: .outline,
                    mainAxisSize: MainAxisSize.min,
                    onPress: () => Navigator.of(context).pop(),
                    child: Text(l.libraryScrapeRunInBackground),
                  ),
                  FButton(
                    key: const ValueKey('scrape-dialog-stop'),
                    builder: responsiveButtonContent,
                    variant: .destructive,
                    mainAxisSize: MainAxisSize.min,
                    onPress: () => unawaited(
                      ref.read(metadataBatchScrapeProvider.notifier).cancel(),
                    ),
                    child: Text(l.libraryScrapeStopAction),
                  ),
                ],
              )
            else
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                spacing: 8,
                children: [
                  FButton(
                    key: const ValueKey('scrape-dialog-again'),
                    builder: responsiveButtonContent,
                    variant: .outline,
                    mainAxisSize: MainAxisSize.min,
                    onPress: _resetToSelection,
                    child: Text(l.libraryScrapeAgainAction),
                  ),
                  FButton(
                    key: const ValueKey('scrape-dialog-close'),
                    builder: responsiveButtonContent,
                    variant: .primary,
                    mainAxisSize: MainAxisSize.min,
                    onPress: () => Navigator.of(context).pop(),
                    child: Text(l.close),
                  ),
                ],
              ),
          ],
        ],
      ),
    );
  }
}

class _ScrapeModeOption extends StatelessWidget {
  const _ScrapeModeOption({
    required this.title,
    required this.description,
    required this.selected,
    required this.onTap,
    super.key,
  });

  final String title;
  final String description;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final colors = theme.colors;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: selected
                ? colors.primary.withValues(alpha: 0.10)
                : colors.foreground.withValues(alpha: 0.03),
            borderRadius: theme.style.borderRadius.md,
            border: Border.all(
              color: selected ? colors.primary : colors.border,
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 10,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Icon(
                    selected ? FLucideIcons.circleCheck : FLucideIcons.circle,
                    size: 16,
                    color: selected ? colors.primary : colors.mutedForeground,
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 3,
                    children: [
                      Text(
                        title,
                        style: theme.typography.body.sm.copyWith(
                          fontWeight: FontWeight.w600,
                          color: selected ? colors.primary : null,
                        ),
                      ),
                      Text(
                        description,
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
    );
  }
}

class _ScrapeStatusView extends StatelessWidget {
  const _ScrapeStatusView({required this.progress});

  final MetadataScrapeProgress progress;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = context.theme;
    final colors = theme.colors;
    final total = progress.total;
    final completed = progress.completed;
    final fraction = total > 0 ? (completed / total).clamp(0.0, 1.0) : 0.0;
    final percent = (fraction * 100).round();

    final String headline;
    final Widget leadingIcon;
    if (progress.running) {
      leadingIcon = const SizedBox(
        width: 16,
        height: 16,
        child: FCircularProgress(),
      );
      headline = total > 0
          ? l.libraryScrapeProgress(completed, total)
          : l.libraryScrapeScanning;
    } else if (progress.cancelled) {
      leadingIcon = Icon(
        FLucideIcons.circlePause,
        size: 16,
        color: colors.mutedForeground,
      );
      headline = l.libraryScrapeCancelled;
    } else if (progress.error != null) {
      leadingIcon = Icon(
        FLucideIcons.circleAlert,
        size: 16,
        color: colors.destructive,
      );
      headline = l.libraryScrapeFailed;
    } else if (total == 0) {
      leadingIcon = Icon(
        FLucideIcons.circleCheck,
        size: 16,
        color: colors.primary,
      );
      headline = l.libraryScrapeSummaryEmpty;
    } else {
      leadingIcon = Icon(
        FLucideIcons.circleCheck,
        size: 16,
        color: colors.primary,
      );
      headline = l.libraryScrapeDone(progress.matched, total);
    }

    return DecoratedBox(
      key: const ValueKey('scrape-dialog-status'),
      decoration: BoxDecoration(
        color: colors.secondary.withValues(alpha: 0.35),
        borderRadius: theme.style.borderRadius.md,
        border: Border.all(color: colors.border),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 10,
          children: [
            Row(
              spacing: 8,
              children: [
                leadingIcon,
                Expanded(
                  child: Text(
                    headline,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.typography.body.sm.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (total > 0)
                  Text(
                    '$percent%',
                    style: theme.typography.body.xs.copyWith(
                      color: colors.mutedForeground,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
              ],
            ),
            if (total > 0)
              ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: SizedBox(
                  height: 6,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ColoredBox(
                        color: colors.foreground.withValues(alpha: 0.10),
                      ),
                      FractionallySizedBox(
                        alignment: AlignmentDirectional.centerStart,
                        widthFactor: fraction,
                        child: ColoredBox(
                          color: progress.error != null
                              ? colors.destructive
                              : colors.primary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            if (total > 0)
              Text(
                l.libraryScrapeStats(progress.matched, progress.skipped),
                key: const ValueKey('scrape-dialog-stats'),
                style: theme.typography.body.xs.copyWith(
                  color: colors.mutedForeground,
                ),
              ),
            if (progress.running &&
                progress.currentItem != null &&
                progress.currentItem!.isNotEmpty)
              Text(
                l.libraryScrapeCurrentItem(progress.currentItem!),
                key: const ValueKey('scrape-dialog-current-item'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.typography.body.xs.copyWith(
                  color: colors.mutedForeground,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
