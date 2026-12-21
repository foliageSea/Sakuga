import '../../data/media_server/media_models.dart';
import '../../data/media_server/playback_models.dart';

/// Download stream quality preset for mobile offline caching.
enum DownloadQuality {
  original(
    id: 'original',
    height: null,
    bitrate: null,
    estimatedBytesPerHour: 1500 * 1024 * 1024,
  ),
  p1080(
    id: '1080p',
    height: 1080,
    bitrate: 8000000,
    estimatedBytesPerHour: 650 * 1024 * 1024,
  ),
  p720(
    id: '720p',
    height: 720,
    bitrate: 4000000,
    estimatedBytesPerHour: 320 * 1024 * 1024,
  ),
  p480(
    id: '480p',
    height: 480,
    bitrate: 1500000,
    estimatedBytesPerHour: 140 * 1024 * 1024,
  );

  const DownloadQuality({
    required this.id,
    required this.height,
    required this.bitrate,
    required this.estimatedBytesPerHour,
  });

  final String id;
  final int? height;
  final int? bitrate;

  /// Rough byte budget per hour of video used for pre-download storage checks.
  final int estimatedBytesPerHour;

  bool get isTranscoded => height != null;

  /// Rough byte estimate for [runtime], defaulting to 24 minutes for episodes
  /// and 100 minutes for movies when runtime metadata is missing.
  int estimateBytes({Duration? runtime, MediaType? type}) {
    final effective =
        runtime != null && runtime > Duration.zero
            ? runtime
            : type == MediaType.movie
                ? const Duration(minutes: 100)
                : const Duration(minutes: 24);
    final hours = effective.inSeconds / 3600.0;
    return (estimatedBytesPerHour * hours).round();
  }

  static DownloadQuality fromId(String? value) => values.firstWhere(
        (q) => q.id == value,
        orElse: () => DownloadQuality.original,
      );
}

enum DownloadStatus {
  queued,
  preparing,
  downloading,
  paused,
  pausedWaitingWifi,
  completed,
  failed;

  bool get isActive =>
      this == DownloadStatus.queued ||
      this == DownloadStatus.preparing ||
      this == DownloadStatus.downloading;

  bool get isInQueue => this != DownloadStatus.completed;

  static DownloadStatus fromName(String? name) => values.firstWhere(
        (s) => s.name == name,
        orElse: () => DownloadStatus.failed,
      );
}

enum DownloadAutoCleanMode {
  off,
  afterWatched,
  keepLatest3;

  static DownloadAutoCleanMode fromName(String? name) => values.firstWhere(
        (m) => m.name == name,
        orElse: () => DownloadAutoCleanMode.off,
      );
}

class OfflineSubtitleFile {
  const OfflineSubtitleFile({
    required this.fileName,
    this.index,
    this.title,
    this.language,
  });

  final String fileName;
  final int? index;
  final String? title;
  final String? language;

  Map<String, Object?> toJson() => {
        'fileName': fileName,
        'index': index,
        'title': title,
        'language': language,
      };

  static OfflineSubtitleFile fromJson(Map<String, dynamic> json) =>
      OfflineSubtitleFile(
        fileName: json['fileName'] as String? ?? '',
        index: (json['index'] as num?)?.toInt(),
        title: json['title'] as String?,
        language: json['language'] as String?,
      );
}

/// Serializable metadata snapshot of a [MediaItem] so offline browsing and
/// playback work completely without network access.
class OfflineMediaSnapshot {
  const OfflineMediaSnapshot({
    required this.id,
    required this.name,
    required this.type,
    this.seriesId,
    this.seriesName,
    this.seasonId,
    this.indexNumber,
    this.parentIndexNumber,
    this.runtimeTicks,
    this.overview,
    this.productionYear,
    this.communityRating,
    this.officialRating,
    this.genres = const [],
  });

  final String id;
  final String name;
  final MediaType type;
  final String? seriesId;
  final String? seriesName;
  final String? seasonId;
  final int? indexNumber;
  final int? parentIndexNumber;
  final int? runtimeTicks;
  final String? overview;
  final int? productionYear;
  final double? communityRating;
  final String? officialRating;
  final List<String> genres;

  Duration? get runtime =>
      runtimeTicks != null && runtimeTicks! > 0
          ? Duration(microseconds: runtimeTicks! ~/ 10)
          : null;

  factory OfflineMediaSnapshot.fromMediaItem(MediaItem item) =>
      OfflineMediaSnapshot(
        id: item.id,
        name: item.name,
        type: item.type,
        seriesId: item.seriesId,
        seriesName: item.seriesName,
        seasonId: item.seasonId,
        indexNumber: item.indexNumber,
        parentIndexNumber: item.parentIndexNumber,
        runtimeTicks:
            item.runtime != null ? item.runtime!.inMicroseconds * 10 : null,
        overview: item.overview,
        productionYear: item.productionYear,
        communityRating: item.communityRating,
        officialRating: item.officialRating,
        genres: item.genres,
      );

  MediaItem toMediaItem({
    Duration? playbackPosition,
    bool played = false,
    DateTime? lastPlayedAt,
    MediaImageResource? poster,
    MediaImageResource? seriesPoster,
  }) =>
      MediaItem(
        id: id,
        name: name,
        type: type,
        poster: poster,
        seriesPoster: seriesPoster,
        seriesId: seriesId,
        seriesName: seriesName,
        seasonId: seasonId,
        indexNumber: indexNumber,
        parentIndexNumber: parentIndexNumber,
        runtime: runtime,
        overview: overview,
        productionYear: productionYear,
        communityRating: communityRating,
        officialRating: officialRating,
        genres: genres,
        playbackPosition: playbackPosition,
        played: played,
        lastPlayedAt: lastPlayedAt,
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'type': type.name,
        'seriesId': seriesId,
        'seriesName': seriesName,
        'seasonId': seasonId,
        'indexNumber': indexNumber,
        'parentIndexNumber': parentIndexNumber,
        'runtimeTicks': runtimeTicks,
        'overview': overview,
        'productionYear': productionYear,
        'communityRating': communityRating,
        'officialRating': officialRating,
        'genres': genres,
      };

  static OfflineMediaSnapshot fromJson(Map<String, dynamic> json) =>
      OfflineMediaSnapshot(
        id: json['id'] as String? ?? '',
        name: json['name'] as String? ?? '',
        type: MediaType.values.firstWhere(
          (t) => t.name == json['type'],
          orElse: () => MediaType.unknown,
        ),
        seriesId: json['seriesId'] as String?,
        seriesName: json['seriesName'] as String?,
        seasonId: json['seasonId'] as String?,
        indexNumber: (json['indexNumber'] as num?)?.toInt(),
        parentIndexNumber: (json['parentIndexNumber'] as num?)?.toInt(),
        runtimeTicks: (json['runtimeTicks'] as num?)?.toInt(),
        overview: json['overview'] as String?,
        productionYear: (json['productionYear'] as num?)?.toInt(),
        communityRating: (json['communityRating'] as num?)?.toDouble(),
        officialRating: json['officialRating'] as String?,
        genres: [
          for (final g in (json['genres'] as List?) ?? const [])
            if (g is String) g,
        ],
      );
}

class DownloadRecord {
  const DownloadRecord({
    required this.id,
    required this.serverId,
    required this.userId,
    required this.itemId,
    required this.snapshot,
    required this.quality,
    required this.status,
    required this.createdAt,
    required this.updatedAt,
    this.seriesId,
    this.seasonId,
    this.audioStreamIndex,
    this.bytesDownloaded = 0,
    this.totalBytes = 0,
    this.speedBytesPerSec = 0,
    this.mediaFileName,
    this.posterFileName,
    this.thumbnailFileName,
    this.backdropFileName,
    this.subtitles = const [],
    this.errorMessage,
    this.allowCellularOnce = false,
  });

  static String buildId(String serverId, String userId, String itemId) =>
      '$serverId::$userId::$itemId';

  final String id;
  final String serverId;
  final String userId;
  final String itemId;
  final String? seriesId;
  final String? seasonId;
  final OfflineMediaSnapshot snapshot;
  final DownloadQuality quality;
  final int? audioStreamIndex;
  final DownloadStatus status;
  final int bytesDownloaded;
  final int totalBytes;

  /// Ephemeral transfer speed (not persisted).
  final double speedBytesPerSec;

  final String? mediaFileName;
  final String? posterFileName;
  final String? thumbnailFileName;
  final String? backdropFileName;
  final List<OfflineSubtitleFile> subtitles;
  final String? errorMessage;
  final DateTime createdAt;
  final DateTime updatedAt;
  final bool allowCellularOnce;

  double? get progress =>
      totalBytes > 0 ? (bytesDownloaded / totalBytes).clamp(0.0, 1.0) : null;

  bool get isCompleted => status == DownloadStatus.completed;

  DownloadRecord copyWith({
    DownloadQuality? quality,
    int? audioStreamIndex,
    DownloadStatus? status,
    int? bytesDownloaded,
    int? totalBytes,
    double? speedBytesPerSec,
    String? mediaFileName,
    String? posterFileName,
    String? thumbnailFileName,
    String? backdropFileName,
    List<OfflineSubtitleFile>? subtitles,
    String? errorMessage,
    bool clearError = false,
    DateTime? updatedAt,
    bool? allowCellularOnce,
  }) =>
      DownloadRecord(
        id: id,
        serverId: serverId,
        userId: userId,
        itemId: itemId,
        seriesId: seriesId,
        seasonId: seasonId,
        snapshot: snapshot,
        quality: quality ?? this.quality,
        audioStreamIndex: audioStreamIndex ?? this.audioStreamIndex,
        status: status ?? this.status,
        bytesDownloaded: bytesDownloaded ?? this.bytesDownloaded,
        totalBytes: totalBytes ?? this.totalBytes,
        speedBytesPerSec: speedBytesPerSec ?? this.speedBytesPerSec,
        mediaFileName: mediaFileName ?? this.mediaFileName,
        posterFileName: posterFileName ?? this.posterFileName,
        thumbnailFileName: thumbnailFileName ?? this.thumbnailFileName,
        backdropFileName: backdropFileName ?? this.backdropFileName,
        subtitles: subtitles ?? this.subtitles,
        errorMessage: clearError ? null : errorMessage ?? this.errorMessage,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        allowCellularOnce: allowCellularOnce ?? this.allowCellularOnce,
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'serverId': serverId,
        'userId': userId,
        'itemId': itemId,
        'seriesId': seriesId,
        'seasonId': seasonId,
        'snapshot': snapshot.toJson(),
        'quality': quality.id,
        'audioStreamIndex': audioStreamIndex,
        'status': status.name,
        'bytesDownloaded': bytesDownloaded,
        'totalBytes': totalBytes,
        'mediaFileName': mediaFileName,
        'posterFileName': posterFileName,
        'thumbnailFileName': thumbnailFileName,
        'backdropFileName': backdropFileName,
        'subtitles': [for (final s in subtitles) s.toJson()],
        'errorMessage': errorMessage,
        'createdAt': createdAt.toUtc().toIso8601String(),
        'updatedAt': updatedAt.toUtc().toIso8601String(),
        'allowCellularOnce': allowCellularOnce,
      };

  static DownloadRecord fromJson(Map<String, dynamic> json) => DownloadRecord(
        id: json['id'] as String? ?? '',
        serverId: json['serverId'] as String? ?? '',
        userId: json['userId'] as String? ?? '',
        itemId: json['itemId'] as String? ?? '',
        seriesId: json['seriesId'] as String?,
        seasonId: json['seasonId'] as String?,
        snapshot: OfflineMediaSnapshot.fromJson(
          (json['snapshot'] as Map?)?.cast<String, dynamic>() ?? const {},
        ),
        quality: DownloadQuality.fromId(json['quality'] as String?),
        audioStreamIndex: (json['audioStreamIndex'] as num?)?.toInt(),
        status: DownloadStatus.fromName(json['status'] as String?),
        bytesDownloaded: (json['bytesDownloaded'] as num?)?.toInt() ?? 0,
        totalBytes: (json['totalBytes'] as num?)?.toInt() ?? 0,
        mediaFileName: json['mediaFileName'] as String?,
        posterFileName: json['posterFileName'] as String?,
        thumbnailFileName: json['thumbnailFileName'] as String?,
        backdropFileName: json['backdropFileName'] as String?,
        subtitles: [
          for (final s in (json['subtitles'] as List?) ?? const [])
            if (s is Map) OfflineSubtitleFile.fromJson(s.cast<String, dynamic>()),
        ],
        errorMessage: json['errorMessage'] as String?,
        createdAt: DateTime.tryParse(json['createdAt'] as String? ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
        updatedAt: DateTime.tryParse(json['updatedAt'] as String? ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
        allowCellularOnce: json['allowCellularOnce'] as bool? ?? false,
      );
}

/// Resolved remote download descriptor produced by a [MediaServerClient].
class DownloadSource {
  const DownloadSource({
    required this.url,
    required this.headers,
    required this.isTranscoded,
    required this.supportsRange,
    required this.suggestedExtension,
    this.subtitles = const [],
    this.session,
    this.posterUrl,
    this.posterHeaders = const {},
    this.thumbnailUrl,
    this.thumbnailHeaders = const {},
    this.backdropUrl,
    this.backdropHeaders = const {},
  });

  final String url;
  final Map<String, String> headers;
  final bool isTranscoded;
  final bool supportsRange;
  final String suggestedExtension;
  final List<SubtitleSource> subtitles;
  final PlaybackSession? session;
  final String? posterUrl;
  final Map<String, String> posterHeaders;
  final String? thumbnailUrl;
  final Map<String, String> thumbnailHeaders;
  final String? backdropUrl;
  final Map<String, String> backdropHeaders;
}

/// Formats byte counts cleanly for mobile download badges and storage bars.
String formatByteSize(int bytes) {
  if (bytes <= 0) return '0 B';
  const kb = 1024;
  const mb = 1024 * kb;
  const gb = 1024 * mb;
  if (bytes >= gb) {
    return '${(bytes / gb).toStringAsFixed(bytes >= 10 * gb ? 1 : 2)} GB';
  }
  if (bytes >= mb) {
    return '${(bytes / mb).toStringAsFixed(bytes >= 100 * mb ? 0 : 1)} MB';
  }
  if (bytes >= kb) {
    return '${(bytes / kb).toStringAsFixed(0)} KB';
  }
  return '$bytes B';
}

String formatTransferSpeed(double bytesPerSecond) {
  if (bytesPerSecond <= 0) return '0 B/s';
  return '${formatByteSize(bytesPerSecond.round())}/s';
}
