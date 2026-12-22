import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/database/sakuga_database.dart';
import '../../core/settings/settings.dart';
import '../../data/media_server/media_models.dart';
import 'sqlite_playback_progress_repository_stub.dart'
    if (dart.library.io) 'sqlite_playback_progress_repository.dart'
    as sqlite_progress;

typedef SavedPlaybackProgress = ({
  int positionTicks,
  bool played,
  DateTime? lastPlayedAt,
});

class PendingProgressSyncEntry {
  const PendingProgressSyncEntry({
    required this.serverId,
    required this.userId,
    required this.itemId,
    required this.positionTicks,
    required this.played,
    required this.updatedAt,
  });

  final String serverId;
  final String userId;
  final String itemId;
  final int positionTicks;
  final bool played;
  final DateTime updatedAt;
}

abstract interface class PlaybackProgressRepository {
  Future<int?> load({
    required String serverId,
    required String userId,
    required String itemId,
  });

  Future<SavedPlaybackProgress?> loadEntry({
    required String serverId,
    required String userId,
    required String itemId,
  });

  Future<Map<String, int>> loadAll({
    required String serverId,
    required String userId,
  });

  Future<Map<String, SavedPlaybackProgress>> loadAllEntries({
    required String serverId,
    required String userId,
  });

  Future<void> save({
    required String serverId,
    required String userId,
    required String itemId,
    required int positionTicks,
    bool? played,
    bool pendingSync = false,
  });

  Future<void> setPlayedBatch({
    required String serverId,
    required String userId,
    required Iterable<String> itemIds,
    required bool played,
  });

  Future<void> clearIfMatches({
    required String serverId,
    required String userId,
    required String itemId,
    required int positionTicks,
  });

  Future<List<PendingProgressSyncEntry>> loadPendingSync();

  Future<void> markSyncedIfMatches({
    required String serverId,
    required String userId,
    required String itemId,
    required int positionTicks,
  });
}

class PreferencesPlaybackProgressRepository
    implements PlaybackProgressRepository {
  PreferencesPlaybackProgressRepository(this.preferences);

  final SharedPreferencesAsync preferences;

  @override
  Future<int?> load({
    required String serverId,
    required String userId,
    required String itemId,
  }) async =>
      (await loadEntry(serverId: serverId, userId: userId, itemId: itemId))
          ?.positionTicks;

  @override
  Future<SavedPlaybackProgress?> loadEntry({
    required String serverId,
    required String userId,
    required String itemId,
  }) async {
    final key = _key(serverId, userId, itemId);
    final values = await preferences.getAll(allowList: {key});
    return _decode(values[key]);
  }

  @override
  Future<Map<String, int>> loadAll({
    required String serverId,
    required String userId,
  }) async {
    final entries = await loadAllEntries(serverId: serverId, userId: userId);
    return entries.map((id, entry) => MapEntry(id, entry.positionTicks));
  }

  @override
  Future<Map<String, SavedPlaybackProgress>> loadAllEntries({
    required String serverId,
    required String userId,
  }) async {
    final prefix = _prefix(serverId, userId);
    final values = await preferences.getAll();
    return {
      for (final entry in values.entries)
        if (entry.key.startsWith(prefix))
          Uri.decodeComponent(entry.key.substring(prefix.length)): ?_decode(
            entry.value,
          ),
    };
  }

  @override
  Future<void> save({
    required String serverId,
    required String userId,
    required String itemId,
    required int positionTicks,
    bool? played,
    bool pendingSync = false,
  }) async {
    final micros = DateTime.now().microsecondsSinceEpoch;
    final isPlayed = played ?? (positionTicks <= 0);
    await preferences.setString(
      _key(serverId, userId, itemId),
      '$positionTicks:$micros:${isPlayed ? 1 : 0}',
    );
    if (pendingSync) {
      await preferences.setString(
        _syncKey(serverId, userId, itemId),
        '$positionTicks:$micros:${isPlayed ? 1 : 0}',
      );
    }
  }

  @override
  Future<void> setPlayedBatch({
    required String serverId,
    required String userId,
    required Iterable<String> itemIds,
    required bool played,
  }) async {
    final micros = DateTime.now().microsecondsSinceEpoch;
    final encoded = '0:$micros:${played ? 1 : 0}';
    for (final itemId in itemIds.toSet()) {
      await preferences.setString(_key(serverId, userId, itemId), encoded);
      await preferences.remove(_syncKey(serverId, userId, itemId));
    }
  }

  @override
  Future<void> clearIfMatches({
    required String serverId,
    required String userId,
    required String itemId,
    required int positionTicks,
  }) async {
    final key = _key(serverId, userId, itemId);
    final values = await preferences.getAll(allowList: {key});
    if (_decode(values[key])?.positionTicks == positionTicks) {
      await preferences.remove(key);
    }
    await markSyncedIfMatches(
      serverId: serverId,
      userId: userId,
      itemId: itemId,
      positionTicks: positionTicks,
    );
  }

  @override
  Future<List<PendingProgressSyncEntry>> loadPendingSync() async {
    final values = await preferences.getAll();
    final results = <PendingProgressSyncEntry>[];
    for (final entry in values.entries) {
      if (!entry.key.startsWith(_syncPrefix)) continue;
      final rest = entry.key.substring(_syncPrefix.length);
      final keyParts = rest.split('.');
      if (keyParts.length != 3) continue;
      final raw = entry.value;
      if (raw is! String) continue;
      final valParts = raw.split(':');
      if (valParts.length < 3) continue;
      final ticks = int.tryParse(valParts[0]);
      final micros = int.tryParse(valParts[1]);
      final played = valParts[2] == '1';
      if (ticks == null || micros == null) continue;
      results.add(
        PendingProgressSyncEntry(
          serverId: Uri.decodeComponent(keyParts[0]),
          userId: Uri.decodeComponent(keyParts[1]),
          itemId: Uri.decodeComponent(keyParts[2]),
          positionTicks: ticks,
          played: played,
          updatedAt: DateTime.fromMicrosecondsSinceEpoch(micros, isUtc: true),
        ),
      );
    }
    return results;
  }

  @override
  Future<void> markSyncedIfMatches({
    required String serverId,
    required String userId,
    required String itemId,
    required int positionTicks,
  }) async {
    final key = _syncKey(serverId, userId, itemId);
    final values = await preferences.getAll(allowList: {key});
    final raw = values[key];
    if (raw is String) {
      final ticks = int.tryParse(raw.split(':').first);
      if (ticks == positionTicks) {
        await preferences.remove(key);
      }
    }
  }

  static SavedPlaybackProgress? _decode(Object? value) {
    // Older releases wrote only ticks. Keep those positions without inventing
    // a last-played date for them.
    if (value is int) {
      return (positionTicks: value, played: value <= 0, lastPlayedAt: null);
    }
    if (value is! String) return null;
    final parts = value.split(':');
    if (parts.length != 2 && parts.length != 3) return null;
    final ticks = int.tryParse(parts[0]);
    final micros = int.tryParse(parts[1]);
    if (ticks == null || micros == null) return null;
    final played = parts.length == 3 ? parts[2] == '1' : ticks <= 0;
    return (
      positionTicks: ticks,
      played: played,
      lastPlayedAt: DateTime.fromMicrosecondsSinceEpoch(micros, isUtc: true),
    );
  }

  static String _key(String serverId, String userId, String itemId) =>
      '${_prefix(serverId, userId)}${Uri.encodeComponent(itemId)}';

  static String _prefix(String serverId, String userId) =>
      'sakuga.playback.v1.'
      '${Uri.encodeComponent(serverId)}.'
      '${Uri.encodeComponent(userId)}.';

  static const _syncPrefix = 'sakuga.playback.sync.v1.';

  static String _syncKey(String serverId, String userId, String itemId) =>
      '$_syncPrefix'
      '${Uri.encodeComponent(serverId)}.'
      '${Uri.encodeComponent(userId)}.'
      '${Uri.encodeComponent(itemId)}';
}

/// Web progress is authoritative at the gateway, independent of browser storage.
class _GatewayPlaybackProgressRepository implements PlaybackProgressRepository {
  const _GatewayPlaybackProgressRepository();

  @override
  Future<int?> load({
    required String serverId,
    required String userId,
    required String itemId,
  }) async => null;

  @override
  Future<SavedPlaybackProgress?> loadEntry({
    required String serverId,
    required String userId,
    required String itemId,
  }) async => null;

  @override
  Future<Map<String, int>> loadAll({
    required String serverId,
    required String userId,
  }) async => const {};

  @override
  Future<Map<String, SavedPlaybackProgress>> loadAllEntries({
    required String serverId,
    required String userId,
  }) async => const {};

  @override
  Future<void> save({
    required String serverId,
    required String userId,
    required String itemId,
    required int positionTicks,
    bool? played,
    bool pendingSync = false,
  }) async {}

  @override
  Future<void> setPlayedBatch({
    required String serverId,
    required String userId,
    required Iterable<String> itemIds,
    required bool played,
  }) async {}

  @override
  Future<void> clearIfMatches({
    required String serverId,
    required String userId,
    required String itemId,
    required int positionTicks,
  }) async {}

  @override
  Future<List<PendingProgressSyncEntry>> loadPendingSync() async => const [];

  @override
  Future<void> markSyncedIfMatches({
    required String serverId,
    required String userId,
    required String itemId,
    required int positionTicks,
  }) async {}
}

final playbackProgressRepositoryProvider = Provider<PlaybackProgressRepository>(
  (ref) => kIsWeb
      ? const _GatewayPlaybackProgressRepository()
      : sqlite_progress.createNativePlaybackProgressRepository(
          databaseProvider: ref.watch(sakugaDatabaseProvider),
          legacyPreferences: ref.watch(preferencesProvider),
        ),
);

final localPlaybackProgressTicksProvider = FutureProvider.autoDispose.family<
  int?,
  ({String serverId, String userId, String itemId})
>(
  (ref, args) => ref
      .watch(playbackProgressRepositoryProvider)
      .tryLoad(
        serverId: args.serverId,
        userId: args.userId,
        itemId: args.itemId,
      ),
);

final localPlaybackProgressEntriesProvider = FutureProvider.autoDispose.family<
  Map<String, SavedPlaybackProgress>,
  ({String serverId, String userId})
>(
  (ref, args) => ref
      .watch(playbackProgressRepositoryProvider)
      .tryLoadAllEntries(serverId: args.serverId, userId: args.userId),
);

extension PlaybackProgressOverlay on PlaybackProgressRepository {
  Future<int?> tryLoad({
    required String serverId,
    required String userId,
    required String itemId,
  }) async {
    try {
      return await load(serverId: serverId, userId: userId, itemId: itemId);
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, int>> tryLoadAll({
    required String serverId,
    required String userId,
  }) async {
    try {
      return await loadAll(serverId: serverId, userId: userId);
    } catch (_) {
      return const {};
    }
  }

  Future<Map<String, SavedPlaybackProgress>> tryLoadAllEntries({
    required String serverId,
    required String userId,
  }) async {
    try {
      return await loadAllEntries(serverId: serverId, userId: userId);
    } catch (_) {
      return const {};
    }
  }

  Future<SavedPlaybackProgress?> tryLoadEntry({
    required String serverId,
    required String userId,
    required String itemId,
  }) async {
    try {
      return await loadEntry(
        serverId: serverId,
        userId: userId,
        itemId: itemId,
      );
    } catch (_) {
      return null;
    }
  }

  Future<MediaItem> overlayItem(
    MediaItem item, {
    required String serverId,
    required String userId,
  }) async {
    final entry = await tryLoadEntry(
      serverId: serverId,
      userId: userId,
      itemId: item.id,
    );
    return entry == null
        ? item
        : item.withPlaybackPosition(
            Duration(microseconds: entry.positionTicks ~/ 10),
            played: entry.played,
          );
  }

  Future<List<MediaItem>> overlayItems(
    List<MediaItem> items, {
    required String serverId,
    required String userId,
  }) async {
    if (items.isEmpty) return items;
    final pending = await tryLoadAllEntries(serverId: serverId, userId: userId);
    if (pending.isEmpty) return items;
    return [
      for (final item in items)
        if (pending[item.id] case final entry?)
          item.withPlaybackPosition(
            Duration(microseconds: entry.positionTicks ~/ 10),
            played: entry.played,
          )
        else
          item,
    ];
  }
}
