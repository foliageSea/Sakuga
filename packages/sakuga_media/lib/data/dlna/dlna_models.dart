import 'package:xml/xml.dart';

/// A discovered UPnP / DLNA MediaRenderer device on the local network.
class DlnaDevice {
  const DlnaDevice({
    required this.udn,
    required this.friendlyName,
    required this.location,
    required this.avTransportControlUrl,
    this.renderingControlUrl,
    this.manufacturer,
    this.modelName,
  });

  final String udn;
  final String friendlyName;
  final Uri location;
  final Uri avTransportControlUrl;
  final Uri? renderingControlUrl;
  final String? manufacturer;
  final String? modelName;

  String get host => location.host;

  bool get supportsVolume => renderingControlUrl != null;

  String get subtitle {
    final parts = <String>[
      if (modelName != null && modelName!.trim().isNotEmpty) modelName!.trim(),
      if (host.isNotEmpty) host,
    ];
    return parts.isEmpty ? location.toString() : parts.join(' · ');
  }

  @override
  bool operator ==(Object other) => other is DlnaDevice && other.udn == udn;

  @override
  int get hashCode => udn.hashCode;
}

enum DlnaTransportState {
  playing,
  paused,
  stopped,
  transitioning,
  noMedia,
  unknown,
}

class DlnaPositionInfo {
  const DlnaPositionInfo({
    required this.position,
    required this.duration,
    this.trackUri,
  });

  final Duration position;
  final Duration duration;
  final String? trackUri;
}

class DlnaMetadata {
  const DlnaMetadata({
    required this.title,
    this.mimeType = 'video/mp4',
    this.subtitleUrl,
    this.subtitleMimeType,
    this.duration,
    this.sizeBytes,
  });

  final String title;
  final String mimeType;
  final String? subtitleUrl;
  final String? subtitleMimeType;
  final Duration? duration;
  final int? sizeBytes;
}

class DlnaException implements Exception {
  const DlnaException(this.message, {this.faultCode, this.faultDescription});

  final String message;
  final String? faultCode;
  final String? faultDescription;

  @override
  String toString() => faultDescription == null
      ? 'DlnaException: $message'
      : 'DlnaException: $message ($faultCode: $faultDescription)';
}

/// Formats [duration] as `HH:MM:SS` for UPnP AVTransport `REL_TIME`.
String formatDlnaTime(Duration duration) {
  final totalSeconds = duration.isNegative ? 0 : duration.inSeconds;
  final hours = totalSeconds ~/ 3600;
  final minutes = (totalSeconds % 3600) ~/ 60;
  final seconds = totalSeconds % 60;
  return '${hours.toString().padLeft(2, '0')}:'
      '${minutes.toString().padLeft(2, '0')}:'
      '${seconds.toString().padLeft(2, '0')}';
}

/// Parses UPnP duration strings such as `01:23:45` or `0:05:12.500`.
Duration parseDlnaTime(String? raw) {
  if (raw == null) return Duration.zero;
  final trimmed = raw.trim();
  if (trimmed.isEmpty ||
      trimmed == 'NOT_IMPLEMENTED' ||
      trimmed == 'UNKNOWN' ||
      trimmed == '0') {
    return Duration.zero;
  }
  final parts = trimmed.split(':');
  if (parts.length != 3) return Duration.zero;
  final hours = int.tryParse(parts[0]) ?? 0;
  final minutes = int.tryParse(parts[1]) ?? 0;
  final secParts = parts[2].split('.');
  final seconds = int.tryParse(secParts[0]) ?? 0;
  var millis = 0;
  if (secParts.length > 1 && secParts[1].isNotEmpty) {
    final frac = secParts[1].padRight(3, '0').substring(0, 3);
    millis = int.tryParse(frac) ?? 0;
  }
  if (hours < 0 || minutes < 0 || seconds < 0) return Duration.zero;
  return Duration(
    hours: hours,
    minutes: minutes,
    seconds: seconds,
    milliseconds: millis,
  );
}

DlnaTransportState parseDlnaTransportState(String? raw) {
  return switch (raw?.trim().toUpperCase()) {
    'PLAYING' => DlnaTransportState.playing,
    'PAUSED_PLAYBACK' || 'PAUSED_RECORDING' => DlnaTransportState.paused,
    'STOPPED' => DlnaTransportState.stopped,
    'TRANSITIONING' => DlnaTransportState.transitioning,
    'NO_MEDIA_PRESENT' => DlnaTransportState.noMedia,
    _ => DlnaTransportState.unknown,
  };
}

/// Infers a standard video MIME type from a filename or URI path.
String inferDlnaVideoMimeType(String pathOrName) {
  final lower = pathOrName.toLowerCase();
  if (lower.endsWith('.mkv')) return 'video/x-matroska';
  if (lower.endsWith('.mp4') || lower.endsWith('.m4v')) return 'video/mp4';
  if (lower.endsWith('.webm')) return 'video/webm';
  if (lower.endsWith('.ts') || lower.endsWith('.m2ts')) return 'video/mp2t';
  if (lower.endsWith('.mov')) return 'video/quicktime';
  if (lower.endsWith('.avi')) return 'video/x-msvideo';
  if (lower.endsWith('.flv')) return 'video/x-flv';
  if (lower.endsWith('.m3u8')) return 'application/vnd.apple.mpegurl';
  return 'video/mp4';
}

/// Infers a subtitle MIME type from a filename or extension.
String inferDlnaSubtitleMimeType(String pathOrExt) {
  final lower = pathOrExt.toLowerCase();
  if (lower.endsWith('srt')) return 'text/srt';
  if (lower.endsWith('vtt')) return 'text/vtt';
  if (lower.endsWith('ass') || lower.endsWith('ssa')) return 'text/x-ssa';
  return 'text/srt';
}

String inferSubtitleExtension(String urlOrPath) {
  final path = Uri.tryParse(urlOrPath)?.path ?? urlOrPath;
  final dot = path.lastIndexOf('.');
  if (dot >= 0 && dot + 1 < path.length) {
    final ext = path.substring(dot + 1).toLowerCase();
    if (RegExp(r'^[a-z0-9]{1,8}$').hasMatch(ext)) return ext;
  }
  return 'srt';
}

/// Builds a DIDL-Lite XML document for `SetAVTransportURI` metadata.
///
/// Includes standard `res` attributes and widely supported TV/box external
/// subtitle extensions (`sec:CaptionInfoEx` and `pv:subtitleFileUri`) when
/// [metadata.subtitleUrl] is provided.
String buildDidlLiteXml(Uri mediaUri, DlnaMetadata metadata) {
  final builder = XmlBuilder();
  final hasSub =
      metadata.subtitleUrl != null && metadata.subtitleUrl!.isNotEmpty;
  final subMime = metadata.subtitleMimeType ??
      (hasSub ? inferDlnaSubtitleMimeType(metadata.subtitleUrl!) : 'text/srt');
  final subExt = hasSub ? inferSubtitleExtension(metadata.subtitleUrl!) : 'srt';

  builder.element(
    'DIDL-Lite',
    attributes: {
      'xmlns': 'urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/',
      'xmlns:dc': 'http://purl.org/dc/elements/1.1/',
      'xmlns:upnp': 'urn:schemas-upnp-org:metadata-1-0/upnp/',
      'xmlns:dlna': 'urn:schemas-dlna-org:metadata-1-0/',
      if (hasSub) 'xmlns:sec': 'http://www.sec.co.kr/',
      if (hasSub) 'xmlns:pv': 'http://www.pv.com/pvns/',
    },
    nest: () {
      builder.element(
        'item',
        attributes: const {
          'id': '0',
          'parentID': '-1',
          'restricted': '1',
        },
        nest: () {
          builder.element('dc:title', nest: metadata.title);
          builder.element(
            'upnp:class',
            nest: 'object.item.videoItem.movie',
          );
          final resAttrs = <String, String>{
            'protocolInfo':
                'http-get:*:${metadata.mimeType}:DLNA.ORG_OP=01;DLNA.ORG_CI=0;DLNA.ORG_FLAGS=01700000000000000000000000000000',
            if (metadata.duration != null && metadata.duration! > Duration.zero)
              'duration': formatDlnaTime(metadata.duration!),
            if (metadata.sizeBytes != null && metadata.sizeBytes! > 0)
              'size': '${metadata.sizeBytes}',
            if (hasSub) 'pv:subtitleFileUri': metadata.subtitleUrl!,
            if (hasSub) 'pv:subtitleFileType': subExt,
          };
          builder.element(
            'res',
            attributes: resAttrs,
            nest: mediaUri.toString(),
          );
          if (hasSub) {
            builder.element(
              'res',
              attributes: {'protocolInfo': 'http-get:*:$subMime:*'},
              nest: metadata.subtitleUrl!,
            );
            builder.element(
              'sec:CaptionInfoEx',
              attributes: {'sec:type': subExt},
              nest: metadata.subtitleUrl!,
            );
            builder.element(
              'sec:CaptionInfo',
              attributes: {'sec:type': subExt},
              nest: metadata.subtitleUrl!,
            );
          }
        },
      );
    },
  );
  return builder.buildDocument().toXmlString(pretty: false);
}

typedef SsdpResponse = ({
  String? location,
  String? usn,
  String? st,
  String? server,
});

/// Parses an SSDP M-SEARCH UDP datagram response.
SsdpResponse parseSsdpResponse(String raw) {
  final headers = <String, String>{};
  for (final line in raw.split(RegExp(r'\r?\n'))) {
    final colon = line.indexOf(':');
    if (colon <= 0) continue;
    final key = line.substring(0, colon).trim().toLowerCase();
    final value = line.substring(colon + 1).trim();
    if (key.isNotEmpty && value.isNotEmpty) {
      headers[key] = value;
    }
  }
  return (
    location: headers['location'],
    usn: headers['usn'],
    st: headers['st'],
    server: headers['server'],
  );
}

/// Parses a UPnP device description XML document into a [DlnaDevice] if it
/// exposes an `AVTransport` service.
DlnaDevice? parseDeviceDescriptionXml(String xmlText, Uri location) {
  final XmlDocument doc;
  try {
    doc = XmlDocument.parse(xmlText);
  } catch (_) {
    return null;
  }

  final urlBaseText = _firstLocalText(doc.rootElement, 'URLBase');
  final baseUri = (urlBaseText != null && urlBaseText.trim().isNotEmpty)
      ? (Uri.tryParse(urlBaseText.trim()) ?? location)
      : location;

  // Search all <device> elements (root or embedded devices).
  final devices = _descendantsByLocalName(doc.rootElement, 'device');
  for (final deviceEl in devices) {
    Uri? avTransportUrl;
    Uri? renderingControlUrl;

    final serviceLists = _childrenByLocalName(deviceEl, 'serviceList');
    for (final list in serviceLists) {
      for (final service in _childrenByLocalName(list, 'service')) {
        final serviceType =
            _firstChildLocalText(service, 'serviceType')?.trim() ?? '';
        final controlUrlRaw =
            _firstChildLocalText(service, 'controlURL')?.trim() ?? '';
        if (controlUrlRaw.isEmpty) continue;
        final resolved = _resolveControlUrl(baseUri, controlUrlRaw);
        if (resolved == null) continue;
        if (serviceType.contains('AVTransport')) {
          avTransportUrl ??= resolved;
        } else if (serviceType.contains('RenderingControl')) {
          renderingControlUrl ??= resolved;
        }
      }
    }

    if (avTransportUrl == null) continue;
    final friendlyName =
        _firstChildLocalText(deviceEl, 'friendlyName')?.trim();
    final udn = _firstChildLocalText(deviceEl, 'UDN')?.trim();
    final manufacturer =
        _firstChildLocalText(deviceEl, 'manufacturer')?.trim();
    final modelName = _firstChildLocalText(deviceEl, 'modelName')?.trim();

    return DlnaDevice(
      udn: (udn != null && udn.isNotEmpty) ? udn : location.toString(),
      friendlyName: (friendlyName != null && friendlyName.isNotEmpty)
          ? friendlyName
          : (modelName != null && modelName.isNotEmpty
              ? modelName
              : location.host),
      location: location,
      avTransportControlUrl: avTransportUrl,
      renderingControlUrl: renderingControlUrl,
      manufacturer: manufacturer,
      modelName: modelName,
    );
  }
  return null;
}

Uri? _resolveControlUrl(Uri baseUri, String raw) {
  final parsed = Uri.tryParse(raw);
  if (parsed == null) return null;
  if (parsed.hasScheme) return parsed;
  if (raw.startsWith('/')) {
    return baseUri.replace(path: parsed.path, query: parsed.hasQuery ? parsed.query : null);
  }
  return baseUri.resolveUri(parsed);
}

DlnaPositionInfo parsePositionInfoXml(String xmlText) {
  final doc = XmlDocument.parse(xmlText);
  final relTime = _firstLocalText(doc.rootElement, 'RelTime');
  final duration = _firstLocalText(doc.rootElement, 'TrackDuration');
  final trackUri = _firstLocalText(doc.rootElement, 'TrackURI');
  return DlnaPositionInfo(
    position: parseDlnaTime(relTime),
    duration: parseDlnaTime(duration),
    trackUri: trackUri?.trim().isEmpty == true ? null : trackUri?.trim(),
  );
}

DlnaTransportState parseTransportInfoXml(String xmlText) {
  final doc = XmlDocument.parse(xmlText);
  return parseDlnaTransportState(
    _firstLocalText(doc.rootElement, 'CurrentTransportState'),
  );
}

int parseVolumeXml(String xmlText) {
  final doc = XmlDocument.parse(xmlText);
  final raw = _firstLocalText(doc.rootElement, 'CurrentVolume')?.trim();
  return (int.tryParse(raw ?? '') ?? 0).clamp(0, 100);
}

bool parseMuteXml(String xmlText) {
  final doc = XmlDocument.parse(xmlText);
  final raw = _firstLocalText(doc.rootElement, 'CurrentMute')?.trim().toLowerCase();
  return raw == '1' || raw == 'true' || raw == 'yes';
}

({String? code, String? description})? parseSoapFaultXml(String xmlText) {
  try {
    final doc = XmlDocument.parse(xmlText);
    final code = _firstLocalText(doc.rootElement, 'errorCode')?.trim() ??
        _firstLocalText(doc.rootElement, 'faultcode')?.trim();
    final desc = _firstLocalText(doc.rootElement, 'errorDescription')?.trim() ??
        _firstLocalText(doc.rootElement, 'faultstring')?.trim();
    if (code == null && desc == null) return null;
    return (code: code, description: desc);
  } catch (_) {
    return null;
  }
}

Iterable<XmlElement> _descendantsByLocalName(
  XmlElement root,
  String localName,
) =>
    root.descendants.whereType<XmlElement>().where(
          (e) => e.name.local.toLowerCase() == localName.toLowerCase(),
        );

Iterable<XmlElement> _childrenByLocalName(
  XmlElement parent,
  String localName,
) =>
    parent.children.whereType<XmlElement>().where(
          (e) => e.name.local.toLowerCase() == localName.toLowerCase(),
        );

String? _firstLocalText(XmlElement root, String localName) {
  for (final el in _descendantsByLocalName(root, localName)) {
    final text = el.innerText;
    if (text.isNotEmpty) return text;
  }
  return null;
}

String? _firstChildLocalText(XmlElement parent, String localName) {
  for (final el in _childrenByLocalName(parent, localName)) {
    final text = el.innerText;
    if (text.isNotEmpty) return text;
  }
  return null;
}
