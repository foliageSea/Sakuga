import 'dart:convert';
import 'dart:typed_data';

/// Service identifier advertised by Sakuga Gateway over LAN discovery and
/// `/api/v1/health`.
const gatewayDiscoveryServiceName = 'sakuga-gateway';

/// Current LAN discovery protocol version.
const gatewayDiscoveryProtocolVersion = 1;

/// Default UDP port used by the gateway discovery responder.
const gatewayDiscoveryDefaultPort = 7369;

/// Maximum UDP probe payload accepted by the gateway responder.
const gatewayDiscoveryMaxProbeBytes = 256;

/// Maximum UDP announcement payload accepted by native clients.
const gatewayDiscoveryMaxAnnouncementBytes = 1024;

const _probeType = 'discover';
const _maxNameLength = 64;
const _maxIdLength = 64;

/// Encodes a LAN discovery UDP probe packet.
Uint8List encodeGatewayDiscoveryProbe() => Uint8List.fromList(
  utf8.encode(
    jsonEncode({
      'service': gatewayDiscoveryServiceName,
      'type': _probeType,
      'v': gatewayDiscoveryProtocolVersion,
    }),
  ),
);

/// Returns true when [bytes] represents a valid Sakuga Gateway discovery probe.
bool isGatewayDiscoveryProbe(List<int> bytes) {
  if (bytes.isEmpty || bytes.length > gatewayDiscoveryMaxProbeBytes) {
    return false;
  }
  try {
    final decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is! Map<String, dynamic>) return false;
    final version = decoded['v'];
    return decoded['service'] == gatewayDiscoveryServiceName &&
        decoded['type'] == _probeType &&
        version is int &&
        version >= 1;
  } catch (_) {
    return false;
  }
}

/// Sanitizes an optional gateway display name for discovery responses.
String? sanitizeGatewayDisplayName(String? raw) {
  if (raw == null) return null;
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  if (RegExp(r'[\r\n\x00-\x1f\x7f]').hasMatch(trimmed)) return null;
  return trimmed.length <= _maxNameLength
      ? trimmed
      : trimmed.substring(0, _maxNameLength);
}

/// Normalizes an optional public origin to `scheme://host[:port]` without path,
/// query, fragment, or userinfo. Returns null when invalid.
String? normalizeDiscoveryOrigin(String? raw) {
  if (raw == null) return null;
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  final uri = Uri.tryParse(trimmed);
  if (uri == null ||
      (uri.scheme != 'http' && uri.scheme != 'https') ||
      uri.host.isEmpty ||
      uri.authority.contains('@') ||
      uri.hasQuery ||
      uri.hasFragment ||
      uri.port < 1 ||
      uri.port > 65535) {
    return null;
  }
  if (uri.path.isNotEmpty && uri.path != '/') return null;
  return uri.origin;
}

/// Announcement sent by a Sakuga Gateway in response to a UDP discovery probe.
class GatewayDiscoveryAnnouncement {
  const GatewayDiscoveryAnnouncement({
    required this.id,
    required this.port,
    this.scheme = 'http',
    this.name,
    this.publicOrigin,
    this.protocolVersion = gatewayDiscoveryProtocolVersion,
  });

  final String id;
  final int port;
  final String scheme;
  final String? name;
  final String? publicOrigin;
  final int protocolVersion;

  Map<String, Object?> toJson() => {
    'service': gatewayDiscoveryServiceName,
    'v': protocolVersion,
    'id': id,
    'scheme': scheme,
    'port': port,
    if (name != null && name!.isNotEmpty) 'name': name,
    if (publicOrigin != null && publicOrigin!.isNotEmpty)
      'publicOrigin': publicOrigin,
  };

  Uint8List encodeBytes() => Uint8List.fromList(utf8.encode(jsonEncode(toJson())));

  static GatewayDiscoveryAnnouncement? tryParseBytes(List<int> bytes) {
    if (bytes.isEmpty || bytes.length > gatewayDiscoveryMaxAnnouncementBytes) {
      return null;
    }
    try {
      return tryParseJson(jsonDecode(utf8.decode(bytes)));
    } catch (_) {
      return null;
    }
  }

  static GatewayDiscoveryAnnouncement? tryParseJson(Object? decoded) {
    if (decoded is! Map<String, dynamic>) return null;
    if (decoded['service'] != gatewayDiscoveryServiceName) return null;
    final version = decoded['v'];
    if (version is! int || version < 1) return null;
    final rawId = decoded['id'];
    if (rawId is! String) return null;
    final id = rawId.trim();
    if (id.isEmpty || id.length > _maxIdLength) return null;
    final port = decoded['port'];
    if (port is! int || port < 1 || port > 65535) return null;
    final rawScheme = decoded['scheme'];
    final scheme = rawScheme == 'https' ? 'https' : 'http';
    final name = decoded['name'] is String
        ? sanitizeGatewayDisplayName(decoded['name'] as String)
        : null;
    final publicOrigin = decoded['publicOrigin'] is String
        ? normalizeDiscoveryOrigin(decoded['publicOrigin'] as String)
        : null;
    return GatewayDiscoveryAnnouncement(
      id: id,
      port: port,
      scheme: scheme,
      name: name,
      publicOrigin: publicOrigin,
      protocolVersion: version,
    );
  }
}

/// Verified fingerprint returned by `GET /api/v1/health`.
class GatewayHealthInfo {
  const GatewayHealthInfo({
    required this.ok,
    required this.service,
    required this.protocolVersion,
    required this.id,
    this.name,
  });

  final bool ok;
  final String service;
  final int protocolVersion;
  final String id;
  final String? name;

  static GatewayHealthInfo? tryParseJson(Object? decoded) {
    if (decoded is! Map<String, dynamic>) return null;
    if (decoded['ok'] != true) return null;
    if (decoded['service'] != gatewayDiscoveryServiceName) return null;
    final version = decoded['protocolVersion'];
    if (version is! int || version < 1) return null;
    final rawId = decoded['id'];
    final id = rawId is String ? rawId.trim() : '';
    if (id.length > _maxIdLength) return null;
    final name = decoded['name'] is String
        ? sanitizeGatewayDisplayName(decoded['name'] as String)
        : null;
    return GatewayHealthInfo(
      ok: true,
      service: gatewayDiscoveryServiceName,
      protocolVersion: version,
      id: id,
      name: name,
    );
  }
}

/// A verified Sakuga Gateway discovered on the local network.
class DiscoveredGateway {
  const DiscoveredGateway({
    required this.id,
    required this.url,
    required this.host,
    required this.port,
    this.name,
  });

  final String id;
  final String url;
  final String host;
  final int port;
  final String? name;

  String get displayName =>
      (name != null && name!.trim().isNotEmpty) ? name!.trim() : host;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DiscoveredGateway &&
          id == other.id &&
          url == other.url &&
          host == other.host &&
          port == other.port &&
          name == other.name;

  @override
  int get hashCode => Object.hash(id, url, host, port, name);
}

bool _isLoopbackHost(String host) {
  final lower = host.toLowerCase();
  return lower == 'localhost' || lower == '127.0.0.1' || lower == '::1';
}

/// Builds prioritized candidate base URLs for verifying a UDP announcement
/// received from [sourceAddress].
List<String> buildCandidateGatewayUrls(
  GatewayDiscoveryAnnouncement announcement, {
  required String sourceAddress,
}) {
  final candidates = <String>[];
  void addIfAbsent(String? candidate) {
    if (candidate == null || candidate.isEmpty) return;
    if (!candidates.contains(candidate)) candidates.add(candidate);
  }

  final sourceIsLoopback = _isLoopbackHost(sourceAddress);
  final origin = normalizeDiscoveryOrigin(announcement.publicOrigin);
  final originUri = origin == null ? null : Uri.tryParse(origin);

  // Build direct URL from the UDP responder's observed source address.
  String? directUrl;
  final trimmedSource = sourceAddress.trim();
  if (trimmedSource.isNotEmpty) {
    try {
      directUrl = Uri(
        scheme: announcement.scheme,
        host: trimmedSource,
        port: announcement.port,
      ).origin;
    } on FormatException {
      directUrl = null;
    }
  }

  // Prefer a non-loopback publicOrigin when explicitly configured (for example
  // an HTTPS reverse proxy or mapped external port), otherwise verify the
  // direct source IP first.
  if (originUri != null &&
      (!_isLoopbackHost(originUri.host) || sourceIsLoopback)) {
    if (originUri.scheme == 'https' || originUri.host == trimmedSource) {
      addIfAbsent(origin);
      addIfAbsent(directUrl);
    } else {
      addIfAbsent(directUrl);
      addIfAbsent(origin);
    }
  } else {
    addIfAbsent(directUrl);
  }

  return candidates;
}
