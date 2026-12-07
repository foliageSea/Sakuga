import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sakuga_media/data/emby/emby_auth.dart';

import '../../core/settings/settings.dart';
import '../media_browser/media_browser_auth.dart' show loadOrCreateDeviceId;

export 'package:sakuga_media/data/emby/emby_auth.dart';

final embyAuthProvider = Provider<EmbyAuthService>((ref) => EmbyAuthService());
final embyDeviceIdProvider = FutureProvider<String>(
  (ref) => loadOrCreateDeviceId(
    ref.watch(preferencesProvider),
    'sakuga.emby.device.v1',
  ),
);
