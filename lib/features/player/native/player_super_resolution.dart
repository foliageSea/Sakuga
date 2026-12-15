import 'package:flutter/foundation.dart';

import 'player_assets.dart';

/// Serializes native `glsl-shaders` updates and drops stale requests so rapid
/// mode changes or media re-opens cannot race or leave the UI out of sync with
/// mpv.
class SuperResolutionController extends ChangeNotifier {
  SuperResolutionController({
    required this.applyShader,
    SuperResolutionMode initialMode = SuperResolutionMode.off,
  }) : _mode = initialMode;

  final Future<void> Function(SuperResolutionMode mode) applyShader;

  Future<void> _tail = Future.value();
  int _revision = 0;
  int _pending = 0;
  bool _disposed = false;
  SuperResolutionMode _mode;

  SuperResolutionMode get mode => _mode;
  bool get switching => _pending > 0;

  /// Applies [mode] through the serialized queue.
  ///
  /// Returns `true` when [mode] actually became the active mode, `false` when
  /// the request was a no-op, superseded by a newer request, or cancelled after
  /// disposal. Rethrows errors only when this request is still the latest one.
  Future<bool> setMode(SuperResolutionMode mode, {bool force = false}) {
    if (_disposed) return Future.value(false);
    if (!force && !switching && mode == _mode) return Future.value(false);

    final revision = ++_revision;
    _pending++;
    notifyListeners();

    bool isCurrent() => !_disposed && revision == _revision;

    final next = _tail.then((_) async {
      if (!isCurrent()) return false;
      await applyShader(mode);
      if (!isCurrent()) return false;
      _mode = mode;
      return true;
    });

    final handled = next.then(
      (applied) {
        _finish();
        return applied;
      },
      onError: (Object error, StackTrace stackTrace) {
        final current = isCurrent();
        _finish();
        if (current) Error.throwWithStackTrace(error, stackTrace);
        return false;
      },
    );

    _tail = handled.then((_) {}, onError: (Object _) {});
    return handled;
  }

  /// Re-applies the current [mode] (e.g. after `PlayerAssets` finish preparing)
  /// without overriding a newer mode selection already in flight.
  Future<bool> syncCurrent() {
    if (_disposed || switching) return Future.value(false);
    return setMode(_mode, force: true);
  }

  void _finish() {
    if (_pending > 0) _pending--;
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _revision++;
    super.dispose();
  }
}
