import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart' show Divider;
import 'package:sakuga_media/data/metadata/filename_parser.dart';
import 'package:sakuga_media/data/metadata/metadata_models.dart';

import '../../shared/localization.dart';
import '../../shared/responsive_button.dart';
import '../sync/gateway_sync_service.dart';
import 'metadata_providers.dart';

typedef MetadataManualSearchFn = Future<List<MetadataSearchCandidate>> Function(
  String query, {
  required MetadataMediaKind kind,
  MetadataProviderKind? provider,
});

typedef MetadataManualApplyFn = Future<void> Function(
  MetadataSearchCandidate candidate,
);

typedef MetadataManualClearFn = Future<void> Function();

/// Opens the manual "Fix match" dialog for a WebDAV (or SMB) series/movie item.
/// Returns `true` if the user applied or cleared a binding.
Future<bool> showMetadataMatchDialog(
  BuildContext context, {
  required String serverId,
  required String normalizedPath,
  required bool isDirectory,
  required MetadataMediaKind mediaKind,
  required String displayName,
  int? seasonNumber,
  MetadataManualSearchFn? searchOverride,
  MetadataManualApplyFn? applyOverride,
  MetadataManualClearFn? clearOverride,
}) async {
  final result = await showFDialog<bool>(
    context: context,
    useRootNavigator: true,
    useSafeArea: true,
    builder: (context, style, animation) => FDialog(
      constraints: const BoxConstraints(maxWidth: 560, maxHeight: 620),
      animation: animation,
      builder: (context, style) => MetadataMatchDialogContent(
        serverId: serverId,
        normalizedPath: normalizedPath,
        isDirectory: isDirectory,
        mediaKind: mediaKind,
        displayName: displayName,
        seasonNumber: seasonNumber,
        searchOverride: searchOverride,
        applyOverride: applyOverride,
        clearOverride: clearOverride,
      ),
    ),
  );
  return result == true;
}

class MetadataMatchDialogContent extends ConsumerStatefulWidget {
  const MetadataMatchDialogContent({
    required this.serverId,
    required this.normalizedPath,
    required this.isDirectory,
    required this.mediaKind,
    required this.displayName,
    this.seasonNumber,
    this.searchOverride,
    this.applyOverride,
    this.clearOverride,
    super.key,
  });

  final String serverId;
  final String normalizedPath;
  final bool isDirectory;
  final MetadataMediaKind mediaKind;
  final String displayName;
  final int? seasonNumber;
  final MetadataManualSearchFn? searchOverride;
  final MetadataManualApplyFn? applyOverride;
  final MetadataManualClearFn? clearOverride;

  @override
  ConsumerState<MetadataMatchDialogContent> createState() =>
      _MetadataMatchDialogContentState();
}

class _MetadataMatchDialogContentState
    extends ConsumerState<MetadataMatchDialogContent> {
  late final TextEditingController _queryController;
  MetadataProviderKind? _providerFilter;
  List<MetadataSearchCandidate> _results = const [];
  bool _searching = false;
  bool _applying = false;
  bool _searchedOnce = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final parsed = parseMediaPath(
      normalizedPath: widget.normalizedPath,
      isDirectory: widget.isDirectory,
      displayName: widget.displayName,
    );
    _queryController = TextEditingController(
      text: parsed.cleanTitle.isNotEmpty
          ? parsed.cleanTitle
          : widget.displayName,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _queryController.text.trim().isNotEmpty) {
        _runSearch();
      }
    });
  }

  @override
  void dispose() {
    _queryController.dispose();
    super.dispose();
  }

  Future<void> _runSearch() async {
    final query = _queryController.text.trim();
    if (query.isEmpty || _searching || _applying) return;
    setState(() {
      _searching = true;
      _error = null;
    });
    try {
      final List<MetadataSearchCandidate> found;
      if (widget.searchOverride != null) {
        found = await widget.searchOverride!(
          query,
          kind: widget.mediaKind,
          provider: _providerFilter,
        );
      } else {
        final enricher = ref.read(metadataEnricherProvider);
        if (enricher == null) {
          found = const [];
        } else {
          found = await enricher.searchManual(
            query,
            kind: widget.mediaKind,
            provider: _providerFilter,
          );
        }
      }
      if (!mounted) return;
      setState(() {
        _results = found;
        _searchedOnce = true;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  Future<void> _applyCandidate(MetadataSearchCandidate candidate) async {
    if (_applying) return;
    setState(() {
      _applying = true;
      _error = null;
    });
    try {
      if (widget.applyOverride != null) {
        await widget.applyOverride!(candidate);
      } else {
        final enricher = ref.read(metadataEnricherProvider);
        if (enricher != null) {
          final resolved = await enricher.applyManualMatch(
            serverId: widget.serverId,
            normalizedPath: widget.normalizedPath,
            provider: candidate.provider,
            externalId: candidate.externalId,
            mediaKind: candidate.mediaKind,
            seasonNumber: widget.seasonNumber,
          );
          ref
              .read(metadataScrapeQueueProvider)
              .notifyChanged(
                serverId: widget.serverId,
                normalizedPath: widget.normalizedPath,
                resolved: resolved,
              );
          unawaited(
            ref
                .read(gatewaySyncProvider.notifier)
                .onLocalManualBindingSaved(
                  widget.serverId,
                  widget.normalizedPath,
                ),
          );
        }
      }
      ref.read(metadataCacheRevisionProvider.notifier).bump();
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _applying = false;
          _error = e.toString();
        });
      }
    }
  }

  Future<void> _clearMatch() async {
    if (_applying) return;
    setState(() {
      _applying = true;
      _error = null;
    });
    try {
      if (widget.clearOverride != null) {
        await widget.clearOverride!();
      } else {
        final enricher = ref.read(metadataEnricherProvider);
        enricher?.clearMatch(widget.serverId, widget.normalizedPath);
        ref
            .read(metadataScrapeQueueProvider)
            .notifyChanged(
              serverId: widget.serverId,
              normalizedPath: widget.normalizedPath,
              resolved: null,
            );
        unawaited(
          ref
              .read(gatewaySyncProvider.notifier)
              .onLocalManualBindingCleared(
                widget.serverId,
                widget.normalizedPath,
              ),
        );
      }
      ref.read(metadataCacheRevisionProvider.notifier).bump();
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _applying = false;
          _error = e.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = context.theme;
    final hasTmdb = ref.watch(
      metadataConfigProvider.select((c) => c.hasTmdbToken),
    );

    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l.metadataMatchDialogTitle,
            style: theme.typography.body.lg.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            spacing: 8,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: FTextField(
                  key: const ValueKey('metadata-match-query-field'),
                  enabled: !_applying,
                  control: .managed(controller: _queryController),
                  hint: l.metadataMatchSearchPlaceholder,
                  onSubmit: (_) => _runSearch(),
                ),
              ),
              FButton(
                key: const ValueKey('metadata-match-search-button'),
                builder: responsiveButtonContent,
                mainAxisSize: MainAxisSize.min,
                onPress: _searching || _applying ? null : _runSearch,
                child: _searching
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: FCircularProgress(),
                      )
                    : Text(l.search),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              _FilterChip(
                key: const ValueKey('metadata-filter-all'),
                label: l.metadataMatchProviderAll,
                selected: _providerFilter == null,
                onTap: () {
                  setState(() => _providerFilter = null);
                  _runSearch();
                },
              ),
              _FilterChip(
                key: const ValueKey('metadata-filter-bangumi'),
                label: 'Bangumi',
                iconAsset: 'assets/icons/metadata/bangumi.png',
                selected: _providerFilter == MetadataProviderKind.bangumi,
                onTap: () {
                  setState(
                    () => _providerFilter = MetadataProviderKind.bangumi,
                  );
                  _runSearch();
                },
              ),
              if (hasTmdb || widget.searchOverride != null)
                _FilterChip(
                  key: const ValueKey('metadata-filter-tmdb'),
                  label: 'TMDB',
                  iconAsset: 'assets/icons/metadata/tmdb.png',
                  selected: _providerFilter == MetadataProviderKind.tmdb,
                  onTap: () {
                    setState(
                      () => _providerFilter = MetadataProviderKind.tmdb,
                    );
                    _runSearch();
                  },
                ),
            ],
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(
              _error!,
              style: theme.typography.body.sm.copyWith(
                color: theme.colors.destructive,
              ),
            ),
          ],
          const SizedBox(height: 12),
          Flexible(
            child: _searching && _results.isEmpty
                ? const Center(child: FCircularProgress())
                : _results.isEmpty
                ? Center(
                    child: Text(
                      _searchedOnce ? l.metadataMatchEmpty : '',
                      textAlign: TextAlign.center,
                      style: theme.typography.body.sm.copyWith(
                        color: theme.colors.mutedForeground,
                      ),
                    ),
                  )
                : ListView.separated(
                    shrinkWrap: true,
                    itemCount: _results.length,
                    separatorBuilder: (_, _) => const Divider(height: 12),
                    itemBuilder: (context, index) {
                      final cand = _results[index];
                      return _CandidateRow(
                        candidate: cand,
                        enabled: !_applying,
                        onSelect: () => _applyCandidate(cand),
                      );
                    },
                  ),
          ),
          const SizedBox(height: 14),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              FButton(
                key: const ValueKey('metadata-match-clear-button'),
                builder: responsiveButtonContent,
                size: .sm,
                variant: .ghost,
                mainAxisSize: MainAxisSize.min,
                onPress: _applying ? null : _clearMatch,
                child: Text(l.metadataClearMatchAction),
              ),
              FButton(
                key: const ValueKey('metadata-match-close-button'),
                builder: responsiveButtonContent,
                size: .sm,
                variant: .outline,
                mainAxisSize: MainAxisSize.min,
                onPress: _applying ? null : () => Navigator.of(context).pop(),
                child: Text(l.close),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.iconAsset,
    super.key,
  });

  final String label;
  final String? iconAsset;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => FButton(
    builder: responsiveButtonContent,
    size: .sm,
    variant: selected ? .primary : .outline,
    mainAxisSize: MainAxisSize.min,
    prefix: iconAsset == null
        ? null
        : ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: Image.asset(
              iconAsset!,
              width: 14,
              height: 14,
              fit: BoxFit.cover,
              filterQuality: FilterQuality.medium,
            ),
          ),
    onPress: onTap,
    child: Text(label),
  );
}

class _CandidateRow extends StatelessWidget {
  const _CandidateRow({
    required this.candidate,
    required this.enabled,
    required this.onSelect,
  });

  final MetadataSearchCandidate candidate;
  final bool enabled;
  final VoidCallback onSelect;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final subtitleParts = <String>[
      candidate.provider == MetadataProviderKind.bangumi ? 'Bangumi' : 'TMDB',
      if (candidate.year != null) '${candidate.year}',
      if (candidate.rating != null) '★ ${candidate.rating!.toStringAsFixed(1)}',
    ];
    return FTappable(
      key: ValueKey(
        'metadata-candidate-${candidate.provider.name}-${candidate.externalId}',
      ),
      onPress: enabled ? onSelect : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            ClipRRect(
              borderRadius: theme.style.borderRadius.sm,
              child: SizedBox(
                width: 48,
                height: 68,
                child:
                    candidate.posterUrl != null &&
                        candidate.posterUrl!.isNotEmpty
                    ? Image.network(
                        candidate.posterUrl!,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => ColoredBox(
                          color: theme.colors.muted,
                          child: const Icon(FLucideIcons.film, size: 20),
                        ),
                      )
                    : ColoredBox(
                        color: theme.colors.muted,
                        child: const Icon(FLucideIcons.film, size: 20),
                      ),
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    candidate.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.typography.body.md.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (candidate.originalTitle != null &&
                      candidate.originalTitle!.isNotEmpty)
                    Text(
                      candidate.originalTitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.typography.body.xs.copyWith(
                        color: theme.colors.mutedForeground,
                      ),
                    ),
                  const SizedBox(height: 2),
                  Text(
                    subtitleParts.join(' · '),
                    style: theme.typography.body.xs.copyWith(
                      color: theme.colors.mutedForeground,
                    ),
                  ),
                  if (candidate.overview != null &&
                      candidate.overview!.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      candidate.overview!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.typography.body.xs.copyWith(
                        color: theme.colors.mutedForeground,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
