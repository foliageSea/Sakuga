import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sakuga/features/sync/gateway_discovery_native.dart';
import 'package:sakuga_media/data/sync/gateway_discovery_models.dart';

void main() {
  group('gateway_discovery_models', () {
    test('encodes and validates discovery probes', () {
      final probe = encodeGatewayDiscoveryProbe();
      expect(isGatewayDiscoveryProbe(probe), isTrue);
      expect(isGatewayDiscoveryProbe(const []), isFalse);
      expect(isGatewayDiscoveryProbe(utf8.encode('invalid')), isFalse);
      expect(
        isGatewayDiscoveryProbe(
          utf8.encode(
            jsonEncode({'service': 'wrong', 'type': 'discover', 'v': 1}),
          ),
        ),
        isFalse,
      );
      expect(
        isGatewayDiscoveryProbe(
          List<int>.filled(gatewayDiscoveryMaxProbeBytes + 1, 32),
        ),
        isFalse,
      );
    });

    test('round-trips announcement and sanitizes optional fields', () {
      const announcement = GatewayDiscoveryAnnouncement(
        id: '0123456789abcdef0123456789abcdef',
        port: 8080,
        scheme: 'http',
        name: 'Home NAS',
        publicOrigin: 'http://192.168.1.10:8080',
      );
      final parsed = GatewayDiscoveryAnnouncement.tryParseBytes(
        announcement.encodeBytes(),
      );
      expect(parsed, isNotNull);
      expect(parsed!.id, announcement.id);
      expect(parsed.port, 8080);
      expect(parsed.scheme, 'http');
      expect(parsed.name, 'Home NAS');
      expect(parsed.publicOrigin, 'http://192.168.1.10:8080');
      expect(sanitizeGatewayDisplayName('bad\nname'), isNull);
      expect(normalizeDiscoveryOrigin('http://192.168.1.10:8080/sub'), isNull);
    });

    test('builds prioritized candidate URLs from announcement and source IP', () {
      const lanAnnouncement = GatewayDiscoveryAnnouncement(
        id: 'id-1',
        port: 8080,
        publicOrigin: 'http://127.0.0.1:8080',
      );
      expect(
        buildCandidateGatewayUrls(
          lanAnnouncement,
          sourceAddress: '192.168.1.20',
        ),
        ['http://192.168.1.20:8080'],
      );

      const httpsAnnouncement = GatewayDiscoveryAnnouncement(
        id: 'id-2',
        port: 8080,
        publicOrigin: 'https://sakuga.home.arpa',
      );
      expect(
        buildCandidateGatewayUrls(
          httpsAnnouncement,
          sourceAddress: '192.168.1.20',
        ),
        ['https://sakuga.home.arpa', 'http://192.168.1.20:8080'],
      );
    });
  });

  group('collectLanBroadcastTargets', () {
    test('skips virtual/VPN/link-local interfaces and derives /24 broadcast', () {
      final interfaces = [
        (name: 'docker0', addresses: ['172.17.0.1']),
        (name: 'veth3a9f12c', addresses: ['172.18.0.2']),
        (name: 'utun3', addresses: ['198.18.0.1']),
        (name: 'Clash', addresses: ['198.18.0.2']),
        (name: 'vEthernet (WSL (Hyper-V firewall))', addresses: ['172.23.96.1']),
        (name: 'en0', addresses: ['192.168.50.14', '169.254.1.5']),
        (name: 'eth0', addresses: ['10.0.0.8']),
      ];

      expect(
        collectLanInterfaceAddresses(interfaces),
        ['172.23.96.1', '192.168.50.14', '10.0.0.8'],
      );

      final targets = collectLanBroadcastTargets(interfaces);

      expect(
        targets,
        containsAllInOrder([
          '255.255.255.255',
          '172.23.96.255',
          '192.168.50.255',
          '10.0.0.255',
          '127.0.0.1',
        ]),
      );
      expect(targets, isNot(contains('172.17.0.255')));
      expect(targets, isNot(contains('172.18.0.255')));
      expect(targets, isNot(contains('198.18.0.255')));
      expect(targets, isNot(contains('169.254.1.255')));
    });
  });

  group('UdpGatewayDiscoveryService', () {
    test('discovers and verifies a UDP responder via /api/v1/health', () async {
      const instanceId = 'abcdef0123456789abcdef0123456789';
      final httpServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => httpServer.close(force: true));

      unawaited(
        httpServer.forEach((request) async {
          if (request.uri.path == '/api/v1/health') {
            request.response
              ..statusCode = HttpStatus.ok
              ..headers.contentType = ContentType.json
              ..write(
                jsonEncode({
                  'ok': true,
                  'service': gatewayDiscoveryServiceName,
                  'protocolVersion': gatewayDiscoveryProtocolVersion,
                  'id': instanceId,
                  'name': 'Studio NAS',
                }),
              );
          } else {
            request.response.statusCode = HttpStatus.notFound;
          }
          await request.response.close();
        }),
      );

      final responder = await RawDatagramSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      addTearDown(responder.close);
      final announcementBytes = GatewayDiscoveryAnnouncement(
        id: instanceId,
        port: httpServer.port,
        name: 'Studio NAS',
      ).encodeBytes();

      final responderSub = responder.listen((event) {
        if (event != RawSocketEvent.read) return;
        Datagram? d;
        while ((d = responder.receive()) != null) {
          if (isGatewayDiscoveryProbe(d!.data)) {
            // Reply twice to verify deduplication.
            responder.send(announcementBytes, d.address, d.port);
            responder.send(announcementBytes, d.address, d.port);
          }
        }
      });
      addTearDown(responderSub.cancel);

      final service = UdpGatewayDiscoveryService(
        discoveryPort: responder.port,
        targetAddressesOverride: [InternetAddress.loopbackIPv4],
      );

      final streamed = <DiscoveredGateway>[];
      final session = service.startDiscovery(
        timeout: const Duration(milliseconds: 500),
        onFound: streamed.add,
      );
      final results = await session.done;

      expect(streamed, hasLength(1));
      expect(results, hasLength(1));
      expect(results.single.id, instanceId);
      expect(results.single.name, 'Studio NAS');
      expect(results.single.url, 'http://127.0.0.1:${httpServer.port}');
      expect(results.single.host, '127.0.0.1');
      expect(results.single.port, httpServer.port);
    });

    test('rejects announcements whose /api/v1/health id does not match', () async {
      final httpServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => httpServer.close(force: true));

      unawaited(
        httpServer.forEach((request) async {
          request.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(
              jsonEncode({
                'ok': true,
                'service': gatewayDiscoveryServiceName,
                'protocolVersion': 1,
                'id': 'different-gateway-id',
              }),
            );
          await request.response.close();
        }),
      );

      final responder = await RawDatagramSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      addTearDown(responder.close);
      final announcementBytes = GatewayDiscoveryAnnouncement(
        id: 'spoofed-gateway-id',
        port: httpServer.port,
      ).encodeBytes();
      final sub = responder.listen((event) {
        if (event != RawSocketEvent.read) return;
        Datagram? d;
        while ((d = responder.receive()) != null) {
          if (isGatewayDiscoveryProbe(d!.data)) {
            responder.send(announcementBytes, d.address, d.port);
          }
        }
      });
      addTearDown(sub.cancel);

      final service = UdpGatewayDiscoveryService(
        discoveryPort: responder.port,
        targetAddressesOverride: [InternetAddress.loopbackIPv4],
      );
      final results = await service
          .startDiscovery(timeout: const Duration(milliseconds: 400))
          .done;
      expect(results, isEmpty);
    });

    test('cancel completes immediately without waiting for timeout', () async {
      final service = UdpGatewayDiscoveryService(
        discoveryPort: 65500,
        targetAddressesOverride: [InternetAddress.loopbackIPv4],
      );
      final session = service.startDiscovery(
        timeout: const Duration(seconds: 10),
      );
      session.cancel();
      final results = await session.done.timeout(
        const Duration(milliseconds: 500),
      );
      expect(results, isEmpty);
    });
  });
}
