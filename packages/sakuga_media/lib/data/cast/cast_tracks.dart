import '../dlna/desktop_ffmpeg_models.dart';
import '../media_server/playback_models.dart';
import '../media_server/server_profile.dart';
import '../media_server/subtitle_language.dart';

int? defaultCastAudioIndex(List<PlaybackAudioTrack> tracks, int? activeIndex) =>
    activeIndex ?? tracks.firstOrNull?.index;

/// UI selection uses list positions. FFmpeg ordinals use container stream IDs.
SubtitleSource? selectedCastSubtitle(List<SubtitleSource> tracks, int? index) =>
    index != null && index >= 0 && index < tracks.length ? tracks[index] : null;

List<SubtitleSource> mergeCastSubtitles(
  List<SubtitleSource> primary,
  List<SubtitleSource> embedded,
) {
  if (embedded.isEmpty) return primary;
  final seen = primary.map((s) => s.index).whereType<int>().toSet();
  return [
    ...primary,
    for (final sub in embedded)
      if (sub.index == null || seen.add(sub.index!)) sub,
  ];
}

enum CastTranscodeMode { direct, remux, burnSubtitle }

/// MediaBrowser audio selection is negotiated upstream on the gateway.
/// Native clients prefer local processing and can disable embedded subtitles.
CastTranscodeMode castTranscodeMode({
  required bool gateway,
  required bool mediaBrowser,
  required int? selectedAudio,
  required int? defaultAudio,
  required SubtitleSource? subtitle,
  required List<SubtitleSource> subtitles,
}) {
  final audioChanged = selectedAudio != null && selectedAudio != defaultAudio;
  if (subtitle != null) {
    final burn =
        subtitle.embedded == true ||
        ((gateway || subtitle.embedded == false) &&
            isAssLikeSubtitle(subtitle)) ||
        (!gateway && mediaBrowser && subtitle.url.isNotEmpty);
    if (burn) return CastTranscodeMode.burnSubtitle;
  }
  if (gateway) {
    if (!mediaBrowser && defaultAudio != null && audioChanged) {
      return subtitle == null
          ? CastTranscodeMode.remux
          : CastTranscodeMode.burnSubtitle;
    }
  } else if (audioChanged ||
      (subtitle == null && subtitles.any((s) => s.embedded != false))) {
    return CastTranscodeMode.remux;
  }
  return CastTranscodeMode.direct;
}

/// Prefers Chinese tracks (simplified > generic > traditional), preferring SRT
/// within the same Chinese tier for broad DLNA renderer compatibility. Falls
/// back to the first SRT track when no Chinese track is present.
int? pickDefaultCastSubtitleIndex(List<SubtitleSource> subtitles) {
  if (subtitles.isEmpty) return null;
  int? bestChineseIndex;
  var bestChineseRank = -1;
  int? fallbackSrt;
  for (var i = 0; i < subtitles.length; i++) {
    final sub = subtitles[i];
    final codec = sub.codec?.trim().toLowerCase();
    final isSrt =
        codec == 'srt' ||
        codec == 'subrip' ||
        sub.url.toLowerCase().contains('.srt');
    final tier = chineseSubtitleTier(language: sub.language, title: sub.title);
    if (tier != null) {
      final rank = tier * 2 + (isSrt ? 1 : 0);
      if (rank > bestChineseRank) {
        bestChineseRank = rank;
        bestChineseIndex = i;
      }
    } else if (isSrt && fallbackSrt == null) {
      fallbackSrt = i;
    }
  }
  return bestChineseIndex ?? fallbackSrt;
}

/// Builds a Jellyfin/Emby stream URL overridden with a specific
/// `AudioStreamIndex` when the user chooses a non-default audio track during
/// DLNA casting.
Uri applyJellyfinEmbyAudioTrack(
  Uri baseUri, {
  required int? selectedAudioIndex,
  required int? defaultAudioIndex,
}) {
  if (selectedAudioIndex == null || selectedAudioIndex == defaultAudioIndex) {
    return baseUri;
  }
  if (!baseUri.path.contains('/Videos/') || !baseUri.path.endsWith('/stream')) {
    return baseUri;
  }
  final query = Map<String, String>.from(baseUri.queryParameters);
  query['static'] = 'false';
  query['VideoCodec'] = 'copy';
  query['AudioCodec'] = 'aac';
  query['AudioStreamIndex'] = '$selectedAudioIndex';
  return baseUri.replace(queryParameters: query);
}

/// Converts a Jellyfin/Emby ASS/SSA external subtitle URL (`.../Stream.ass`)
/// to SRT (`.../Stream.srt`) for broader DLNA TV/renderer compatibility.
String normalizeDlnaSubtitleUrl(
  String subtitleUrl, {
  required MediaServerType serverType,
}) {
  if (serverType != MediaServerType.jellyfin &&
      serverType != MediaServerType.emby) {
    return subtitleUrl;
  }
  final uri = Uri.tryParse(subtitleUrl);
  if (uri == null) return subtitleUrl;
  final match = RegExp(
    r'(/Subtitles/[^/]+(?:/[^/]+)?/Stream)\.(ass|ssa)$',
    caseSensitive: false,
  ).firstMatch(uri.path);
  if (match == null) return subtitleUrl;
  final newPath = '${uri.path.substring(0, match.start)}${match.group(1)}.srt';
  return uri.replace(path: newPath).toString();
}
