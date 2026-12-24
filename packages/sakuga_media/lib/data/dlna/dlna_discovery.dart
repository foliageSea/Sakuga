import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'dlna_models.dart';

/// Discovers UPnP / DLNA MediaRenderer devices on the local network using SSDP.
class DlnaDiscovery {
  DlnaDiscovery({HttpClient? httpClient}) : _httpClient = httpClient;

  static final InternetAddress _multicastAddress = InternetAddress(
    '239.255.255.250',
  );
  static const int _ssdpPort = 1900;

  static const _searchTargets = <String>[
    'urn:schemas-upnp-org:device:MediaRenderer:1',
    'urn:schemas-upnp-org:service:AVTransport:1',
  ];

  final HttpClient? _httpClient;

  /// Scans the LAN for [timeout] and returns deduplicated [DlnaDevice]s.
  ///
  /// Calls [onDeviceFound] incrementally as each renderer responds so UI lists
  /// can populate without waiting for the full timeout.
  Future<List<DlnaDevice>> discover({
    Duration timeout = const Duration(seconds: 3),
    void Function(DlnaDevice device)? onDeviceFound,
  }) async {
    final client =
        _httpClient ??
        (HttpClient()
          ..connectionTimeout = const Duration(seconds: 4)
          ..idleTimeout = const Duration(seconds: 4));
    final ownsClient = _httpClient == null;

    RawDatagramSocket? socket;
    final seenLocations = <String>{};
    final devicesByUdn = <String, DlnaDevice>{};
    final pendingFetches = <Future<void>>[];

    try {
      socket = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        0,
        reuseAddress: true,
      );
      socket.broadcastEnabled = true;
      try {
        socket.multicastHops = 4;
      } catch (_) {}

      final sub = socket.listen((event) {
        if (event != RawSocketEvent.read) return;
        Datagram? datagram;
        while ((datagram = socket?.receive()) != null) {
          final raw = utf8.decode(datagram!.data, allowMalformed: true);
          final parsed = parseSsdpResponse(raw);
          final locRaw = parsed.location;
          if (locRaw == null || locRaw.isEmpty) continue;
          if (!seenLocations.add(locRaw)) continue;
          final locUri = Uri.tryParse(locRaw);
          if (locUri == null ||
              (locUri.scheme != 'http' && locUri.scheme != 'https')) {
            continue;
          }
          pendingFetches.add(
            _fetchDeviceDescription(client, locUri).then((device) {
              if (device == null) return;
              if (!devicesByUdn.containsKey(device.udn)) {
                devicesByUdn[device.udn] = device;
                onDeviceFound?.call(device);
              }
            }),
          );
        }
      });

      void sendAllSearches() {
        final s = socket;
        if (s == null) return;
        for (final st in _searchTargets) {
          final payload = utf8.encode(
            'M-SEARCH * HTTP/1.1\r\n'
            'HOST: 239.255.255.250:1900\r\n'
            'MAN: "ssdp:discover"\r\n'
            'MX: 2\r\n'
            'ST: $st\r\n'
            '\r\n',
          );
          try {
            s.send(payload, _multicastAddress, _ssdpPort);
          } catch (_) {}
        }
      }

      sendAllSearches();
      final secondWave = Timer(const Duration(milliseconds: 350), sendAllSearches);
      try {
        await Future<void>.delayed(timeout);
      } finally {
        secondWave.cancel();
        await sub.cancel();
      }

      if (pendingFetches.isNotEmpty) {
        await Future.wait(pendingFetches).timeout(
          const Duration(seconds: 2),
          onTimeout: () => const <void>[],
        );
      }

      final sorted = devicesByUdn.values.toList()
        ..sort(
          (a, b) => a.friendlyName.toLowerCase().compareTo(
            b.friendlyName.toLowerCase(),
          ),
        );
      return sorted;
    } finally {
      socket?.close();
      if (ownsClient) {
        client.close(force: true);
      }
    }
  }

  Future<DlnaDevice?> _fetchDeviceDescription(
    HttpClient client,
    Uri location,
  ) async {
    try {
      final request = await client
          .getUrl(location)
          .timeout(const Duration(seconds: 3));
      final response = await request.close().timeout(
        const Duration(seconds: 3),
      );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        await response.drain<void>();
        return null;
      }
      final body = await utf8.decodeStream(response);
      return parseDeviceDescriptionXml(body, location);
    } catch (_) {
      return null;
    }
  }
}

/// Picks the best local IPv4 address for reaching [targetHost] over LAN.
///
/// Prefers an address sharing the same `/24` or `/16` prefix as [targetHost],
/// skips loopback and link-local `169.254.*` addresses, and avoids virtual
/// container/VPN adapters when a standard LAN interface exists.
Future<String?> resolveLocalIpv4ForTarget(String targetHost) async {
  try {
    final interfaces = await NetworkInterface.list(
      includeLoopback: false,
      type: InternetAddressType.IPv4,
    );
    return selectLocalIpv4ForTarget(
      targetHost,
      [
        for (final iface in interfaces)
          (
            name: iface.name,
            addresses: [for (final addr in iface.addresses) addr.address],
          ),
      ],
    );
  } catch (_) {
    return null;
  }
}

/// Pure testable subnet-matching helper for [resolveLocalIpv4ForTarget].
String? selectLocalIpv4ForTarget(
  String targetHost,
  List<({String name, List<String> addresses})> interfaces,
) {
  final targetOctets = _parseIpv4(targetHost);
  String? bestIp;
  var bestScore = -1;

  for (final iface in interfaces) {
    final lowerName = iface.name.toLowerCase();
    final isVirtual =
        lowerName.startsWith('docker') ||
        lowerName.startsWith('br-') ||
        lowerName.startsWith('veth') ||
        lowerName.startsWith('utun') ||
        lowerName.startsWith('tun') ||
        lowerName.startsWith('tap') ||
        lowerName.startsWith('wg') ||
        lowerName.startsWith('tailscale') ||
        lowerName.contains('meta') ||
        lowerName.contains('clash') ||
        lowerName.contains('mihomo') ||
        lowerName.contains('wintun') ||
        lowerName.contains('sing-box') ||
        lowerName.contains('vbox') ||
        lowerName.contains('vmware');

    for (final ip in iface.addresses) {
      final octets = _parseIpv4(ip);
      if (octets == null) continue;
      if (octets[0] == 127) continue;
      if (octets[0] == 169 && octets[1] == 254) continue;
      // Skip RFC 2544 benchmarking / Clash fake-ip TUN pool (198.18.0.0/15).
      if (octets[0] == 198 && (octets[1] == 18 || octets[1] == 19)) continue;

      var score = isVirtual ? 1 : 10;
      if (_isPrivateIpv4(octets)) score += 20;
      if (targetOctets != null) {
        if (octets[0] == targetOctets[0] &&
            octets[1] == targetOctets[1] &&
            octets[2] == targetOctets[2]) {
          score += 100;
        } else if (octets[0] == targetOctets[0] &&
            octets[1] == targetOctets[1]) {
          score += 50;
        } else if (octets[0] == targetOctets[0]) {
          score += 25;
        }
      }

      if (score > bestScore) {
        bestScore = score;
        bestIp = ip;
      }
    }
  }
  return bestIp;
}

List<int>? _parseIpv4(String ip) {
  final parts = ip.trim().split('.');
  if (parts.length != 4) return null;
  final out = <int>[];
  for (final part in parts) {
    final value = int.tryParse(part);
    if (value == null || value < 0 || value > 255) return null;
    out.add(value);
  }
  return out;
}

bool _isPrivateIpv4(List<int> o) =>
    o[0] == 10 ||
    (o[0] == 172 && o[1] >= 16 && o[1] <= 31) ||
    (o[0] == 192 && o[1] == 168);
