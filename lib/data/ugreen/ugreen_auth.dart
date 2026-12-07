import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sakuga_media/data/ugreen/ugreen_auth.dart';

import '../../core/settings/settings.dart';
import '../media_browser/media_browser_auth.dart' show loadOrCreateDeviceId;

export 'package:sakuga_media/data/ugreen/ugreen_auth.dart';

final ugreenAuthProvider = Provider<UgreenAuthService>(
  (ref) => UgreenAuthService(),
);
final ugreenDeviceIdProvider = FutureProvider<String>(
  (ref) => loadOrCreateDeviceId(
    ref.watch(preferencesProvider),
    'sakuga.ugreen.device.v1',
  ),
);
