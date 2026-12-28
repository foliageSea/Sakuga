import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sakuga/data/gateway/gateway_api.dart';
import 'package:sakuga/data/gateway/gateway_client.dart';
import 'package:sakuga/data/media_server/media_server_factory.dart';
import 'package:sakuga/data/media_server/server_profile.dart';
import 'package:sakuga/features/downloads/download_models.dart';
import 'package:sakuga/features/downloads/download_platform.dart';
import 'package:sakuga/features/downloads/download_source_resolver.dart';
import 'package:sakuga_media/data/local/local_media_client.dart';

void main() {
  test(
    'MediaServerFactory routes device-local vs gateway-hosted local mounts and enables offline download for gateway-hosted local',
    () async {
      final seenAuthHeaders = <String?>[];
      final seenPaths = <String>[];

      final mockHttp = MockClient((request) async {
        seenAuthHeaders.add(request.headers['Authorization']);
        seenPaths.add(request.url.path);
        if (request.url.path == '/api/v1/servers/gw-local-1/items/f%3Aabc/playback' ||
            request.url.path == '/api/v1/servers/gw-local-1/items/f:abc/playback') {
          return http.Response(
            jsonEncode({
              'sessionId': 'sess-1',
              'format': 'file',
              'url': '/media/video-token',
              'playMethod': 'directPlay',
              'startPositionMs': 0,
              'initialPositionMs': 0,
              'positionOffsetMs': 0,
              'subtitles': [
                {
                  'url': '/media/sub-token.vtt',
                  'title': '中文',
                  'language': 'zh',
                  'index': 0,
                  'embedded': false,
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/api/v1/servers/gw-local-1/items/f%3Aabc' ||
            request.url.path == '/api/v1/servers/gw-local-1/items/f:abc') {
          return http.Response(
            jsonEncode({
              'id': 'f:abc',
              'name': 'Demo Movie',
              'type': 'movie',
              'played': false,
              'genres': const <String>[],
              'studios': const <String>[],
              'people': const <Object>[],
              'poster': {
                'url': '/media/poster-token',
                'cacheKey': '/media/poster-token',
              },
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('{"error":"notFound"}', 404);
      });

      final syncApi = GatewayApi(
        client: mockHttp,
        origin: Uri.parse('http://192.168.1.50:8080'),
        bearerToken: 'sync-bearer-token-123',
      );
      final factory = MediaServerFactory(syncGatewayApi: syncApi);

      final deviceLocal = const ServerProfile(
        id: 'dev-local',
        name: 'My PC',
        baseUrl: '/tmp/media',
        type: MediaServerType.local,
      );
      final gatewayLocal = const ServerProfile(
        id: 'native-local-uuid',
        name: 'NAS Media',
        baseUrl: '/media',
        type: MediaServerType.local,
        userId: 'local',
        gatewayServerId: 'gw-local-1',
        gatewayInstanceId: 'gw-inst-1',
      );

      expect(factory.createClient(deviceLocal), isA<LocalMediaServerClient>());
      expect(supportsOfflineDownloadFor(deviceLocal), isFalse);

      final remoteClient = factory.createClient(gatewayLocal);
      expect(remoteClient, isA<GatewayMediaServerClient>());
      expect(supportsOfflineDownloadFor(gatewayLocal), isTrue);

      final item = await remoteClient.item('local', 'f:abc');
      expect(
        item.poster?.urlTemplate,
        'http://192.168.1.50:8080/media/poster-token',
      );
      expect(
        item.poster?.headers['Authorization'],
        'Bearer sync-bearer-token-123',
      );

      final dlSource = await resolveDownloadSource(
        client: remoteClient,
        userId: 'local',
        item: item,
        quality: DownloadQuality.original,
      );
      expect(dlSource.url, 'http://192.168.1.50:8080/media/video-token');
      expect(dlSource.headers['Authorization'], 'Bearer sync-bearer-token-123');
      expect(dlSource.supportsRange, isTrue);
      expect(dlSource.subtitles, hasLength(1));
      expect(
        dlSource.subtitles.single.url,
        'http://192.168.1.50:8080/media/sub-token.vtt',
      );
      expect(dlSource.posterUrl, 'http://192.168.1.50:8080/media/poster-token');
      expect(
        dlSource.posterHeaders['Authorization'],
        'Bearer sync-bearer-token-123',
      );
      expect(
        seenAuthHeaders.every((h) => h == 'Bearer sync-bearer-token-123'),
        isTrue,
      );
      syncApi.close();
    },
  );
}
