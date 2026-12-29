import 'data/media_server/media_models.dart';

/// Explicit allowlist of data exchanged by the Web client and its gateway.
/// Upstream headers, URLs and adapter playback sessions are intentionally
/// never serialized. The caller must replace images with gateway URLs.
abstract final class GatewayCodec {
  static Map<String, Object> encodeUser(MediaUser value) => {
    'id': value.id,
    'name': value.name,
  };

  static MediaUser decodeUser(Map<String, dynamic> json) =>
      MediaUser(id: json['id'] as String, name: json['name'] as String);

  static Map<String, Object> encodeLibrary(MediaLibrary value) => {
    'id': value.id,
    'name': value.name,
    'type': value.type.name,
  };

  static MediaLibrary decodeLibrary(Map<String, dynamic> json) => MediaLibrary(
    id: json['id'] as String,
    name: json['name'] as String,
    type: MediaLibraryType.values.byName(json['type'] as String),
  );

  static Map<String, Object?> encodeItem(
    MediaItem value, {
    required String? Function(MediaImageResource) artworkUrl,
    String? Function(MediaImageResource)? bannerArtworkUrl,
  }) => {
    'id': value.id,
    'name': value.name,
    'type': value.type.name,
    'seriesId': value.seriesId,
    'seriesName': value.seriesName,
    'seasonId': value.seasonId,
    'indexNumber': value.indexNumber,
    'parentIndexNumber': value.parentIndexNumber,
    'played': value.played,
    'playbackPositionMs': value.playbackPosition?.inMilliseconds,
    'lastPlayedAt': value.lastPlayedAt?.toUtc().toIso8601String(),
    'reportedPlayedPercentage': value.reportedPlayedPercentage,
    'primaryImageAspectRatio': value.primaryImageAspectRatio,
    'overview': value.overview,
    'genres': value.genres,
    'studios': value.studios,
    'people': value.people.map((p) => _encodePerson(p, artworkUrl)).toList(),
    'officialRating': value.officialRating,
    'communityRating': value.communityRating,
    'productionYear': value.productionYear,
    'runtimeMs': value.runtime?.inMilliseconds,
    'childCount': value.childCount,
    'recursiveItemCount': value.recursiveItemCount,
    'poster': _encodeImage(
      value.poster,
      artworkUrl,
      largeArtworkUrl: value.backdrop == null ? bannerArtworkUrl : null,
    ),
    'seriesPoster': _encodeImage(value.seriesPoster, artworkUrl),
    'backdrop': _encodeImage(
      value.backdrop,
      artworkUrl,
      largeArtworkUrl: bannerArtworkUrl,
    ),
    'logo': _encodeImage(value.logo, artworkUrl),
    'chapters': value.chapters
        .map((chapter) => _encodeChapter(chapter, artworkUrl))
        .toList(),
    'trickplay': _encodeTrickplay(value.trickplay, artworkUrl),
    if (value.externalLinks.isNotEmpty)
      'externalLinks': value.externalLinks.map(_encodeExternalLink).toList(),
  };

  static MediaItem decodeItem(Map<String, dynamic> json) => MediaItem(
    id: json['id'] as String,
    name: json['name'] as String,
    type: MediaType.values.byName(json['type'] as String),
    seriesId: json['seriesId'] as String?,
    seriesName: json['seriesName'] as String?,
    seasonId: json['seasonId'] as String?,
    indexNumber: json['indexNumber'] as int?,
    parentIndexNumber: json['parentIndexNumber'] as int?,
    played: json['played'] as bool,
    playbackPosition: _duration(json['playbackPositionMs']),
    lastPlayedAt: _date(json['lastPlayedAt']),
    reportedPlayedPercentage: (json['reportedPlayedPercentage'] as num?)
        ?.toDouble(),
    primaryImageAspectRatio: (json['primaryImageAspectRatio'] as num?)
        ?.toDouble(),
    overview: json['overview'] as String?,
    genres: (json['genres'] as List).cast<String>(),
    studios: (json['studios'] as List).cast<String>(),
    people: _list(json['people'], _decodePerson),
    officialRating: json['officialRating'] as String?,
    communityRating: (json['communityRating'] as num?)?.toDouble(),
    productionYear: json['productionYear'] as int?,
    runtime: _duration(json['runtimeMs']),
    childCount: json['childCount'] as int?,
    recursiveItemCount: json['recursiveItemCount'] as int?,
    poster: _decodeImage(json['poster']),
    seriesPoster: _decodeImage(json['seriesPoster']),
    backdrop: _decodeImage(json['backdrop']),
    logo: _decodeImage(json['logo']),
    chapters: json['chapters'] == null
        ? const []
        : _list(json['chapters'], _decodeChapter),
    trickplay: _decodeTrickplay(json['trickplay']),
    externalLinks: json['externalLinks'] == null
        ? const []
        : _decodeExternalLinks(json['externalLinks']),
  );

  static Map<String, Object?> encodePage(
    MediaItemsPage value, {
    required String? Function(MediaImageResource) artworkUrl,
  }) => {
    'items': value.items
        .map((item) => encodeItem(item, artworkUrl: artworkUrl))
        .toList(),
    'totalRecordCount': value.totalRecordCount,
    'hasMore': value.hasMore,
    'nextStartIndex': value.nextStartIndex,
  };

  static MediaItemsPage decodePage(Map<String, dynamic> json) => MediaItemsPage(
    items: _list(json['items'], decodeItem),
    totalRecordCount: json['totalRecordCount'] as int?,
    hasMore: json['hasMore'] as bool?,
    nextStartIndex: json['nextStartIndex'] as int?,
  );

  static Map<String, Object?> _encodeExternalLink(MediaExternalLink value) => {
    'source': value.source.name,
    'url': value.url,
  };

  static List<MediaExternalLink> _decodeExternalLinks(Object? value) {
    if (value is! List) return const [];
    final links = <MediaExternalLink>[];
    for (final entry in value) {
      if (entry is! Map<String, dynamic>) continue;
      final sourceName = entry['source'];
      final url = entry['url'];
      if (sourceName is! String || url is! String) continue;
      final uri = Uri.tryParse(url);
      if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) continue;
      final MediaExternalLinkSource source;
      try {
        source = MediaExternalLinkSource.values.byName(sourceName);
      } on ArgumentError {
        continue;
      }
      links.add(MediaExternalLink(source: source, url: url));
    }
    return links;
  }

  static Map<String, Object?> _encodePerson(
    MediaPerson value,
    String? Function(MediaImageResource) artworkUrl,
  ) => {
    'id': value.id,
    'name': value.name,
    'role': value.role,
    'type': value.type,
    'image': _encodeImage(value.image, artworkUrl),
  };

  static MediaPerson _decodePerson(Map<String, dynamic> json) => MediaPerson(
    id: json['id'] as String,
    name: json['name'] as String,
    role: json['role'] as String,
    type: json['type'] as String,
    image: _decodeImage(json['image']),
  );

  static Map<String, Object?> _encodeChapter(
    MediaChapter value,
    String? Function(MediaImageResource) artworkUrl,
  ) => {
    'startPositionMs': value.startPosition.inMilliseconds,
    'name': value.name,
    'image': _encodeImage(value.image, artworkUrl),
    if (value.markerType != null && value.markerType!.isNotEmpty)
      'markerType': value.markerType,
  };

  static MediaChapter _decodeChapter(Map<String, dynamic> json) => MediaChapter(
    startPosition: Duration(milliseconds: json['startPositionMs'] as int),
    name: json['name'] as String,
    image: _decodeImage(json['image']),
    markerType: json['markerType'] as String?,
  );

  static Map<String, Object?> encodeSegment(MediaSegment value) => {
    'type': value.type.name,
    'startMs': value.start.inMilliseconds,
    'endMs': value.end.inMilliseconds,
    'source': value.source.name,
  };

  static MediaSegment? decodeSegment(Map<String, dynamic> json) {
    final typeName = json['type'];
    final startMs = json['startMs'];
    final endMs = json['endMs'];
    final sourceName = json['source'];
    if (typeName is! String || startMs is! int || endMs is! int) return null;
    final type = MediaSegmentType.values
        .where((v) => v.name == typeName)
        .firstOrNull;
    if (type == null) return null;
    final source = sourceName is String
        ? (MediaSegmentSource.values
                  .where((v) => v.name == sourceName)
                  .firstOrNull ??
              MediaSegmentSource.server)
        : MediaSegmentSource.server;
    final seg = MediaSegment(
      type: type,
      start: Duration(milliseconds: startMs),
      end: Duration(milliseconds: endMs),
      source: source,
    );
    return seg.isValid ? seg : null;
  }

  static Map<String, Object?>? _encodeTrickplay(
    MediaTrickplayInfo? value,
    String? Function(MediaImageResource) artworkUrl,
  ) {
    if (value == null || !value.isValid) return null;
    final tiles = <Map<String, String>>[];
    for (final tile in value.tiles) {
      final encoded = _encodeImage(tile, artworkUrl);
      if (encoded == null) return null;
      tiles.add(encoded);
    }
    return {
      'width': value.width,
      'height': value.height,
      'tileWidth': value.tileWidth,
      'tileHeight': value.tileHeight,
      'thumbnailCount': value.thumbnailCount,
      'intervalMs': value.interval.inMilliseconds,
      'tiles': tiles,
    };
  }

  static MediaTrickplayInfo? _decodeTrickplay(Object? value) {
    if (value == null) return null;
    final json = value as Map<String, dynamic>;
    final tiles = (json['tiles'] as List)
        .map(_decodeImage)
        .whereType<MediaImageResource>()
        .toList();
    final info = MediaTrickplayInfo(
      width: json['width'] as int,
      height: json['height'] as int,
      tileWidth: json['tileWidth'] as int,
      tileHeight: json['tileHeight'] as int,
      thumbnailCount: json['thumbnailCount'] as int,
      interval: Duration(milliseconds: json['intervalMs'] as int),
      tiles: tiles,
    );
    return info.isValid ? info : null;
  }

  static Map<String, String>? _encodeImage(
    MediaImageResource? artwork,
    String? Function(MediaImageResource) artworkUrl, {
    String? Function(MediaImageResource)? largeArtworkUrl,
  }) {
    if (artwork == null) return null;
    final url = artworkUrl(artwork);
    if (url == null) return null;
    final large = largeArtworkUrl?.call(artwork);
    // Native cache keys may contain an upstream URL or a credential.
    return {
      'url': mediaPath(url),
      'cacheKey': url,
      if (large != null && large != url) 'largeUrl': mediaPath(large),
    };
  }

  static MediaImageResource? _decodeImage(Object? value) {
    if (value == null) return null;
    final json = value as Map<String, dynamic>;
    final url = mediaPath(json['url'] as String);
    final large = json['largeUrl'] as String?;
    return MediaImageResource(
      urlTemplate: url,
      cacheKey: url,
      largeUrl: large == null ? null : mediaPath(large),
    );
  }

  /// Only resource addresses below the gateway's reserved media route can
  /// reach HTML media elements and image renderers.
  static String mediaPath(String path) {
    final uri = Uri.tryParse(path);
    if (!path.startsWith('/media/') ||
        uri == null ||
        uri.hasAuthority ||
        uri.hasScheme ||
        uri.hasFragment ||
        !uri.path.startsWith('/media/') ||
        path.contains('\\') ||
        path.contains(RegExp(r'[\x00-\x20\x7f]')) ||
        uri.pathSegments.any(
          (part) =>
              part == '.' ||
              part == '..' ||
              part.contains('/') ||
              part.contains('\\'),
        )) {
      throw const FormatException('Invalid gateway resource path');
    }
    return path;
  }

  static Duration? _duration(Object? value) =>
      value == null ? null : Duration(milliseconds: value as int);

  static DateTime? _date(Object? value) =>
      value == null ? null : DateTime.parse(value as String).toUtc();

  static List<T> _list<T>(
    Object? value,
    T Function(Map<String, dynamic>) decode,
  ) => (value as List).cast<Map<String, dynamic>>().map(decode).toList();
}
