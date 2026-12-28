import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';

import 'package:logging/logging.dart';
import 'package:sakuga_media/data/sync/gateway_discovery_models.dart';

final _log = Logger('sakuga.backend.Discovery');

/// Lightweight UDP responder that answers LAN discovery probes from native
/// Sakuga clients with minimal, non-sensitive gateway connection metadata.
final class GatewayDiscoveryResponder {
  GatewayDiscoveryResponder._(
    this._socket,
    this._responseBytes,
    this._clock,
    this._maxResponsesPerWindow,
    this._rateWindow,
  ) {
    _subscription = _socket.listen(
      _onEvent,
      onError: (Object _) {
        // Never leak raw socket errors or peer addresses in logs.
        _log.fine('discovery_socket_error');
      },
    );
  }

  static const _maxTrackedPeers = 256;

  final RawDatagramSocket _socket;
  final Uint8List _responseBytes;
  final DateTime Function() _clock;
  final int _maxResponsesPerWindow;
  final Duration _rateWindow;
  final _peerWindows = LinkedHashMap<String, _PeerRateWindow>();
  late final StreamSubscription<RawSocketEvent> _subscription;
  bool _closed = false;

  int get port => _socket.port;

  static Future<GatewayDiscoveryResponder> bind({
    required String instanceId,
    required int httpPort,
    String httpScheme = 'http',
    String? displayName,
    String? publicOrigin,
    InternetAddress? bindAddress,
    int discoveryPort = gatewayDiscoveryDefaultPort,
    DateTime Function()? clock,
    int maxResponsesPerWindow = 10,
    Duration rateWindow = const Duration(seconds: 5),
  }) async {
    final sanitizedName = sanitizeGatewayDisplayName(displayName);
    final normalizedOrigin = normalizeDiscoveryOrigin(publicOrigin);
    final announcement = GatewayDiscoveryAnnouncement(
      id: instanceId,
      port: httpPort,
      scheme: httpScheme == 'https' ? 'https' : 'http',
      name: sanitizedName,
      publicOrigin: normalizedOrigin,
    );
    final socket = await RawDatagramSocket.bind(
      bindAddress ?? InternetAddress.anyIPv4,
      discoveryPort,
      reuseAddress: true,
    );
    try {
      socket.broadcastEnabled = true;
    } catch (_) {}
    return GatewayDiscoveryResponder._(
      socket,
      announcement.encodeBytes(),
      clock ?? DateTime.now,
      maxResponsesPerWindow,
      rateWindow,
    );
  }

  void _onEvent(RawSocketEvent event) {
    if (_closed || event != RawSocketEvent.read) return;
    Datagram? datagram;
    while (!_closed && (datagram = _socket.receive()) != null) {
      final packet = datagram!;
      if (!isGatewayDiscoveryProbe(packet.data)) continue;
      if (!_allowPeer(packet.address.address)) continue;
      try {
        _socket.send(_responseBytes, packet.address, packet.port);
      } on SocketException {
        _log.fine('discovery_reply_failed');
      }
    }
  }

  bool _allowPeer(String peer) {
    final now = _clock();
    final existing = _peerWindows.remove(peer);
    if (existing == null || now.difference(existing.windowStart) >= _rateWindow) {
      if (_peerWindows.length >= _maxTrackedPeers) {
        _peerWindows.remove(_peerWindows.keys.first);
      }
      _peerWindows[peer] = _PeerRateWindow(now, 1);
      return true;
    }
    _peerWindows[peer] = existing;
    if (existing.count >= _maxResponsesPerWindow) return false;
    existing.count += 1;
    return true;
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _subscription.cancel();
    _socket.close();
  }
}

final class _PeerRateWindow {
  _PeerRateWindow(this.windowStart, this.count);

  final DateTime windowStart;
  int count;
}
