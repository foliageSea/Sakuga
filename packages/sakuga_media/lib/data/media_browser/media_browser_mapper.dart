import '../media_server/media_models.dart';

Duration mediaBrowserDuration(int ticks) => Duration(microseconds: ticks ~/ 10);
int mediaBrowserTicks(Duration duration) => duration.inMicroseconds * 10;

class MediaBrowserMapper {
  const MediaBrowserMapper({
    required this.baseUrl,
    required this.headers,
    this.backdropKind = 'Backdrop/0',
  });
  final String baseUrl;
  final Map<String, String> headers;
  final String backdropKind;

  MediaUser user(Map<String, dynamic> json) => MediaUser(
    id: json['Id'] as String? ?? '',
    name: json['Name'] as String? ?? '',
  );
  MediaLibrary library(Map<String, dynamic> json) => MediaLibrary(
    id: json['Id'] as String? ?? '',
    name: json['Name'] as String? ?? '',
    type: switch (json['CollectionType']) {
      'movies' => MediaLibraryType.movies,
      'tvshows' => MediaLibraryType.tvShows,
      'musicvideos' => MediaLibraryType.musicVideos,
      'homevideos' => MediaLibraryType.homeVideos,
      _ => MediaLibraryType.unknown,
    },
  );

  static String itemType(MediaType type) => switch (type) {
    MediaType.movie => 'Movie',
    MediaType.series => 'Series',
    MediaType.season => 'Season',
    MediaType.episode => 'Episode',
    MediaType.video => 'Video',
    MediaType.musicVideo => 'MusicVideo',
    MediaType.folder => 'Folder',
    MediaType.unknown => 'Unknown',
  };

  MediaItem item(Map<String, dynamic> json) {
    final userData = json['UserData'] as Map<String, dynamic>? ?? const {};
    final id = json['Id'] as String? ?? '';
    final tags = json['ImageTags'] as Map? ?? const {};
    MediaImageResource? poster = _image(id, tags['Primary']);
    poster ??= _image(
      json['ParentPrimaryImageItemId'],
      json['ParentPrimaryImageTag'],
    );
    poster ??= _image(json['SeriesId'], json['SeriesPrimaryImageTag']);
    final backdrops = json['BackdropImageTags'] as List? ?? const [];
    return MediaItem(
      id: id,
      name: json['Name'] as String? ?? '',
      type: MediaType.values.firstWhere(
        (type) => itemType(type) == json['Type'],
        orElse: () => MediaType.unknown,
      ),
      poster: poster,
      seriesPoster: _image(json['SeriesId'], json['SeriesPrimaryImageTag']),
      backdrop: backdrops.isEmpty
          ? null
          : _image(id, backdrops.first, kind: backdropKind),
      logo:
          _image(id, tags['Logo'], kind: 'Logo') ??
          _image(
            json['ParentLogoItemId'],
            json['ParentLogoImageTag'],
            kind: 'Logo',
          ),
      seriesId: json['SeriesId'] as String?,
      seriesName: json['SeriesName'] as String?,
      seasonId: json['SeasonId'] as String?,
      indexNumber: (json['IndexNumber'] as num?)?.toInt(),
      parentIndexNumber: (json['ParentIndexNumber'] as num?)?.toInt(),
      played: userData['Played'] == true,
      playbackPosition: _duration(userData['PlaybackPositionTicks']),
      lastPlayedAt: switch (userData['LastPlayedDate']) {
        final String date => DateTime.tryParse(date),
        _ => null,
      },
      reportedPlayedPercentage: (userData['PlayedPercentage'] as num?)
          ?.toDouble(),
      primaryImageAspectRatio: (json['PrimaryImageAspectRatio'] as num?)
          ?.toDouble(),
      overview: json['Overview'] as String?,
      genres: (json['Genres'] as List? ?? const []).cast<String>(),
      studios: (json['Studios'] as List? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map((studio) => studio['Name'] as String? ?? '')
          .where((name) => name.isNotEmpty)
          .toList(),
      people: (json['People'] as List? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(
            (person) => MediaPerson(
              id: person['Id'] as String? ?? '',
              name: person['Name'] as String? ?? '',
              role: person['Role'] as String? ?? '',
              type: person['Type'] as String? ?? '',
              image: _image(person['Id'], person['PrimaryImageTag']),
            ),
          )
          .where((person) => person.name.isNotEmpty)
          .toList(),
      officialRating: json['OfficialRating'] as String?,
      communityRating: (json['CommunityRating'] as num?)?.toDouble(),
      productionYear: (json['ProductionYear'] as num?)?.toInt(),
      runtime: _duration(json['RunTimeTicks']),
      childCount: (json['ChildCount'] as num?)?.toInt(),
      recursiveItemCount: (json['RecursiveItemCount'] as num?)?.toInt(),
      chapters: _chapters(id, json['Chapters']),
      trickplay: _trickplay(id, json['Trickplay']),
    );
  }

  List<MediaChapter> _chapters(String itemId, Object? raw) {
    if (raw is! List || raw.isEmpty) return const [];
    final parsed = <MediaChapter>[];
    for (var i = 0; i < raw.length; i++) {
      final entry = raw[i];
      if (entry is! Map<String, dynamic>) continue;
      final ticks = entry['StartPositionTicks'];
      if (ticks is! num || ticks < 0) continue;
      final name = (entry['Name'] as String? ?? '').trim();
      final markerType = (entry['MarkerType'] as String?)?.trim();
      parsed.add(
        MediaChapter(
          startPosition: mediaBrowserDuration(ticks.toInt()),
          name: name,
          image: _image(itemId, entry['ImageTag'], kind: 'Chapter/$i'),
          markerType: markerType == null || markerType.isEmpty
              ? null
              : markerType,
        ),
      );
    }
    parsed.sort((a, b) => a.startPosition.compareTo(b.startPosition));
    return parsed;
  }

  MediaTrickplayInfo? _trickplay(String itemId, Object? raw) {
    if (itemId.isEmpty || raw is! Map || raw.isEmpty) return null;
    // Jellyfin 10.9+ returns { mediaSourceId: { width: { Width, Height, ... } } }.
    // Also accept a flat { width: { Width, Height, ... } } map defensively.
    String? mediaSourceId;
    Map<dynamic, dynamic>? resolutions;
    for (final entry in raw.entries) {
      final value = entry.value;
      if (value is! Map || value.isEmpty) continue;
      if (value.containsKey('Width') && value.containsKey('ThumbnailCount')) {
        resolutions = raw;
        break;
      }
      final nested = value.values.whereType<Map>();
      if (nested.any(
        (item) =>
            item.containsKey('Width') && item.containsKey('ThumbnailCount'),
      )) {
        mediaSourceId = entry.key?.toString();
        resolutions = value;
        break;
      }
    }
    if (resolutions == null) return null;

    Map<dynamic, dynamic>? chosen;
    int? chosenWidth;
    for (final entry in resolutions.entries) {
      final info = entry.value;
      if (info is! Map) continue;
      final width = (info['Width'] as num?)?.toInt();
      final height = (info['Height'] as num?)?.toInt();
      final tileWidth = (info['TileWidth'] as num?)?.toInt();
      final tileHeight = (info['TileHeight'] as num?)?.toInt();
      final count = (info['ThumbnailCount'] as num?)?.toInt();
      final intervalMs = (info['Interval'] as num?)?.toInt();
      if (width == null ||
          width <= 0 ||
          height == null ||
          height <= 0 ||
          tileWidth == null ||
          tileWidth <= 0 ||
          tileHeight == null ||
          tileHeight <= 0 ||
          count == null ||
          count <= 0 ||
          intervalMs == null ||
          intervalMs <= 0) {
        continue;
      }
      if (chosen == null ||
          _preferTrickplayWidth(width, chosenWidth!)) {
        chosen = info;
        chosenWidth = width;
      }
    }
    if (chosen == null || chosenWidth == null) return null;

    final height = (chosen['Height'] as num).toInt();
    final tileWidth = (chosen['TileWidth'] as num).toInt();
    final tileHeight = (chosen['TileHeight'] as num).toInt();
    final count = (chosen['ThumbnailCount'] as num).toInt();
    final intervalMs = (chosen['Interval'] as num).toInt();
    final perTile = tileWidth * tileHeight;
    final tileCount = ((count + perTile - 1) ~/ perTile).clamp(0, 256);
    if (tileCount <= 0) return null;

    final root = baseUrl.replaceFirst(RegExp(r'/+$'), '');
    final encodedId = Uri.encodeComponent(itemId);
    final query = mediaSourceId != null && mediaSourceId.isNotEmpty
        ? '?mediaSourceId=${Uri.encodeQueryComponent(mediaSourceId)}'
        : '';
    final tiles = [
      for (var index = 0; index < tileCount; index++)
        MediaImageResource(
          urlTemplate:
              '$root/Videos/$encodedId/Trickplay/$chosenWidth/$index.jpg$query',
          cacheKey:
              '$root/Videos/$encodedId/Trickplay/$chosenWidth/$index.jpg$query',
          headers: headers,
        ),
    ];
    return MediaTrickplayInfo(
      width: chosenWidth,
      height: height,
      tileWidth: tileWidth,
      tileHeight: tileHeight,
      thumbnailCount: count,
      interval: Duration(milliseconds: intervalMs),
      tiles: tiles,
    );
  }

  static bool _preferTrickplayWidth(int candidate, int current) {
    const target = 320;
    final candidateDist = (candidate - target).abs();
    final currentDist = (current - target).abs();
    if (candidateDist != currentDist) return candidateDist < currentDist;
    return candidate > current;
  }

  Duration? _duration(Object? value) =>
      value is num ? mediaBrowserDuration(value.toInt()) : null;

  MediaImageResource? _image(
    Object? id,
    Object? tag, {
    String kind = 'Primary',
  }) {
    if (id is! String || id.isEmpty || tag is! String || tag.isEmpty) {
      return null;
    }
    final url =
        '${baseUrl.replaceFirst(RegExp(r'/+$'), '')}/Items/${Uri.encodeComponent(id)}/Images/$kind';
    // PNG preserves the transparent background of title artwork.
    final format = kind == 'Logo' ? '&format=Png' : '';
    return MediaImageResource(
      urlTemplate:
          '$url?maxWidth={width}&tag=${Uri.encodeQueryComponent(tag)}$format',
      cacheKey: '$url?tag=${Uri.encodeQueryComponent(tag)}$format',
      headers: headers,
    );
  }
}
