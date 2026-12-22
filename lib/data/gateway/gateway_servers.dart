import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sakuga_media/gateway_codec.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/settings/settings.dart';
import '../media_server/media_models.dart';
import '../media_server/server_profile.dart';
import 'gateway_api.dart';
import 'gateway_auth.dart';

class GatewayServerRecord {
  const GatewayServerRecord({
    required this.profile,
    required this.accountMode,
    required this.revision,
  });

  final ServerProfile profile;
  final bool accountMode;
  final int revision;

  factory GatewayServerRecord.fromJson(Object? value) {
    final json = value as Map<String, dynamic>;
    final authMode = json['authMode'] as String;
    if (authMode != 'account' && authMode != 'apiKey') {
      throw const FormatException();
    }
    return GatewayServerRecord(
      profile: ServerProfile(
        id: json['id'] as String,
        name: json['name'] as String,
        baseUrl: json['baseUrl'] as String,
        type: MediaServerType.values.byName(json['type'] as String),
        username: (json['username'] as String?) ?? '',
        userId: json['configured'] == true ? json['userId'] as String : '',
        certificateFingerprint:
            (json['certificateFingerprint'] as String?) ?? '',
        webDavMetadataMode:
            WebDavMetadataMode.values
                .where((m) => m.name == json['webDavMetadataMode'])
                .firstOrNull ??
            WebDavMetadataMode.off,
      ),
      accountMode: authMode == 'account',
      revision: json['revision'] as int,
    );
  }
}

class GatewayServerDraft {
  const GatewayServerDraft({
    required this.name,
    required this.baseUrl,
    required this.type,
    required this.accountMode,
    required this.username,
    this.password,
    this.apiKey,
    this.userId,
    this.fingerprint,
    this.webDavMetadataMode = WebDavMetadataMode.off,
  });

  final String name;
  final String baseUrl;
  final MediaServerType type;
  final bool accountMode;
  final String username;
  final String? password;
  final String? apiKey;
  final String? userId;
  final String? fingerprint;
  final WebDavMetadataMode webDavMetadataMode;

  Map<String, Object?> toJson({
    GatewayServerRecord? existing,
    bool test = false,
  }) => {
    'name': name,
    'baseUrl': baseUrl,
    'type': type.name,
    'authMode': accountMode ? 'account' : 'apiKey',
    'username': username,
    'password': ?password,
    'apiKey': ?apiKey,
    'userId': ?userId,
    'certificateFingerprint': ?fingerprint,
    if (type.supportsDirectoryMetadata)
      'webDavMetadataMode': webDavMetadataMode.name,
    'revision': ?existing?.revision,
    if (test) 'id': ?existing?.profile.id,
  };
}

class GatewayServerDirectory {
  GatewayServerDirectory(this.api, this.preferences);

  final GatewayApi api;
  final SharedPreferencesAsync preferences;
  static const _activeKey = 'sakuga.web.activeServer.v1';
  final _records = <String, GatewayServerRecord>{};

  GatewayServerRecord? recordFor(String id) => _records[id];

  Future<List<ServerProfile>> load() async {
    final result = await api.request('GET', ['servers']);
    if (result is! List) throw const GatewayFailure('invalidData');
    final records = result.map(GatewayServerRecord.fromJson).toList();
    _records
      ..clear()
      ..addEntries(
        records.map((record) => MapEntry(record.profile.id, record)),
      );
    String? active;
    try {
      active = await preferences.getString(_activeKey);
    } catch (_) {
      // Storage may be disabled in the browser; browsing remains available.
    }
    return [
      if (_records[active] case final selected?) selected.profile,
      for (final entry in records)
        if (entry.profile.id != active) entry.profile,
    ];
  }

  Future<void> setActive(String id) async {
    try {
      await preferences.setString(_activeKey, id);
    } catch (_) {
      // The current tab can still switch without persisting its preference.
    }
  }

  /// Returns the exact origin to confirm, or null when already authorized.
  Future<String?> authorize({
    required String baseUrl,
    required MediaServerType type,
    String? confirmedOrigin,
  }) async {
    final result = await api.request(
      'POST',
      ['servers', 'authorize'],
      body: {
        'baseUrl': baseUrl,
        'type': type.name,
        'confirmedOrigin': ?confirmedOrigin,
      },
    );
    if (result case {'origin': null}) return null;
    if (result case {'origin': final String origin}
        when confirmedOrigin == null && origin.isNotEmpty) {
      return origin;
    }
    throw const GatewayFailure('invalidData');
  }

  Future<List<MediaUser>> test(
    GatewayServerDraft draft, {
    GatewayServerRecord? existing,
  }) async {
    final result = await api.request('POST', [
      'servers',
      'test',
    ], body: draft.toJson(existing: existing, test: true));
    if (result case {'users': final List users}) {
      return users
          .cast<Map<String, dynamic>>()
          .map(GatewayCodec.decodeUser)
          .toList();
    }
    throw const GatewayFailure('invalidData');
  }

  Future<String> fingerprint(String baseUrl) async {
    final result = await api.request(
      'POST',
      ['servers', 'fingerprint'],
      body: {'baseUrl': baseUrl},
    );
    if (result case {'fingerprint': final String value}) return value;
    throw const GatewayFailure('invalidData');
  }

  Future<void> save(
    GatewayServerDraft draft, {
    GatewayServerRecord? existing,
  }) async {
    final result = await api.request(existing == null ? 'POST' : 'PATCH', [
      'servers',
      if (existing != null) existing.profile.id,
    ], body: draft.toJson(existing: existing));
    final record = GatewayServerRecord.fromJson(result);
    _records[record.profile.id] = record;
  }

  Future<void> remove(GatewayServerRecord record) async {
    await api.request(
      'DELETE',
      ['servers', record.profile.id],
      query: {'revision': '${record.revision}'},
    );
    _records.remove(record.profile.id);
  }
}

final gatewayServerDirectoryProvider = Provider<GatewayServerDirectory>((ref) {
  // A fresh directory/cached revision set after logging out or logging in.
  ref.watch(gatewayAuthProvider.select((auth) => auth.value == true));
  return GatewayServerDirectory(
    ref.watch(gatewayApiProvider),
    ref.watch(preferencesProvider),
  );
});
