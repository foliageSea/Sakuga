export 'media_segments.dart';

enum MediaType {
  movie,
  series,
  season,
  episode,
  video,
  musicVideo,
  folder,
  unknown,
}

enum MediaLibraryType { movies, tvShows, musicVideos, homeVideos, unknown }

enum MediaSort { name, random, dateAdded, year, rating }

enum MediaExternalLinkSource { tmdb, bangumi }

class MediaExternalLink {
  const MediaExternalLink({required this.source, required this.url});

  final MediaExternalLinkSource source;
  final String url;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MediaExternalLink && source == other.source && url == other.url;

  @override
  int get hashCode => Object.hash(source, url);
}

class MediaUser {
  const MediaUser({required this.id, required this.name});
  final String id;
  final String name;
}

class MediaLibrary {
  const MediaLibrary({
    required this.id,
    required this.name,
    this.type = MediaLibraryType.unknown,
  });
  final String id;
  final String name;
  final MediaLibraryType type;
  bool get isTvShows => type == MediaLibraryType.tvShows;
}

/// A server-resolved image. The template may contain `{width}`.
class MediaImageResource {
  const MediaImageResource({
    required this.urlTemplate,
    required this.cacheKey,
    this.headers = const {},
    this.largeUrl,
  });
  final String urlTemplate;
  final String cacheKey;
  final Map<String, String> headers;

  /// Optional pre-sized large variant, e.g. an opaque gateway banner URL.
  final String? largeUrl;

  String url({int width = 600}) =>
      (width > 600 ? largeUrl ?? urlTemplate : urlTemplate).replaceAll(
        '{width}',
        width.toString(),
      );
}

class MediaPerson {
  const MediaPerson({
    required this.id,
    required this.name,
    required this.role,
    required this.type,
    this.image,
  });
  final String id;
  final String name;
  final String role;
  final String type;

  /// Headshot artwork, when the server has one.
  final MediaImageResource? image;
}

class MediaChapter {
  const MediaChapter({
    required this.startPosition,
    required this.name,
    this.image,
    this.markerType,
  });

  final Duration startPosition;
  final String name;
  final MediaImageResource? image;

  /// Optional server marker type (e.g. Emby `IntroStart`, `IntroEnd`,
  /// `CreditsStart`).
  final String? markerType;
}

class TrickplayFrame {
  const TrickplayFrame({
    required this.tileIndex,
    required this.tile,
    required this.col,
    required this.row,
    required this.tileWidth,
    required this.tileHeight,
    required this.width,
    required this.height,
  });

  final int tileIndex;
  final MediaImageResource tile;
  final int col;
  final int row;
  final int tileWidth;
  final int tileHeight;
  final int width;
  final int height;
}

class MediaTrickplayInfo {
  const MediaTrickplayInfo({
    required this.width,
    required this.height,
    required this.tileWidth,
    required this.tileHeight,
    required this.thumbnailCount,
    required this.interval,
    required this.tiles,
  });

  final int width;
  final int height;
  final int tileWidth;
  final int tileHeight;
  final int thumbnailCount;
  final Duration interval;
  final List<MediaImageResource> tiles;

  int get thumbnailsPerTile => tileWidth * tileHeight;

  double get aspectRatio => width > 0 && height > 0 ? width / height : 16 / 9;

  bool get isValid =>
      width > 0 &&
      height > 0 &&
      tileWidth > 0 &&
      tileHeight > 0 &&
      thumbnailCount > 0 &&
      interval > Duration.zero &&
      tiles.isNotEmpty;

  TrickplayFrame? frameAt(Duration position) {
    if (!isValid) return null;
    final perTile = thumbnailsPerTile;
    final rawIndex = position <= Duration.zero
        ? 0
        : position.inMilliseconds ~/ interval.inMilliseconds;
    final index = rawIndex.clamp(0, thumbnailCount - 1);
    final tileIndex = index ~/ perTile;
    if (tileIndex < 0 || tileIndex >= tiles.length) return null;
    final offsetInTile = index % perTile;
    return TrickplayFrame(
      tileIndex: tileIndex,
      tile: tiles[tileIndex],
      col: offsetInTile % tileWidth,
      row: offsetInTile ~/ tileWidth,
      tileWidth: tileWidth,
      tileHeight: tileHeight,
      width: width,
      height: height,
    );
  }

  List<MediaImageResource> adjacentTiles(int tileIndex) => [
    if (tileIndex - 1 >= 0 && tileIndex - 1 < tiles.length)
      tiles[tileIndex - 1],
    if (tileIndex + 1 >= 0 && tileIndex + 1 < tiles.length)
      tiles[tileIndex + 1],
  ];
}

/// Returns the index of the active chapter for [position], or -1 if none starts
/// at or before [position]. Assumes [chapters] are sorted by [MediaChapter.startPosition].
int chapterIndexAt(List<MediaChapter> chapters, Duration position) {
  if (chapters.isEmpty) return -1;
  var result = -1;
  for (var i = 0; i < chapters.length; i++) {
    if (chapters[i].startPosition <= position) {
      result = i;
    } else {
      break;
    }
  }
  return result;
}

/// Returns the active chapter for [position], or null if none starts at or
/// before [position].
MediaChapter? chapterAt(List<MediaChapter> chapters, Duration position) {
  final index = chapterIndexAt(chapters, position);
  return index >= 0 ? chapters[index] : null;
}

class MediaItem {
  const MediaItem({
    required this.id,
    required this.name,
    required this.type,
    this.poster,
    this.seriesPoster,
    this.backdrop,
    this.logo,
    this.seriesId,
    this.seriesName,
    this.seasonId,
    this.indexNumber,
    this.parentIndexNumber,
    this.played = false,
    this.playbackPosition,
    this.lastPlayedAt,
    this.reportedPlayedPercentage,
    this.primaryImageAspectRatio,
    this.overview,
    this.genres = const [],
    this.studios = const [],
    this.people = const [],
    this.officialRating,
    this.communityRating,
    this.productionYear,
    this.runtime,
    this.childCount,
    this.recursiveItemCount,
    this.chapters = const [],
    this.trickplay,
    this.externalLinks = const [],
  });

  final String id;
  final String name;
  final MediaType type;
  final MediaImageResource? poster;
  final MediaImageResource? seriesPoster;
  final MediaImageResource? backdrop;
  final MediaImageResource? logo;
  final String? seriesId;
  final String? seriesName;
  final String? seasonId;
  final int? indexNumber;
  final int? parentIndexNumber;
  final bool played;
  final Duration? playbackPosition;
  final DateTime? lastPlayedAt;
  final double? reportedPlayedPercentage;
  final double? primaryImageAspectRatio;
  final String? overview;
  final List<String> genres;
  final List<String> studios;
  final List<MediaPerson> people;
  final String? officialRating;
  final double? communityRating;
  final int? productionYear;
  final Duration? runtime;
  final int? childCount;
  final int? recursiveItemCount;
  final List<MediaChapter> chapters;
  final MediaTrickplayInfo? trickplay;
  final List<MediaExternalLink> externalLinks;

  bool get isSeries => type == MediaType.series;
  bool get isEpisode => type == MediaType.episode;
  bool get isFolder => type == MediaType.folder;

  double? get playedPercentage {
    if (reportedPlayedPercentage != null) return reportedPlayedPercentage;
    final position = playbackPosition?.inMicroseconds;
    final duration = runtime?.inMicroseconds;
    if (position != null && position > 0 && duration != null && duration > 0) {
      return (position * 100 / duration).clamp(0.0, 100.0);
    }
    return null;
  }

  double? get progressFraction {
    if (isSeries && played) return null;
    final percentage = playedPercentage;
    if (percentage == null || percentage <= 0) return null;
    return (percentage / 100).clamp(0.0, 1.0);
  }

  MediaItem withPlaybackPosition(Duration position, {bool? played}) {
    final completed = played == true || position <= Duration.zero;
    return MediaItem(
      id: id,
      name: name,
      type: type,
      poster: poster,
      seriesPoster: seriesPoster,
      backdrop: backdrop,
      logo: logo,
      seriesId: seriesId,
      seriesName: seriesName,
      seasonId: seasonId,
      indexNumber: indexNumber,
      parentIndexNumber: parentIndexNumber,
      played: played ?? (completed ? true : this.played),
      playbackPosition: completed ? Duration.zero : position,
      lastPlayedAt: lastPlayedAt,
      primaryImageAspectRatio: primaryImageAspectRatio,
      overview: overview,
      genres: genres,
      studios: studios,
      people: people,
      officialRating: officialRating,
      communityRating: communityRating,
      productionYear: productionYear,
      runtime: runtime,
      childCount: childCount,
      recursiveItemCount: recursiveItemCount,
      chapters: chapters,
      trickplay: trickplay,
      externalLinks: externalLinks,
    );
  }

  String get displayTitle => isEpisode ? (seriesName ?? name) : name;
  String? get displaySubtitle {
    if (!isEpisode) return null;
    final code = episodeCode;
    return code == null ? name : '$code · $name';
  }

  String? get episodeCode {
    final episode = indexNumber;
    if (episode == null) return null;
    final season = parentIndexNumber;
    final padded = episode.toString().padLeft(2, '0');
    return season == null
        ? 'E$padded'
        : 'S${season.toString().padLeft(2, '0')}E$padded';
  }

  double get thumbnailAspectRatio => _aspectRatio(16 / 9);
  double get posterAspectRatio => _aspectRatio(2 / 3);
  double _aspectRatio(double fallback) {
    final ratio = primaryImageAspectRatio;
    return ratio == null || ratio < 0.5 || ratio > 3 ? fallback : ratio;
  }
}

class MediaItemsPage {
  const MediaItemsPage({
    required this.items,
    required this.totalRecordCount,
    this.hasMore,
    this.nextStartIndex,
  });
  final List<MediaItem> items;
  final int? totalRecordCount;

  /// Some servers return page-based cursors with a different number of raw
  /// rows than visible results. Null preserves the standard offset behavior.
  final bool? hasMore;
  final int? nextStartIndex;
}
