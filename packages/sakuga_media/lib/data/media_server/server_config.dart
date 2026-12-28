import 'dart:convert';
import 'dart:typed_data';

import '../local/local_media_paths.dart';
import '../ugreen/ugreen_transport.dart';
import 'server_profile.dart';

const serverConfigMaxBytes = 1024 * 1024;

class ServerConfig {
  static const _format = 'sakuga-server-config';
  static const _version = 1;

  static Uint8List encode(
    List<ServerProfile> servers, {
    required bool includeCredentials,
  }) {
    final bytes = utf8.encode(
      const JsonEncoder.withIndent('  ').convert({
        'format': _format,
        'version': _version,
        'servers': [
          for (final server in servers)
            {
              'name': server.name,
              'type': server.type.name,
              'baseUrl': _baseUrl(server.baseUrl, server.type),
              if (server.usesAccount) ...{
                'username': server.username,
                if (server.type != MediaServerType.fnmovie)
                  'userId': server.userId,
                if (includeCredentials) ...{
                  'accessToken': server.accessToken,
                  'deviceId': server.deviceId,
                  'remoteServerId': server.remoteServerId,
                  if (server.type == MediaServerType.local &&
                  server.gatewayServerId.isNotEmpty)
                'gatewayServerId': server.gatewayServerId,
              if (server.type == MediaServerType.local &&
                  server.gatewayInstanceId.isNotEmpty)
                'gatewayInstanceId': server.gatewayInstanceId,
            },
              } else if (includeCredentials)
                'apiKey': server.apiKey,
              if (server.type == MediaServerType.ugreen &&
                  server.certificateFingerprint.isNotEmpty)
                'certificateFingerprint': server.certificateFingerprint,
              if (server.type.supportsDirectoryMetadata &&
                  server.webDavMetadataMode != WebDavMetadataMode.off)
                'webDavMetadataMode': server.webDavMetadataMode.name,
              if (server.type.supportsDirectoryBrowsing &&
                  server.directoryLibraries.isNotEmpty)
                'directoryLibraries': [
                  for (final lib in DirectoryLibrary.normalizeList(
                    server.directoryLibraries,
                  ))
                    lib.toJson(),
                ],
              if (server.type == MediaServerType.local &&
                  server.gatewayServerId.isNotEmpty)
                'gatewayServerId': server.gatewayServerId,
              if (server.type == MediaServerType.local &&
                  server.gatewayInstanceId.isNotEmpty)
                'gatewayInstanceId': server.gatewayInstanceId,
            },
        ],
      }),
    );
    if (bytes.length > serverConfigMaxBytes) throw const FormatException();
    return bytes;
  }

  static List<ServerProfile> decode(Uint8List bytes) {
    if (bytes.length > serverConfigMaxBytes) throw const FormatException();
    final document = jsonDecode(utf8.decode(bytes));
    if (document is! Map<String, dynamic> ||
        document['format'] != _format ||
        document['version'] is! int ||
        document['version'] != _version ||
        document['servers'] is! List) {
      throw const FormatException();
    }
    return (document['servers'] as List).map(_decodeServer).toList();
  }

  static ServerProfile _decodeServer(Object? entry) {
    if (entry is! Map<String, dynamic>) throw const FormatException();
    String read(String key, {bool required = false}) {
      if (!required && !entry.containsKey(key)) return '';
      final value = entry[key];
      if (value is! String || (required && value.trim().isEmpty)) {
        throw const FormatException();
      }
      return value;
    }

    final typeName = read('type', required: true);
    final type = MediaServerType.values
        .where((value) => value.name == typeName)
        .firstOrNull;
    if (type == null) throw const FormatException();
    final server = ServerProfile(
      id: '',
      name: read('name', required: true).trim(),
      baseUrl: _baseUrl(read('baseUrl', required: true), type),
      type: type,
      apiKey: read('apiKey'),
      accessToken: read('accessToken'),
      username: read('username').trim(),
      userId: read('userId'),
      deviceId: read('deviceId'),
      remoteServerId: read('remoteServerId'),
      certificateFingerprint: type == MediaServerType.ugreen
          ? normalizeUgreenFingerprint(read('certificateFingerprint'))
          : '',
      webDavMetadataMode: type.supportsDirectoryMetadata
          ? (WebDavMetadataMode.values
                    .where((m) => m.name == read('webDavMetadataMode'))
                    .firstOrNull ??
                WebDavMetadataMode.off)
          : WebDavMetadataMode.off,
      directoryLibraries: type.supportsDirectoryBrowsing
          ? _decodeDirectoryLibraries(entry['directoryLibraries'])
          : const [],
      gatewayServerId: type == MediaServerType.local
          ? read('gatewayServerId').trim()
          : '',
      gatewayInstanceId: type == MediaServerType.local
          ? read('gatewayInstanceId').trim()
          : '',
    );
    if (server.apiKey.isNotEmpty &&
        (server.usesAccount ||
            server.accessToken.isNotEmpty ||
            server.username.isNotEmpty)) {
      throw const FormatException();
    }
    return server;
  }

  static List<DirectoryLibrary> _decodeDirectoryLibraries(Object? raw) {
    if (raw == null) return const [];
    if (raw is! List) throw const FormatException();
    final parsed = <DirectoryLibrary>[];
    for (final item in raw) {
      if (item is! Map<String, dynamic>) throw const FormatException();
      final path = item['path'];
      final name = item['name'];
      if (path is! String || path.trim().isEmpty) throw const FormatException();
      if (name != null && name is! String) throw const FormatException();
      parsed.add(DirectoryLibrary(path: path, name: (name ?? '').trim()));
    }
    return DirectoryLibrary.normalizeList(parsed);
  }

  static String _baseUrl(String value, MediaServerType type) {
    if (type == MediaServerType.local) {
      return normalizeLocalMountPath(value);
    }
    final uri = Uri.tryParse(value.trim());
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty ||
        uri.authority.contains('@') ||
        uri.hasQuery ||
        uri.hasFragment ||
        uri.port < 1 ||
        uri.port > 65535) {
      throw const FormatException();
    }
    return type == MediaServerType.ugreen
        ? normalizeUgreenBaseUrl(value)
        : uri.toString().replaceFirst(RegExp(r'/+$'), '');
  }
}

typedef ServerConfigMerge = ({
  List<ServerProfile> added,
  List<ServerProfile> skipped,
});

ServerConfigMerge previewServerConfigMerge(
  List<ServerProfile> current,
  List<ServerProfile> incoming,
) {
  ({MediaServerType type, String url, bool account, String username}) identity(
    ServerProfile server,
  ) {
    var url = server.baseUrl;
    try {
      url = ServerConfig._baseUrl(url, server.type);
    } on FormatException {
      // Older local profiles may not meet the backup format's URL rules.
    }
    return (
      type: server.type,
      url: url,
      account: server.usesAccount,
      username: server.username.trim(),
    );
  }

  final seen = current.map(identity).toSet();
  final added = <ServerProfile>[];
  final skipped = <ServerProfile>[];
  for (final server in incoming) {
    (seen.add(identity(server)) ? added : skipped).add(server);
  }
  return (added: added, skipped: skipped);
}
