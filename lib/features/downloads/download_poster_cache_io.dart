import 'dart:io';

import 'package:flutter_cache_manager/flutter_cache_manager.dart';

import '../../core/images/artwork_cache.dart';
import 'download_engine.dart';
import 'download_poster_cache.dart';

DownloadPosterCache createPlatformDownloadPosterCache() =>
    ArtworkDownloadPosterCache();

/// Caches posters into a download item directory by reusing
/// [ArtworkCacheManager] when available and falling back to
/// [ArtworkFileService] so server-specific signing, certificate pinning, and
/// WebDAV authentication all work reliably.
class ArtworkDownloadPosterCache implements DownloadPosterCache {
  ArtworkDownloadPosterCache({
    FileService? fileService,
    this.useCacheManager = true,
  }) : _fileService = fileService ?? ArtworkFileService();

  static const posterFileName = 'poster.jpg';
  static const thumbnailFileName = 'thumbnail.jpg';
  static const backdropFileName = 'backdrop.jpg';

  final FileService _fileService;
  final bool useCacheManager;

  @override
  Future<String?> cachePoster({
    required String url,
    required Map<String, String> headers,
    required String itemDirectory,
    String fileName = posterFileName,
    DownloadCancelToken? cancelToken,
  }) async {
    if (url.isEmpty || (cancelToken?.isCancelled ?? false)) return null;

    final dir = Directory(itemDirectory);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final sep = Platform.pathSeparator;
    final target = File('$itemDirectory$sep$fileName');
    if (await target.exists() && await target.length() > 0) {
      return fileName;
    }

    if (useCacheManager) {
      final fromCache = await _tryCopyFromArtworkCache(
        url: url,
        headers: headers,
        target: target,
        fileName: fileName,
        cancelToken: cancelToken,
      );
      if (fromCache != null) return fromCache;
    }

    if (cancelToken?.isCancelled ?? false) return null;
    return _fetchViaFileService(
      url: url,
      headers: headers,
      target: target,
      fileName: fileName,
      cancelToken: cancelToken,
    );
  }

  Future<String?> _tryCopyFromArtworkCache({
    required String url,
    required Map<String, String> headers,
    required File target,
    required String fileName,
    DownloadCancelToken? cancelToken,
  }) async {
    final temp = File('${target.path}.tmp');
    try {
      final cached = await ArtworkCacheManager.instance.getSingleFile(
        url,
        key: artworkCacheKey(url, headers),
        headers: headers,
      );
      if (cancelToken?.isCancelled ?? false) return null;
      if (!await cached.exists() || await cached.length() <= 0) return null;
      await cached.copy(temp.path);
      if (cancelToken?.isCancelled ?? false) {
        await _tryDelete(temp);
        return null;
      }
      if (await target.exists()) {
        await target.delete();
      }
      await temp.rename(target.path);
      return fileName;
    } catch (_) {
      await _tryDelete(temp);
      return null;
    }
  }

  Future<String?> _fetchViaFileService({
    required String url,
    required Map<String, String> headers,
    required File target,
    required String fileName,
    DownloadCancelToken? cancelToken,
  }) async {
    final temp = File('${target.path}.tmp');
    try {
      final response = await _fileService.get(url, headers: headers);
      if (cancelToken?.isCancelled ?? false) return null;
      if (response.statusCode < 200 || response.statusCode >= 300) {
        await response.content.drain<void>();
        return null;
      }
      final sink = temp.openWrite();
      try {
        await for (final chunk in response.content) {
          if (cancelToken?.isCancelled ?? false) {
            await sink.close();
            await _tryDelete(temp);
            return null;
          }
          sink.add(chunk);
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      if (!await temp.exists() || await temp.length() <= 0) {
        await _tryDelete(temp);
        return null;
      }
      if (await target.exists()) {
        await target.delete();
      }
      await temp.rename(target.path);
      return fileName;
    } catch (_) {
      await _tryDelete(temp);
      return null;
    }
  }

  static Future<void> _tryDelete(File file) async {
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }
}
