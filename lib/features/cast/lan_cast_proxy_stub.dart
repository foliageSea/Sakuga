import 'package:sakuga_media/data/dlna/dlna_models.dart';

enum LanCastRouteMode { direct, relay }

class LanCastMediaTarget {
  const LanCastMediaTarget({
    required this.mediaUri,
    required this.mimeType,
    required this.routeMode,
    this.subtitleUri,
    this.localHostIp,
    this.close,
  });

  final Uri mediaUri;
  final String mimeType;
  final LanCastRouteMode routeMode;
  final Uri? subtitleUri;
  final String? localHostIp;
  final Future<void> Function()? close;
}

/// Web stub: DLNA casting is unavailable in browser environments.
Future<List<DlnaDevice>> discoverDlnaDevices({
  Duration timeout = const Duration(seconds: 3),
  void Function(DlnaDevice device)? onDeviceFound,
}) async => const [];

Future<LanCastMediaTarget> resolveLanCastTarget({
  required String targetDeviceHost,
  required String sourceUrl,
  required Map<String, String> headers,
  required String filenameHint,
  String? localFilePath,
  String? localHlsDirectoryPath,
  String localHlsPlaylistName = 'index.m3u8',
  String? subtitleUrl,
  String? subtitleLocalPath,
}) async {
  throw UnsupportedError('DLNA casting is not supported on Web.');
}

abstract interface class DlnaTransportGateway {
  Future<void> setAvTransportUri(
    DlnaDevice device,
    Uri mediaUri, {
    DlnaMetadata? metadata,
  });
  Future<void> play(DlnaDevice device);
  Future<void> pause(DlnaDevice device);
  Future<void> stop(DlnaDevice device);
  Future<void> seek(DlnaDevice device, Duration position);
  Future<DlnaPositionInfo> getPositionInfo(DlnaDevice device);
  Future<DlnaTransportState> getTransportInfo(DlnaDevice device);
  Future<int> getVolume(DlnaDevice device);
  Future<void> setVolume(DlnaDevice device, int volume);
  Future<bool> getMute(DlnaDevice device);
  Future<void> setMute(DlnaDevice device, bool mute);
  void close();
}

DlnaTransportGateway createDlnaTransportGateway() =>
    _UnsupportedDlnaTransportGateway();

class _UnsupportedDlnaTransportGateway implements DlnaTransportGateway {
  Never _unsupported() =>
      throw UnsupportedError('DLNA casting is not supported on Web.');

  @override
  Future<void> setAvTransportUri(
    DlnaDevice device,
    Uri mediaUri, {
    DlnaMetadata? metadata,
  }) async => _unsupported();

  @override
  Future<void> play(DlnaDevice device) async => _unsupported();

  @override
  Future<void> pause(DlnaDevice device) async => _unsupported();

  @override
  Future<void> stop(DlnaDevice device) async => _unsupported();

  @override
  Future<void> seek(DlnaDevice device, Duration position) async => _unsupported();

  @override
  Future<DlnaPositionInfo> getPositionInfo(DlnaDevice device) async =>
      _unsupported();

  @override
  Future<DlnaTransportState> getTransportInfo(DlnaDevice device) async =>
      _unsupported();

  @override
  Future<int> getVolume(DlnaDevice device) async => _unsupported();

  @override
  Future<void> setVolume(DlnaDevice device, int volume) async => _unsupported();

  @override
  Future<bool> getMute(DlnaDevice device) async => _unsupported();

  @override
  Future<void> setMute(DlnaDevice device, bool mute) async => _unsupported();

  @override
  void close() {}
}
