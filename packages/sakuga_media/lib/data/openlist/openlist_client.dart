import 'package:dio/dio.dart';

import '../../core/app_exception.dart';
import '../directory_media/directory_media_client.dart';
import '../media_server/media_models.dart';
import '../media_server/playback_models.dart';
import '../media_server/playback_resource.dart';
import '../webdav/webdav_auth.dart';
import '../webdav/webdav_nfo.dart';
import '../webdav/webdav_protocol.dart';
import 'openlist_api.dart';
import 'openlist_playback_proxy.dart';
import 'openlist_protocol.dart';

class _OpenListPlaybackSession implements PlaybackSession {
  _OpenListPlaybackSession(this.resource);
  final PlaybackResource resource;
}

class OpenListClient extends DirectoryMediaClient {
  OpenListClient({
    required super.server,
    Dio? dio,
    OpenListPlaybackStarter? startPlayback,
    this.preferSameOriginProxy = false,
    super.metadataStore,
    super.metadataLanguage,
    super.externalImageBuilder,
    super.playedItemIdsLoader,
  }) : _startPlayback = startPlayback ?? OpenListPlaybackProxy.start,
       _api = server.baseUrl.trim().isEmpty
           ? null
           : OpenListApi(
               baseUrl: server.baseUrl,
               token: server.usesAccount ? server.accessToken : server.apiKey,
               preferSameOriginProxy: preferSameOriginProxy,
               dio: dio,
             );

  final OpenListApi? _api;
  final OpenListPlaybackStarter _startPlayback;
  final bool preferSameOriginProxy;

  @override
  String get defaultLabel => 'OpenList';

  String get _effectiveToken =>
      server.usesAccount ? server.accessToken : server.apiKey;

  OpenListApi _requireApi() {
    final api = _api;
    if (!isConfigured || api == null) {
      throw const AppException(FailureKind.auth);
    }
    return api;
  }

  @override
  void requireReady() {
    _requireApi();
  }

  @override
  Future<List<MediaUser>> users() async {
    final api = _requireApi();
    final probed = await api.probeWithUser();
    final userId = probed.user.id != null
        ? probed.user.sakugaUserId
        : (server.userId.isNotEmpty ? server.userId : 'openlist');
    final name = server.username.isNotEmpty
        ? server.username
        : (probed.user.username.isNotEmpty ? probed.user.username : 'OpenList');
    return [MediaUser(id: userId, name: name)];
  }

  @override
  Future<List<WebDavEntry>> listDirectory(String relativePath) =>
      _requireApi().listDirectory(relativePath);

  @override
  Future<WebDavNfoMetadata?> fetchNfo(WebDavEntry entry) =>
      _requireApi().fetchNfo(entry);

  @override
  MediaImageResource? imageResourceFor(WebDavEntry? entry) {
    if (entry == null) return null;
    final api = _api;
    if (api == null) return null;
    return MediaImageResource(
      urlTemplate: entry.uri.toString(),
      cacheKey: 'openlist:${server.id}:${entry.relativePath}',
      headers: _artworkHeaders(api.base),
    );
  }

  @override
  MediaImageResource? fallbackThumbFor(WebDavEntry entry) {
    final raw = entry.thumbUrl?.trim() ?? '';
    if (raw.isEmpty) return null;
    final api = _api;
    if (api == null) return null;
    final resolved = Uri.tryParse(raw);
    if (resolved == null) return null;
    final target = resolved.hasScheme ? resolved : api.base.resolveUri(resolved);
    if (target.scheme != 'http' && target.scheme != 'https') return null;
    final sameOrigin = webDavSameOrigin(api.base, target);
    if (preferSameOriginProxy && !sameOrigin) return null;
    return MediaImageResource(
      urlTemplate: target.toString(),
      cacheKey: 'openlist-thumb:${server.id}:${entry.relativePath}',
      headers: sameOrigin ? _artworkHeaders(api.base) : const {},
    );
  }

  Map<String, String> _artworkHeaders(Uri base) => {
    openListArtworkProfileHeader: server.id,
    openListArtworkOriginHeader: base.origin,
    if (_effectiveToken.isNotEmpty) openListArtworkTokenHeader: _effectiveToken,
  };

  @override
  Future<List<MediaItem>?> nativeSearch(
    String userId,
    String term, {
    required int limit,
  }) async {
    final api = _requireApi();
    final hits = await api.search(term, perPage: limit);
    if (hits == null) return null;

    final results = <MediaItem>[];
    final seenIds = <String>{};
    final folderHits = <WebDavEntry>[];
    final videoHits = <OpenListSearchHit>[];

    for (final hit in hits) {
      final relPath = hit.relativePath;
      if (!isPathWithinConfiguredLibraries(relPath)) continue;
      final entry = WebDavEntry(
        relativePath: relPath,
        name: hit.name,
        isDirectory: hit.isDir,
        uri: openListDownloadUri(
          api.base,
          relPath,
          proxy: preferSameOriginProxy,
        ),
        size: hit.size,
      );
      if (entry.isDirectory) {
        folderHits.add(entry);
      } else if (entry.isVideo) {
        videoHits.add(hit);
      }
    }

    for (
      var i = 0;
      i < folderHits.length && results.length < limit;
      i += DirectoryMediaClient.maxConcurrentProbe
    ) {
      final chunk = folderHits.skip(i).take(
        DirectoryMediaClient.maxConcurrentProbe,
      );
      final mapped = await Future.wait(chunk.map(inspectSubfolder));
      for (final item in mapped) {
        if (results.length >= limit) break;
        if (seenIds.add(item.id)) results.add(item);
      }
    }

    for (final hit in videoHits) {
      if (results.length >= limit) break;
      final relPath = hit.relativePath;
      final parentPath = WebDavPathCodec.parentPathOf(relPath);
      final parentId = codec.encode(parentPath, isDirectory: true);
      final siblings = await tryListDirectory(parentPath) ?? const <WebDavEntry>[];
      final video =
          siblings
              .where((e) => !e.isDirectory && e.relativePath == relPath)
              .firstOrNull ??
          WebDavEntry(
            relativePath: relPath,
            name: hit.name,
            isDirectory: false,
            uri: openListDownloadUri(
              api.base,
              relPath,
              proxy: preferSameOriginProxy,
            ),
            size: hit.size,
          );
      final videosInDir = siblings.where((e) => e.isVideo).toList();
      final built = buildVideoItem(
        video: video,
        siblings: siblings,
        videosInDir: videosInDir.isEmpty ? [video] : videosInDir,
        parentPath: parentPath,
        parentId: parentId,
        videoNfo: null,
        movieNfo: null,
        seriesContext: null,
      );
      if (seenIds.add(built.id)) results.add(built);
    }

    return results;
  }

  @override
  Future<PlaybackSource> playbackSource(
    String userId,
    String itemId, {
    Duration? startPosition,
    int? maxStreamingBitrate,
    int? maxVideoHeight,
  }) async {
    final api = _requireApi();
    final path = codec.decode(itemId);
    if (path == null || codec.isFolderId(itemId)) {
      throw const AppException(FailureKind.invalidData, 'Not a playable file');
    }

    final detail = await api.getObject(path);
    if (detail.isDir) {
      throw const AppException(FailureKind.invalidData, 'Not a playable file');
    }

    final parentPath = WebDavPathCodec.parentPathOf(path);
    final entries = await tryListDirectory(parentPath) ?? const <WebDavEntry>[];
    final target =
        entries
            .where((e) => !e.isDirectory && e.relativePath == path)
            .firstOrNull ??
        WebDavEntry(
          relativePath: path,
          name: detail.name.isNotEmpty
              ? detail.name
              : WebDavPathCodec.fileNameOf(path),
          isDirectory: false,
          uri: openListDownloadUri(
            api.base,
            path,
            sign: detail.sign,
            proxy: preferSameOriginProxy,
          ),
          size: detail.size,
          lastModified: detail.modified,
          sign: detail.sign.isEmpty ? null : detail.sign,
        );

    final effectiveSign = detail.sign.isNotEmpty ? detail.sign : target.sign;
    final proxyUri = openListDownloadUri(
      api.base,
      path,
      sign: effectiveSign,
      proxy: true,
    );
    final directDownloadUri = openListDownloadUri(
      api.base,
      path,
      sign: effectiveSign,
      proxy: false,
    );

    Uri upstream = directDownloadUri;
    Map<String, String> upstreamHeaders = detail.headers;
    if (detail.rawUrl.isNotEmpty) {
      final parsedRaw = Uri.tryParse(detail.rawUrl);
      if (parsedRaw != null) {
        final resolvedRaw = parsedRaw.hasScheme
            ? parsedRaw
            : api.base.resolveUri(parsedRaw);
        if (resolvedRaw.scheme == 'http' || resolvedRaw.scheme == 'https') {
          upstream = resolvedRaw;
        }
      }
    }

    // Merge sibling subtitles with any subtitle entries in `detail.related`.
    final mergedSiblings = List<WebDavEntry>.of(entries);
    final knownPaths = {for (final e in entries) e.relativePath};
    for (final rel in detail.related) {
      final mapped = openListEntryFromObject(
        api.base,
        parentPath,
        rel,
        preferSameOriginProxy: preferSameOriginProxy,
      );
      if (mapped != null && knownPaths.add(mapped.relativePath)) {
        mergedSiblings.add(mapped);
      }
    }
    final matchedSubs = matchSiblingSubtitles(target, mergedSiblings);

    final subTargets = await Future.wait(
      matchedSubs.map((sub) async {
        var subUri = openListDownloadUri(
          api.base,
          sub.entry.relativePath,
          sign: sub.entry.sign,
          proxy: preferSameOriginProxy,
        );
        var subHeaders = const <String, String>{};
        var subFallback = openListDownloadUri(
          api.base,
          sub.entry.relativePath,
          sign: sub.entry.sign,
          proxy: true,
        );
        if (!preferSameOriginProxy) {
          try {
            final subDetail = await api.getObject(sub.entry.relativePath);
            final subSign = subDetail.sign.isNotEmpty
                ? subDetail.sign
                : sub.entry.sign;
            subFallback = openListDownloadUri(
              api.base,
              sub.entry.relativePath,
              sign: subSign,
              proxy: true,
            );
            if (subDetail.rawUrl.isNotEmpty) {
              final parsed = Uri.tryParse(subDetail.rawUrl);
              if (parsed != null) {
                final resolved = parsed.hasScheme
                    ? parsed
                    : api.base.resolveUri(parsed);
                if (resolved.scheme == 'http' || resolved.scheme == 'https') {
                  subUri = resolved;
                  subHeaders = subDetail.headers;
                }
              }
            } else {
              subUri = openListDownloadUri(
                api.base,
                sub.entry.relativePath,
                sign: subSign,
                proxy: false,
              );
            }
          } catch (_) {
            // Keep default /d/ URI when /api/fs/get fails for a subtitle.
          }
        }
        return (
          uri: subUri,
          headers: subHeaders,
          fallbackUri: subFallback,
          title: sub.title,
          language: sub.language,
          extension: sub.entry.extension,
        );
      }),
    );

    final resource = await _startPlayback(
      base: api.base,
      upstream: upstream,
      upstreamHeaders: upstreamHeaders,
      fallbackUpstream: proxyUri,
      fileExtension: target.extension,
      subtitles: subTargets,
      token: _effectiveToken,
    );

    return PlaybackSource(
      url: resource.url,
      headers: const {},
      session: _OpenListPlaybackSession(resource),
      startPosition: startPosition ?? Duration.zero,
      subtitles: resource.subtitles,
      playMethod: PlayMethod.directPlay,
    );
  }

  @override
  Future<void> stopTranscoding(PlaybackSession session) async {
    if (session is _OpenListPlaybackSession) {
      await session.resource.close();
    }
  }
}
