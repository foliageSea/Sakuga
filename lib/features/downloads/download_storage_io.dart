import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'download_models.dart';
import 'download_storage.dart';

DownloadStorage createPlatformDownloadStorage() => FileDownloadStorage();

/// Persistent file-backed download storage using atomic `index.json` writes.
class FileDownloadStorage implements DownloadStorage {
  FileDownloadStorage({this.rootDirectoryProvider});

  final Future<Directory> Function()? rootDirectoryProvider;
  Directory? _cachedRoot;

  Future<Directory> downloadsRootDirectory() => _rootDir();

  Future<Directory> _rootDir() async {
    if (_cachedRoot case final dir?) return dir;
    final base = rootDirectoryProvider != null
        ? await rootDirectoryProvider!()
        : await _resolveBaseDirectory();
    final root = Directory('${base.path}${Platform.pathSeparator}downloads');
    if (!await root.exists()) {
      await root.create(recursive: true);
    }
    _cachedRoot = root;
    return root;
  }

  static Future<Directory> _resolveBaseDirectory() async {
    if (Platform.isAndroid) {
      final external = await getExternalStorageDirectory();
      if (external != null) return external;
    }
    return getApplicationSupportDirectory();
  }

  static String _safeSegment(String raw) =>
      raw.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');

  Future<Directory> _itemDir(String serverId, String itemId) async {
    final root = await _rootDir();
    final sep = Platform.pathSeparator;
    return Directory(
      '${root.path}${sep}items$sep${_safeSegment(serverId)}$sep${_safeSegment(itemId)}',
    );
  }

  @override
  Future<String> itemDirectoryPath(String serverId, String itemId) async {
    final dir = await _itemDir(serverId, itemId);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir.path;
  }

  @override
  Future<List<DownloadRecord>> loadRecords() async {
    final root = await _rootDir();
    final file = File('${root.path}${Platform.pathSeparator}index.json');
    if (!await file.exists()) return const [];
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<String, dynamic>) return const [];
      final rawList = decoded['records'];
      if (rawList is! List) return const [];
      return [
        for (final entry in rawList)
          if (entry is Map)
            DownloadRecord.fromJson(entry.cast<String, dynamic>()),
      ];
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<void> saveRecords(List<DownloadRecord> records) async {
    final root = await _rootDir();
    final sep = Platform.pathSeparator;
    final target = File('${root.path}${sep}index.json');
    final temp = File('${root.path}${sep}index.json.tmp');
    final payload = jsonEncode({
      'version': 1,
      'records': [for (final r in records) r.toJson()],
    });
    await temp.writeAsString(payload, flush: true);
    await temp.rename(target.path);
  }

  @override
  Future<String?> resolveMediaPath(DownloadRecord record) async {
    final name = record.mediaFileName;
    if (name == null || name.isEmpty) return null;
    final dir = await _itemDir(record.serverId, record.itemId);
    final file = File('${dir.path}${Platform.pathSeparator}$name');
    return await file.exists() ? file.path : null;
  }

  @override
  Future<String?> resolvePosterPath(DownloadRecord record) =>
      _resolveItemFile(record, record.posterFileName);

  @override
  Future<String?> resolveThumbnailPath(DownloadRecord record) =>
      _resolveItemFile(record, record.thumbnailFileName);

  @override
  Future<String?> resolveBackdropPath(DownloadRecord record) =>
      _resolveItemFile(record, record.backdropFileName);

  Future<String?> _resolveItemFile(
    DownloadRecord record,
    String? name,
  ) async {
    if (name == null || name.isEmpty) return null;
    final dir = await _itemDir(record.serverId, record.itemId);
    final file = File('${dir.path}${Platform.pathSeparator}$name');
    return await file.exists() ? file.path : null;
  }

  @override
  Future<String?> resolveSubtitlePath(
    DownloadRecord record,
    OfflineSubtitleFile subtitle,
  ) async {
    if (subtitle.fileName.isEmpty) return null;
    final dir = await _itemDir(record.serverId, record.itemId);
    final sep = Platform.pathSeparator;
    final file = File('${dir.path}${sep}subtitles$sep${subtitle.fileName}');
    return await file.exists() ? file.path : null;
  }

  @override
  Future<void> deleteItemFiles(String serverId, String itemId) async {
    final dir = await _itemDir(serverId, itemId);
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  }

  Future<void> deleteAllDownloadedItemFiles() async {
    final root = await _rootDir();
    final itemsDir = Directory('${root.path}${Platform.pathSeparator}items');
    if (await itemsDir.exists()) {
      await itemsDir.delete(recursive: true);
    }
  }

  @override
  Future<void> clearAllFiles() async {
    await deleteAllDownloadedItemFiles();
    await saveRecords(const []);
  }

  @override
  Future<int> totalUsedBytes() async {
    final root = await _rootDir();
    final itemsDir = Directory('${root.path}${Platform.pathSeparator}items');
    if (!await itemsDir.exists()) return 0;
    var total = 0;
    await for (final entity in itemsDir.list(recursive: true, followLinks: false)) {
      if (entity is File) {
        try {
          total += await entity.length();
        } catch (_) {}
      }
    }
    return total;
  }
}
