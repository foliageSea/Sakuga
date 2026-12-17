import 'download_engine.dart';
import 'download_models.dart';

DownloadTransferRunner createPlatformDownloadTransferRunner() =>
    const _UnsupportedDownloadTransferRunner();

class _UnsupportedDownloadTransferRunner implements DownloadTransferRunner {
  const _UnsupportedDownloadTransferRunner();

  @override
  Future<DownloadTransferResult> download({
    required DownloadSource source,
    required String itemDirectory,
    required DownloadCancelToken cancelToken,
    required DownloadProgressCallback onProgress,
    String? trustedCertificateSha256,
  }) async {
    throw UnsupportedError('Offline downloads are not supported on Web.');
  }
}
