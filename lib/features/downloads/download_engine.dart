import 'download_engine_stub.dart'
    if (dart.library.io) 'download_engine_io.dart' as impl;
import 'download_models.dart';

class DownloadCancelToken {
  bool _cancelled = false;
  final List<void Function()> _listeners = [];

  bool get isCancelled => _cancelled;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    for (final listener in List.of(_listeners)) {
      listener();
    }
    _listeners.clear();
  }

  void addListener(void Function() listener) {
    if (_cancelled) {
      listener();
      return;
    }
    _listeners.add(listener);
  }
}

class DownloadCancelledException implements Exception {
  const DownloadCancelledException();
}

class DownloadTransferResult {
  const DownloadTransferResult({
    required this.mediaFileName,
    required this.totalBytes,
    this.posterFileName,
    this.thumbnailFileName,
    this.backdropFileName,
    this.subtitles = const [],
  });

  final String mediaFileName;
  final int totalBytes;
  final String? posterFileName;
  final String? thumbnailFileName;
  final String? backdropFileName;
  final List<OfflineSubtitleFile> subtitles;
}

typedef DownloadProgressCallback = void Function(
  int bytesDownloaded,
  int totalBytes,
  double speedBytesPerSec,
);

abstract interface class DownloadTransferRunner {
  Future<DownloadTransferResult> download({
    required DownloadSource source,
    required String itemDirectory,
    required DownloadCancelToken cancelToken,
    required DownloadProgressCallback onProgress,
    String? trustedCertificateSha256,
  });
}

DownloadTransferRunner createDefaultDownloadTransferRunner() =>
    impl.createPlatformDownloadTransferRunner();
