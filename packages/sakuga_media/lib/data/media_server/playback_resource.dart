import 'playback_models.dart';

/// A playback URL and the resources registered for its lifetime.
///
/// Native clients open a private loopback proxy by default. A gateway can
/// instead register the upstream with its same-origin stream service.
abstract class PlaybackResource {
  String get url;
  Future<void> close();
}

abstract class WebDavPlaybackResource implements PlaybackResource {
  List<SubtitleSource> get subtitles;
}

typedef FnMoviePlaybackStarter = Future<PlaybackResource> Function({
  required Uri base,
  required Uri upstream,
  Uri? fallback,
  required String token,
});

typedef UgreenPlaybackStarter = Future<PlaybackResource> Function({
  required String baseUrl,
  required String fingerprint,
  required Uri upstream,
});

typedef WebDavSubtitleTarget = ({
  Uri uri,
  String title,
  String? language,
  String extension,
});

typedef WebDavPlaybackStarter = Future<WebDavPlaybackResource> Function({
  required Uri base,
  required Uri upstream,
  required String fileExtension,
  required List<WebDavSubtitleTarget> subtitles,
  required String username,
  required String password,
});

typedef OpenListSubtitleTarget = ({
  Uri uri,
  Map<String, String> headers,
  Uri? fallbackUri,
  String title,
  String? language,
  String extension,
});

typedef OpenListPlaybackStarter = Future<WebDavPlaybackResource> Function({
  required Uri base,
  required Uri upstream,
  required Map<String, String> upstreamHeaders,
  Uri? fallbackUpstream,
  required String fileExtension,
  required List<OpenListSubtitleTarget> subtitles,
  required String token,
});
