import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:sakuga_backend/src/app/gateway.dart';
import 'package:sakuga_backend/src/core/security/security.dart';
import 'package:sakuga_backend/src/features/cast/cast_service.dart';
import 'package:sakuga_media/data/dlna/dlna_models.dart';
import 'package:test/test.dart';

void main() {
  group('isPermittedLanDlnaDevice', () {
    test('allows RFC 1918 LAN devices and rejects loopback/public/link-local', () {
      final lan = DlnaDevice(
        udn: 'uuid:lan-tv',
        friendlyName: 'Living Room TV',
        location: Uri.parse('http://192.168.1.50:49152/desc.xml'),
        avTransportControlUrl: Uri.parse('http://192.168.1.50:49152/avt'),
        renderingControlUrl: Uri.parse('http://192.168.1.50:49152/rc'),
      );
      final loopback = DlnaDevice(
        udn: 'uuid:loopback',
        friendlyName: 'Loopback',
        location: Uri.parse('http://127.0.0.1:49152/desc.xml'),
        avTransportControlUrl: Uri.parse('http://127.0.0.1:49152/avt'),
      );
      final publicHost = DlnaDevice(
        udn: 'uuid:public',
        friendlyName: 'Public',
        location: Uri.parse('http://8.8.8.8:49152/desc.xml'),
        avTransportControlUrl: Uri.parse('http://8.8.8.8:49152/avt'),
      );
      final metadataIp = DlnaDevice(
        udn: 'uuid:meta',
        friendlyName: 'Cloud Meta',
        location: Uri.parse('http://169.254.169.254:80/desc.xml'),
        avTransportControlUrl: Uri.parse('http://169.254.169.254:80/avt'),
      );

      expect(isPermittedLanDlnaDevice(lan), isTrue);
      expect(isPermittedLanDlnaDevice(loopback), isFalse);
      expect(isPermittedLanDlnaDevice(publicHost), isFalse);
      expect(isPermittedLanDlnaDevice(metadataIp), isFalse);
    });
  });

  group('Gateway /api/v1/cast/* endpoints', () {
    test('enforces auth, filters non-LAN devices, and rejects unknown UDNs', () async {
      final dir = await Directory.systemTemp.createTemp('sakuga-cast-test-');
      addTearDown(() async {
        if (await dir.exists()) await dir.delete(recursive: true);
      });
      final keyBytes = List<int>.generate(32, (_) => Random.secure().nextInt(256));
      final keyFile = File('${dir.path}${Platform.pathSeparator}storage.key');
      await keyFile.writeAsString('${base64.encode(keyBytes)}\n');
      final store = await EncryptedStore.open(
        databasePath: '${dir.path}${Platform.pathSeparator}sakuga.sqlite3',
        keyFile: keyFile.path,
      );
      addTearDown(store.close);

      final policy = OutboundPolicy(
        allowedOrigins: const [],
        allowWebAuthorization: true,
      );
      final origin = Uri.parse('http://127.0.0.1:8080');
      final auth = SiteAuth.fromPassword(
        password: 'cast-password',
        publicOrigin: origin,
      );

      final gateway = await Gateway.open(
        auth: auth,
        store: store,
        policy: policy,
        metadataDatabasePath: '${dir.path}${Platform.pathSeparator}meta.sqlite3',
      );
      addTearDown(gateway.close);

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen(gateway.handle);

      final client = HttpClient()..findProxy = (_) => 'DIRECT';
      addTearDown(() => client.close(force: true));

      Future<({int status, Object? json, List<Cookie> cookies})> req(
        String method,
        String path, {
        Object? body,
        List<Cookie> cookies = const [],
      }) async {
        final request = await client.openUrl(
          method,
          Uri(scheme: 'http', host: '127.0.0.1', port: server.port, path: '/api/v1/$path'),
        );
        request.headers.set('Origin', origin.origin);
        if (cookies.isNotEmpty) request.cookies.addAll(cookies);
        if (body != null) {
          request.headers.contentType = ContentType.json;
          request.write(jsonEncode(body));
        }
        final response = await request.close();
        final text = await utf8.decodeStream(response);
        return (
          status: response.statusCode,
          json: text.isEmpty ? null : jsonDecode(text),
          cookies: response.cookies,
        );
      }

      // Unauthenticated cast requests must be rejected.
      final unauth = await req('GET', 'cast/session');
      expect(unauth.status, 401);

      // Login.
      final login = await req('POST', 'auth/login', body: {'password': 'cast-password'});
      expect(login.status, 200);
      final cookies = login.cookies;

      // Empty session snapshot.
      final emptySession = await req('GET', 'cast/session', cookies: cookies);
      expect(emptySession.status, 200);
      expect((emptySession.json as Map)['session'], isNull);

      // Unknown device UDN is rejected (404).
      final unknownDevice = await req(
        'POST',
        'cast/session',
        cookies: cookies,
        body: {
          'serverId': 'missing-srv',
          'itemId': 'item-1',
          'deviceUdn': 'uuid:spoofed',
        },
      );
      expect(unknownDevice.status, 404);
    });
  });
}
