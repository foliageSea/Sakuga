import 'package:sakuga_media/data/media_server/server_profile.dart';
import 'package:sakuga_media/data/metadata/metadata_store.dart';
import 'package:sakuga_media/data/sync/sync_models.dart';

class LocalServerSyncMeta {
  const LocalServerSyncMeta({
    required this.syncKey,
    required this.updatedAtMs,
    required this.deleted,
    required this.dirty,
  });

  final String syncKey;
  final int updatedAtMs;
  final bool deleted;
  final bool dirty;
}

class CollectedProgressSyncItem {
  const CollectedProgressSyncItem({
    required this.record,
    required this.serverId,
    required this.userId,
  });

  final SyncProgressRecord record;
  final String serverId;
  final String userId;
}

/// Pure-Dart interface for native SQLite sync state tracking.
abstract interface class SyncLocalStore {
  Future<void> recordServerUpsert(String syncKey, {int? updatedAtMs});
  Future<void> recordServerDelete(String syncKey, {int? updatedAtMs});
  Future<Map<String, LocalServerSyncMeta>> loadServerMeta();
  Future<void> markServersSynced({
    required Iterable<String> pushedSyncKeys,
    Map<String, ({int updatedAtMs, bool deleted})> remoteUpdates = const {},
  });

  Future<List<CollectedProgressSyncItem>> collectLocalProgress(
    List<ServerProfile> servers, {
    required bool includeAll,
  });

  Future<int> applyRemoteProgress(
    List<SyncProgressRecord> records,
    List<ServerProfile> servers,
  );

  Future<void> markProgressClean(Iterable<CollectedProgressSyncItem> pushed);

  Future<void> recordManualBindingSaved(
    String serverSyncKey,
    String normalizedPath,
  );

  Future<void> recordManualBindingCleared(
    String serverSyncKey,
    String normalizedPath, {
    int? deletedAtMs,
  });

  Future<List<SyncMetadataBindingRecord>> collectManualBindings(
    List<ServerProfile> servers,
    MetadataStore? metadataStore, {
    required bool includeAll,
  });

  Future<int> applyRemoteManualBindings(
    List<SyncMetadataBindingRecord> records,
    List<ServerProfile> servers,
    MetadataStore? metadataStore,
  );

  Future<void> markManualBindingsClean(
    Iterable<SyncMetadataBindingRecord> pushed,
  );

  Future<List<SyncSkipRuleRecord>> collectSkipRules(
    List<ServerProfile> servers, {
    required bool includeAll,
  });

  Future<int> applyRemoteSkipRules(
    List<SyncSkipRuleRecord> records,
    List<ServerProfile> servers,
  );

  Future<void> markSkipRulesClean(
    Iterable<SyncSkipRuleRecord> pushed,
    List<ServerProfile> servers,
  );

  Future<void> clearAllTracking();
}
