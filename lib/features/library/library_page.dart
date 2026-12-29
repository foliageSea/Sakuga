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

part 'library_grid_widgets.dart';
part 'library_navigation_widgets.dart';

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
      _selectedGenre = null;
      _isPlayed = null;
      _selectedYear = null;
      _folderStack.add((id: folder.id, name: folder.name));
    });
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }
  }

  void _navigateToBreadcrumb(int index) {
    setState(() {
      _selectedGenre = null;
      _isPlayed = null;
      _selectedYear = null;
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
    final server = library.client.server;
    final advanced = server.supportsLibraryOptions;
    return LibraryQuery(
      userId: library.userId,
      viewId: viewId,
      genre: server.supportsLibraryGenreFilter ? _selectedGenre : null,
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
          previous.isWebDavMetadataEnabled &&
          !next.isWebDavMetadataEnabled) {
        setState(() {
          _selectedGenre = null;
          _isPlayed = null;
          _selectedYear = null;
          _sort = MediaSort.name;
          _descending = false;
          _showFilters = false;
        });
        if (_scrollController.hasClients) _scrollController.jumpTo(0);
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
    final showFilters = server.supportsLibraryGenreFilter;
    final showSort = server.supportsLibraryOptions;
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
            if (server.supportsLibraryGenreFilter &&
                _showFilters &&
                _searchTerm.isEmpty &&
                query != null)
              LibraryFilterPanel(
                key: ValueKey((
                  data.requireValue.client.server.id,
                  activeViewId,
                )),
                query: query,
                showAdvancedFilters: server.supportsLibraryOptions,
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
