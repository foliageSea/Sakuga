import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sakuga_media/gateway_codec.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/settings/settings.dart';
import '../media_server/media_models.dart';
import '../media_server/server_config.dart';
import '../media_server/server_profile.dart';
import 'gateway_api.dart';
import 'gateway_auth.dart';

class GatewayServerRecord {
  const GatewayServerRecord({
    required this.profile,
    required this.accountMode,
    required this.revision,
    this.needsOriginAuthorization = false,
  });

  final ServerProfile profile;
  final bool accountMode;
  final int revision;
  final bool needsOriginAuthorization;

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
        directoryLibraries: json['directoryLibraries'] is List
            ? DirectoryLibrary.normalizeList(
                (json['directoryLibraries'] as List)
                    .whereType<Map<String, dynamic>>()
                    .map(DirectoryLibrary.fromJson),
              )
            : const [],
      ),
      accountMode: authMode == 'account',
      revision: json['revision'] as int,
      needsOriginAuthorization: json['needsOriginAuthorization'] == true,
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
    this.directoryLibraries = const [],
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
  final List<DirectoryLibrary> directoryLibraries;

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
    if (type.supportsDirectoryBrowsing)
      'directoryLibraries': [
        for (final lib in DirectoryLibrary.normalizeList(directoryLibraries))
          lib.toJson(),
      ],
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

  Future<({bool enabled, List<String> roots})> fetchLocalRoots() async {
    final result = await api.request('GET', ['local-roots']);
    if (result case {
      'enabled': final bool enabled,
      'roots': final List rawRoots,
    }) {
      return (
        enabled: enabled,
        roots: [
          for (final r in rawRoots)
            if (r is String && r.isNotEmpty) r,
        ],
      );
    }
    return (enabled: false, roots: const <String>[]);
  }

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

  Future<List<({String name, String path})>> listDraftDirectories(
    GatewayServerDraft draft, {
    required String path,
    GatewayServerRecord? existing,
  }) async {
    final result = await api.request(
      'POST',
      ['servers', 'directories'],
      body: {
        ...draft.toJson(existing: existing, test: true),
        'path': path,
      },
    );
    return _decodeDirectories(result);
  }

  Future<List<({String name, String path})>> listServerDirectories(
    String serverId, {
    required String path,
  }) async {
    final result = await api.request(
      'GET',
      ['servers', serverId, 'directories'],
      query: {'path': path},
    );
    return _decodeDirectories(result);
  }

  Future<void> updateDirectoryLibraries(
    GatewayServerRecord existing,
    List<DirectoryLibrary> libraries,
  ) async {
    final result = await api.request(
      'PATCH',
      ['servers', existing.profile.id],
      body: {
        'revision': existing.revision,
        'directoryLibraries': [
          for (final lib in DirectoryLibrary.normalizeList(libraries))
            lib.toJson(),
        ],
      },
    );
    final record = GatewayServerRecord.fromJson(result);
    _records[record.profile.id] = record;
  }

  static List<({String name, String path})> _decodeDirectories(Object? result) {
    if (result case {'entries': final List entries}) {
      return [
        for (final entry in entries.whereType<Map<String, dynamic>>())
          if (entry['name'] is String && entry['path'] is String)
            (name: entry['name'] as String, path: entry['path'] as String),
      ];
    }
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

  /// Normalizes existing gateway records before merge preview so API-key
  /// servers match the same identity tuple as [ServerConfig] entries.
  ServerConfigMerge previewImport(
    List<ServerProfile> current,
    List<ServerProfile> incoming,
  ) {
    final normalized = [
      for (final server in current)
        if (_records[server.id] case final record? when !record.accountMode)
          server.copyWith(username: '', userId: '', accessToken: '')
        else
          server,
    ];
    return previewServerConfigMerge(normalized, incoming);
  }

  Future<Uint8List> exportConfig({required bool includeCredentials}) =>
      api.requestBytes(
        'POST',
        ['servers', 'export'],
        body: {'includeCredentials': includeCredentials},
      );

  Future<({int added, int skipped})> importConfig(Uint8List bytes) async {
    final result = await api.request(
      'POST',
      ['servers', 'import'],
      rawBody: bytes,
    );
    if (result case {'added': final int added, 'skipped': final int skipped}) {
      return (added: added, skipped: skipped);
    }
    throw const GatewayFailure('invalidData');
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
