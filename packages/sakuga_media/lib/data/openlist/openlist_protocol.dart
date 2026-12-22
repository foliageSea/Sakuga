import 'dart:convert';

import '../../core/app_exception.dart';
import '../webdav/webdav_protocol.dart';

/// Local-only metadata headers attached to OpenList artwork resources so native
/// [ArtworkFileService] can send the token only to the OpenList origin and
/// strip it on cross-origin 302 redirects.
const openListArtworkProfileHeader = 'x-sakuga-openlist-profile';
const openListArtworkOriginHeader = 'x-sakuga-openlist-origin';
const openListArtworkTokenHeader = 'x-sakuga-openlist-token';

const _ignoredNames = <String>{
  '.ds_store',
  'thumbs.db',
  '@eadir',
  '#recycle',
  '.trash',
};

/// Resolves an OpenList / AList REST API path (e.g. `/api/fs/list`) against
/// [baseUri], preserving any reverse-proxy subpath on [baseUri].
Uri openListApiUri(Uri baseUri, String apiPath) {
  final baseSegments = baseUri.pathSegments
      .where((s) => s.isNotEmpty)
      .toList();
  final relSegments = apiPath.split('/').where((s) => s.isNotEmpty).toList();
  final all = [...baseSegments, ...relSegments];
  return baseUri.replace(
    path: '/${all.map(Uri.encodeComponent).join('/')}',
    query: null,
    fragment: null,
  );
}

/// Builds a direct (`/d/...`) or server-proxied (`/p/...`) download URI for
/// [relativePath], attaching the anti-hotlink `sign` parameter when present.
Uri openListDownloadUri(
  Uri baseUri,
  String relativePath, {
  String? sign,
  bool proxy = false,
}) {
  final baseSegments = baseUri.pathSegments
      .where((s) => s.isNotEmpty)
      .toList();
  final relSegments = WebDavPathCodec.normalizeRelativePath(
    relativePath,
  ).split('/').where((s) => s.isNotEmpty).toList();
  final all = [...baseSegments, proxy ? 'p' : 'd', ...relSegments];
  final encodedPath = '/${all.map(Uri.encodeComponent).join('/')}';
  final cleanSign = sign?.trim() ?? '';
  return baseUri.replace(
    path: encodedPath,
    query: cleanSign.isEmpty
        ? null
        : 'sign=${Uri.encodeQueryComponent(cleanSign)}',
    fragment: null,
  );
}

/// Parses an OpenList / AList JSON envelope `{code, message, data}`.
///
/// OpenList / AList commonly returns HTTP 200 even when the logical `code`
/// indicates an error (e.g. `401` expired token or `403` permission denied).
Object? parseOpenListEnvelope(Object? raw, {int? httpStatus}) {
  if (httpStatus == 401 || httpStatus == 403) {
    throw const AppException(FailureKind.auth);
  }
  final decoded = _decodeJsonMap(raw);
  if (decoded == null) {
    if (httpStatus != null && httpStatus >= 500) {
      throw AppException(FailureKind.server, 'HTTP $httpStatus');
    }
    throw const AppException(FailureKind.invalidData, 'Invalid OpenList response');
  }
  final code = decoded['code'];
  final message = decoded['message'] is String
      ? (decoded['message'] as String).trim()
      : '';
  if (code == 200) {
    return decoded['data'];
  }
  if (code == 401 || code == 403) {
    throw AppException(FailureKind.auth, message.isEmpty ? null : message);
  }
  if (code == 404) {
    throw AppException(
      FailureKind.invalidData,
      message.isEmpty ? 'Not found' : message,
    );
  }
  if (code is int && code >= 400) {
    throw AppException(
      FailureKind.server,
      message.isEmpty ? 'OpenList error $code' : message,
    );
  }
  throw const AppException(FailureKind.invalidData, 'Invalid OpenList response');
}

Map<String, dynamic>? _decodeJsonMap(Object? raw) {
  if (raw is Map<String, dynamic>) return raw;
  if (raw is Map) {
    return raw.map((k, v) => MapEntry(k.toString(), v));
  }
  if (raw is String && raw.trim().isNotEmpty) {
    try {
      final parsed = jsonDecode(raw);
      if (parsed is Map<String, dynamic>) return parsed;
    } catch (_) {}
  }
  return null;
}

/// Converts OpenList's `/api/fs/get` `header` field (which may be
/// `Map<String, String>` or Go's `Map<String, List<String>>`) into a sanitized
/// single-value header map.
Map<String, String> parseOpenListHeaders(Object? raw) {
  if (raw is! Map) return const {};
  final result = <String, String>{};
  final unsafeChars = RegExp(r'[\x00-\x1f\x7f]');
  for (final entry in raw.entries) {
    final name = entry.key.toString().trim();
    if (name.isEmpty || unsafeChars.hasMatch(name)) continue;
    final lower = name.toLowerCase();
    // Never let an upstream header block override hop-by-hop or framing headers.
    if (lower == 'host' ||
        lower == 'content-length' ||
        lower == 'transfer-encoding' ||
        lower == 'connection' ||
        lower == 'range' ||
        lower == 'if-range' ||
        lower == 'accept-encoding') {
      continue;
    }
    final value = entry.value;
    String? joined;
    if (value is String) {
      joined = value.trim();
    } else if (value is List) {
      final parts = value
          .whereType<Object>()
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .toList();
      if (parts.isNotEmpty) joined = parts.join(', ');
    }
    if (joined != null && joined.isNotEmpty && !unsafeChars.hasMatch(joined)) {
      result[name] = joined;
    }
  }
  return result;
}

class OpenListUser {
  const OpenListUser({
    required this.id,
    required this.username,
    this.basePath = '/',
    this.role,
    this.disabled = false,
  });

  final int? id;
  final String username;
  final String basePath;
  final int? role;
  final bool disabled;

  /// Canonical Sakuga user ID compatible with Gateway `identifier()`.
  String get sakugaUserId =>
      id == null ? 'openlist' : 'openlist:${id!}';

  bool get isGuest => username.toLowerCase() == 'guest' || id == 2;

  factory OpenListUser.fromJson(Map<String, dynamic> json) => OpenListUser(
    id: json['id'] is int
        ? json['id'] as int
        : int.tryParse(json['id']?.toString() ?? ''),
    username: (json['username'] as String? ?? '').trim(),
    basePath: (json['base_path'] as String? ?? '/').trim(),
    role: json['role'] is int
        ? json['role'] as int
        : int.tryParse(json['role']?.toString() ?? ''),
    disabled: json['disabled'] == true,
  );
}

class OpenListObject {
  const OpenListObject({
    required this.name,
    required this.isDir,
    this.size,
    this.modified,
    this.sign = '',
    this.thumb = '',
    this.type,
    this.rawUrl = '',
    this.headers = const {},
    this.provider = '',
    this.related = const [],
  });

  final String name;
  final bool isDir;
  final int? size;
  final DateTime? modified;
  final String sign;
  final String thumb;
  final int? type;
  final String rawUrl;
  final Map<String, String> headers;
  final String provider;
  final List<OpenListObject> related;

  factory OpenListObject.fromJson(Map<String, dynamic> json) {
    final rawRelated = json['related'];
    final relatedList = <OpenListObject>[];
    if (rawRelated is List) {
      for (final item in rawRelated) {
        if (item is Map<String, dynamic>) {
          relatedList.add(OpenListObject.fromJson(item));
        } else if (item is Map) {
          relatedList.add(
            OpenListObject.fromJson(
              item.map((k, v) => MapEntry(k.toString(), v)),
            ),
          );
        }
      }
    }
    final modifiedStr = json['modified'] as String?;
    return OpenListObject(
      name: (json['name'] as String? ?? '').trim(),
      isDir: json['is_dir'] == true,
      size: json['size'] is int
          ? json['size'] as int
          : int.tryParse(json['size']?.toString() ?? ''),
      modified: modifiedStr == null ? null : DateTime.tryParse(modifiedStr)?.toUtc(),
      sign: (json['sign'] as String? ?? '').trim(),
      thumb: (json['thumb'] as String? ?? '').trim(),
      type: json['type'] is int
          ? json['type'] as int
          : int.tryParse(json['type']?.toString() ?? ''),
      rawUrl: (json['raw_url'] as String? ?? '').trim(),
      headers: parseOpenListHeaders(json['header']),
      provider: (json['provider'] as String? ?? '').trim(),
      related: relatedList,
    );
  }
}

class OpenListSearchHit {
  const OpenListSearchHit({
    required this.parent,
    required this.name,
    required this.isDir,
    this.size,
    this.type,
  });

  final String parent;
  final String name;
  final bool isDir;
  final int? size;
  final int? type;

  String get relativePath => WebDavPathCodec.normalizeRelativePath(
    parent.endsWith('/') ? '$parent$name' : '$parent/$name',
  );

  factory OpenListSearchHit.fromJson(Map<String, dynamic> json) =>
      OpenListSearchHit(
        parent: (json['parent'] as String? ?? '/').trim(),
        name: (json['name'] as String? ?? '').trim(),
        isDir: json['is_dir'] == true,
        size: json['size'] is int
            ? json['size'] as int
            : int.tryParse(json['size']?.toString() ?? ''),
        type: json['type'] is int
            ? json['type'] as int
            : int.tryParse(json['type']?.toString() ?? ''),
      );
}

bool isIgnoredOpenListName(String name) {
  final lower = name.toLowerCase();
  return name.isEmpty || lower.startsWith('.') || _ignoredNames.contains(lower);
}

/// Maps an [OpenListObject] inside [parentPath] to a shared [WebDavEntry].
WebDavEntry? openListEntryFromObject(
  Uri baseUri,
  String parentPath,
  OpenListObject obj, {
  bool preferSameOriginProxy = false,
}) {
  if (isIgnoredOpenListName(obj.name)) return null;
  final normParent = WebDavPathCodec.normalizeRelativePath(parentPath);
  final relPath = normParent == '/'
      ? '/${obj.name}'
      : '$normParent/${obj.name}';
  return WebDavEntry(
    relativePath: WebDavPathCodec.normalizeRelativePath(relPath),
    name: obj.name,
    isDirectory: obj.isDir,
    uri: openListDownloadUri(
      baseUri,
      relPath,
      sign: obj.sign,
      proxy: preferSameOriginProxy,
    ),
    size: obj.size,
    lastModified: obj.modified,
    sign: obj.sign.isEmpty ? null : obj.sign,
    thumbUrl: obj.thumb.isEmpty ? null : obj.thumb,
  );
}
