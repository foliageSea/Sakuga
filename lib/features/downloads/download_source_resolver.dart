import '../../data/media_server/media_models.dart';
import '../../data/media_server/media_server_client.dart';
import '../../data/media_server/playback_models.dart';
import '../../data/media_server/server_profile.dart';
import 'download_models.dart';

/// Phase 1: Jellyfin and Emby support both original direct download and
/// server-side progressive MP4 transcode download; FnMovie and UGREEN support
/// original direct stream caching only.
bool supportsTranscodeDownload(ServerProfile server) =>
    server.type == MediaServerType.jellyfin ||
    server.type == MediaServerType.emby;

/// Picks the preferred portrait poster for offline download cards:
/// episodes prefer their parent series poster (falling back to the episode
/// image), while movies and standalone items prefer their own poster.
MediaImageResource? preferredDownloadPoster(MediaItem item) =>
    item.type == MediaType.episode
        ? item.seriesPoster ?? item.poster
        : item.poster ?? item.seriesPoster;

/// Picks the episode's own 16:9 still/thumbnail when available.
MediaImageResource? preferredDownloadThumbnail(MediaItem item) =>
    item.type == MediaType.episode ? item.poster : null;

/// Picks the wide backdrop image when available.
MediaImageResource? preferredDownloadBackdrop(MediaItem item) => item.backdrop;

/// Resolves a direct or progressive-transcoded [DownloadSource] for [item].
Future<DownloadSource> resolveDownloadSource({
  required MediaServerClient client,
  required String userId,
  required MediaItem item,
  required DownloadQuality quality,
  int? audioStreamIndex,
}) async {
  final effectiveQuality =
      supportsTranscodeDownload(client.server) ? quality : DownloadQuality.original;
  var poster = preferredDownloadPoster(item);
  var thumbnail = preferredDownloadThumbnail(item);
  var backdrop = preferredDownloadBackdrop(item);
  final needsFreshItem =
      poster == null ||
      backdrop == null ||
      (item.type == MediaType.episode && thumbnail == null);
  if (needsFreshItem) {
    try {
      final fresh = await client.item(userId, item.id);
      poster ??= preferredDownloadPoster(fresh);
      thumbnail ??= preferredDownloadThumbnail(fresh);
      backdrop ??= preferredDownloadBackdrop(fresh);
    } catch (_) {
      // Non-fatal: continue downloading media even if artwork lookup fails.
    }
    if ((poster == null || backdrop == null) &&
        item.type == MediaType.episode &&
        item.seriesId != null &&
        item.seriesId!.isNotEmpty) {
      try {
        final series = await client.item(userId, item.seriesId!);
        poster ??= preferredDownloadPoster(series);
        backdrop ??= preferredDownloadBackdrop(series);
      } catch (_) {}
    }
  }

  // Always negotiate base playback info once to obtain mediaSourceId, headers,
  // and external subtitle URLs.
  final playback = await client.playbackSource(userId, item.id);

  if (!effectiveQuality.isTranscoded) {
    // Original direct stream.
    final ext = _inferExtension(playback.url) ?? 'mkv';
    return DownloadSource(
      url: playback.url,
      headers: playback.headers,
      isTranscoded: false,
      supportsRange: playback.playMethod != PlayMethod.transcode,
      suggestedExtension: ext,
      subtitles: playback.subtitles,
      session: playback.session,
      posterUrl: poster?.url(width: 600),
      posterHeaders: poster?.headers ?? const {},
      thumbnailUrl: thumbnail?.url(width: 600),
      thumbnailHeaders: thumbnail?.headers ?? const {},
      backdropUrl: backdrop?.url(width: 1280),
      backdropHeaders: backdrop?.headers ?? const {},
    );
  }

  // Jellyfin / Emby progressive single-file MP4 transcode stream.
  final base = Uri.parse(client.server.baseUrl);
  final transcodeUri = _buildProgressiveTranscodeUri(
    base: base,
    itemId: item.id,
    mediaSourceId: playback.mediaSourceId,
    quality: effectiveQuality,
    audioStreamIndex: audioStreamIndex ?? playback.activeAudioStreamIndex,
  );
  return DownloadSource(
    url: transcodeUri.toString(),
    headers: playback.headers,
    isTranscoded: true,
    supportsRange: false,
    suggestedExtension: 'mp4',
    subtitles: playback.subtitles,
    session: playback.session,
    posterUrl: poster?.url(width: 600),
    posterHeaders: poster?.headers ?? const {},
    thumbnailUrl: thumbnail?.url(width: 600),
    thumbnailHeaders: thumbnail?.headers ?? const {},
    backdropUrl: backdrop?.url(width: 1280),
    backdropHeaders: backdrop?.headers ?? const {},
  );
}

Uri _buildProgressiveTranscodeUri({
  required Uri base,
  required String itemId,
  required String? mediaSourceId,
  required DownloadQuality quality,
  required int? audioStreamIndex,
}) {
  final basePath = base.path.endsWith('/')
      ? base.path.substring(0, base.path.length - 1)
      : base.path;
  final query = <String, String>{
    'static': 'false',
    if (mediaSourceId != null && mediaSourceId.isNotEmpty)
      'mediaSourceId': mediaSourceId,
    'videoCodec': 'h264',
    'audioCodec': 'aac',
    'container': 'mp4',
    if (quality.height case final h?) 'maxHeight': '$h',
    if (quality.bitrate case final bps?) 'videoBitRate': '$bps',
    'audioBitRate': '192000',
    'audioChannels': '2',
    'transcodingMaxAudioChannels': '2',
    'copyTimestamps': 'true',
    if (audioStreamIndex != null) 'audioStreamIndex': '$audioStreamIndex',
  };
  return base.replace(
    path: '$basePath/Videos/${Uri.encodeComponent(itemId)}/stream.mp4',
    queryParameters: query,
  );
}

String? _inferExtension(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null || uri.pathSegments.isEmpty) return null;
  final last = uri.pathSegments.last.toLowerCase();
  for (final ext in const ['mkv', 'mp4', 'webm', 'mov', 'ts', 'm4v']) {
    if (last.endsWith('.$ext')) return ext;
  }
  return null;
}
