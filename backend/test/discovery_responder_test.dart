import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:sakuga_backend/src/app/discovery_responder.dart';
import 'package:sakuga_backend/src/app/gateway.dart';
import 'package:sakuga_backend/src/core/security/security.dart';
import 'package:sakuga_media/data/sync/gateway_discovery_models.dart';
import 'package:test/test.dart';

void main() {
  group('GatewayDiscoveryResponder', () {
    test('responds to valid discovery probe with announcement payload', () async {
      final responder = await GatewayDiscoveryResponder.bind(
        instanceId: '0123456789abcdef0123456789abcdef',
        httpPort: 18080,
        displayName: 'Living Room NAS',
        publicOrigin: 'http://192.168.1.10:18080',
        bindAddress: InternetAddress.loopbackIPv4,
        discoveryPort: 0,
      );
      addTearDown(responder.close);

      final client = await RawDatagramSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      addTearDown(client.close);

      final received = Completer<Datagram>();
      final sub = client.listen((event) {
        if (event != RawSocketEvent.read) return;
        final d = client.receive();
        if (d != null && !received.isCompleted) {
          received.complete(d);
        }
      });
      addTearDown(sub.cancel);

      client.send(
        encodeGatewayDiscoveryProbe(),
        InternetAddress.loopbackIPv4,
        responder.port,
      );

      final datagram = await received.future.timeout(
        const Duration(seconds: 2),
      );
      final parsed = GatewayDiscoveryAnnouncement.tryParseBytes(datagram.data);
      expect(parsed, isNotNull);
      expect(parsed!.id, '0123456789abcdef0123456789abcdef');
      expect(parsed.port, 18080);
      expect(parsed.scheme, 'http');
      expect(parsed.name, 'Living Room NAS');
      expect(parsed.publicOrigin, 'http://192.168.1.10:18080');
      expect(parsed.protocolVersion, gatewayDiscoveryProtocolVersion);
    });

    test('ignores malformed and oversized packets', () async {
      final responder = await GatewayDiscoveryResponder.bind(
        instanceId: 'fedcba9876543210fedcba9876543210',
        httpPort: 8080,
        bindAddress: InternetAddress.loopbackIPv4,
        discoveryPort: 0,
      );
      addTearDown(responder.close);

      final client = await RawDatagramSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      addTearDown(client.close);

      var replies = 0;
      final sub = client.listen((event) {
        if (event != RawSocketEvent.read) return;
        while (client.receive() != null) {
          replies += 1;
        }
      });
      addTearDown(sub.cancel);

      client.send(
        utf8.encode('not-json'),
        InternetAddress.loopbackIPv4,
        responder.port,
      );
      client.send(
        utf8.encode(jsonEncode({'service': 'other', 'type': 'discover', 'v': 1})),
        InternetAddress.loopbackIPv4,
        responder.port,
      );
      client.send(
        List<int>.filled(gatewayDiscoveryMaxProbeBytes + 32, 65),
        InternetAddress.loopbackIPv4,
        responder.port,
      );

      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(replies, 0);
    });

    test('rate-limits excessive probes from a single peer', () async {
      var now = DateTime.utc(2026, 1, 1);
      final responder = await GatewayDiscoveryResponder.bind(
        instanceId: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
        httpPort: 8080,
        bindAddress: InternetAddress.loopbackIPv4,
        discoveryPort: 0,
        clock: () => now,
        maxResponsesPerWindow: 2,
        rateWindow: const Duration(seconds: 5),
      );
      addTearDown(responder.close);

      final client = await RawDatagramSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      addTearDown(client.close);

      final replies = <GatewayDiscoveryAnnouncement>[];
      final sub = client.listen((event) {
        if (event != RawSocketEvent.read) return;
        Datagram? d;
        while ((d = client.receive()) != null) {
          final parsed = GatewayDiscoveryAnnouncement.tryParseBytes(d!.data);
          if (parsed != null) replies.add(parsed);
        }
      });
      addTearDown(sub.cancel);

      for (var i = 0; i < 4; i++) {
        client.send(
          encodeGatewayDiscoveryProbe(),
          InternetAddress.loopbackIPv4,
          responder.port,
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(replies, hasLength(2));

      // After the window advances, probes are answered again.
      now = now.add(const Duration(seconds: 6));
      client.send(
        encodeGatewayDiscoveryProbe(),
        InternetAddress.loopbackIPv4,
        responder.port,
      );
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(replies, hasLength(3));
    });
  });

  group('Gateway health identity', () {
    test('persists instanceId across restarts and exposes optional name', () async {
      final dir = await Directory.systemTemp.createTemp('sakuga-discovery-');
      addTearDown(() async {
        if (await dir.exists()) await dir.delete(recursive: true);
      });

      final keyBytes = List<int>.generate(32, (_) => Random.secure().nextInt(256));
      final keyFile = File('${dir.path}${Platform.pathSeparator}storage.key');
      await keyFile.writeAsString('${base64.encode(keyBytes)}\n');
      final dbPath = '${dir.path}${Platform.pathSeparator}sakuga.sqlite3';
      final metaPath = '${dir.path}${Platform.pathSeparator}metadata.sqlite3';

      final store1 = await EncryptedStore.open(
        databasePath: dbPath,
        keyFile: keyFile.path,
      );
      final gw1 = await Gateway.open(
        auth: SiteAuth.fromPassword(
          password: 'test-password',
          publicOrigin: Uri.parse('http://127.0.0.1:8080'),
        ),
        store: store1,
        policy: OutboundPolicy(allowedOrigins: const []),
        metadataDatabasePath: metaPath,
        displayName: 'Home NAS',
      );
      final firstId = gw1.instanceId;
      expect(firstId, matches(RegExp(r'^[a-f0-9]{32}$')));
      expect(gw1.displayName, 'Home NAS');
      await gw1.close();
      await store1.close();

      final store2 = await EncryptedStore.open(
        databasePath: dbPath,
        keyFile: keyFile.path,
      );
      addTearDown(store2.close);
      final gw2 = await Gateway.open(
        auth: SiteAuth.fromPassword(
          password: 'test-password',
          publicOrigin: Uri.parse('http://127.0.0.1:8080'),
        ),
        store: store2,
        policy: OutboundPolicy(allowedOrigins: const []),
        metadataDatabasePath: metaPath,
        displayName: 'Home NAS',
      );
      addTearDown(gw2.close);
      expect(gw2.instanceId, firstId);
    });
  });
}
