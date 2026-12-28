import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';
import 'package:sakuga_media/data/directory_media/directory_media_client.dart';

import '../../data/gateway/gateway_api.dart';
import '../../data/gateway/gateway_servers.dart';
import '../../data/media_server/media_server_client.dart';
import '../../data/media_server/media_server_factory.dart';
import '../../data/media_server/media_models.dart';
import '../../data/media_server/server_profile.dart';
import '../../data/media_server/server_repository.dart';
import '../../shared/localization.dart';
import '../../shared/media_preview_card.dart';
import '../../shared/media_widgets.dart';
import '../../shared/poster_background.dart';
import '../../shared/responsive_button.dart';
import '../../shared/widgets.dart';
import '../detail/detail_page.dart';
import '../home/home_providers.dart';
import '../metadata/metadata_batch_scrape_controller.dart';
import '../metadata/metadata_batch_scrape_dialog.dart';
import '../metadata/metadata_scrape_icon.dart';
import '../settings/directory_library_widgets.dart';
import 'library_filters.dart';
import 'library_providers.dart';
import 'library_server_picker.dart';
import 'library_toolbar.dart';

class LibraryPage extends ConsumerStatefulWidget {
  const LibraryPage({super.key});

  @override
  ConsumerState<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends ConsumerState<LibraryPage> {
  static const _debounceDelay = Duration(milliseconds: 300);

  final _scrollController = ScrollController();
  final _searchController = TextEditingController();
  Timer? _searchDebounce;
  String _searchTerm = '';
  String? _selectedViewId;
  String? _selectedGenre;
  bool? _isPlayed;
  int? _selectedYear;
  MediaSort _sort = MediaSort.name;
  bool _descending = false;
  bool _showFilters = false;
  final List<({String id, String name})> _folderStack = [];

  @override
  void initState() {
    super.initState();
    _searchController.addListener(_scheduleSearch);
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _scheduleSearch() {
    final term = _searchController.text.trim();
    _searchDebounce?.cancel();
    if (term == _searchTerm) return;
    if (term.isEmpty) {
      _search(term);
    } else {
      _searchDebounce = Timer(_debounceDelay, () => _search(term));
    }
  }

  void _search(String term) {
    _searchDebounce?.cancel();
    term = term.trim();
    if (!mounted || term == _searchTerm) return;
    setState(() => _searchTerm = term);
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }
  }

  void _selectView(String id) {
    if (_selectedViewId == id && _folderStack.isEmpty) return;
    setState(() {
      _selectedViewId = id;
      _selectedGenre = null;
      _isPlayed = null;
      _selectedYear = null;
      _folderStack.clear();
    });
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }
  }

  void _selectGenre(String? genre) {
    if (_selectedGenre == genre) return;
    setState(() => _selectedGenre = genre);
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }
  }

  void _updateView(VoidCallback update) {
    setState(update);
    if (_scrollController.hasClients) _scrollController.jumpTo(0);
  }

  void _enterFolder(MediaItem folder) {
    _searchDebounce?.cancel();
    setState(() {
      if (_searchTerm.isNotEmpty) {
        _searchTerm = '';
        _searchController.clear();
      }
      _folderStack.add((id: folder.id, name: folder.name));
    });
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }
  }

  void _navigateToBreadcrumb(int index) {
    setState(() {
      if (index < 0) {
        _folderStack.clear();
      } else if (index + 1 < _folderStack.length) {
        _folderStack.removeRange(index + 1, _folderStack.length);
      }
    });
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }
  }

  void _openItem(BuildContext context, MediaItem item, String? posterUrl) {
    if (item.isFolder) {
      _enterFolder(item);
      return;
    }
    context.go(
      '/library/${item.id}',
      extra: DetailRouteExtra(item: item, posterUrl: posterUrl),
    );
  }

  void _clearFilters() => _updateView(() {
    _selectedGenre = null;
    _isPlayed = null;
    _selectedYear = null;
  });

  LibraryQuery _query(LibraryData library, String viewId) {
    final type = library.client.server.type;
    final advanced = type.supportsLibraryOptions;
    return LibraryQuery(
      userId: library.userId,
      viewId: viewId,
      genre: type.supportsLibraryGenreFilter ? _selectedGenre : null,
      isPlayed: advanced ? _isPlayed : null,
      year: advanced ? _selectedYear : null,
      sort: advanced ? _sort : MediaSort.name,
      descending: advanced && _descending,
    );
  }

  Future<void> _manageDirectoryLibraries(ServerProfile server) async {
    if (!server.type.supportsDirectoryBrowsing) return;
    final DirectoryLister listDirectory;
    final Future<void> Function(List<DirectoryLibrary>) onSave;
    if (kIsWeb) {
      final directory = ref.read(gatewayServerDirectoryProvider);
      final record = directory.recordFor(server.id);
      if (record == null) {
        ref.invalidate(serversProvider);
        return;
      }
      listDirectory = (path) =>
          directory.listServerDirectories(server.id, path: path);
      onSave = (libraries) async {
        await directory.updateDirectoryLibraries(record, libraries);
        ref.invalidate(serversProvider);
        refreshHome(ref);
      };
    } else {
      final client = ref.read(mediaServerClientProvider(server));
      if (client is! DirectoryMediaClient) return;
      listDirectory = (path) async {
        final entries = await client.listDirectory(path);
        return [
          for (final entry in entries)
            if (entry.isDirectory)
              (name: entry.name, path: entry.relativePath),
        ];
      };
      onSave = (libraries) async {
        await ref
            .read(serversProvider.notifier)
            .upsert(
              server.copyWith(directoryLibraries: libraries),
              replacingId: server.id,
            );
        refreshHome(ref);
      };
    }

    final saved = await showManageDirectoryLibrariesDialog(
      context,
      initialLibraries: server.directoryLibraries,
      listDirectory: listDirectory,
      onSave: (libraries) async {
        try {
          await onSave(libraries);
        } on GatewayFailure catch (error) {
          if (error.code == 'conflict') ref.invalidate(serversProvider);
          rethrow;
        }
      },
    );
    if (saved == true && mounted) {
      setState(() => _folderStack.clear());
      if (_scrollController.hasClients) _scrollController.jumpTo(0);
    }
  }

  static bool _sameDirectoryLibraries(
    List<DirectoryLibrary> a,
    List<DirectoryLibrary> b,
  ) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(activeServerProvider, (previous, next) {
      if (previous?.id != next?.id) {
        _searchDebounce?.cancel();
        setState(() {
          _searchTerm = '';
          _selectedViewId = null;
          _selectedGenre = null;
          _isPlayed = null;
          _selectedYear = null;
          _sort = MediaSort.name;
          _descending = false;
          _folderStack.clear();
        });
        _searchController.clear();
        if (_scrollController.hasClients) _scrollController.jumpTo(0);
        return;
      }
      if (previous != null &&
          next != null &&
          !_sameDirectoryLibraries(
            previous.directoryLibraries,
            next.directoryLibraries,
          )) {
        setState(() => _folderStack.clear());
        if (_scrollController.hasClients) _scrollController.jumpTo(0);
      }
    });
    final l = context.l10n;
    final server = ref.watch(activeServerProvider);
    final headerScope = LibraryHeaderScope.maybeOf(context);
    final mobileHeaderBuilder = headerScope?.mobileHeaderBuilder;
    Widget withMobileHeader(Widget content, {Widget? toolbar}) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (mobileHeaderBuilder != null) mobileHeaderBuilder(toolbar),
          Expanded(child: content),
        ],
      );
    }

    if (server == null) {
      final content = PageContent(
        fill: true,
        children: [
          PageHeading(l.library, hideTitleOnMobile: true),
          Expanded(
            child: EmptyNotice(
              l.noServer,
              child: FButton(
                builder: responsiveButtonContent,
                mainAxisSize: MainAxisSize.min,
                onPress: () => context.go('/settings?tab=servers'),
                child: Text(l.addServer),
              ),
            ),
          ),
        ],
      );
      return withMobileHeader(content);
    }
    final mobile = isMobileLayout(context);
    final mobileShell = mobile && WindowPosterBackgroundScope.hasShell(context);
    if (!ref.watch(mediaServerClientProvider(server)).isConfigured) {
      final content = PageContent(
        fill: true,
        children: [
          PageHeading(l.library, hideTitleOnMobile: true),
          Expanded(
            child: EmptyNotice(
              server.usesAccount ? l.serverLoginRequired : l.noApiKey,
              child: FButton(
                builder: responsiveButtonContent,
                mainAxisSize: MainAxisSize.min,
                onPress: () => context.go('/settings?tab=servers'),
                child: Text(l.servers),
              ),
            ),
          ),
        ],
      );
      return withMobileHeader(content);
    }

    final data = ref.watch(libraryViewsProvider);
    final views = data.hasError || data.isReloading ? null : data.value?.views;
    final hasViews = views != null && views.isNotEmpty;
    final directoryBrowsing = server.type.supportsDirectoryBrowsing;
    final selectedRootView = hasViews
        ? views.firstWhere(
            (view) => view.id == _selectedViewId,
            orElse: () => views.first,
          )
        : null;
    final selectedRootViewId = selectedRootView?.id;
    final activeViewId = hasViews
        ? (directoryBrowsing && _folderStack.isNotEmpty
              ? _folderStack.last.id
              : selectedRootViewId)
        : null;
    final query = activeViewId == null
        ? null
        : _query(data.requireValue, activeViewId);
    final viewSwitcher =
        views != null &&
            views.length > 1 &&
            selectedRootViewId != null &&
            _searchTerm.isEmpty
        ? _LibraryViewSwitcher(
            views: views,
            selectedId: selectedRootViewId,
            onSelect: _selectView,
          )
        : null;
    final showFilters = server.type.supportsLibraryGenreFilter;
    final showSort = server.type.supportsLibraryOptions;
    final showSearchToggle = mobile && !showFilters;
    final searchVisible = _showFilters || (!mobile && !showSort);
    final manageDirsAction =
        directoryBrowsing && !server.isGatewayHostedLocal
        ? FTooltip(
            tipBuilder: (_, _) => Text(l.directoryLibrariesManage),
            child: FButton.icon(
              key: const ValueKey('library-manage-directories'),
              variant: .ghost,
              size: .sm,
              semanticsLabel: l.directoryLibrariesManage,
              onPress: () => _manageDirectoryLibraries(server),
              child: const Icon(FLucideIcons.folderCog),
            ),
          )
        : null;
    final scrapeProgress = ref.watch(metadataBatchScrapeProvider);
    final scrapingThisServer =
        scrapeProgress != null &&
        scrapeProgress.running &&
        (scrapeProgress.serverId == server.id ||
            (server.isGatewayHostedLocal &&
                scrapeProgress.serverId == server.gatewayServerId));
    final scrapeAction =
        server.isWebDavMetadataEnabled && data.hasValue
        ? FTooltip(
            tipBuilder: (_, _) => Text(l.libraryScrapeMetadata),
            child: scrapingThisServer
                ? FButton(
                    key: const ValueKey('library-scrape-metadata'),
                    builder: responsiveButtonContent,
                    variant: .outline,
                    size: .sm,
                    mainAxisSize: MainAxisSize.min,
                    prefix: const SizedBox(
                      width: 13,
                      height: 13,
                      child: FCircularProgress(),
                    ),
                    onPress: () => unawaited(
                      _openMetadataScrapeDialog(
                        data.requireValue,
                        libraryId: activeViewId,
                        scopeLabel: _folderStack.isNotEmpty
                            ? _folderStack.last.name
                            : selectedRootView?.name,
                      ),
                    ),
                    child: Text(
                      scrapeProgress.total > 0
                          ? '${scrapeProgress.completed}/${scrapeProgress.total}'
                          : '…',
                    ),
                  )
                : FButton.icon(
                    key: const ValueKey('library-scrape-metadata'),
                    variant: .ghost,
                    size: .sm,
                    semanticsLabel: l.libraryScrapeMetadata,
                    onPress: () => unawaited(
                      _openMetadataScrapeDialog(
                        data.requireValue,
                        libraryId: activeViewId,
                        scopeLabel: _folderStack.isNotEmpty
                            ? _folderStack.last.name
                            : selectedRootView?.name,
                      ),
                    ),
                    child: const MetadataScrapeIcon(),
                  ),
          )
        : null;
    final filterToolbar = showFilters || showSort || showSearchToggle
        ? LibraryToolbar(
            showFilters: showFilters,
            showSearchToggle: showSearchToggle,
            showSort: showSort,
            filtersVisible: _showFilters,
            hasFilters:
                _selectedGenre != null ||
                _isPlayed != null ||
                _selectedYear != null,
            sort: _sort,
            descending: _descending,
            onToggleFilters: () => setState(() => _showFilters = !_showFilters),
            onSort: (sort, descending) => _updateView(() {
              _sort = sort;
              _descending = descending;
            }),
            onClear: _clearFilters,
          )
        : null;
    final toolbarItems = <Widget>[
      ?manageDirsAction,
      ?filterToolbar,
      ?scrapeAction,
    ];
    final toolbar = toolbarItems.isEmpty
        ? null
        : toolbarItems.length == 1
        ? toolbarItems.single
        : Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 4,
            children: toolbarItems,
          );

    final content = NotificationListener<ScrollNotification>(
      onNotification: _onScroll,
      child: PageScrollView(
        controller: _scrollController,
        headerGap: 12,
        header: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!mobileShell)
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        l.library,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.theme.typography.body.xl.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (toolbar != null) ...[toolbar, const SizedBox(width: 8)],
                    FButton.icon(
                      key: const ValueKey('library-refresh'),
                      variant: .ghost,
                      size: .sm,
                      semanticsLabel: l.refresh,
                      onPress: () => ref.invalidate(libraryViewsProvider),
                      child: const Icon(FLucideIcons.refreshCw),
                    ),
                  ],
                ),
              ),
            ?viewSwitcher,
            if (directoryBrowsing &&
                _folderStack.isNotEmpty &&
                _searchTerm.isEmpty) ...[
              if (viewSwitcher != null) const SizedBox(height: 8),
              _FolderBreadcrumbs(
                stack: _folderStack,
                rootLabel: server.directoryLibraries.isNotEmpty
                    ? selectedRootView?.name
                    : null,
                onSelect: _navigateToBreadcrumb,
              ),
              const SizedBox(height: 8),
            ],
            if (searchVisible) ...[
              const SizedBox(height: 12),
              FTextField(
                key: const ValueKey('library-search'),
                control: .managed(controller: _searchController),
                hint: l.searchHint,
                textInputAction: TextInputAction.search,
                clearable: (value) => value.text.isNotEmpty,
                onSubmit: _search,
                // Blend into the page instead of drawing a filled card behind the
                // input; the default forui style fills it with the card color.
                style: .delta(color: .delta([.base(const Color(0x00000000))])),
              ),
              const SizedBox(height: 8),
            ],
            if (server.type.supportsLibraryGenreFilter &&
                _showFilters &&
                _searchTerm.isEmpty &&
                query != null)
              LibraryFilterPanel(
                key: ValueKey((
                  data.requireValue.client.server.id,
                  activeViewId,
                )),
                query: query,
                showAdvancedFilters: server.type.supportsLibraryOptions,
                onGenre: _selectGenre,
                onPlayed: (value) => _updateView(() => _isPlayed = value),
                onYear: (value) => _updateView(() => _selectedYear = value),
              ),
          ],
        ),
        slivers: data.when(
          data: (library) => _librarySlivers(context, library, activeViewId),
          loading: () => const [SliverToBoxAdapter(child: LoadingNotice())],
          error: (error, _) => [
            SliverToBoxAdapter(
              child: ErrorNotice(
                error,
                onRetry: () => ref.invalidate(libraryViewsProvider),
              ),
            ),
          ],
        ),
      ),
    );
    final page = withMobileHeader(content, toolbar: toolbar);
    if (!directoryBrowsing || _folderStack.isEmpty) return page;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _folderStack.isNotEmpty) {
          _navigateToBreadcrumb(_folderStack.length - 2);
        }
      },
      child: page,
    );
  }

  Future<void> _openMetadataScrapeDialog(
    LibraryData library, {
    String? libraryId,
    String? scopeLabel,
  }) => showMetadataBatchScrapeDialog(
    context,
    client: library.client,
    userId: library.userId,
    libraryId: libraryId,
    scopeLabel: scopeLabel,
  );

  bool _onScroll(ScrollNotification notification) {
    if (_searchTerm.isNotEmpty) return false;
    if (notification.metrics.axis != Axis.vertical) return false;
    if (notification.metrics.extentAfter > 480) return false;
    final data = ref.read(libraryViewsProvider);
    final library = data.value;
    if (data.isReloading || library == null || library.views.isEmpty) {
      return false;
    }
    final viewId = library.client.server.type.supportsDirectoryBrowsing &&
            _folderStack.isNotEmpty
        ? _folderStack.last.id
        : library.views.any((view) => view.id == _selectedViewId)
        ? _selectedViewId!
        : library.views.first.id;
    unawaited(
      ref
          .read(libraryItemsProvider(_query(library, viewId)).notifier)
          .loadMore(),
    );
    return false;
  }

  List<Widget> _librarySlivers(
    BuildContext context,
    LibraryData library,
    String? viewId,
  ) {
    if (_searchTerm.isNotEmpty) {
      return [
        _SearchGrid(
          client: library.client,
          term: _searchTerm,
          directoryMode: library.client.server.type.supportsDirectoryBrowsing,
          onTap: (item, posterUrl) => _openItem(context, item, posterUrl),
        ),
      ];
    }
    if (library.views.isEmpty || viewId == null) {
      return [const _LibraryEmptyState()];
    }
    return [
      _PagedGrid(
        query: _query(library, viewId),
        directoryMode: library.client.server.type.supportsDirectoryBrowsing,
        onTap: (item, posterUrl) => _openItem(context, item, posterUrl),
      ),
    ];
  }
}

class _LibraryViewSwitcher extends StatelessWidget {
  const _LibraryViewSwitcher({
    required this.views,
    required this.selectedId,
    required this.onSelect,
  });

  final List<MediaLibrary> views;
  final String selectedId;
  final ValueChanged<String> onSelect;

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
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: LayoutBuilder(
        builder: (context, constraints) => Container(
          key: const ValueKey('library-view-switcher'),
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
                  for (final view in views)
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: math.max(0, constraints.maxWidth - 2 * inset),
                      ),
                      child: FButton(
                        key: ValueKey('library-view-${view.id}'),
                        builder: responsiveButtonContent,
                        mainAxisSize: MainAxisSize.min,
                        size: .sm,
                        variant: .ghost,
                        style: buttonStyle,
                        selected: view.id == selectedId,
                        semanticsLabel: view.name,
                        onPress: () => onSelect(view.id),
                        child: Text(
                          view.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: view.id == selectedId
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

class _FolderBreadcrumbs extends StatelessWidget {
  const _FolderBreadcrumbs({
    required this.stack,
    required this.onSelect,
    this.rootLabel,
  });

  final List<({String id, String name})> stack;
  final ValueChanged<int> onSelect;
  final String? rootLabel;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final rootText = (rootLabel != null && rootLabel!.trim().isNotEmpty)
        ? rootLabel!.trim()
        : l.webdavRootFolder;
    return SizedBox(
      key: const ValueKey('webdav-breadcrumbs'),
      height: 36,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (stack.isNotEmpty) ...[
              FButton.icon(
                key: const ValueKey('webdav-up'),
                variant: .ghost,
                size: .sm,
                semanticsLabel: l.webdavParentFolder,
                onPress: () => onSelect(stack.length - 2),
                child: const Icon(FLucideIcons.arrowUp, size: 16),
              ),
              const SizedBox(width: 4),
            ],
            FBreadcrumb(
              children: [
                FBreadcrumbItem(
                  key: const ValueKey('webdav-crumb-root'),
                  current: stack.isEmpty,
                  onPress: stack.isEmpty ? null : () => onSelect(-1),
                  child: Text(rootText),
                ),
                for (var i = 0; i < stack.length; i++)
                  FBreadcrumbItem(
                    key: ValueKey('webdav-crumb-$i'),
                    current: i == stack.length - 1,
                    onPress: i == stack.length - 1 ? null : () => onSelect(i),
                    child: Text(stack[i].name),
                  ),
              ],
            ),
          ],
        ),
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
