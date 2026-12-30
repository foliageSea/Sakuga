import 'dlna_models.dart';

enum LanCastRouteMode { direct, relay }

class LanCastMediaTarget {
  const LanCastMediaTarget({
    required this.mediaUri,
    required this.mimeType,
    required this.routeMode,
    this.subtitleUri,
    this.localHostIp,
    this.close,
    this.lastRequest,
  });

  final Uri mediaUri;
  final String mimeType;
  final LanCastRouteMode routeMode;
  final Uri? subtitleUri;
  final String? localHostIp;
  final Future<void> Function()? close;
  final DateTime? Function()? lastRequest;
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
