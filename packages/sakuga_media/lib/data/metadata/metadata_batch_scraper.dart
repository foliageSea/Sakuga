import '../directory_media/directory_media_client.dart';
import '../media_server/media_models.dart';
import '../media_server/server_profile.dart';
import '../webdav/webdav_protocol.dart';
import 'metadata_enricher.dart';
import 'metadata_models.dart';

/// Snapshot of an active or recently completed batch metadata scrape job.
class MetadataScrapeProgress {
  const MetadataScrapeProgress({
    required this.serverId,
    required this.running,
    this.completed = 0,
    this.total = 0,
    this.matched = 0,
    this.skipped = 0,
    this.currentItem,
    this.cancelled = false,
    this.error,
  });

  final String serverId;
  final bool running;
  final int completed;
  final int total;
  final int matched;
  final int skipped;
  final String? currentItem;
  final bool cancelled;
  final String? error;

  Map<String, Object?> toJson() => {
    'serverId': serverId,
    'running': running,
    'completed': completed,
    'total': total,
    'matched': matched,
    'skipped': skipped,
    if (currentItem != null) 'currentItem': currentItem,
    'cancelled': cancelled,
    if (error != null) 'error': error,
  };

  factory MetadataScrapeProgress.fromJson(
    Map<String, dynamic> json, {
    required String fallbackServerId,
  }) => MetadataScrapeProgress(
    serverId: (json['serverId'] as String?)?.isNotEmpty == true
        ? json['serverId'] as String
        : fallbackServerId,
    running: json['running'] == true,
    completed: (json['completed'] as num?)?.toInt() ?? 0,
    total: (json['total'] as num?)?.toInt() ?? 0,
    matched: (json['matched'] as num?)?.toInt() ?? 0,
    skipped: (json['skipped'] as num?)?.toInt() ?? 0,
    currentItem: json['currentItem'] as String?,
    cancelled: json['cancelled'] == true,
    error: json['error'] as String?,
  );
}

class _ScrapeCandidate {
  const _ScrapeCandidate({
    required this.normalizedPath,
    required this.isDirectory,
    required this.mediaKind,
    required this.displayName,
  });

  final String normalizedPath;
  final bool isDirectory;
  final MetadataMediaKind mediaKind;
  final String displayName;
}

MetadataSourceMode? _sourceModeForServer(WebDavMetadataMode? mode) =>
    switch (mode) {
      WebDavMetadataMode.auto => MetadataSourceMode.auto,
      WebDavMetadataMode.bangumi => MetadataSourceMode.bangumi,
      WebDavMetadataMode.tmdb => MetadataSourceMode.tmdb,
      WebDavMetadataMode.off || null => null,
    };

/// Actively traverses a directory-based media server (WebDAV / OpenList) and
/// scrapes metadata for discovered movies and series through [enricher].
///
/// - When [forceRefresh] is `false` ("missing only"), items that already have
///   a cached matched entity are skipped; negative-cached / unmatched items
///   are actively retried.
/// - When [forceRefresh] is `true` ("full rescrape"), all automatically
///   matched or unmatched items are rescraped while preserving manual bindings.
Future<MetadataScrapeProgress> scrapeDirectoryLibrary({
  required DirectoryMediaClient client,
  required MetadataEnricher enricher,
  required String serverId,
  required String userId,
  String? libraryId,
  WebDavMetadataMode? serverMode,
  bool forceRefresh = false,
  int maxDepth = 3,
  int maxItems = 500,
  bool Function()? isCancelled,
  void Function(MetadataScrapeProgress progress)? onProgress,
  void Function(String normalizedPath, ResolvedMetadata? resolved)?
  onItemScraped,
}) async {
  bool cancelled() => isCancelled?.call() == true;

  var progress = MetadataScrapeProgress(serverId: serverId, running: true);
  onProgress?.call(progress);

  final codec = WebDavPathCodec();
  final candidates = <_ScrapeCandidate>[];
  final seenPaths = <String>{};
  final visitedFolders = <String>{};

  Future<void> collectView(String viewId, int depth) async {
    if (cancelled() || candidates.length >= maxItems || depth > maxDepth) {
      return;
    }
    if (!visitedFolders.add(viewId)) return;

    var startIndex = 0;
    const pageSize = 100;
    while (!cancelled() && candidates.length < maxItems) {
      final page = await client.items(
        userId,
        viewId,
        startIndex: startIndex,
        limit: pageSize,
      );
      if (page.items.isEmpty) break;
      for (final item in page.items) {
        if (cancelled() || candidates.length >= maxItems) break;
        if (item.type == MediaType.folder) {
          if (depth < maxDepth) {
            await collectView(item.id, depth + 1);
          }
          continue;
        }
        if (item.type != MediaType.movie &&
            item.type != MediaType.series &&
            item.type != MediaType.episode) {
          continue;
        }
        final decoded = codec.decode(item.id);
        if (decoded == null || decoded == '/') continue;
        final norm = WebDavPathCodec.normalizeRelativePath(decoded);
        if (!seenPaths.add(norm)) continue;
        final isDir = codec.isFolderId(item.id) || item.type == MediaType.series;
        final kind = item.type == MediaType.series
            ? MetadataMediaKind.series
            : MetadataMediaKind.movie;
        candidates.add(
          _ScrapeCandidate(
            normalizedPath: norm,
            isDirectory: isDir,
            mediaKind: kind,
            displayName: item.name,
          ),
        );
      }
      if (page.hasMore != true || page.items.length < pageSize) break;
      startIndex = page.nextStartIndex ?? (startIndex + page.items.length);
    }
  }

  try {
    final targetViewIds = <String>[];
    if (libraryId != null && libraryId.isNotEmpty) {
      targetViewIds.add(libraryId);
    } else {
      final libraries = await client.views(userId);
      for (final lib in libraries) {
        targetViewIds.add(lib.id);
      }
    }
    for (final viewId in targetViewIds) {
      if (cancelled()) break;
      await collectView(viewId, 0);
    }
  } catch (_) {
    progress = MetadataScrapeProgress(
      serverId: serverId,
      running: false,
      completed: 0,
      total: candidates.length,
      matched: 0,
      cancelled: cancelled(),
      error: cancelled() ? null : 'scan_failed',
    );
    onProgress?.call(progress);
    return progress;
  }

  if (cancelled()) {
    progress = MetadataScrapeProgress(
      serverId: serverId,
      running: false,
      completed: 0,
      total: candidates.length,
      matched: 0,
      cancelled: true,
    );
    onProgress?.call(progress);
    return progress;
  }

  final total = candidates.length;
  var completed = 0;
  var matched = 0;
  var skipped = 0;
  final sourceMode = _sourceModeForServer(serverMode);

  progress = MetadataScrapeProgress(
    serverId: serverId,
    running: true,
    completed: 0,
    total: total,
    matched: 0,
    skipped: 0,
  );
  onProgress?.call(progress);

  for (final candidate in candidates) {
    if (cancelled()) break;

    onProgress?.call(
      MetadataScrapeProgress(
        serverId: serverId,
        running: true,
        completed: completed,
        total: total,
        matched: matched,
        skipped: skipped,
        currentItem: candidate.displayName,
      ),
    );

    final existingBinding = enricher.store.getBinding(
      serverId,
      candidate.normalizedPath,
    );
    final isManualLocked =
        existingBinding != null &&
        existingBinding.isManual &&
        existingBinding.hasTarget;

    // Preserve user's manual bindings in both modes.
    if (isManualLocked) {
      skipped += 1;
      completed += 1;
      progress = MetadataScrapeProgress(
        serverId: serverId,
        running: !cancelled() && completed < total,
        completed: completed,
        total: total,
        matched: matched,
        skipped: skipped,
        currentItem: candidate.displayName,
        cancelled: cancelled(),
      );
      onProgress?.call(progress);
      continue;
    }

    // In "missing only" mode, skip items that already have a valid cached
    // metadata entity (and episodes for series).
    if (!forceRefresh) {
      final cached = enricher.store.resolveCached(
        serverId,
        candidate.normalizedPath,
        language: enricher.config.language,
        includeEpisodes: candidate.mediaKind == MetadataMediaKind.series,
      );
      final hasSeriesEpisodes =
          candidate.mediaKind != MetadataMediaKind.series ||
          (cached?.episodes.isNotEmpty ?? false);
      if (cached != null && hasSeriesEpisodes) {
        skipped += 1;
        completed += 1;
        progress = MetadataScrapeProgress(
          serverId: serverId,
          running: !cancelled() && completed < total,
          completed: completed,
          total: total,
          matched: matched,
          skipped: skipped,
          currentItem: candidate.displayName,
          cancelled: cancelled(),
        );
        onProgress?.call(progress);
        continue;
      }
    }

    ResolvedMetadata? resolved;
    try {
      // Force refresh when retrying a missing/negative-cached item or when
      // running a full rescrape.
      final shouldForce =
          forceRefresh ||
          (existingBinding != null && existingBinding.isNegative);
      resolved = await enricher.enrichPath(
        serverId: serverId,
        normalizedPath: candidate.normalizedPath,
        isDirectory: candidate.isDirectory,
        mediaKind: candidate.mediaKind,
        displayName: candidate.displayName,
        enabledOverride: true,
        sourceModeOverride: sourceMode,
        fetchEpisodes: candidate.mediaKind == MetadataMediaKind.series,
        forceRefresh: shouldForce,
      );
      if (resolved != null) {
        matched += 1;
        onItemScraped?.call(candidate.normalizedPath, resolved);
      }
    } catch (_) {
      // Skip individual item failures so the rest of the library continues.
    }
    completed += 1;
    progress = MetadataScrapeProgress(
      serverId: serverId,
      running: !cancelled() && completed < total,
      completed: completed,
      total: total,
      matched: matched,
      skipped: skipped,
      currentItem: candidate.displayName,
      cancelled: cancelled(),
    );
    onProgress?.call(progress);
  }

  progress = MetadataScrapeProgress(
    serverId: serverId,
    running: false,
    completed: completed,
    total: total,
    matched: matched,
    skipped: skipped,
    cancelled: cancelled(),
  );
  onProgress?.call(progress);
  return progress;
}
