import 'package:dio/dio.dart';

import '../../core/app_exception.dart';
import '../directory_media/directory_media_client.dart';
import '../media_server/media_models.dart';
import '../media_server/playback_models.dart';
import '../media_server/playback_resource.dart';
import '../webdav/webdav_api.dart';
import '../webdav/webdav_auth.dart';
import '../webdav/webdav_nfo.dart';
import '../webdav/webdav_playback_proxy.dart';
import '../webdav/webdav_protocol.dart';

class _WebDavPlaybackSession implements PlaybackSession {
  _WebDavPlaybackSession(this.resource);
  final PlaybackResource resource;
}

class WebDavClient extends DirectoryMediaClient {
  WebDavClient({
    required super.server,
    Dio? dio,
    WebDavPlaybackStarter? startPlayback,
    super.metadataStore,
    super.metadataLanguage,
    super.externalImageBuilder,
    super.playedItemIdsLoader,
  }) : _startPlayback = startPlayback ?? WebDavPlaybackProxy.start,
       _api = server.baseUrl.trim().isEmpty
           ? null
           : WebDavApi(
               baseUrl: server.baseUrl,
               username: server.username,
               password: server.accessToken,
               dio: dio,
             );

  final WebDavApi? _api;
  final WebDavPlaybackStarter _startPlayback;

  @override
  String get defaultLabel => 'WebDAV';

  WebDavApi _requireApi() {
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

  String get _effectiveUserId =>
      server.userId.isEmpty ? 'webdav' : server.userId;

  @override
  Future<List<MediaUser>> users() async {
    final api = _requireApi();
    await api.probe();
    return [
      MediaUser(
        id: _effectiveUserId,
        name: server.username.isEmpty ? 'WebDAV' : server.username,
      ),
    ];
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
    final url = entry.uri.toString();
    return MediaImageResource(
      urlTemplate: url,
      cacheKey: 'webdav:${server.id}:${entry.relativePath}',
      headers: {
        webDavArtworkProfileHeader: server.id,
        webDavArtworkOriginHeader: api.base.origin,
        if (server.username.isNotEmpty)
          webDavArtworkUsernameHeader: server.username,
        if (server.accessToken.isNotEmpty)
          webDavArtworkPasswordHeader: server.accessToken,
      },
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
    final api = _requireApi();
    final path = codec.decode(itemId);
    if (path == null || codec.isFolderId(itemId)) {
      throw const AppException(FailureKind.invalidData, 'Not a playable file');
    }
    final parentPath = WebDavPathCodec.parentPathOf(path);
    final entries = await api.listDirectory(parentPath);
    final target = entries
        .where((e) => !e.isDirectory && e.relativePath == path)
        .firstOrNull;
    if (target == null) {
      throw const AppException(FailureKind.invalidData, 'File not found');
    }

    final subtitleCandidates = List<WebDavEntry>.of(entries);
    for (final entry in entries) {
      if (!entry.isDirectory) continue;
      final lowerName = entry.name.toLowerCase();
      if (lowerName == 'subs' || lowerName == 'subtitles') {
        try {
          final subEntries = await api.listDirectory(entry.relativePath);
          subtitleCandidates.addAll(subEntries.where((e) => e.isSubtitle));
        } catch (_) {}
      }
    }

    final matchedSubs = matchSiblingSubtitles(target, subtitleCandidates);
    final subTargets = [
      for (final sub in matchedSubs)
        (
          uri: sub.entry.uri,
          title: sub.title,
          language: sub.language,
          extension: sub.entry.extension,
        ),
    ];

    final resource = await _startPlayback(
      base: api.base,
      upstream: target.uri,
      fileExtension: target.extension,
      subtitles: subTargets,
      username: server.username,
      password: server.accessToken,
    );

    return PlaybackSource(
      url: resource.url,
      headers: const {},
      session: _WebDavPlaybackSession(resource),
      startPosition: startPosition ?? Duration.zero,
      subtitles: resource.subtitles,
      playMethod: PlayMethod.directPlay,
    );
  }

  @override
  Future<void> stopTranscoding(PlaybackSession session) async {
    if (session is _WebDavPlaybackSession) {
      await session.resource.close();
    }
  }
}
