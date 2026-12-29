part of 'media_browser_client.dart';

extension _MediaBrowserLibrary on MediaBrowserClient {
  Future<List<MediaUser>> _usersImpl() async {
    if (!isConfigured) {
      throw const AppException(FailureKind.auth);
    }
    if (server.usesAccount) {
      final response = await _dio.get<Map<String, dynamic>>(
        '/Users/${Uri.encodeComponent(server.userId)}',
      );
      final user = _mapper.user(response.data ?? const {});
      return user.id.isEmpty ? const [] : [user];
    }
    final response = await _dio.get<List<dynamic>>('/Users');
    return (response.data ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(_mapper.user)
        .where((user) => user.id.isNotEmpty)
        .toList();
  }

  Future<List<MediaLibrary>> _viewsImpl(String userId) async {
    if (emby) {
      final response = await _dio.get<Map<String, dynamic>>(
        '/Users/$userId/Views',
      );
      return _parseViews(response.data);
    }
    try {
      final response = await _dio.get<Map<String, dynamic>>(
        '/UserViews',
        queryParameters: {'userId': userId},
      );
      return _parseViews(response.data);
    } on DioException catch (error) {
      if (error.response?.statusCode != 404) rethrow;
      final response = await _dio.get<Map<String, dynamic>>(
        '/Users/$userId/Views',
      );
      return _parseViews(response.data);
    }
  }

  Future<List<String>> _genresImpl(String userId, String parentId) async {
    final response = await _dio.get<Map<String, dynamic>>(
      '/Genres',
      queryParameters: {
        'UserId': userId,
        'ParentId': parentId,
        'Recursive': true,
        'IncludeItemTypes': 'Movie,Series,Episode,Video,MusicVideo',
      },
    );
    return (response.data?['Items'] as List? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map((item) => item['Name'])
        .whereType<String>()
        .toList();
  }

  Future<List<int>> _yearsImpl(String userId, String parentId) async {
    if (emby) {
      final response = await _dio.get<Map<String, dynamic>>(
        '/Years',
        queryParameters: {
          'userId': userId,
          'parentId': parentId,
          'recursive': true,
          'includeItemTypes': 'Movie,Series,Video,MusicVideo',
          'enableImages': false,
          'enableUserData': false,
          'sortBy': 'SortName',
          'sortOrder': 'Descending',
        },
      );
      return (response.data?['Items'] as List? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map((item) => int.tryParse(item['Name']?.toString() ?? ''))
          .whereType<int>()
          .where((year) => year > 0)
          .toSet()
          .toList()
        ..sort((a, b) => b.compareTo(a));
    }
    final response = await _dio.get<Map<String, dynamic>>(
      '/Items/Filters',
      queryParameters: {
        'userId': userId,
        'parentId': parentId,
        'includeItemTypes': 'Movie,Series,Video,MusicVideo',
      },
    );
    return (response.data?['Years'] as List? ?? const [])
        .whereType<int>()
        .where((year) => year > 0)
        .toSet()
        .toList()
      ..sort((a, b) => b.compareTo(a));
  }

  Future<MediaItemsPage> _itemsImpl(
    String userId,
    String parentId, {
    int startIndex = 0,
    int limit = 60,
    Set<MediaType> types = const {
      MediaType.movie,
      MediaType.series,
      MediaType.episode,
      MediaType.video,
      MediaType.musicVideo,
    },
    MediaSort sort = MediaSort.name,
    String? genre,
    bool? isPlayed,
    int? year,
    bool descending = false,
  }) async {
    final response = await _dio.get<Map<String, dynamic>>(
      emby ? '/Users/$userId/Items' : '/Items',
      queryParameters: {
        'userId': userId,
        'parentId': parentId,
        'recursive': true,
        'includeItemTypes': types.map(MediaBrowserMapper.itemType).join(','),
        if (genre != null && genre.isNotEmpty) 'Genres': genre,
        'isPlayed': ?isPlayed,
        'years': ?year,
        'sortBy': switch (sort) {
          MediaSort.name => 'SortName',
          MediaSort.random => 'Random',
          MediaSort.dateAdded => 'DateCreated',
          MediaSort.year => 'ProductionYear',
          MediaSort.rating => 'CommunityRating',
        },
        'sortOrder': descending ? 'Descending' : 'Ascending',
        'fields': MediaBrowserClient._itemFields,
        'enableImageTypes': MediaBrowserClient._itemImageTypes,
        'imageTypeLimit': 1,
        'startIndex': startIndex,
        'limit': limit,
      },
    );
    return _parseItemsPage(response.data);
  }

  Future<List<MediaItem>> _seasonsImpl(String userId, String seriesId) async {
    final response = await _dio.get<Map<String, dynamic>>(
      '/Shows/$seriesId/Seasons',
      queryParameters: {
        'userId': userId,
        'fields': MediaBrowserClient._itemFields,
        'enableImageTypes': MediaBrowserClient._itemImageTypes,
        'imageTypeLimit': 1,
      },
    );
    final seasons = _parseItems(response.data);
    seasons.sort((a, b) => (a.indexNumber ?? 0).compareTo(b.indexNumber ?? 0));
    return seasons;
  }

  Future<List<MediaItem>> _episodesImpl(
    String userId,
    String seriesId, {
    String? seasonId,
  }) async {
    final response = await _dio.get<Map<String, dynamic>>(
      '/Shows/$seriesId/Episodes',
      queryParameters: {
        'userId': userId,
        'seasonId': ?seasonId,
        'fields': MediaBrowserClient._itemFields,
        'enableImageTypes': MediaBrowserClient._itemImageTypes,
        'imageTypeLimit': 1,
      },
    );
    final episodes = _parseItems(response.data);
    episodes.sort((a, b) {
      final season = (a.parentIndexNumber ?? 0).compareTo(
        b.parentIndexNumber ?? 0,
      );
      return season != 0
          ? season
          : (a.indexNumber ?? 0).compareTo(b.indexNumber ?? 0);
    });
    return episodes;
  }

  Future<MediaItem> _itemImpl(String userId, String itemId) async {
    final response = await _dio.get<Map<String, dynamic>>(
      emby ? '/Users/$userId/Items/$itemId' : '/Items/$itemId',
      queryParameters: {
        'userId': userId,
        'fields':
            'Overview,Genres,People,Studios,ProviderIds,CommunityRating,'
            'OfficialRating,RunTimeTicks,PremiereDate,BackdropImageTags,'
            'Taglines,PrimaryImageAspectRatio,ImageTags,UserData,Chapters'
            '${emby ? '' : ',Trickplay'}',
        'enableImageTypes': MediaBrowserClient._itemImageTypes,
      },
    );
    return _mapper.item(response.data ?? const {});
  }

  Future<List<MediaItem>> _resumeImpl(String userId, {int limit = 12}) async {
    final response = await _dio.get<Map<String, dynamic>>(
      '/Users/$userId/Items/Resume',
      queryParameters: {
        'limit': limit,
        'fields': MediaBrowserClient._itemFields,
        'enableImageTypes': MediaBrowserClient._itemImageTypes,
        'imageTypeLimit': 1,
        'mediaTypes': 'Video',
      },
    );
    return _parseItems(response.data);
  }

  Future<List<MediaItem>> _latestImpl(String userId, {int limit = 12}) async {
    final response = await _dio.get<List<dynamic>>(
      '/Users/$userId/Items/Latest',
      queryParameters: {
        'limit': limit,
        'fields': MediaBrowserClient._itemFields,
        'enableImageTypes': MediaBrowserClient._itemImageTypes,
        'imageTypeLimit': 1,
      },
    );
    return (response.data ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(_mapper.item)
        .where((item) => item.id.isNotEmpty)
        .toList();
  }

  Future<List<MediaItem>> _randomItemsImpl(
    String userId, {
    int limit = 8,
  }) async {
    final response = await _dio.get<Map<String, dynamic>>(
      emby ? '/Users/$userId/Items' : '/Items',
      queryParameters: {
        'userId': userId,
        'recursive': true,
        'includeItemTypes': 'Movie,Series',
        'sortBy': 'Random',
        'fields':
            'Overview,Genres,OfficialRating,PremiereDate,'
            'BackdropImageTags,PrimaryImageAspectRatio,ImageTags,UserData,'
            'RunTimeTicks',
        'enableImageTypes': MediaBrowserClient._itemImageTypes,
        'imageTypeLimit': 1,
        'limit': limit,
      },
    );
    return _parseItems(response.data);
  }

  Future<List<MediaItem>> _searchImpl(
    String userId,
    String term, {
    int limit = 60,
  }) async {
    final trimmed = term.trim();
    if (trimmed.isEmpty || limit <= 0) return const [];
    if (!PinyinMatcher.isPinyinQuery(trimmed)) {
      return _serverSearch(userId, trimmed, limit: limit);
    }
    final results = await Future.wait([
      _serverSearch(userId, trimmed, limit: limit),
      _pinyinIndex
          .search(
            userId,
            trimmed,
            limit: limit,
            loader: () => _loadPinyinIndexItems(userId),
          )
          .catchError((_) => const <MediaItem>[]),
    ]);
    return mergeSearchResults(
      primary: results[0],
      secondary: results[1],
      limit: limit,
    );
  }

  Future<List<MediaItem>> _serverSearch(
    String userId,
    String term, {
    required int limit,
  }) async {
    final response = await _dio.get<Map<String, dynamic>>(
      emby ? '/Users/$userId/Items' : '/Items',
      queryParameters: {
        'userId': userId,
        'recursive': true,
        'searchTerm': term,
        'includeItemTypes': 'Movie,Series,Video',
        'sortBy': 'SortName',
        'sortOrder': 'Ascending',
        'fields': MediaBrowserClient._itemFields,
        'enableImageTypes': MediaBrowserClient._itemImageTypes,
        'imageTypeLimit': 1,
        'limit': limit,
      },
    );
    return _parseItems(response.data);
  }

  Future<List<MediaItem>> _loadPinyinIndexItems(String userId) async {
    const pageSize = 1000;
    final all = <MediaItem>[];
    var startIndex = 0;
    while (all.length < _pinyinIndex.maxItems) {
      final response = await _dio.get<Map<String, dynamic>>(
        emby ? '/Users/$userId/Items' : '/Items',
        queryParameters: {
          'userId': userId,
          'recursive': true,
          'includeItemTypes': 'Movie,Series,Video',
          'sortBy': 'SortName',
          'sortOrder': 'Ascending',
          'fields': MediaBrowserClient._itemFields,
          'enableImageTypes': MediaBrowserClient._itemImageTypes,
          'imageTypeLimit': 1,
          'startIndex': startIndex,
          'limit': pageSize,
        },
      );
      final page = _parseItemsPage(response.data);
      if (page.items.isEmpty) break;
      all.addAll(page.items);
      startIndex += page.items.length;
      if (startIndex >= (page.totalRecordCount ?? 0) ||
          page.items.length < pageSize) {
        break;
      }
    }
    return all;
  }

  List<MediaLibrary> _parseViews(Map<String, dynamic>? data) {
    final items = data?['Items'];
    if (items is! List) return const [];
    return items
        .whereType<Map<String, dynamic>>()
        .map(_mapper.library)
        .where((view) => view.id.isNotEmpty)
        .toList();
  }

  List<MediaItem> _parseItems(Map<String, dynamic>? data) {
    final items = data?['Items'];
    if (items is! List) return const [];
    return items
        .whereType<Map<String, dynamic>>()
        .map(_mapper.item)
        .where((item) => item.id.isNotEmpty)
        .toList();
  }

  MediaItemsPage _parseItemsPage(Map<String, dynamic>? data) {
    final items = _parseItems(data);
    final total = (data?['TotalRecordCount'] as num?)?.toInt() ?? 0;
    return MediaItemsPage(
      items: items,
      totalRecordCount: total < items.length ? items.length : total,
    );
  }

  Future<List<MediaSegment>> _mediaSegmentsImpl(
    String userId,
    String itemId,
  ) async {
    // Emby exposes intro/credits markers via Chapter.MarkerType on item().
    // Jellyfin 10.10+ exposes `/MediaSegments/{itemId}`.
    if (emby) return const [];
    try {
      final response = await _dio.get<Map<String, dynamic>>(
        '/MediaSegments/${Uri.encodeComponent(itemId)}',
        queryParameters: const {
          'includeSegmentTypes': 'Intro,Outro,Recap,Preview',
        },
        options: Options(
          connectTimeout: const Duration(seconds: 5),
          receiveTimeout: const Duration(seconds: 5),
        ),
      );
      final rawItems = response.data?['Items'];
      if (rawItems is! List) return const [];
      final segments = <MediaSegment>[];
      for (final entry in rawItems) {
        if (entry is! Map<String, dynamic>) continue;
        final typeName = (entry['Type'] as String?)?.trim().toLowerCase();
        final type = switch (typeName) {
          'intro' => MediaSegmentType.intro,
          'outro' => MediaSegmentType.outro,
          'recap' => MediaSegmentType.recap,
          'preview' => MediaSegmentType.preview,
          _ => null,
        };
        final startTicks = entry['StartTicks'];
        final endTicks = entry['EndTicks'];
        if (type == null || startTicks is! num || endTicks is! num) continue;
        final segment = MediaSegment(
          type: type,
          start: mediaBrowserDuration(startTicks.toInt()),
          end: mediaBrowserDuration(endTicks.toInt()),
          source: MediaSegmentSource.server,
        );
        if (segment.isValid) segments.add(segment);
      }
      segments.sort((a, b) => a.start.compareTo(b.start));
      return segments;
    } on DioException catch (error) {
      final status = error.response?.statusCode;
      if (status == 400 || status == 404 || status == 405 || status == 501) {
        return const [];
      }
      return const [];
    } catch (_) {
      return const [];
    }
  }
}
