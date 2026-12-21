import 'download_engine.dart';
import 'download_poster_cache_stub.dart'
    if (dart.library.io) 'download_poster_cache_io.dart' as impl;

/// Caches a remote poster image into a download item's local directory.
///
/// Implementations prefer reusing the shared artwork disk cache so posters
/// already viewed in the UI are copied locally without another network round
/// trip, and fall back to the artwork file service so all server protocols
/// (Jellyfin, Emby, fnOS Media, UGREEN, WebDAV) work uniformly.
abstract interface class DownloadPosterCache {
  /// Ensures [fileName] (default `poster.jpg`) exists in [itemDirectory] and
  /// returns its file name, or `null` when unavailable or cancelled.
  Future<String?> cachePoster({
    required String url,
    required Map<String, String> headers,
    required String itemDirectory,
    String fileName = 'poster.jpg',
    DownloadCancelToken? cancelToken,
  });
}

DownloadPosterCache createDefaultDownloadPosterCache() =>
    impl.createPlatformDownloadPosterCache();
