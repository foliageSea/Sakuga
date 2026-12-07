/// A playback URL and the resources registered for its lifetime.
///
/// Native clients open a private loopback proxy by default. A gateway can
/// instead register the upstream with its same-origin stream service.
abstract class PlaybackResource {
  String get url;
  Future<void> close();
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
