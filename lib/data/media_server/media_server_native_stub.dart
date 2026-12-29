import 'package:sakuga_media/data/directory_media/directory_media_client.dart';
import 'package:sakuga_media/data/metadata/metadata_store.dart';

import 'media_server_client.dart';
import 'server_probe.dart';
import 'server_profile.dart';

MediaServerClient createClient(
  ServerProfile server, {
  MetadataStore? metadataStore,
  String metadataLanguage = 'zh-CN',
  DirectoryPlayedItemIdsLoader? playedItemIdsLoader,
}) => throw UnsupportedError('The Web client requires a gateway');

ServerProbe createProbe(MediaServerType type) =>
    throw UnsupportedError('The Web client requires a gateway');
