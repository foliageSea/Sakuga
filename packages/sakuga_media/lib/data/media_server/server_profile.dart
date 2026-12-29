enum MediaServerType { jellyfin, emby, fnmovie, ugreen, openlist, webdav, local }

/// Per-server online metadata scraping mode for directory-based servers
/// (WebDAV, OpenList / AList, and future SMB).
enum WebDavMetadataMode { off, auto, bangumi, tmdb }

/// A user-selected directory mapped to a media library category on a
/// directory-browsing server (WebDAV, OpenList / AList, and future SMB).
class DirectoryLibrary {
  const DirectoryLibrary({required this.path, this.name = ''});

  /// Canonical relative path from the server root, e.g. `/Anime` or `/Media/Movies`.
  final String path;

  /// Optional custom display name. When empty, falls back to the directory's
  /// basename (or server label if root `/`).
  final String name;

  String get defaultName {
    final normalized = normalizeDirectoryPath(path);
    if (normalized == '/') return '/';
    final idx = normalized.lastIndexOf('/');
    return idx < 0 ? normalized : normalized.substring(idx + 1);
  }

  String displayName({String rootFallback = '/'}) {
    final trimmed = name.trim();
    if (trimmed.isNotEmpty) return trimmed;
    final normalized = normalizeDirectoryPath(path);
    if (normalized == '/') return rootFallback;
    return defaultName;
  }

  DirectoryLibrary copyWith({String? path, String? name}) =>
      DirectoryLibrary(path: path ?? this.path, name: name ?? this.name);

  Map<String, Object> toJson() => {
    'path': normalizeDirectoryPath(path),
    if (name.trim().isNotEmpty) 'name': name.trim(),
  };

  factory DirectoryLibrary.fromJson(Map<String, dynamic> json) =>
      DirectoryLibrary(
        path: normalizeDirectoryPath(json['path'] as String? ?? '/'),
        name: (json['name'] as String? ?? '').trim(),
      );

  static String normalizeDirectoryPath(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty || trimmed == '/') return '/';
    final segments = <String>[];
    for (final segment in trimmed.split('/')) {
      if (segment.isEmpty || segment == '.') continue;
      if (segment == '..') {
        if (segments.isNotEmpty) segments.removeLast();
        continue;
      }
      segments.add(segment);
    }
    return segments.isEmpty ? '/' : '/${segments.join('/')}';
  }

  static List<DirectoryLibrary> normalizeList(
    Iterable<DirectoryLibrary> entries,
  ) {
    final seen = <String>{};
    final result = <DirectoryLibrary>[];
    for (final entry in entries) {
      final normalized = normalizeDirectoryPath(entry.path);
      if (seen.add(normalized)) {
        result.add(DirectoryLibrary(path: normalized, name: entry.name.trim()));
      }
    }
    return result;
  }

  @override
  bool operator ==(Object other) =>
      other is DirectoryLibrary &&
      normalizeDirectoryPath(path) == normalizeDirectoryPath(other.path) &&
      name.trim() == other.name.trim();

  @override
  int get hashCode => Object.hash(normalizeDirectoryPath(path), name.trim());
}

extension MediaServerCapabilities on MediaServerType {
  bool get supportsPlaybackQuality =>
      this == MediaServerType.jellyfin || this == MediaServerType.emby;
  bool get supportsRemotePlayed => supportsPlaybackQuality;
  bool get supportsManualPlayed => true;
  bool get supportsLibraryOptions => supportsPlaybackQuality;
  bool get supportsLibraryGenreFilter =>
      supportsLibraryOptions || this == MediaServerType.ugreen;
  bool get supportsRecentlyAdded =>
      supportsPlaybackQuality ||
      this == MediaServerType.ugreen ||
      supportsDirectoryBrowsing;
  bool get syncsPlaybackProgress =>
      this != MediaServerType.ugreen && !supportsDirectoryBrowsing;
  bool get supportsDirectoryBrowsing =>
      this == MediaServerType.webdav ||
      this == MediaServerType.openlist ||
      this == MediaServerType.local;
  bool get isLocalMount => this == MediaServerType.local;
  bool get supportsDirectoryMetadata => supportsDirectoryBrowsing;
  bool get supportsApiKeyAuth =>
      this == MediaServerType.jellyfin || this == MediaServerType.openlist;
  bool get allowsAnonymousAccount => supportsDirectoryBrowsing;
}

class ServerProfile {
  const ServerProfile({
    required this.id,
    required this.name,
    required this.baseUrl,
    this.apiKey = '',
    this.type = MediaServerType.jellyfin,
    this.accessToken = '',
    this.userId = '',
    this.username = '',
    this.deviceId = '',
    this.remoteServerId = '',
    this.certificateFingerprint = '',
    this.webDavMetadataMode = WebDavMetadataMode.off,
    this.directoryLibraries = const [],
    this.gatewayServerId = '',
    this.gatewayInstanceId = '',
  });

  final String id;
  final String name;
  final String baseUrl;
  final String apiKey;
  final MediaServerType type;

  final String accessToken;
  final String userId;
  final String username;
  final String deviceId;
  final String remoteServerId;
  final String certificateFingerprint;
  final WebDavMetadataMode webDavMetadataMode;
  final List<DirectoryLibrary> directoryLibraries;

  /// Non-empty on native clients when this `MediaServerType.local` server is
  /// mounted on the connected Sakuga Gateway rather than on the local device.
  final String gatewayServerId;

  /// Instance ID of the gateway hosting this mounted local library.
  final String gatewayInstanceId;

  /// True when this server is a gateway-hosted local mount accessed remotely
  /// from a native client via the gateway API.
  bool get isGatewayHostedLocal =>
      type == MediaServerType.local && gatewayServerId.isNotEmpty;

  /// True when this server points directly to a directory on the current host.
  bool get isDeviceLocalMount =>
      type == MediaServerType.local && gatewayServerId.isEmpty;

  bool get isWebDavMetadataEnabled =>
      type.supportsDirectoryMetadata &&
      webDavMetadataMode != WebDavMetadataMode.off;
  bool get supportsLibraryOptions =>
      type.supportsLibraryOptions || isWebDavMetadataEnabled;
  bool get supportsLibraryGenreFilter =>
      type.supportsLibraryGenreFilter || isWebDavMetadataEnabled;

  bool get usesAccount => switch (type) {
    MediaServerType.jellyfin =>
      accessToken.isNotEmpty || userId.isNotEmpty || username.isNotEmpty,
    MediaServerType.openlist =>
      apiKey.isEmpty &&
      (accessToken.isNotEmpty || userId.isNotEmpty || username.isNotEmpty),
    _ => true,
  };

  ServerProfile copyWith({
    String? id,
    String? name,
    String? baseUrl,
    String? apiKey,
    MediaServerType? type,
    String? accessToken,
    String? userId,
    String? username,
    String? deviceId,
    String? remoteServerId,
    String? certificateFingerprint,
    WebDavMetadataMode? webDavMetadataMode,
    List<DirectoryLibrary>? directoryLibraries,
    String? gatewayServerId,
    String? gatewayInstanceId,
  }) => ServerProfile(
    id: id ?? this.id,
    name: name ?? this.name,
    baseUrl: baseUrl ?? this.baseUrl,
    apiKey: apiKey ?? this.apiKey,
    type: type ?? this.type,
    accessToken: accessToken ?? this.accessToken,
    userId: userId ?? this.userId,
    username: username ?? this.username,
    deviceId: deviceId ?? this.deviceId,
    remoteServerId: remoteServerId ?? this.remoteServerId,
    certificateFingerprint:
        certificateFingerprint ?? this.certificateFingerprint,
    webDavMetadataMode: webDavMetadataMode ?? this.webDavMetadataMode,
    directoryLibraries: directoryLibraries ?? this.directoryLibraries,
    gatewayServerId: gatewayServerId ?? this.gatewayServerId,
    gatewayInstanceId: gatewayInstanceId ?? this.gatewayInstanceId,
  );

  Map<String, Object> toJson() => {
    'id': id,
    'name': name,
    'baseUrl': baseUrl,
    'apiKey': usesAccount ? '' : apiKey,
    'type': type.name,
    if (type == MediaServerType.ugreen && certificateFingerprint.isNotEmpty)
      'certificateFingerprint': certificateFingerprint,
    if (type.supportsDirectoryMetadata &&
        webDavMetadataMode != WebDavMetadataMode.off)
      'webDavMetadataMode': webDavMetadataMode.name,
    if (type.supportsDirectoryBrowsing && directoryLibraries.isNotEmpty)
      'directoryLibraries': [
        for (final lib in DirectoryLibrary.normalizeList(directoryLibraries))
          lib.toJson(),
      ],
    if (type == MediaServerType.local && gatewayServerId.isNotEmpty)
      'gatewayServerId': gatewayServerId,
    if (type == MediaServerType.local && gatewayInstanceId.isNotEmpty)
      'gatewayInstanceId': gatewayInstanceId,
    if (usesAccount) ...{
      'accessToken': accessToken,
      'userId': userId,
      'username': username,
      'deviceId': deviceId,
      'remoteServerId': remoteServerId,
    },
  };

  factory ServerProfile.fromJson(Map<String, dynamic> json) => ServerProfile(
    id: json['id'] as String? ?? '',
    name: json['name'] as String? ?? '',
    baseUrl: json['baseUrl'] as String? ?? '',
    apiKey: json['apiKey'] as String? ?? '',
    type: json['type'] == null
        ? MediaServerType.jellyfin
        : MediaServerType.values.byName(json['type'] as String),
    accessToken: json['accessToken'] as String? ?? '',
    userId: json['userId'] as String? ?? '',
    username: json['username'] as String? ?? '',
    deviceId: json['deviceId'] as String? ?? '',
    remoteServerId: json['remoteServerId'] as String? ?? '',
    certificateFingerprint: json['certificateFingerprint'] as String? ?? '',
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
    gatewayServerId: json['gatewayServerId'] as String? ?? '',
    gatewayInstanceId: json['gatewayInstanceId'] as String? ?? '',
  );
}
