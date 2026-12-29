import 'metadata_models.dart';

/// Pure-Dart storage interface for WebDAV/SMB metadata bindings, entities, and
/// episode caches. Safe to import on Flutter Web as well as native/backend.
abstract interface class MetadataStore {
  MetadataBinding? getBinding(String serverId, String normalizedPath);

  Map<String, MetadataBinding> getBindings(
    String serverId,
    Iterable<String> normalizedPaths,
  );

  /// Returns all bindings for [serverId] whose `normalized_path` starts with
  /// [pathPrefix] (for example `'/Movies/'` or `'/'`).
  List<MetadataBinding> getBindingsWithPrefix(
    String serverId,
    String pathPrefix,
  );

  void saveBinding(MetadataBinding binding);

  void deleteBinding(String serverId, String normalizedPath);

  /// Lists all user-locked (`manual`) metadata bindings, optionally filtered
  /// to a single [serverId].
  List<MetadataBinding> listManualBindings({String? serverId});

  ScrapedEntity? getEntity(
    MetadataProviderKind provider,
    String externalId,
    String language,
  );

  void saveEntity(ScrapedEntity entity);

  Map<(int, int), ScrapedEpisode> getEpisodes(
    MetadataProviderKind provider,
    String externalId,
  );

  void saveEpisodes(List<ScrapedEpisode> episodes);

  /// Synchronously resolves cached metadata for [normalizedPath] if a valid,
  /// non-expired binding and entity exist in local storage.
  ResolvedMetadata? resolveCached(
    String serverId,
    String normalizedPath, {
    String language = 'zh-CN',
    bool includeEpisodes = false,
    DateTime? now,
  });

  /// Clears all cached bindings, entities, and episodes.
  /// When [preserveManual] is true, user-locked manual bindings are retained.
  void clearAll({bool preserveManual = false});

  /// Clears bindings belonging to [serverId] and garbage-collects any entities
  /// or episodes no longer referenced by other servers.
  void clearServer(String serverId, {bool preserveManual = false});

  MetadataCacheStats stats();

  MetadataCacheStats statsForServer(String serverId);
}
