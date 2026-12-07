import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sakuga_media/data/jellyfin/jellyfin_auth.dart';

import '../../core/settings/settings.dart';
import '../media_browser/media_browser_auth.dart' show loadOrCreateDeviceId;

export 'package:sakuga_media/data/jellyfin/jellyfin_auth.dart';

final jellyfinAuthProvider = Provider<JellyfinAuthService>(
  (ref) => JellyfinAuthService(),
);
final jellyfinDeviceIdProvider = FutureProvider<String>(
  (ref) => loadOrCreateDeviceId(
    ref.watch(preferencesProvider),
    'sakuga.jellyfin.device.v1',
  ),
);
