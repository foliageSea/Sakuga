part of 'library_page.dart';

typedef _OpenLibraryItem = void Function(MediaItem item, String? posterUrl);

class _PagedGrid extends ConsumerWidget {
  const _PagedGrid({
    required this.query,
    required this.onTap,
    this.directoryMode = false,
  });

  final LibraryQuery query;
  final _OpenLibraryItem onTap;
  final bool directoryMode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(libraryItemsProvider(query));
    return SliverMainAxisGroup(
      slivers: state.when(
        data: (value) => [
          ..._buildLibraryItemsSlivers(
            items: value.items,
            directoryMode: directoryMode,
            onTap: onTap,
          ),
          SliverToBoxAdapter(
            child: _PageFooter(query: query, state: value),
          ),
        ],
        loading: () => [const SliverToBoxAdapter(child: LoadingNotice())],
        error: (error, _) => [
          SliverToBoxAdapter(
            child: ErrorNotice(
              error,
              onRetry: () => ref.invalidate(libraryItemsProvider(query)),
            ),
          ),
        ],
      ),
    );
  }
}

class _SearchGrid extends ConsumerWidget {
  const _SearchGrid({
    required this.client,
    required this.term,
    required this.onTap,
    this.directoryMode = false,
  });

  final MediaServerClient client;
  final String term;
  final _OpenLibraryItem onTap;
  final bool directoryMode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final results = searchResultsProvider((
      serverId: client.server.id,
      term: term,
    ));
    return ref
        .watch(results)
        .when(
          data: (items) => SliverMainAxisGroup(
            slivers: _buildLibraryItemsSlivers(
              items: items,
              directoryMode: directoryMode,
              onTap: onTap,
            ),
          ),
          loading: () => const SliverToBoxAdapter(child: LoadingNotice()),
          error: (error, _) => SliverToBoxAdapter(
            child: ErrorNotice(error, onRetry: () => ref.invalidate(results)),
          ),
        );
  }
}

class _LibraryEmptyState extends StatelessWidget {
  const _LibraryEmptyState();

  @override
  Widget build(BuildContext context) => SliverFillRemaining(
    hasScrollBody: false,
    child: EmptyNotice(context.l10n.noResults),
  );
}

class _LibraryGrid extends StatelessWidget {
  const _LibraryGrid({required this.items, required this.onTap});

  final List<MediaItem> items;
  final _OpenLibraryItem onTap;

  @override
  Widget build(BuildContext context) {
    if (this.items.isEmpty) {
      return const _LibraryEmptyState();
    }
    final items = _uniqueItems(this.items);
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
        final rows = (items.length / columns).ceil();
        return SliverList(
          delegate: SliverChildBuilderDelegate((context, row) {
            final start = row * columns;
            final end = math.min(start + columns, items.length);
            return Padding(
              padding: EdgeInsets.only(bottom: mobile ? 12 : 24),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var column = 0; column < columns; column++) ...[
                    if (column > 0) SizedBox(width: spacing),
                    Expanded(
                      child: start + column < end
                          ? _LibraryPreview(
                              key: ValueKey(
                                'library-${mobile ? 'mobile' : 'desktop'}-card-${items[start + column].id}',
                              ),
                              item: items[start + column],
                              onTap: onTap,
                            )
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

  List<MediaItem> _uniqueItems(List<MediaItem> items) {
    final seen = <String>{};
    return [
      for (final item in items)
        if (seen.add(item.id)) item,
    ];
  }
}

String? _libraryMetadata(BuildContext context, MediaItem item) {
  final parts = <String>[
    if (item.productionYear != null) '${item.productionYear}',
    if (item.isSeries &&
        item.recursiveItemCount != null &&
        item.recursiveItemCount! > 0)
      context.l10n.libraryEpisodeCount(item.recursiveItemCount!)
    else if (item.isSeries && item.childCount != null && item.childCount! > 0)
      context.l10n.librarySeasonCount(item.childCount!),
    ?item.displaySubtitle,
  ];
  return parts.isEmpty ? null : parts.join(' · ');
}

List<Widget> _buildLibraryItemsSlivers({
  required List<MediaItem> items,
  required bool directoryMode,
  required _OpenLibraryItem onTap,
}) {
  if (!directoryMode) {
    return [_LibraryGrid(items: items, onTap: onTap)];
  }
  if (items.isEmpty) {
    return const [_LibraryEmptyState()];
  }
  final hasMedia = items.any((item) => !item.isFolder);
  if (!hasMedia) {
    return [_DirectoryList(items: items, onTap: onTap)];
  }
  return [_LibraryGrid(items: items, onTap: onTap)];
}

class _DirectoryList extends StatelessWidget {
  const _DirectoryList({required this.items, required this.onTap});

  final List<MediaItem> items;
  final _OpenLibraryItem onTap;

  @override
  Widget build(BuildContext context) {
    final seen = <String>{};
    final items = [
      for (final item in this.items)
        if (seen.add(item.id)) item,
    ];
    return SliverList(
      key: const ValueKey('webdav-directory-list'),
      delegate: SliverChildBuilderDelegate((context, index) {
        final item = items[index];
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: _DirectoryRow(
            key: ValueKey('webdav-row-${item.id}'),
            item: item,
            onTap: () => onTap(item, null),
          ),
        );
      }, childCount: items.length),
    );
  }
}

class _DirectoryRow extends StatefulWidget {
  const _DirectoryRow({required this.item, required this.onTap, super.key});

  final MediaItem item;
  final VoidCallback onTap;

  @override
  State<_DirectoryRow> createState() => _DirectoryRowState();
}

class _DirectoryRowState extends State<_DirectoryRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final theme = context.theme;
    final colors = theme.colors;

    return Semantics(
      button: true,
      label: item.name,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: _hovered
                  ? colors.hover(colors.secondary.withValues(alpha: 0.65))
                  : colors.secondary.withValues(alpha: 0.35),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: colors.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    FLucideIcons.folder,
                    size: 20,
                    color: colors.primary,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    item.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.typography.body.sm.copyWith(
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  FLucideIcons.chevronRight,
                  size: 18,
                  color: colors.mutedForeground,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _LibraryPreview extends StatelessWidget {
  const _LibraryPreview({required this.item, required this.onTap, super.key});

  final MediaItem item;
  final _OpenLibraryItem onTap;

  @override
  Widget build(BuildContext context) {
    if (item.isFolder) {
      return _FolderCard(item: item, onTap: () => onTap(item, null));
    }
    return MediaPreviewCard(
      item: item,
      title: item.isEpisode ? item.name : item.displayTitle,
      subtitle: item.isEpisode
          ? (item.episodeCode ?? item.seriesName)
          : _libraryMetadata(context, item),
      heroTag: posterHeroTag(item.id),
      aspectRatio: 2 / 3,
      overview: '',
      tiltOnHover: true,
      showRating: true,
      onTap: () => onTap(item, item.poster?.url()),
    );
  }
}

class _FolderCard extends StatelessWidget {
  const _FolderCard({required this.item, required this.onTap});

  final MediaItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final colors = theme.colors;
    return Semantics(
      button: true,
      label: item.name,
      child: GestureDetector(
        onTap: onTap,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AspectRatio(
                aspectRatio: 2 / 3,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.secondary.withValues(alpha: 0.65),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: colors.border),
                  ),
                  child: Center(
                    child: Icon(
                      FLucideIcons.folder,
                      size: 48,
                      color: colors.primary,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                item.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.typography.body.sm.copyWith(
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PageFooter extends ConsumerWidget {
  const _PageFooter({required this.query, required this.state});

  final LibraryQuery query;
  final LibraryItemsState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    if (state.loadingMore) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 24),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const FCircularProgress(),
            const SizedBox(width: 12),
            Text(l.loading),
          ],
        ),
      );
    }
    final error = state.loadMoreError;
    if (error != null) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 24),
        child: ErrorNotice(
          error,
          onRetry: () => ref
              .read(libraryItemsProvider(query).notifier)
              .loadMore(retry: true),
        ),
      );
    }
    if (!state.hasMore) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Center(
        child: FButton(
          builder: responsiveButtonContent,
          variant: .outline,
          mainAxisSize: MainAxisSize.min,
          onPress: () =>
              ref.read(libraryItemsProvider(query).notifier).loadMore(),
          child: Text(l.loadMore),
        ),
      ),
    );
  }
}
