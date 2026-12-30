import 'package:sakuga_media/data/dlna/dlna_models.dart';
import 'package:sakuga_media/data/dlna/lan_cast_types.dart';

export 'package:sakuga_media/data/dlna/lan_cast_types.dart';

/// Web stub: direct browser DLNA sockets are unavailable; Web uses gateway cast APIs.
Future<List<DlnaDevice>> discoverDlnaDevices({
  Duration timeout = const Duration(seconds: 3),
  void Function(DlnaDevice device)? onDeviceFound,
}) async => const [];

Future<LanCastMediaTarget> resolveLanCastTarget({
  required String targetDeviceHost,
  bool forceRelay = false,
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
