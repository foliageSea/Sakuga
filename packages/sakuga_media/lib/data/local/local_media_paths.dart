/// Pure-Dart (Web-safe) path helpers for `MediaServerType.local`.
///
/// Supports both POSIX paths (`/media/anime`) and Windows paths (`D:\Anime`,
/// `D:/Anime`, `\\server\share\Anime`).
String normalizeLocalMountPath(String raw) {
  var trimmed = raw.trim();
  if (trimmed.isEmpty || trimmed.contains('\u0000')) {
    throw const FormatException('Invalid local mount path');
  }

  // Strip accidental surrounding quotes from shell copy-paste.
  if (trimmed.length >= 2 &&
      ((trimmed.startsWith('"') && trimmed.endsWith('"')) ||
          (trimmed.startsWith("'") && trimmed.endsWith("'")))) {
    trimmed = trimmed.substring(1, trimmed.length - 1).trim();
  }
  if (trimmed.isEmpty) {
    throw const FormatException('Invalid local mount path');
  }

  // Windows UNC path: \\host\share\...
  if (trimmed.startsWith(r'\\')) {
    final rest = trimmed.substring(2).replaceAll('/', r'\');
    final parts = rest.split(r'\').where((p) => p.isNotEmpty).toList();
    if (parts.length < 2) {
      throw const FormatException('Invalid UNC path');
    }
    for (final p in parts) {
      if (p == '.' || p == '..') {
        throw const FormatException('Relative segment in UNC path');
      }
    }
    return r'\\' + parts.join(r'\');
  }

  // Windows drive path: C:\... or C:/... or C:
  if (RegExp(r'^[A-Za-z]:([\\/]|$)').hasMatch(trimmed)) {
    final drive = trimmed.substring(0, 2).toUpperCase();
    final remainder = trimmed.substring(2).replaceAll('/', r'\');
    final segments = <String>[];
    for (final seg in remainder.split(r'\')) {
      if (seg.isEmpty || seg == '.') continue;
      if (seg == '..') {
        throw const FormatException('Parent traversal not allowed');
      }
      segments.add(seg);
    }
    if (segments.isEmpty) return '$drive\\';
    return '$drive\\${segments.join(r'\')}';
  }

  // POSIX absolute path: /media/...
  if (trimmed.startsWith('/')) {
    final segments = <String>[];
    for (final seg in trimmed.replaceAll(r'\', '/').split('/')) {
      if (seg.isEmpty || seg == '.') continue;
      if (seg == '..') {
        throw const FormatException('Parent traversal not allowed');
      }
      segments.add(seg);
    }
    return segments.isEmpty ? '/' : '/${segments.join('/')}';
  }

  throw const FormatException('Local mount path must be absolute');
}

/// Canonical forward-slash key form of a local mount path for cross-platform
/// sync identity comparison.
String canonicalLocalSyncPath(String raw) {
  final normalized = normalizeLocalMountPath(raw);
  if (normalized.startsWith(r'\\')) {
    return '//${normalized.substring(2).replaceAll(r'\', '/')}';
  }
  if (RegExp(r'^[A-Za-z]:\\').hasMatch(normalized)) {
    final forward = normalized.replaceAll(r'\', '/');
    return forward.endsWith('/') && forward.length > 3
        ? forward.substring(0, forward.length - 1)
        : forward;
  }
  return normalized;
}

/// Extracts a human-friendly display basename for a local mount path.
String localMountDefaultName(String raw) {
  try {
    final normalized = normalizeLocalMountPath(raw);
    if (normalized == '/') return '/';
    final cleaned = normalized.replaceAll(r'\', '/');
    final parts = cleaned.split('/').where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return normalized;
    return parts.last;
  } on FormatException {
    return raw.trim();
  }
}
