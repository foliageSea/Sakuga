import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:xml/xml.dart';

/// Opaque ID representing the WebDAV root directory.
/// Matches the gateway's `identifier()` regex `^[A-Za-z0-9_.~:=+@-]+$`.
const webDavRootId = 'd:';

const webDavVideoExtensions = <String>{
  'mp4',
  'mkv',
  'webm',
  'mov',
  'avi',
  'm4v',
  'ts',
  'm2ts',
  'flv',
  'wmv',
  'mpg',
  'mpeg',
  '3gp',
  'ogv',
  'rmvb',
};

const webDavSubtitleExtensions = <String>{
  'ass',
  'ssa',
  'srt',
  'vtt',
  'sub',
  'sup',
  'idx',
  'ttml',
};

const webDavImageExtensions = <String>{'jpg', 'jpeg', 'png', 'webp'};

const _ignoredNames = <String>{
  '.ds_store',
  'thumbs.db',
  '@eadir',
  '#recycle',
  '.trash',
};

/// A single resource returned by a directory-based media source (WebDAV
/// `PROPFIND`, OpenList / AList `/api/fs/list`, etc.).
class WebDavEntry {
  const WebDavEntry({
    required this.relativePath,
    required this.name,
    required this.isDirectory,
    required this.uri,
    this.size,
    this.lastModified,
    this.contentType,
    this.sign,
    this.thumbUrl,
  });

  /// Canonical relative path from the server root, e.g. `/Anime/Ep01.mkv`.
  /// Root directory is `/`.
  final String relativePath;
  final String name;
  final bool isDirectory;
  final Uri uri;
  final int? size;
  final DateTime? lastModified;
  final String? contentType;
  final String? sign;
  final String? thumbUrl;

  String get extension => fileExtensionOf(name);
  String get stem => fileStemOf(name);
  bool get isVideo => !isDirectory && webDavVideoExtensions.contains(extension);
  bool get isSubtitle =>
      !isDirectory && webDavSubtitleExtensions.contains(extension);
  bool get isImage => !isDirectory && webDavImageExtensions.contains(extension);
  bool get isNfo => !isDirectory && extension == 'nfo';
}

/// Bidirectional codec between canonical relative WebDAV paths and opaque IDs
/// compatible with both GoRouter path parameters and the gateway's
/// `identifier()` validator (max 512 chars, `^[A-Za-z0-9_.~:=+@-]+$`).
class WebDavPathCodec {
  final _hashToPath = <String, String>{};

  static const _maxInlineUtf8Bytes = 380;

  static String normalizeRelativePath(String path) {
    final trimmed = path.trim();
    if (trimmed.isEmpty || trimmed == '/') return '/';
    final segments = <String>[];
    for (final raw in trimmed.split('/')) {
      if (raw.isEmpty || raw == '.') continue;
      if (raw == '..') {
        if (segments.isNotEmpty) segments.removeLast();
        continue;
      }
      segments.add(raw);
    }
    return segments.isEmpty ? '/' : '/${segments.join('/')}';
  }

  static String parentPathOf(String relativePath) {
    final normalized = normalizeRelativePath(relativePath);
    if (normalized == '/') return '/';
    final index = normalized.lastIndexOf('/');
    return index <= 0 ? '/' : normalized.substring(0, index);
  }

  static String fileNameOf(String relativePath) {
    final normalized = normalizeRelativePath(relativePath);
    if (normalized == '/') return '';
    final index = normalized.lastIndexOf('/');
    return index < 0 ? normalized : normalized.substring(index + 1);
  }

  String encode(String relativePath, {required bool isDirectory}) {
    final normalized = normalizeRelativePath(relativePath);
    if (isDirectory && normalized == '/') return webDavRootId;
    final bytes = utf8.encode(normalized);
    if (bytes.length <= _maxInlineUtf8Bytes) {
      final encoded = base64Url.encode(bytes).replaceAll('=', '');
      return '${isDirectory ? 'd' : 'f'}:$encoded';
    }
    final digest = sha256.convert(bytes).toString().substring(0, 32);
    final id = '${isDirectory ? 'hd' : 'hf'}:$digest';
    _hashToPath[id] = normalized;
    return id;
  }

  bool isFolderId(String id) =>
      id == webDavRootId || id.startsWith('d:') || id.startsWith('hd:');

  String? decode(String id) {
    if (id == webDavRootId) return '/';
    if (id.startsWith('hd:') || id.startsWith('hf:')) {
      return _hashToPath[id];
    }
    if (id.startsWith('d:') || id.startsWith('f:')) {
      final payload = id.substring(2);
      if (payload.isEmpty) return '/';
      try {
        final padded = payload.padRight((payload.length + 3) & ~3, '=');
        return normalizeRelativePath(utf8.decode(base64Url.decode(padded)));
      } catch (_) {
        return null;
      }
    }
    return null;
  }
}

/// Resolves a canonical relative path (e.g. `/Anime/01.mkv`) against [baseUri].
Uri resolveWebDavUri(
  Uri baseUri,
  String relativePath, {
  bool trailingSlash = false,
}) {
  final baseSegments = baseUri.pathSegments
      .where((segment) => segment.isNotEmpty)
      .toList();
  final relSegments = WebDavPathCodec.normalizeRelativePath(relativePath)
      .split('/')
      .where((segment) => segment.isNotEmpty);
  final all = [...baseSegments, ...relSegments];
  final encodedPath = all.isEmpty
      ? '/'
      : '/${all.map(Uri.encodeComponent).join('/')}${trailingSlash ? '/' : ''}';
  return baseUri.replace(path: encodedPath, query: null, fragment: null);
}

/// Parses a WebDAV `PROPFIND` XML multistatus response into [WebDavEntry] items.
///
/// Filters out the requested directory itself and hidden OS metadata entries.
List<WebDavEntry> parsePropfindXml(
  String xmlBody, {
  required Uri baseUri,
  required String requestedRelativePath,
}) {
  final XmlDocument document;
  try {
    document = XmlDocument.parse(xmlBody);
  } on XmlException {
    return const [];
  }

  final baseSegments = baseUri.pathSegments
      .where((s) => s.isNotEmpty)
      .map(_safeDecode)
      .toList();
  final requestedNorm = WebDavPathCodec.normalizeRelativePath(
    requestedRelativePath,
  );
  final entries = <WebDavEntry>[];
  final seen = <String>{};

  for (final response in _descendantsByLocalName(document, 'response')) {
    final hrefText = _firstChildText(response, 'href')?.trim();
    if (hrefText == null || hrefText.isEmpty) continue;

    final prop = _selectOkProp(response);
    if (prop == null) continue;

    final hrefUri = Uri.tryParse(hrefText);
    if (hrefUri == null) continue;
    final rawPath = hrefUri.path;
    final decodedSegments = rawPath
        .split('/')
        .where((s) => s.isNotEmpty)
        .map(_safeDecode)
        .toList();

    // Strip the baseUri path prefix when present.
    List<String> relSegments;
    if (baseSegments.isEmpty) {
      relSegments = decodedSegments;
    } else if (_startsWithSegments(decodedSegments, baseSegments)) {
      relSegments = decodedSegments.sublist(baseSegments.length);
    } else {
      continue;
    }

    final relPath = relSegments.isEmpty ? '/' : '/${relSegments.join('/')}';
    if (relPath == requestedNorm) continue;
    if (!seen.add(relPath)) continue;

    final resourcetype = _firstChildElement(prop, 'resourcetype');
    final isDirectory =
        (resourcetype != null &&
            _firstChildElement(resourcetype, 'collection') != null) ||
        rawPath.endsWith('/');

    final displayName = _firstChildText(prop, 'displayname')?.trim();
    final fallbackName = relSegments.isEmpty ? '' : relSegments.last;
    final name = (displayName != null &&
            displayName.isNotEmpty &&
            !displayName.contains('/'))
        ? displayName
        : fallbackName;
    if (name.isEmpty || _isIgnoredName(name)) continue;

    final sizeText = _firstChildText(prop, 'getcontentlength')?.trim();
    final size = sizeText == null ? null : int.tryParse(sizeText);
    final modifiedText = _firstChildText(prop, 'getlastmodified')?.trim();
    final lastModified = modifiedText == null
        ? null
        : _parseHttpDate(modifiedText);
    final contentType = _firstChildText(prop, 'getcontenttype')?.trim();

    entries.add(
      WebDavEntry(
        relativePath: relPath,
        name: name,
        isDirectory: isDirectory,
        uri: resolveWebDavUri(baseUri, relPath, trailingSlash: isDirectory),
        size: size,
        lastModified: lastModified,
        contentType: contentType,
      ),
    );
  }

  entries.sort(compareWebDavEntries);
  return entries;
}

int compareWebDavEntries(WebDavEntry a, WebDavEntry b) {
  if (a.isDirectory != b.isDirectory) {
    return a.isDirectory ? -1 : 1;
  }
  return compareNatural(a.name, b.name);
}

/// Natural sort comparator so `Ep 2` sorts before `Ep 10`.
int compareNatural(String a, String b) {
  final aLower = a.toLowerCase();
  final bLower = b.toLowerCase();
  final aTokens = _naturalTokens(aLower);
  final bTokens = _naturalTokens(bLower);
  final minLen = aTokens.length < bTokens.length
      ? aTokens.length
      : bTokens.length;
  for (var i = 0; i < minLen; i++) {
    final ta = aTokens[i];
    final tb = bTokens[i];
    if (ta == tb) continue;
    final na = int.tryParse(ta);
    final nb = int.tryParse(tb);
    if (na != null && nb != null) {
      final cmp = na.compareTo(nb);
      if (cmp != 0) return cmp;
    }
    final cmp = ta.compareTo(tb);
    if (cmp != 0) return cmp;
  }
  return aTokens.length.compareTo(bTokens.length);
}

List<String> _naturalTokens(String value) => RegExp(
  r'\d+|\D+',
).allMatches(value).map((m) => m.group(0)!).toList();

String fileExtensionOf(String name) {
  final dot = name.lastIndexOf('.');
  if (dot <= 0 || dot == name.length - 1) return '';
  return name.substring(dot + 1).toLowerCase();
}

String fileStemOf(String name) {
  final dot = name.lastIndexOf('.');
  if (dot <= 0) return name;
  return name.substring(0, dot);
}

/// Matches sibling subtitle files for [video] in the same directory (or a
/// dedicated `Subs`/`Subtitles` subfolder).
List<({WebDavEntry entry, String title, String? language})>
matchSiblingSubtitles(WebDavEntry video, List<WebDavEntry> siblings) {
  final stemLower = video.stem.toLowerCase();
  final isSingleVideoDir = siblings.where((e) => e.isVideo).length <= 1;
  final matched = <({WebDavEntry entry, String title, String? language})>[];
  for (final candidate in siblings) {
    if (!candidate.isSubtitle) continue;
    final subStem = candidate.stem;
    final subStemLower = subStem.toLowerCase();
    String? suffix;
    if (subStemLower == stemLower) {
      suffix = '';
    } else if (subStemLower.startsWith(stemLower) &&
        subStem.length > video.stem.length &&
        _isSubtitleSeparator(subStem[video.stem.length])) {
      suffix = subStem
          .substring(video.stem.length)
          .replaceFirst(RegExp(r'^[._\-\s]+'), '')
          .trim();
    } else if (isSingleVideoDir) {
      suffix = subStem.trim();
    } else {
      continue;
    }
    final lang = _inferSubtitleLanguage(suffix);
    final label = suffix.isEmpty
        ? candidate.extension.toUpperCase()
        : '$suffix (${candidate.extension.toUpperCase()})';
    matched.add((entry: candidate, title: label, language: lang));
  }
  return matched;
}

bool _isSubtitleSeparator(String ch) =>
    ch == '.' || ch == '_' || ch == '-' || ch == ' ' || ch == '[' || ch == '(';

String? _inferSubtitleLanguage(String suffix) {
  if (suffix.isEmpty) return null;
  if (RegExp(r'简|繁|中|汉|漢|华|華|双语|雙語').hasMatch(suffix)) {
    return 'zh';
  }
  final tokens = suffix
      .toLowerCase()
      .split(RegExp(r'[._\-\s\[\]()]+'))
      .where((t) => t.isNotEmpty);
  for (final token in tokens) {
    switch (token) {
      case 'zh' ||
          'chs' ||
          'cht' ||
          'sc' ||
          'tc' ||
          'chi' ||
          'zho' ||
          'cn' ||
          'cmn' ||
          'chinese' ||
          'hans' ||
          'hant':
        return 'zh';
      case 'en' || 'eng' || 'english':
        return 'en';
      case 'ja' || 'jp' || 'jpn' || 'japanese':
        return 'ja';
      case 'ko' || 'kor' || 'korean':
        return 'ko';
      case 'fr' || 'fra' || 'fre':
        return 'fr';
      case 'de' || 'deu' || 'ger':
        return 'de';
      case 'es' || 'spa':
        return 'es';
    }
  }
  return null;
}

/// Finds poster, backdrop, and logo artwork in [siblings] for an optional
/// [video] (or directory if [video] is null).
({WebDavEntry? poster, WebDavEntry? backdrop, WebDavEntry? logo})
matchDirectoryArtwork(List<WebDavEntry> siblings, {WebDavEntry? video}) {
  final images = siblings.where((e) => e.isImage).toList();
  if (images.isEmpty) return (poster: null, backdrop: null, logo: null);
  final videoStem = video?.stem.toLowerCase();

  WebDavEntry? findByStems(List<String> stems) {
    for (final target in stems) {
      for (final img in images) {
        if (img.stem.toLowerCase() == target) return img;
      }
    }
    return null;
  }

  final poster = findByStems([
    if (videoStem != null) ...['$videoStem-poster', videoStem, '$videoStem-thumb'],
    'poster',
    'folder',
    'cover',
    'thumb',
  ]);
  final backdrop = findByStems([
    if (videoStem != null) ...['$videoStem-fanart', '$videoStem-backdrop'],
    'fanart',
    'backdrop',
  ]);
  final logo = findByStems([
    if (videoStem != null) '$videoStem-clearlogo',
    'clearlogo',
    'logo',
  ]);
  return (poster: poster, backdrop: backdrop, logo: logo);
}

/// Heuristically extracts `(season, episode)` numbers from a filename when NFO
/// metadata does not specify them.
({int? season, int? episode}) parseEpisodeNumbersFromName(String name) {
  final sxe = RegExp(
    r'\bS(\d{1,2})\s*E(\d{1,3})\b',
    caseSensitive: false,
  ).firstMatch(name);
  if (sxe != null) {
    return (
      season: int.tryParse(sxe.group(1)!),
      episode: int.tryParse(sxe.group(2)!),
    );
  }
  final ep = RegExp(
    r'(?:\bEP?|\s-\s|\[)\s*(\d{1,3})(?:\b|\]|v\d)',
    caseSensitive: false,
  ).firstMatch(name);
  if (ep != null) {
    return (season: null, episode: int.tryParse(ep.group(1)!));
  }
  return (season: null, episode: null);
}

/// Parses a season number from a folder name such as `Season 01`, `S02`,
/// `Specials` (0), or `第1季`. Returns `null` if the name does not look like
/// a season folder.
int? parseSeasonNumberFromName(String name) {
  final trimmed = name.trim();
  if (trimmed.isEmpty) return null;
  final lower = trimmed.toLowerCase();
  if (lower == 'specials' ||
      lower == 'sp' ||
      lower == 'ova' ||
      lower == '特别篇') {
    return 0;
  }
  final seasonMatch = RegExp(
    r'^(?:season|s)\s*0*(\d{1,3})$',
    caseSensitive: false,
  ).firstMatch(trimmed);
  if (seasonMatch != null) {
    return int.tryParse(seasonMatch.group(1)!);
  }
  final cnMatch = RegExp(r'^第\s*0*(\d{1,3})\s*季$').firstMatch(trimmed);
  if (cnMatch != null) {
    return int.tryParse(cnMatch.group(1)!);
  }
  return null;
}

bool _isIgnoredName(String name) {
  final lower = name.toLowerCase();
  return lower.startsWith('.') || _ignoredNames.contains(lower);
}

String _safeDecode(String segment) {
  try {
    return Uri.decodeComponent(segment);
  } catch (_) {
    return segment;
  }
}

bool _startsWithSegments(List<String> full, List<String> prefix) {
  if (full.length < prefix.length) return false;
  for (var i = 0; i < prefix.length; i++) {
    if (full[i] != prefix[i]) return false;
  }
  return true;
}

Iterable<XmlElement> _descendantsByLocalName(
  XmlNode node,
  String localName,
) => node.descendants.whereType<XmlElement>().where(
  (e) => e.name.local.toLowerCase() == localName,
);

XmlElement? _firstChildElement(XmlElement parent, String localName) {
  for (final child in parent.childElements) {
    if (child.name.local.toLowerCase() == localName) return child;
  }
  return null;
}

String? _firstChildText(XmlElement parent, String localName) =>
    _firstChildElement(parent, localName)?.innerText;

XmlElement? _selectOkProp(XmlElement response) {
  XmlElement? fallback;
  for (final propstat in response.childElements) {
    if (propstat.name.local.toLowerCase() != 'propstat') continue;
    final prop = _firstChildElement(propstat, 'prop');
    if (prop == null) continue;
    final status = _firstChildText(propstat, 'status') ?? '';
    if (status.contains(' 200 ')) return prop;
    fallback ??= prop;
  }
  return fallback;
}

DateTime? _parseHttpDate(String value) {
  final iso = DateTime.tryParse(value);
  if (iso != null) return iso.toUtc();
  // RFC 1123: Wed, 21 Oct 2015 07:28:00 GMT
  final match = RegExp(
    r'^[A-Za-z]{3},\s+(\d{1,2})\s+([A-Za-z]{3})\s+(\d{4})\s+(\d{2}):(\d{2}):(\d{2})',
  ).firstMatch(value);
  if (match == null) return null;
  const months = {
    'jan': 1,
    'feb': 2,
    'mar': 3,
    'apr': 4,
    'may': 5,
    'jun': 6,
    'jul': 7,
    'aug': 8,
    'sep': 9,
    'oct': 10,
    'nov': 11,
    'dec': 12,
  };
  final month = months[match.group(2)!.toLowerCase()];
  if (month == null) return null;
  return DateTime.utc(
    int.parse(match.group(3)!),
    month,
    int.parse(match.group(1)!),
    int.parse(match.group(4)!),
    int.parse(match.group(5)!),
    int.parse(match.group(6)!),
  );
}
