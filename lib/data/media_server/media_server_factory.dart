import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sakuga_media/data/metadata/metadata_store.dart';

import '../../features/metadata/metadata_providers.dart';
import '../gateway/gateway_api.dart';
import '../gateway/gateway_auth.dart';
import '../gateway/gateway_client.dart';
import 'media_server_native_stub.dart'
    if (dart.library.io) 'media_server_native.dart'
    as native;
import 'media_server_client.dart';
import 'server_probe.dart';
import 'server_profile.dart';

class MediaServerFactory {
  const MediaServerFactory({
    this.metadataStore,
    this.metadataLanguage = 'zh-CN',
  });

  final MetadataStore? metadataStore;
  final String metadataLanguage;

  MediaServerClient createClient(ServerProfile server) => native.createClient(
    server,
    metadataStore: metadataStore,
    metadataLanguage: metadataLanguage,
  );
  ServerProbe createProbe(MediaServerType type) => native.createProbe(type);
}

class _GatewayFactory extends MediaServerFactory {
  const _GatewayFactory(this.api);
  final GatewayApi api;

  @override
  MediaServerClient createClient(ServerProfile server) =>
      GatewayMediaServerClient(api, server);
}

final mediaServerFactoryProvider = Provider<MediaServerFactory>((ref) {
  if (!kIsWeb) {
    final store = ref.watch(metadataStoreProvider);
    final language = ref.watch(
      metadataConfigProvider.select((c) => c.language),
    );
    return MediaServerFactory(
      metadataStore: store,
      metadataLanguage: language,
    );
  }
  ref.watch(gatewayAuthProvider.select((auth) => auth.value == true));
  return _GatewayFactory(ref.watch(gatewayApiProvider));
});

// Playback may still be saving progress after route disposal.
final mediaServerClientProvider =
    Provider.family<MediaServerClient, ServerProfile>(
      (ref, server) =>
          ref.watch(mediaServerFactoryProvider).createClient(server),
    );

final serverProbeProvider = Provider.family<ServerProbe, MediaServerType>(
  (ref, type) => ref.watch(mediaServerFactoryProvider).createProbe(type),
);
