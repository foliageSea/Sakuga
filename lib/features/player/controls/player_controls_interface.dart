import 'package:flutter/foundation.dart';

abstract class PlayerControlsController extends ChangeNotifier {
  bool get playing;
  bool get buffering;

  /// Whether the backend is still carrying out its most recent seek.
  /// Without an explicit signal, controls use the reported position.
  bool get seeking => false;

  /// Current media download rate in bytes per second, if available.
  double? get downloadBytesPerSecond;
  Duration get position;
  Duration get duration;
  Duration get buffer;
  double get volume;
  double get rate;
  Future<void> playOrPause();
  Future<void> seek(Duration position);
  Future<void> setVolume(double volume);
  Future<void> setRate(double rate);
}
