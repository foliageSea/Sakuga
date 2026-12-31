import 'dart:convert';
import 'dart:io';

import '../../core/app_exception.dart';
import '../directory_media/directory_media_client.dart';
import '../media_server/media_models.dart';
import '../media_server/playback_models.dart';
import '../media_server/server_probe.dart';
import '../webdav/webdav_nfo.dart';
import '../webdav/webdav_protocol.dart';
import 'local_media_paths.dart';

/// Optional hook allowing the gateway to register a local file + matched
/// subtitles as authenticated HTTP streaming resources while native desktop
/// clients play the local file paths directly.
typedef LocalPlaybackStarter =
    Future<PlaybackSource> Function({
      required File mediaFile,
      required String fileExtension,
      required List<({File file, String title, String? language, String extension})>
      subtitles,
      required Duration startPosition,
    });

/// Enforces optional root whitelist containment (used by the Docker gateway's
/// `SAKUGA_MEDIA_ROOTS` setting) and prevents `..` / symlink escape outside the
/// configured root(s).
class LocalMediaAccessPolicy {
  const LocalMediaAccessPolicy({this.allowedRoots});

  /// When `null`, any readable absolute path on the host is permitted (native
  /// desktop mode). When non-null (even if empty), every accessed path must
  /// resolve inside one of these canonical root directories (gateway mode).
  final List<String>? allowedRoots;

  bool get isRestricted => allowedRoots != null;
  bool get hasAllowedRoots =>
      allowedRoots != null && allowedRoots!.isNotEmpty;

  /// Resolves the canonical existing directories from [allowedRoots].
  List<String> resolveAllowedRoots() {
    final roots = allowedRoots;
    if (roots == null) return const [];
    final resolved = <String>[];
    for (final raw in roots) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) continue;
      try {
        final dir = Directory(trimmed);
        if (!dir.existsSync()) continue;
        final canonical = dir.resolveSymbolicLinksSync();
        if (!resolved.contains(canonical)) {
          resolved.add(canonical);
        }
      } catch (_) {}
    }
    return resolved;
  }

  /// Validates and canonicalizes [mountRootPath], ensuring it exists as a
  /// directory and lies within [allowedRoots] when restricted.
  String resolveMountRoot(String mountRootPath) {
    final normalized = normalizeLocalMountPath(mountRootPath);
    final dir = Directory(normalized);
    if (!dir.existsSync()) {
      throw const AppException(FailureKind.storage, 'Directory not found');
    }
    final canonical = _canonicalPath(dir.resolveSymbolicLinksSync());
    if (isRestricted) {
      final roots = resolveAllowedRoots();
      if (roots.isEmpty || !roots.any((r) => isPathWithin(canonical, r))) {
        throw const AppException(
          FailureKind.auth,
          'Path is outside allowed media roots',
        );
      }
    }
    return canonical;
  }

  /// Resolves a relative path inside [canonicalRoot], rejecting traversal or
  /// symlinks pointing outside [canonicalRoot] (or [allowedRoots]).
  String resolveChildPath(String canonicalRoot, String relativePath) {
    final normalizedRel = WebDavPathCodec.normalizeRelativePath(relativePath);
    if (normalizedRel == '/') return canonicalRoot;

    final sep = Platform.pathSeparator;
    final segments = normalizedRel
        .split('/')
        .where((s) => s.isNotEmpty)
        .toList();
    for (final seg in segments) {
      if (seg == '.' || seg == '..' || seg.contains('\u0000')) {
        throw const AppException(FailureKind.auth, 'Invalid path segment');
      }
    }
    final joined = canonicalRoot.endsWith(sep)
        ? '$canonicalRoot${segments.join(sep)}'
        : '$canonicalRoot$sep${segments.join(sep)}';

    final type = FileSystemEntity.typeSync(joined, followLinks: true);
    if (type == FileSystemEntityType.notFound) {
      throw const AppException(FailureKind.storage, 'Path not found');
    }

    final String canonicalTarget;
    try {
      canonicalTarget = _canonicalPath(
        type == FileSystemEntityType.directory
            ? Directory(joined).resolveSymbolicLinksSync()
            : File(joined).resolveSymbolicLinksSync(),
      );
    } on FileSystemException {
      throw const AppException(FailureKind.storage, 'Path not found');
    }

    if (!isPathWithin(canonicalTarget, canonicalRoot)) {
      throw const AppException(
        FailureKind.auth,
        'Symlink escapes mounted root',
      );
    }
    if (isRestricted) {
      final roots = resolveAllowedRoots();
      if (!roots.any((r) => isPathWithin(canonicalTarget, r))) {
        throw const AppException(
          FailureKind.auth,
          'Target escapes allowed media roots',
        );
      }
    }
    return canonicalTarget;
  }

  /// Returns `true` when [candidate] is identical to [parent] or strictly
  /// inside [parent]. Handles both POSIX and Windows separators/casing.
  static bool isPathWithin(String candidate, String parent) {
    final normCandidate = _canonicalPath(candidate);
    final normParent = _canonicalPath(parent);
    final a = Platform.isWindows ? normCandidate.toLowerCase() : normCandidate;
    final b = Platform.isWindows ? normParent.toLowerCase() : normParent;
    if (a == b) return true;
    final sep = Platform.pathSeparator;
    final prefix = b.endsWith(sep) ? b : '$b$sep';
    return a.startsWith(prefix);
  }

  static String _canonicalPath(String path) {
    final sep = Platform.pathSeparator;
    var value = path;
    // Strip trailing separator except root `/` or `C:\`.
    while (value.length > 1 &&
        value.endsWith(sep) &&
        !(Platform.isWindows && value.length == 3 && value[1] == ':')) {
      value = value.substring(0, value.length - 1);
    }
    return value;
  }
}

class _LocalPlaybackSession implements PlaybackSession {
  const _LocalPlaybackSession();
}

class LocalMediaServerClient extends DirectoryMediaClient {
  LocalMediaServerClient({
    required super.server,
    LocalMediaAccessPolicy policy = const LocalMediaAccessPolicy(),
    LocalPlaybackStarter? startPlayback,
    super.metadataStore,
    super.metadataLanguage,
    super.externalImageBuilder,
    super.playedItemIdsLoader,
  }) : _policy = policy,
       _startPlayback = startPlayback;

  static const _maxNfoBytes = 512 * 1024;

  final LocalMediaAccessPolicy _policy;
  final LocalPlaybackStarter? _startPlayback;
  String? _canonicalRoot;

  @override
  String get defaultLabel => 'Local';

  String _requireRoot() {
    if (!isConfigured) {
      throw const AppException(FailureKind.auth);
    }
    return _canonicalRoot ??= _policy.resolveMountRoot(server.baseUrl);
  }

  @override
  void requireReady() {
    _requireRoot();
  }

  String get _effectiveUserId =>
      server.userId.isEmpty ? 'local' : server.userId;

  @override
  Future<List<MediaUser>> users() async {
    final root = _requireRoot();
    final dir = Directory(root);
    if (!await dir.exists()) {
      throw const AppException(FailureKind.storage, 'Directory not found');
    }
    // Verify directory is readable.
    await dir.list(followLinks: false).take(1).toList();
    return [
      MediaUser(
        id: _effectiveUserId,
        name: server.name.trim().isEmpty
            ? localMountDefaultName(root)
            : server.name.trim(),
      ),
    ];
  }

  @override
  Future<List<WebDavEntry>> listDirectory(String relativePath) async {
    final root = _requireRoot();
    final normalizedRel = WebDavPathCodec.normalizeRelativePath(relativePath);
    final dirPath = _policy.resolveChildPath(root, normalizedRel);
    final dir = Directory(dirPath);
    if (!await dir.exists()) {
      throw const AppException(FailureKind.storage, 'Directory not found');
    }

    final results = <WebDavEntry>[];
    await for (final entity in dir.list(followLinks: false)) {
      final name = _basename(entity.path);
      if (name.isEmpty || name.startsWith('.')) continue;

      final childRel = normalizedRel == '/'
          ? '/$name'
          : '$normalizedRel/$name';
      try {
        final canonicalChild = _policy.resolveChildPath(root, childRel);
        final stat = await FileStat.stat(canonicalChild);
        if (stat.type == FileSystemEntityType.directory) {
          results.add(
            WebDavEntry(
              uri: Uri.directory(canonicalChild),
              relativePath: childRel,
              name: name,
              isDirectory: true,
              lastModified: stat.modified.toUtc(),
            ),
          );
        } else if (stat.type == FileSystemEntityType.file) {
          results.add(
            WebDavEntry(
              uri: Uri.file(canonicalChild),
              relativePath: childRel,
              name: name,
              isDirectory: false,
              size: stat.size,
              lastModified: stat.modified.toUtc(),
            ),
          );
        }
      } on AppException {
        // Silently skip broken symlinks or symlinks escaping the mounted root.
      } on FileSystemException {
        // Skip unreadable entries.
      }
    }
    return results;
  }

  @override
  Future<WebDavNfoMetadata?> fetchNfo(WebDavEntry entry) async {
    try {
      final file = File.fromUri(entry.uri);
      final stat = await file.stat();
      if (stat.type != FileSystemEntityType.file || stat.size > _maxNfoBytes) {
        return null;
      }
      final bytes = await file.readAsBytes();
      final text = utf8.decode(bytes, allowMalformed: true);
      return parseWebDavNfo(text);
    } catch (_) {
      return null;
    }
  }

  @override
  MediaImageResource? imageResourceFor(WebDavEntry? entry) {
    if (entry == null || entry.isDirectory) return null;
    return MediaImageResource(
      urlTemplate: entry.uri.toString(),
      cacheKey: 'local:${server.id}:${entry.relativePath}',
    );
  }

  @override
  Future<PlaybackSource> playbackSource(
    String userId,
    String itemId, {
    Duration? startPosition,
    int? maxStreamingBitrate,
    int? maxVideoHeight,
  }) async {
    final root = _requireRoot();
    final relPath = codec.decode(itemId);
    if (relPath == null || codec.isFolderId(itemId)) {
      throw const AppException(FailureKind.invalidData, 'Not a playable file');
    }
    final canonicalTarget = _policy.resolveChildPath(root, relPath);
    final targetFile = File(canonicalTarget);
    if (!await targetFile.exists()) {
      throw const AppException(FailureKind.storage, 'File not found');
    }

    final parentRel = WebDavPathCodec.parentPathOf(relPath);
    final entries = await listDirectory(parentRel);
    final targetEntry = entries
        .where((e) => !e.isDirectory && e.relativePath == relPath)
        .firstOrNull;

    final matchedSubs = <({File file, String title, String? language, String extension})>[];
    if (targetEntry != null) {
      final subtitleCandidates = List<WebDavEntry>.of(entries);
      for (final entry in entries) {
        if (!entry.isDirectory) continue;
        final lowerName = entry.name.toLowerCase();
        if (lowerName == 'subs' || lowerName == 'subtitles') {
          try {
            final subEntries = await listDirectory(entry.relativePath);
            subtitleCandidates.addAll(subEntries.where((e) => e.isSubtitle));
          } catch (_) {}
        }
      }
      final matched = matchSiblingSubtitles(targetEntry, subtitleCandidates);
      for (final sub in matched) {
        try {
          final subFile = File.fromUri(sub.entry.uri);
          if (await subFile.exists()) {
            matchedSubs.add((
              file: subFile,
              title: sub.title,
              language: sub.language,
              extension: sub.entry.extension,
            ));
          }
        } catch (_) {}
      }
    }

    final ext = targetEntry?.extension ?? _extensionOf(canonicalTarget);
    final starter = _startPlayback;
    if (starter != null) {
      return starter(
        mediaFile: targetFile,
        fileExtension: ext,
        subtitles: matchedSubs,
        startPosition: startPosition ?? Duration.zero,
      );
    }

    // Native desktop direct file playback (mpv reads local paths natively).
    return PlaybackSource(
      url: targetFile.path,
      headers: const {},
      session: _LocalPlaybackSession(),
      startPosition: startPosition ?? Duration.zero,
      subtitles: [
        for (final sub in matchedSubs)
          SubtitleSource(
            url: sub.file.path,
            title: sub.title,
            language: sub.language,
            embedded: false,
            codec: sub.extension.isEmpty ? null : sub.extension.toLowerCase(),
          ),
      ],
      playMethod: PlayMethod.directPlay,
    );
  }

  @override
  Future<void> stopTranscoding(PlaybackSession session) async {}

  static String _basename(String fullPath) {
    final normalized = fullPath.replaceAll(r'\', '/');
    final idx = normalized.lastIndexOf('/');
    return idx < 0 ? normalized : normalized.substring(idx + 1);
  }

  static String _extensionOf(String fullPath) {
    final name = _basename(fullPath);
    final dot = name.lastIndexOf('.');
    return dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
  }
}

/// Validates a local directory path for the server editor "Test" action.
class LocalMediaProbe implements ServerProbe {
  const LocalMediaProbe({this.policy = const LocalMediaAccessPolicy()});

  final LocalMediaAccessPolicy policy;

  @override
  Future<ServerProbeResult> probe(String baseUrl, {String apiKey = ''}) async {
    try {
      final canonical = policy.resolveMountRoot(baseUrl);
      final dir = Directory(canonical);
      await dir.list(followLinks: false).take(1).toList();
      return ServerProbeResult(
        name: localMountDefaultName(canonical),
        version: 'Local',
        id: 'local',
      );
    } on FormatException {
      throw const AppException(FailureKind.invalidData, 'Invalid local path');
    } on FileSystemException {
      throw const AppException(FailureKind.storage, 'Directory inaccessible');
    }
  }
}
