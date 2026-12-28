import 'package:sakuga_media/data/sync/gateway_discovery_models.dart';

import 'gateway_discovery.dart';

class _NoopGatewayDiscoverySession implements GatewayDiscoverySession {
  @override
  Future<List<DiscoveredGateway>> get done =>
      Future<List<DiscoveredGateway>>.value(const []);

  @override
  void cancel() {}
}

class _StubGatewayDiscoveryService implements GatewayDiscoveryService {
  @override
  bool get isSupported => false;

  @override
  GatewayDiscoverySession startDiscovery({
    Duration timeout = const Duration(milliseconds: 1500),
    void Function(DiscoveredGateway gateway)? onFound,
  }) => _NoopGatewayDiscoverySession();
}

GatewayDiscoveryService createGatewayDiscoveryService() =>
    _StubGatewayDiscoveryService();
