import 'dart:convert';

import 'package:sakuga_media/core/app_exception.dart';
import 'package:sakuga_media/data/media_server/media_models.dart';

import '../../core/http/api_error.dart';
import '../../core/security/security.dart';
import '../servers/server_directory.dart';

class ProgressEntry {
  const ProgressEntry(this.position, this.completed, this.updatedAt);
  final Duration position;
  final bool completed;
  final DateTime updatedAt;

  static ProgressEntry parse(String encoded) {
    final value = jsonDecode(encoded) as JsonObject;
    return ProgressEntry(
      Duration(milliseconds: value['positionMs'] as int),
      value['completed'] as bool,
      DateTime.fromMillisecondsSinceEpoch(
        value['updatedAtMs'] as int,
        isUtc: true,
      ),
    );
  }

  String encode() => jsonEncode({
    'positionMs': position.inMilliseconds,
    'completed': completed,
    'updatedAtMs': updatedAt.millisecondsSinceEpoch,
  });

  MediaItem apply(MediaItem item) => MediaItem(
    id: item.id,
    name: item.name,
    type: item.type,
    poster: item.poster,
    seriesPoster: item.seriesPoster,
    backdrop: item.backdrop,
    logo: item.logo,
    seriesId: item.seriesId,
    seriesName: item.seriesName,
    seasonId: item.seasonId,
    indexNumber: item.indexNumber,
    parentIndexNumber: item.parentIndexNumber,
    played: completed,
    playbackPosition: completed ? Duration.zero : position,
    lastPlayedAt: updatedAt,
    primaryImageAspectRatio: item.primaryImageAspectRatio,
    overview: item.overview,
    genres: item.genres,
    studios: item.studios,
    people: item.people,
    officialRating: item.officialRating,
    communityRating: item.communityRating,
    productionYear: item.productionYear,
    runtime: item.runtime,
    childCount: item.childCount,
    recursiveItemCount: item.recursiveItemCount,
  );
}

class ProgressStore {
  ProgressStore(this._store);
  final EncryptedStore _store;

  /// Optional observer invoked after web playback/played writes commit.
  Future<void> Function(
    BoundServer server,
    String itemId,
    ProgressEntry entry,
  )?
  onSaved;

  String _namespace(BoundServer server) => 'progress:${server.progressId}';

  Future<void> save(
    BoundServer server,
    String itemId,
    ProgressEntry entry, {
    bool notifySync = true,
  }) async {
    await _storage(
      () => _store.save(_namespace(server), itemId, entry.encode()),
    );
    if (notifySync) {
      final hook = onSaved;
      if (hook != null) {
        await hook(server, itemId, entry);
      }
    }
  }

  Future<void> remove(BoundServer server, String itemId) =>
      _storage(() => _store.delete(_namespace(server), itemId));

  Future<ProgressEntry?> entry(BoundServer server, String itemId) =>
      _storage(() async {
        final data = await _store.load(_namespace(server), itemId);
        return data == null ? null : ProgressEntry.parse(data);
      });

  Future<Map<String, ProgressEntry>> entries(BoundServer server) =>
      _storage(() async {
        final data = await _store.loadAll(_namespace(server));
        return data.map(
          (key, value) => MapEntry(key, ProgressEntry.parse(value)),
        );
      });

  static Future<T> _storage<T>(Future<T> Function() operation) async {
    try {
      return await operation();
    } catch (_) {
      throw const AppException(FailureKind.storage);
    }
  }
}
