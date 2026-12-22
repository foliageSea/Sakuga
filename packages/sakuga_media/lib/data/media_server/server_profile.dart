enum MediaServerType { jellyfin, emby, fnmovie, ugreen, webdav, openlist }

/// Per-server online metadata scraping mode for directory-based servers
/// (WebDAV, OpenList / AList, and future SMB).
enum WebDavMetadataMode { off, auto, bangumi, tmdb }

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
      this == MediaServerType.webdav || this == MediaServerType.openlist;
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

  bool get isWebDavMetadataEnabled =>
      type.supportsDirectoryMetadata &&
      webDavMetadataMode != WebDavMetadataMode.off;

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
  );
}
