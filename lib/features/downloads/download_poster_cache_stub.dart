import 'download_engine.dart';
import 'download_poster_cache.dart';

DownloadPosterCache createPlatformDownloadPosterCache() =>
    const _UnsupportedDownloadPosterCache();

class _UnsupportedDownloadPosterCache implements DownloadPosterCache {
  const _UnsupportedDownloadPosterCache();

  @override
  Future<String?> cachePoster({
    required String url,
    required Map<String, String> headers,
    required String itemDirectory,
    String fileName = 'poster.jpg',
    DownloadCancelToken? cancelToken,
  }) async =>
      null;
}
