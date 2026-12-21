import 'download_models.dart';
import 'download_storage.dart';

DownloadStorage createPlatformDownloadStorage() => const NoopDownloadStorage();

/// Web / unsupported platform no-op storage.
class NoopDownloadStorage implements DownloadStorage {
  const NoopDownloadStorage();

  @override
  Future<List<DownloadRecord>> loadRecords() async => const [];

  @override
  Future<void> saveRecords(List<DownloadRecord> records) async {}

  @override
  Future<String> itemDirectoryPath(String serverId, String itemId) async => '';

  @override
  Future<String?> resolveMediaPath(DownloadRecord record) async => null;

  @override
  Future<String?> resolvePosterPath(DownloadRecord record) async => null;

  @override
  Future<String?> resolveThumbnailPath(DownloadRecord record) async => null;

  @override
  Future<String?> resolveBackdropPath(DownloadRecord record) async => null;

  @override
  Future<String?> resolveSubtitlePath(
    DownloadRecord record,
    OfflineSubtitleFile subtitle,
  ) async =>
      null;

  @override
  Future<void> deleteItemFiles(String serverId, String itemId) async {}

  @override
  Future<void> clearAllFiles() async {}

  @override
  Future<int> totalUsedBytes() async => 0;
}
