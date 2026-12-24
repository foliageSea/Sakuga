import 'dart:convert';
import 'dart:io' show InternetAddress, InternetAddressType;

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:shared_preferences/shared_preferences.dart';

/// Persisted native-to-gateway synchronization settings.
class GatewaySyncConfig {
  const GatewaySyncConfig({
    this.gatewayUrl = '',
    this.tokenId = '',
    this.accessToken = '',
    this.deviceName = '',
    this.syncServers = true,
    this.syncCredentials = false,
    this.syncProgress = true,
    this.syncMetadataBindings = true,
    this.lastSyncVersion = 0,
    this.lastSyncedAtMs,
  });

  final String gatewayUrl;
  final String tokenId;
  final String accessToken;
  final String deviceName;
  final bool syncServers;
  final bool syncCredentials;
  final bool syncProgress;
  final bool syncMetadataBindings;
  final int lastSyncVersion;
  final int? lastSyncedAtMs;

  bool get isConnected =>
      gatewayUrl.trim().isNotEmpty && accessToken.trim().isNotEmpty;

  DateTime? get lastSyncedAt => lastSyncedAtMs == null
      ? null
      : DateTime.fromMillisecondsSinceEpoch(lastSyncedAtMs!, isUtc: true);

  GatewaySyncConfig copyWith({
    String? gatewayUrl,
    String? tokenId,
    String? accessToken,
    String? deviceName,
    bool? syncServers,
    bool? syncCredentials,
    bool? syncProgress,
    bool? syncMetadataBindings,
    int? lastSyncVersion,
    int? lastSyncedAtMs,
    bool clearLastSyncedAt = false,
  }) => GatewaySyncConfig(
    gatewayUrl: gatewayUrl ?? this.gatewayUrl,
    tokenId: tokenId ?? this.tokenId,
    accessToken: accessToken ?? this.accessToken,
    deviceName: deviceName ?? this.deviceName,
    syncServers: syncServers ?? this.syncServers,
    syncCredentials: syncCredentials ?? this.syncCredentials,
    syncProgress: syncProgress ?? this.syncProgress,
    syncMetadataBindings: syncMetadataBindings ?? this.syncMetadataBindings,
    lastSyncVersion: lastSyncVersion ?? this.lastSyncVersion,
    lastSyncedAtMs: clearLastSyncedAt
        ? null
        : (lastSyncedAtMs ?? this.lastSyncedAtMs),
  );

  Map<String, Object?> toJson() => {
    'gatewayUrl': gatewayUrl,
    'tokenId': tokenId,
    'accessToken': accessToken,
    'deviceName': deviceName,
    'syncServers': syncServers,
    'syncCredentials': syncCredentials,
    'syncProgress': syncProgress,
    'syncMetadataBindings': syncMetadataBindings,
    'lastSyncVersion': lastSyncVersion,
    if (lastSyncedAtMs != null) 'lastSyncedAtMs': lastSyncedAtMs,
  };

  factory GatewaySyncConfig.fromJson(Map<String, dynamic> json) =>
      GatewaySyncConfig(
        gatewayUrl: (json['gatewayUrl'] as String? ?? '').trim(),
        tokenId: (json['tokenId'] as String? ?? '').trim(),
        accessToken: (json['accessToken'] as String? ?? '').trim(),
        deviceName: (json['deviceName'] as String? ?? '').trim(),
        syncServers: json['syncServers'] != false,
        syncCredentials: json['syncCredentials'] == true,
        syncProgress: json['syncProgress'] != false,
        syncMetadataBindings: json['syncMetadataBindings'] != false,
        lastSyncVersion: json['lastSyncVersion'] is int &&
                (json['lastSyncVersion'] as int) >= 0
            ? json['lastSyncVersion'] as int
            : 0,
        lastSyncedAtMs: json['lastSyncedAtMs'] is int
            ? json['lastSyncedAtMs'] as int
            : null,
      );
}

enum SyncGatewayUrlStatus {
  validHttps,
  validLanHttp,
  insecurePublicHttp,
  invalid,
}

/// Validates and normalizes a Sakuga Gateway URL for native sync.
/// Allows `https://` for any host and `http://` only for loopback or private
/// LAN hosts (RFC 1918 / ULA / `.local` / `.lan` / single-label hostnames).
({String? normalizedUrl, SyncGatewayUrlStatus status}) validateSyncGatewayUrl(
  String raw,
) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) {
    return (normalizedUrl: null, status: SyncGatewayUrlStatus.invalid);
  }
  final withScheme = trimmed.contains('://') ? trimmed : 'https://$trimmed';
  final uri = Uri.tryParse(withScheme);
  if (uri == null ||
      (uri.scheme != 'https' && uri.scheme != 'http') ||
      uri.host.isEmpty ||
      uri.authority.contains('@') ||
      uri.hasQuery ||
      uri.hasFragment ||
      uri.port < 1 ||
      uri.port > 65535) {
    return (normalizedUrl: null, status: SyncGatewayUrlStatus.invalid);
  }
  final cleanPath = uri.path.replaceFirst(RegExp(r'/+$'), '');
  final normalized = uri.replace(path: cleanPath).toString();
  if (uri.scheme == 'https') {
    return (
      normalizedUrl: normalized,
      status: SyncGatewayUrlStatus.validHttps,
    );
  }
  if (_isPrivateOrLocalHost(uri.host)) {
    return (
      normalizedUrl: normalized,
      status: SyncGatewayUrlStatus.validLanHttp,
    );
  }
  return (
    normalizedUrl: normalized,
    status: SyncGatewayUrlStatus.insecurePublicHttp,
  );
}

bool _isPrivateOrLocalHost(String host) {
  final lower = host.toLowerCase();
  if (lower == 'localhost' ||
      lower.endsWith('.local') ||
      lower.endsWith('.lan') ||
      lower.endsWith('.internal') ||
      !lower.contains('.')) {
    return true;
  }
  if (kIsWeb) return false;
  final ip = InternetAddress.tryParse(host);
  if (ip == null) return false;
  if (ip.isLoopback || ip.isLinkLocal) return true;
  final b = ip.rawAddress;
  if (ip.type == InternetAddressType.IPv4 && b.length == 4) {
    if (b[0] == 10 || b[0] == 127) return true;
    if (b[0] == 172 && b[1] >= 16 && b[1] <= 31) return true;
    if (b[0] == 192 && b[1] == 168) return true;
    if (b[0] == 100 && b[1] >= 64 && b[1] <= 127) return true; // CGNAT / Tailscale
  }
  if (ip.type == InternetAddressType.IPv6 && b.length == 16) {
    if ((b[0] & 0xfe) == 0xfc) return true; // fc00::/7 ULA
  }
  return false;
}

String defaultSyncDeviceName() => switch (defaultTargetPlatform) {
  TargetPlatform.android => 'Sakuga Android',
  TargetPlatform.macOS => 'Sakuga macOS',
  TargetPlatform.windows => 'Sakuga Windows',
  TargetPlatform.linux => 'Sakuga Linux',
  TargetPlatform.iOS => 'Sakuga iOS',
  TargetPlatform.fuchsia => 'Sakuga Device',
};

abstract interface class GatewaySyncConfigRepository {
  Future<GatewaySyncConfig> load();
  Future<void> save(GatewaySyncConfig config);
  Future<void> clear();
}

class PreferencesGatewaySyncConfigRepository
    implements GatewaySyncConfigRepository {
  PreferencesGatewaySyncConfigRepository(this.preferences);

  final SharedPreferencesAsync preferences;
  static const key = 'sakuga.gateway_sync.v1';

  @override
  Future<GatewaySyncConfig> load() async {
    try {
      final raw = await preferences.getString(key);
      if (raw == null || raw.isEmpty) return const GatewaySyncConfig();
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return const GatewaySyncConfig();
      return GatewaySyncConfig.fromJson(decoded);
    } catch (_) {
      return const GatewaySyncConfig();
    }
  }

  @override
  Future<void> save(GatewaySyncConfig config) async {
    await preferences.setString(key, jsonEncode(config.toJson()));
  }

  @override
  Future<void> clear() async {
    await preferences.remove(key);
  }
}
