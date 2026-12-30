import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:xml/xml.dart';

import 'dlna_models.dart';

typedef DlnaSoapTransport = Future<({int statusCode, String body})> Function({
  required Uri controlUrl,
  required String soapAction,
  required String body,
});

/// UPnP SOAP 1.1 client for `AVTransport:1` and `RenderingControl:1`.
class DlnaClient {
  DlnaClient({DlnaSoapTransport? transport, HttpClient? httpClient})
    : _transport = transport,
      _httpClient = httpClient;

  static const _avTransportService = 'urn:schemas-upnp-org:service:AVTransport:1';
  static const _renderingControlService =
      'urn:schemas-upnp-org:service:RenderingControl:1';

  final DlnaSoapTransport? _transport;
  HttpClient? _httpClient;
  bool _ownsClient = false;

  Future<void> setAvTransportUri(
    DlnaDevice device,
    Uri mediaUri, {
    DlnaMetadata? metadata,
  }) async {
    final didl = metadata == null ? '' : buildDidlLiteXml(mediaUri, metadata);
    await _invoke(
      controlUrl: device.avTransportControlUrl,
      serviceType: _avTransportService,
      action: 'SetAVTransportURI',
      arguments: {
        'InstanceID': '0',
        'CurrentURI': mediaUri.toString(),
        'CurrentURIMetaData': didl,
      },
    );
  }

  Future<void> play(DlnaDevice device, {String speed = '1'}) async {
    await _invoke(
      controlUrl: device.avTransportControlUrl,
      serviceType: _avTransportService,
      action: 'Play',
      arguments: {'InstanceID': '0', 'Speed': speed},
    );
  }

  Future<void> pause(DlnaDevice device) async {
    await _invoke(
      controlUrl: device.avTransportControlUrl,
      serviceType: _avTransportService,
      action: 'Pause',
      arguments: const {'InstanceID': '0'},
    );
  }

  Future<void> stop(DlnaDevice device) async {
    await _invoke(
      controlUrl: device.avTransportControlUrl,
      serviceType: _avTransportService,
      action: 'Stop',
      arguments: const {'InstanceID': '0'},
    );
  }

  Future<void> seek(DlnaDevice device, Duration position) async {
    await _invoke(
      controlUrl: device.avTransportControlUrl,
      serviceType: _avTransportService,
      action: 'Seek',
      arguments: {
        'InstanceID': '0',
        'Unit': 'REL_TIME',
        'Target': formatDlnaTime(position),
      },
    );
  }

  Future<DlnaPositionInfo> getPositionInfo(DlnaDevice device) async {
    final body = await _invoke(
      controlUrl: device.avTransportControlUrl,
      serviceType: _avTransportService,
      action: 'GetPositionInfo',
      arguments: const {'InstanceID': '0'},
    );
    return parsePositionInfoXml(body);
  }

  Future<DlnaTransportState> getTransportInfo(DlnaDevice device) async {
    final body = await _invoke(
      controlUrl: device.avTransportControlUrl,
      serviceType: _avTransportService,
      action: 'GetTransportInfo',
      arguments: const {'InstanceID': '0'},
    );
    return parseTransportInfoXml(body);
  }

  Future<int> getVolume(DlnaDevice device) async {
    final url = device.renderingControlUrl;
    if (url == null) {
      throw const DlnaException('Device does not support RenderingControl');
    }
    final body = await _invoke(
      controlUrl: url,
      serviceType: _renderingControlService,
      action: 'GetVolume',
      arguments: const {'InstanceID': '0', 'Channel': 'Master'},
    );
    return parseVolumeXml(body);
  }

  Future<void> setVolume(DlnaDevice device, int volume) async {
    final url = device.renderingControlUrl;
    if (url == null) {
      throw const DlnaException('Device does not support RenderingControl');
    }
    await _invoke(
      controlUrl: url,
      serviceType: _renderingControlService,
      action: 'SetVolume',
      arguments: {
        'InstanceID': '0',
        'Channel': 'Master',
        'DesiredVolume': '${volume.clamp(0, 100)}',
      },
    );
  }

  Future<bool> getMute(DlnaDevice device) async {
    final url = device.renderingControlUrl;
    if (url == null) {
      throw const DlnaException('Device does not support RenderingControl');
    }
    final body = await _invoke(
      controlUrl: url,
      serviceType: _renderingControlService,
      action: 'GetMute',
      arguments: const {'InstanceID': '0', 'Channel': 'Master'},
    );
    return parseMuteXml(body);
  }

  Future<void> setMute(DlnaDevice device, bool mute) async {
    final url = device.renderingControlUrl;
    if (url == null) {
      throw const DlnaException('Device does not support RenderingControl');
    }
    await _invoke(
      controlUrl: url,
      serviceType: _renderingControlService,
      action: 'SetMute',
      arguments: {
        'InstanceID': '0',
        'Channel': 'Master',
        'DesiredMute': mute ? '1' : '0',
      },
    );
  }

  Future<String> _invoke({
    required Uri controlUrl,
    required String serviceType,
    required String action,
    required Map<String, String> arguments,
  }) async {
    final envelope = buildSoapEnvelope(
      serviceType: serviceType,
      action: action,
      arguments: arguments,
    );
    final soapAction = '"$serviceType#$action"';
    final response = await (_transport ?? _defaultTransport)(
      controlUrl: controlUrl,
      soapAction: soapAction,
      body: envelope,
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final fault = parseSoapFaultXml(response.body);
      throw DlnaException(
        'DLNA $action failed with HTTP ${response.statusCode}',
        faultCode: fault?.code,
        faultDescription: fault?.description,
      );
    }
    return response.body;
  }

  Future<({int statusCode, String body})> _defaultTransport({
    required Uri controlUrl,
    required String soapAction,
    required String body,
  }) async {
    var client = _httpClient;
    if (client == null) {
      client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 6)
        ..idleTimeout = const Duration(seconds: 10);
      _httpClient = client;
      _ownsClient = true;
    }
    final request = await client
        .postUrl(controlUrl)
        .timeout(const Duration(seconds: 6));
    request.headers.set(
      HttpHeaders.contentTypeHeader,
      'text/xml; charset="utf-8"',
    );
    request.headers.set('SOAPACTION', soapAction);
    final bytes = utf8.encode(body);
    request.headers.contentLength = bytes.length;
    request.add(bytes);
    final response = await request.close().timeout(const Duration(seconds: 6));
    final responseBody = await utf8.decodeStream(
      response.timeout(const Duration(seconds: 6)),
    );
    return (statusCode: response.statusCode, body: responseBody);
  }

  void close() {
    if (_ownsClient) {
      _httpClient?.close(force: true);
      _httpClient = null;
      _ownsClient = false;
    }
  }
}

/// Builds a SOAP 1.1 envelope XML string for a UPnP action.
String buildSoapEnvelope({
  required String serviceType,
  required String action,
  required Map<String, String> arguments,
}) {
  final builder = XmlBuilder();
  builder.processing('xml', 'version="1.0" encoding="utf-8"');
  builder.element(
    's:Envelope',
    attributes: const {
      'xmlns:s': 'http://schemas.xmlsoap.org/soap/envelope/',
      's:encodingStyle': 'http://schemas.xmlsoap.org/soap/encoding/',
    },
    nest: () {
      builder.element(
        's:Body',
        nest: () {
          builder.element(
            'u:$action',
            attributes: {'xmlns:u': serviceType},
            nest: () {
              for (final entry in arguments.entries) {
                builder.element(entry.key, nest: entry.value);
              }
            },
          );
        },
      );
    },
  );
  return builder.buildDocument().toXmlString(pretty: false);
}
