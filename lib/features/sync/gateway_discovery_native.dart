import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:sakuga_media/data/sync/gateway_discovery_models.dart';

import 'gateway_discovery.dart';
import 'sync_config.dart';

/// Pure testable helper that returns active private IPv4 addresses on non-VPN,
/// non-container interfaces for per-interface L2 broadcast binding.
List<String> collectLanInterfaceAddresses(
  List<({String name, List<String> addresses})> interfaces,
) {
  final result = <String>[];
  for (final iface in interfaces) {
    final lowerName = iface.name.toLowerCase();
    final isLinuxVeth =
        lowerName.startsWith('veth') && !lowerName.startsWith('vethernet');
    final isVirtual =
        lowerName.startsWith('docker') ||
        lowerName.startsWith('br-') ||
        isLinuxVeth ||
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
    if (isVirtual) continue;

    for (final ip in iface.addresses) {
      final octets = _parseIpv4(ip);
      if (octets == null) continue;
      if (octets[0] == 127) continue;
      if (octets[0] == 169 && octets[1] == 254) continue;
      if (octets[0] == 198 && (octets[1] == 18 || octets[1] == 19)) continue;
      if (!_isPrivateIpv4(octets)) continue;
      if (!result.contains(ip)) result.add(ip);
    }
  }
  return result;
}

/// Pure testable helper that computes UDP broadcast targets from active IPv4
/// network interfaces.
List<String> collectLanBroadcastTargets(
  List<({String name, List<String> addresses})> interfaces, {
  bool includeLoopback = true,
}) {
  final targets = <String>['255.255.255.255'];

  void addTarget(String address) {
    if (!targets.contains(address)) targets.add(address);
  }

  for (final ip in collectLanInterfaceAddresses(interfaces)) {
    final octets = _parseIpv4(ip)!;
    addTarget('${octets[0]}.${octets[1]}.${octets[2]}.255');
  }

  if (includeLoopback) {
    addTarget('127.0.0.1');
  }
  return targets;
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

/// Native UDP LAN discovery for self-hosted Sakuga Gateways.
class UdpGatewayDiscoveryService implements GatewayDiscoveryService {
  UdpGatewayDiscoveryService({
    this.discoveryPort = gatewayDiscoveryDefaultPort,
    this.targetAddressesOverride,
    this.healthVerifier,
  });

  final int discoveryPort;
  final List<InternetAddress>? targetAddressesOverride;
  final Future<GatewayHealthInfo?> Function(Uri healthUri)? healthVerifier;

  @override
  bool get isSupported => true;

  @override
  GatewayDiscoverySession startDiscovery({
    Duration timeout = const Duration(milliseconds: 1500),
    void Function(DiscoveredGateway gateway)? onFound,
  }) {
    final session = _UdpGatewayDiscoverySession(
      discoveryPort: discoveryPort,
      timeout: timeout,
      onFound: onFound,
      targetAddressesOverride: targetAddressesOverride,
      healthVerifier: healthVerifier,
    );
    unawaited(session._start());
    return session;
  }
}

class _UdpGatewayDiscoverySession implements GatewayDiscoverySession {
  _UdpGatewayDiscoverySession({
    required this.discoveryPort,
    required this.timeout,
    required this.onFound,
    required this.targetAddressesOverride,
    required this.healthVerifier,
  });

  final int discoveryPort;
  final Duration timeout;
  final void Function(DiscoveredGateway gateway)? onFound;
  final List<InternetAddress>? targetAddressesOverride;
  final Future<GatewayHealthInfo?> Function(Uri healthUri)? healthVerifier;

  final _completer = Completer<List<DiscoveredGateway>>();
  final _discoveredById = <String, DiscoveredGateway>{};
  final _verifyingIds = <String>{};
  final _pendingVerifications = <Future<void>>[];

  final _sockets = <RawDatagramSocket>[];
  final _subscriptions = <StreamSubscription<RawSocketEvent>>[];
  HttpClient? _httpClient;
  Timer? _secondWaveTimer;
  Timer? _windowTimer;
  bool _cancelled = false;
  bool _windowElapsed = false;

  @override
  Future<List<DiscoveredGateway>> get done => _completer.future;

  @override
  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    _cleanupResources();
    if (!_completer.isCompleted) {
      _completer.complete(_sortedResults());
    }
  }

  void _attachSocket(RawDatagramSocket socket) {
    _sockets.add(socket);
    try {
      socket.broadcastEnabled = true;
    } catch (_) {}
    _subscriptions.add(
      socket.listen((event) {
        if (_cancelled || event != RawSocketEvent.read) return;
        Datagram? datagram;
        while (!_cancelled && (datagram = socket.receive()) != null) {
          final packet = datagram!;
          final announcement = GatewayDiscoveryAnnouncement.tryParseBytes(
            packet.data,
          );
          if (announcement == null) continue;
          if (_discoveredById.containsKey(announcement.id) ||
              !_verifyingIds.add(announcement.id)) {
            continue;
          }
          final task = _verifyAnnouncement(
            announcement,
            sourceAddress: packet.address.address,
          );
          _pendingVerifications.add(task);
          unawaited(
            task.whenComplete(() {
              _pendingVerifications.remove(task);
              _maybeFinish();
            }),
          );
        }
      }),
    );
  }

  Future<void> _start() async {
    try {
      final resolved = await _resolveNetworkPlan();
      if (_cancelled) return;

      final primarySocket = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        0,
        reuseAddress: true,
      );
      if (_cancelled) {
        primarySocket.close();
        return;
      }
      _attachSocket(primarySocket);

      // Bind an additional socket per active private IPv4 interface so
      // 255.255.255.255 broadcasts leave every LAN interface regardless of
      // subnet mask (/24, /20, /16) or multi-homed default route selection.
      final interfaceSockets = <RawDatagramSocket>[];
      for (final localAddr in resolved.interfaceAddresses) {
        if (_cancelled) break;
        try {
          final sock = await RawDatagramSocket.bind(
            localAddr,
            0,
            reuseAddress: true,
          );
          if (_cancelled) {
            sock.close();
            break;
          }
          _attachSocket(sock);
          interfaceSockets.add(sock);
        } catch (_) {}
      }

      final probe = encodeGatewayDiscoveryProbe();
      final limitedBroadcast = InternetAddress('255.255.255.255');

      void sendProbeWave() {
        if (_cancelled || _sockets.isEmpty) return;
        for (final target in resolved.targets) {
          try {
            primarySocket.send(probe, target, discoveryPort);
          } catch (_) {}
        }
        for (final sock in interfaceSockets) {
          try {
            sock.send(probe, limitedBroadcast, discoveryPort);
          } catch (_) {}
        }
      }

      sendProbeWave();
      final secondWaveDelay = const Duration(milliseconds: 350);
      if (timeout > secondWaveDelay) {
        _secondWaveTimer = Timer(secondWaveDelay, sendProbeWave);
      }
      _windowTimer = Timer(timeout, () {
        _windowElapsed = true;
        _closeSockets();
        _maybeFinish();
      });
    } catch (_) {
      _cleanupResources();
      if (!_completer.isCompleted) {
        _completer.complete(_sortedResults());
      }
    }
  }

  Future<
    ({
      List<InternetAddress> targets,
      List<InternetAddress> interfaceAddresses,
    })
  >
  _resolveNetworkPlan() async {
    if (targetAddressesOverride != null) {
      return (
        targets: targetAddressesOverride!,
        interfaceAddresses: const <InternetAddress>[],
      );
    }
    try {
      final interfaces = await NetworkInterface.list(
        includeLoopback: false,
        type: InternetAddressType.IPv4,
      );
      final descriptors = [
        for (final iface in interfaces)
          (
            name: iface.name,
            addresses: [for (final addr in iface.addresses) addr.address],
          ),
      ];
      final rawTargets = collectLanBroadcastTargets(descriptors);
      final rawInterfaces = collectLanInterfaceAddresses(descriptors);
      return (
        targets: [
          for (final raw in rawTargets) ?InternetAddress.tryParse(raw),
        ],
        interfaceAddresses: [
          for (final raw in rawInterfaces) ?InternetAddress.tryParse(raw),
        ],
      );
    } catch (_) {
      return (
        targets: [
          InternetAddress('255.255.255.255'),
          InternetAddress.loopbackIPv4,
        ],
        interfaceAddresses: const <InternetAddress>[],
      );
    }
  }

  Future<void> _verifyAnnouncement(
    GatewayDiscoveryAnnouncement announcement, {
    required String sourceAddress,
  }) async {
    try {
      final candidates = buildCandidateGatewayUrls(
        announcement,
        sourceAddress: sourceAddress,
      );
      for (final candidate in candidates) {
        if (_cancelled) return;
        final validated = validateSyncGatewayUrl(candidate);
        if (validated.status == SyncGatewayUrlStatus.invalid ||
            validated.status == SyncGatewayUrlStatus.insecurePublicHttp ||
            validated.normalizedUrl == null) {
          continue;
        }
        final baseUri = Uri.parse(validated.normalizedUrl!);
        final healthUri = baseUri.replace(
          pathSegments: [
            for (final s in baseUri.pathSegments)
              if (s.isNotEmpty) s,
            'api',
            'v1',
            'health',
          ],
        );
        final health = await _fetchHealth(healthUri);
        if (_cancelled) return;
        if (health == null) continue;
        if (health.id.isNotEmpty && health.id != announcement.id) continue;

        final gateway = DiscoveredGateway(
          id: announcement.id,
          url: validated.normalizedUrl!,
          host: baseUri.host,
          port: baseUri.port,
          name: health.name ?? announcement.name,
        );
        if (!_discoveredById.containsKey(gateway.id)) {
          _discoveredById[gateway.id] = gateway;
          onFound?.call(gateway);
        }
        return;
      }
    } finally {
      _verifyingIds.remove(announcement.id);
    }
  }

  Future<GatewayHealthInfo?> _fetchHealth(Uri healthUri) async {
    if (healthVerifier != null) {
      try {
        return await healthVerifier!(healthUri);
      } catch (_) {
        return null;
      }
    }
    final client = _httpClient ??=
        (HttpClient()
          ..connectionTimeout = const Duration(milliseconds: 1200)
          ..idleTimeout = const Duration(seconds: 2)
          ..findProxy = (_) => 'DIRECT');
    try {
      final request = await client
          .getUrl(healthUri)
          .timeout(const Duration(milliseconds: 1500));
      request.followRedirects = false;
      final response = await request.close().timeout(
        const Duration(milliseconds: 1500),
      );
      if (response.statusCode != HttpStatus.ok) {
        await response.drain<void>();
        return null;
      }
      var overflow = false;
      final bytes = <int>[];
      await for (final chunk in response) {
        if (bytes.length + chunk.length > gatewayDiscoveryMaxAnnouncementBytes) {
          overflow = true;
          break;
        }
        bytes.addAll(chunk);
      }
      if (overflow) return null;
      final decoded = jsonDecode(utf8.decode(bytes));
      return GatewayHealthInfo.tryParseJson(decoded);
    } catch (_) {
      return null;
    }
  }

  void _maybeFinish() {
    if (_cancelled || !_windowElapsed || _pendingVerifications.isNotEmpty) {
      return;
    }
    _cleanupResources();
    if (!_completer.isCompleted) {
      _completer.complete(_sortedResults());
    }
  }

  void _closeSockets() {
    _secondWaveTimer?.cancel();
    _secondWaveTimer = null;
    for (final sub in _subscriptions) {
      unawaited(sub.cancel());
    }
    _subscriptions.clear();
    for (final sock in _sockets) {
      sock.close();
    }
    _sockets.clear();
  }

  void _cleanupResources() {
    _windowTimer?.cancel();
    _windowTimer = null;
    _closeSockets();
    _httpClient?.close(force: true);
    _httpClient = null;
  }

  List<DiscoveredGateway> _sortedResults() {
    final list = _discoveredById.values.toList()
      ..sort(
        (a, b) =>
            a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase()),
      );
    return list;
  }
}

GatewayDiscoveryService createGatewayDiscoveryService() =>
    UdpGatewayDiscoveryService();
