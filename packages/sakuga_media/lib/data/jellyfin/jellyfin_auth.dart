import '../media_browser/media_browser_auth.dart';
import '../media_server/server_probe.dart';
import 'jellyfin_protocol.dart';

typedef JellyfinAuthResult = MediaBrowserAuthResult;

class JellyfinAuthService extends MediaBrowserAuthService {
  JellyfinAuthService({super.dio});
  @override
  String authBaseUrl(String baseUrl) => normalizeBaseUrl(baseUrl);
  @override
  Map<String, String> authHeaders(String deviceId, String username) =>
      jellyfinAuthHeaders(deviceId: deviceId, username: username);
}
