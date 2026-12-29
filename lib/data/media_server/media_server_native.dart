import 'package:sakuga_media/data/directory_media/directory_media_client.dart';
import 'package:sakuga_media/data/local/local_media_client.dart';
import 'package:sakuga_media/data/metadata/metadata_store.dart';

import '../emby/emby_client.dart';
import '../emby/emby_probe.dart';
import '../fnmovie/fnmovie_client.dart';
import '../jellyfin/jellyfin_client.dart';
import '../jellyfin/jellyfin_probe.dart';
import '../openlist/openlist_auth.dart';
import '../openlist/openlist_client.dart';
import '../ugreen/ugreen_client.dart';
import '../webdav/webdav_api.dart';
import '../webdav/webdav_client.dart';
import 'media_server_client.dart';
import 'server_probe.dart';
import 'server_profile.dart';

MediaServerClient createClient(
  ServerProfile server, {
  MetadataStore? metadataStore,
  String metadataLanguage = 'zh-CN',
  DirectoryPlayedItemIdsLoader? playedItemIdsLoader,
}) => switch (server.type) {
  MediaServerType.jellyfin => JellyfinClient(server: server),
  MediaServerType.emby => EmbyClient(server: server),
  MediaServerType.fnmovie => FnMovieClient(server: server),
  MediaServerType.ugreen => UgreenClient(server: server),
  MediaServerType.webdav => WebDavClient(
    server: server,
    metadataStore: metadataStore,
    metadataLanguage: metadataLanguage,
    playedItemIdsLoader: playedItemIdsLoader,
  ),
  MediaServerType.openlist => OpenListClient(
    server: server,
    metadataStore: metadataStore,
    metadataLanguage: metadataLanguage,
    playedItemIdsLoader: playedItemIdsLoader,
  ),
  MediaServerType.local => LocalMediaServerClient(
    server: server,
    metadataStore: metadataStore,
    metadataLanguage: metadataLanguage,
    playedItemIdsLoader: playedItemIdsLoader,
  ),
};

ServerProbe createProbe(MediaServerType type) => switch (type) {
  MediaServerType.jellyfin => JellyfinProbe(),
  MediaServerType.emby => EmbyProbe(),
  MediaServerType.webdav => WebDavProbe(),
  MediaServerType.openlist => OpenListProbe(),
  MediaServerType.local => const LocalMediaProbe(),
  MediaServerType.fnmovie || MediaServerType.ugreen => throw UnsupportedError(
    'Media library requires account login',
  ),
};
