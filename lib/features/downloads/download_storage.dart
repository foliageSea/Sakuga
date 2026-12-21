import 'download_models.dart';
import 'download_storage_stub.dart'
    if (dart.library.io) 'download_storage_io.dart' as impl;

abstract interface class DownloadStorage {
  Future<List<DownloadRecord>> loadRecords();
  Future<void> saveRecords(List<DownloadRecord> records);

  /// Returns the absolute directory path for storing one item's files.
  Future<String> itemDirectoryPath(String serverId, String itemId);

  /// Resolves an item's media file path if [record.mediaFileName] is present
  /// and exists on disk.
  Future<String?> resolveMediaPath(DownloadRecord record);

  /// Resolves an item's cached poster path if present and exists on disk.
  Future<String?> resolvePosterPath(DownloadRecord record);

  /// Resolves an item's cached episode thumbnail path if present and exists on disk.
  Future<String?> resolveThumbnailPath(DownloadRecord record);

  /// Resolves an item's cached backdrop path if present and exists on disk.
  Future<String?> resolveBackdropPath(DownloadRecord record);

  /// Resolves a cached subtitle file path if present and exists on disk.
  Future<String?> resolveSubtitlePath(
    DownloadRecord record,
    OfflineSubtitleFile subtitle,
  );

  /// Deletes all files belonging to [serverId]/[itemId].
  Future<void> deleteItemFiles(String serverId, String itemId);

  /// Deletes every downloaded item file and resets the index.
  Future<void> clearAllFiles();

  /// Computes total bytes occupied by all downloaded files on disk.
  Future<int> totalUsedBytes();
}

DownloadStorage createDefaultDownloadStorage() =>
    impl.createPlatformDownloadStorage();
