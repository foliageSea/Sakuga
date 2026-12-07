part of 'resources.dart';

// Explicit grammar: unknown tags and attributes cannot smuggle a URL into a
// playlist interpreted by a newer player. No variable expansion or steering.
const _hlsScalarTags = {
  'EXT-X-VERSION',
  'EXT-X-TARGETDURATION',
  'EXT-X-MEDIA-SEQUENCE',
  'EXT-X-DISCONTINUITY-SEQUENCE',
  'EXT-X-PLAYLIST-TYPE',
  'EXT-X-PROGRAM-DATE-TIME',
  'EXT-X-BYTERANGE',
  'EXT-X-BITRATE',
};
const _hlsFlags = {
  'EXT-X-INDEPENDENT-SEGMENTS',
  'EXT-X-DISCONTINUITY',
  'EXT-X-ENDLIST',
  'EXT-X-I-FRAMES-ONLY',
  'EXT-X-GAP',
};
const _hlsStreams = {
  'BANDWIDTH',
  'AVERAGE-BANDWIDTH',
  'SCORE',
  'CODECS',
  'RESOLUTION',
  'FRAME-RATE',
  'HDCP-LEVEL',
  'AUDIO',
  'VIDEO',
  'SUBTITLES',
  'CLOSED-CAPTIONS',
  'VIDEO-RANGE',
  'REQ-VIDEO-LAYOUT',
  'ALLOWED-CPC',
  'STABLE-VARIANT-ID',
  'SUPPLEMENTAL-CODECS',
};
const _hlsAttributes = <String, Set<String>>{
  'EXT-X-STREAM-INF': _hlsStreams,
  'EXT-X-I-FRAME-STREAM-INF': {..._hlsStreams, 'URI'},
  'EXT-X-IMAGE-STREAM-INF': {..._hlsStreams, 'URI'},
  'EXT-X-MEDIA': {
    'TYPE',
    'URI',
    'GROUP-ID',
    'LANGUAGE',
    'ASSOC-LANGUAGE',
    'NAME',
    'DEFAULT',
    'AUTOSELECT',
    'FORCED',
    'INSTREAM-ID',
    'CHARACTERISTICS',
    'CHANNELS',
    'STABLE-RENDITION-ID',
    'BIT-DEPTH',
    'SAMPLE-RATE',
  },
  'EXT-X-KEY': {'METHOD', 'URI', 'IV', 'KEYFORMAT', 'KEYFORMATVERSIONS'},
  'EXT-X-SESSION-KEY': {
    'METHOD',
    'URI',
    'IV',
    'KEYFORMAT',
    'KEYFORMATVERSIONS',
  },
  'EXT-X-MAP': {'URI', 'BYTERANGE'},
  'EXT-X-START': {'TIME-OFFSET', 'PRECISE'},
  'EXT-X-PART-INF': {'PART-TARGET'},
  'EXT-X-PART': {'URI', 'DURATION', 'INDEPENDENT', 'BYTERANGE', 'GAP'},
  'EXT-X-PRELOAD-HINT': {'TYPE', 'URI', 'BYTERANGE-START', 'BYTERANGE-LENGTH'},
  'EXT-X-RENDITION-REPORT': {'URI', 'LAST-MSN', 'LAST-PART'},
  'EXT-X-SERVER-CONTROL': {
    'CAN-SKIP-UNTIL',
    'CAN-SKIP-DATERANGES',
    'HOLD-BACK',
    'PART-HOLD-BACK',
    'CAN-BLOCK-RELOAD',
  },
  'EXT-X-SKIP': {'SKIPPED-SEGMENTS', 'RECENTLY-REMOVED-DATERANGES'},
  'EXT-X-TILES': {'RESOLUTION', 'LAYOUT', 'DURATION'},
};

final _hlsAttribute = RegExp(r'([A-Z0-9-]+)=("([^"\r\n]*)"|([^,\s"]+))');
final _hlsReference = RegExp(r'[\x00-\x20\x7f\\"<>]|\{\$');
final _rawLocator = RegExp(
  r'(?:(?:https?|ftp|file|data|skd|urn):|//|\{\$)',
  caseSensitive: false,
);

String _rewriteHls(
  ResourceService service,
  _Resource resource,
  Uri base,
  String input,
) {
  final lines = const LineSplitter().convert(input);
  if (lines.isEmpty || lines.first != '#EXTM3U') {
    throw const FormatException('Invalid HLS header');
  }
  final out = StringBuffer('#EXTM3U\n');
  // Validate the entire manifest before installing any capabilities. Failed
  // playlists cannot leave behind thousands of partially registered entries.
  final rewrite = <(Uri, _ResourceKind)>{};
  final result = <String Function(Map<(Uri, _ResourceKind), String>)>[];
  (Uri, _ResourceKind) reference(String value, _ResourceKind kind) {
    if (value.isEmpty || _hlsReference.hasMatch(value)) {
      throw const FormatException('Invalid HLS reference');
    }
    final target = service.policy.requireAllowed(
      base.resolve(value),
      origin: resource.group.origin,
    );
    final ref = (target, kind);
    rewrite.add(ref);
    if (rewrite.length > service.maxGroupResources) {
      throw const FormatException('Too many HLS references');
    }
    return ref;
  }

  var variant = false;
  for (final line in lines.skip(1)) {
    if (line.isEmpty) continue;
    if (!line.startsWith('#')) {
      final kind = variant ? _ResourceKind.manifest : _ResourceKind.segment;
      final resolved = base.resolve(line);
      final ref = reference(
        line,
        _manifestPath(resolved) ? _ResourceKind.manifest : kind,
      );
      result.add((urls) => urls[ref]!);
      variant = false;
      continue;
    }
    if (!line.startsWith('#EXT')) continue; // Comments are not sent downstream.
    if (variant) throw const FormatException('HLS variant missing its URI');
    final colon = line.indexOf(':');
    final tag = line.substring(1, colon < 0 ? line.length : colon);
    final value = colon < 0 ? '' : line.substring(colon + 1);
    if (_hlsFlags.contains(tag) && colon < 0) {
      result.add((_) => line);
      continue;
    }
    if (tag == 'EXTINF') {
      final comma = value.indexOf(',');
      final duration = comma < 0 ? '' : value.substring(0, comma);
      if (!RegExp(r'^\d+(?:\.\d+)?$').hasMatch(duration)) {
        throw const FormatException('Invalid HLS duration');
      }
      result.add((_) => '#EXTINF:$duration,'); // Do not forward opaque titles.
      continue;
    }
    if (_hlsScalarTags.contains(tag) &&
        RegExp(r'^[0-9a-zA-Z.:@+\-]+$').hasMatch(value) &&
        !_rawLocator.hasMatch(value)) {
      result.add((_) => line);
      continue;
    }
    final allowed = _hlsAttributes[tag];
    if (allowed == null || value.isEmpty)
      throw const FormatException('Unsupported HLS tag');
    final attributes = <String, String>{};
    (Uri, _ResourceKind)? link;
    var offset = 0;
    while (offset < value.length) {
      final field = _hlsAttribute.matchAsPrefix(value, offset);
      if (field == null) throw const FormatException('Invalid HLS attribute');
      final name = field[1]!;
      if (!allowed.contains(name) || attributes.containsKey(name)) {
        throw const FormatException('Unsupported HLS attribute');
      }
      if (name == 'URI') {
        final uri = field[3];
        if (uri == null) throw const FormatException('Unquoted HLS URI');
        final kind = switch (tag) {
          'EXT-X-KEY' || 'EXT-X-SESSION-KEY' => _ResourceKind.key,
          'EXT-X-MAP' ||
          'EXT-X-PART' ||
          'EXT-X-PRELOAD-HINT' => _ResourceKind.segment,
          _ => _ResourceKind.manifest,
        };
        link = reference(uri, kind);
      } else if (_rawLocator.hasMatch(field[2]!) || field[2]!.contains('\\')) {
        throw const FormatException('Unsupported HLS attribute value');
      }
      attributes[name] = field[2]!;
      offset = field.end;
      if (offset < value.length) {
        if (value[offset] != ',' || ++offset == value.length) {
          throw const FormatException('Invalid HLS attribute separator');
        }
      }
    }
    if (const {'EXT-X-KEY', 'EXT-X-SESSION-KEY'}.contains(tag)) {
      if (!const {
            'NONE',
            'AES-128',
            'SAMPLE-AES',
            'SAMPLE-AES-CTR',
          }.contains(attributes['METHOD']) ||
          (attributes['METHOD'] == 'NONE' ? link != null : link == null) ||
          (attributes['KEYFORMAT'] != null &&
              attributes['KEYFORMAT'] != '"identity"')) {
        throw const FormatException('Unsupported HLS key');
      }
    } else if (allowed.contains('URI') &&
        tag != 'EXT-X-MEDIA' &&
        link == null) {
      throw const FormatException('Missing HLS URI');
    }
    variant = tag == 'EXT-X-STREAM-INF';
    final uri = link;
    result.add(
      (urls) =>
          '#$tag:${attributes.entries.map((pair) => pair.key == 'URI' ? 'URI="${urls[uri]!}"' : '${pair.key}=${pair.value}').join(',')}',
    );
  }
  if (variant) throw const FormatException('HLS variant missing its URI');
  final group = resource.group;
  if (group.children.length +
          rewrite.where((ref) => !group.children.containsKey(ref)).length >
      service.maxGroupResources) {
    throw const FormatException('Too many HLS references');
  }
  final urls = {
    for (final ref in rewrite) ref: service._child(group, ref.$1, ref.$2).url,
  };
  for (final render in result) {
    out.writeln(render(urls));
    if (out.length > service.manifestLimit * 4) {
      throw const FormatException('Rewritten HLS playlist too large');
    }
  }
  return out.toString();
}
