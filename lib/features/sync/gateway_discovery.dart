import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sakuga_media/data/sync/gateway_discovery_models.dart';

import 'gateway_discovery_stub.dart'
    if (dart.library.io) 'gateway_discovery_native.dart'
    as impl;

/// Handle to an active LAN gateway discovery scan that can be cancelled
/// synchronously (for example when closing the connect dialog).
abstract interface class GatewayDiscoverySession {
  Future<List<DiscoveredGateway>> get done;

  void cancel();
}

/// Discovers Sakuga Gateway instances reachable on the local network.
abstract interface class GatewayDiscoveryService {
  bool get isSupported;

  GatewayDiscoverySession startDiscovery({
    Duration timeout = const Duration(milliseconds: 1500),
    void Function(DiscoveredGateway gateway)? onFound,
  });
}

final gatewayDiscoveryServiceProvider = Provider<GatewayDiscoveryService>(
  (ref) => impl.createGatewayDiscoveryService(),
);
