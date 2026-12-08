import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:sakuga_media/gateway_codec.dart';
import 'package:web/web.dart' as web;

import '../../data/media_server/playback_models.dart';
import 'player_controls_controller.dart';

@JS('Hls')
external _HlsConstructor? get _hlsConstructor;

@JS('Hls')
extension type _HlsConstructor(JSObject _) implements JSObject {
  external bool isSupported();
}

@JS('Hls')
extension type _Hls._(JSObject _) implements JSObject {
  external factory _Hls(JSObject config);
  external void loadSource(String url);
  external void attachMedia(web.HTMLVideoElement video);
  external void on(String event, JSFunction callback);
  external void destroy();
}

typedef WebSubtitleStyle = ({
  double fontSize,
  double backgroundOpacity,
  double verticalPosition,
  double shadowStrength,
});

/// Browser media element with the control contract shared by the native UI.
class WebVideoController extends PlayerControlsController {
  WebVideoController() {
    video
      ..playsInline = true
      ..preload = 'auto'
      ..controls = false
      ..setAttribute('aria-hidden', 'true');
    video.style
      ..width = '100%'
      ..height = '100%'
      ..backgroundColor = 'black'
      ..objectFit = 'contain'
      ..pointerEvents = 'none';
    for (final event in [
      'play',
      'playing',
      'pause',
      'ended',
      'loadedmetadata',
      'loadeddata',
      'durationchange',
      'timeupdate',
      'waiting',
      'seeking',
      'seeked',
      'progress',
      'canplay',
      'volumechange',
      'ratechange',
      'error',
      'webkitbeginfullscreen',
      'webkitendfullscreen',
    ]) {
      _listen(video, event, (event) => _onEvent(event.type));
    }
    _listen(web.document, 'fullscreenchange', (_) => _updateFullscreen());
  }

  static int _nextCaptionId = 0;
  final video = web.HTMLVideoElement();
  final _captionId = 'sakuga-web-captions-${_nextCaptionId++}';
  final _captionStylesheet = web.HTMLStyleElement();
  WebSubtitleStyle? _subtitleStyle;
  final fullscreenState = ValueNotifier(false);
  final _listeners = <(web.EventTarget, String, JSFunction)>[];
  _Hls? _hls;
  web.HTMLTrackElement? _subtitle;
  final _positionedCues = <web.VTTCue>{};
  void Function()? _cancelSubtitle;
  int _revision = 0;
  bool _opened = false;
  bool _buffering = false;
  bool _disposed = false;
  bool _iosFullscreen = false;
  int? errorCode;
  Duration? _start;
  bool _startingSeek = false;
  bool hasPlayed = false;
  bool _playRequested = false;

  /// Whether this source was asked to play, including before it could decode.
  bool get playRequested => _playRequested;

  bool get ended => _opened && video.ended;
  bool get hasTimeline =>
      _opened && video.readyState >= 1 && _start == null && !_startingSeek;
  // HAVE_CURRENT_DATA: metadata alone can succeed before the first frame
  // exposes an unsupported codec or broken HLS segment.
  bool get hasPlayableTimeline => hasTimeline && video.readyState >= 2;
  bool get fullscreen => fullscreenState.value;

  void _updateFullscreen() {
    fullscreenState.value =
        web.document.fullscreenElement != null || _iosFullscreen;
  }

  bool get supportsFullscreen =>
      web.document.fullscreenEnabled ||
      video.hasProperty('webkitEnterFullscreen'.toJS).toDart;

  void attach(web.HTMLElement host) {
    host.style.pointerEvents = 'none';
    host.appendChild(video);
    host.appendChild(_captionStylesheet);
  }

  void setSubtitleStyle(WebSubtitleStyle style) {
    if (_subtitleStyle == style) return;
    final reposition =
        _subtitleStyle?.verticalPosition != style.verticalPosition;
    _subtitleStyle = style;
    video.classList.add(_captionId);
    final shadow = style.shadowStrength;
    final textShadow = shadow == 0
        ? 'none'
        : '0 0 ${4 * shadow}px rgba(0, 0, 0, ${0.2 + 0.8 * shadow})';
    _captionStylesheet.textContent =
        '''
      .$_captionId::cue {
        font-size: ${style.fontSize}px;
        background-color: rgba(0, 0, 0, ${style.backgroundOpacity});
        text-shadow: $textShadow;
      }
    ''';
    if (_subtitle case final element? when reposition) {
      final track = element.track;
      if (_positionCues(track) && track.mode == 'showing') {
        // The browser can cache the layout of active cues (even while paused).
        // Refresh their display without unloading the track or seeking video.
        track.mode = 'hidden';
        track.mode = 'showing';
      }
    }
  }

  bool _positionCues(web.TextTrack track) {
    final style = _subtitleStyle;
    final cues = track.cues;
    if (style == null || cues == null) return false;
    var changed = false;
    for (var i = 0; i < cues.length; i++) {
      final cue = cues.getProperty<web.VTTCue>(i.toJS);
      // Keep authored positioning (including vertical writing and regions).
      if (cue.vertical.isNotEmpty || cue.region != null) continue;
      final line = cue.line;
      final automatic =
          line.isA<JSString>() && (line as JSString).toDart == 'auto';
      if (!automatic && !_positionedCues.contains(cue)) continue;
      changed = true;
      _positionedCues.add(cue);
      cue
        ..snapToLines = false
        ..line = (style.verticalPosition * 100).toJS
        ..lineAlign = switch (style.verticalPosition) {
          0 => 'start',
          1 => 'end',
          _ => 'center',
        };
    }
    return changed;
  }

  void _listen(
    web.EventTarget node,
    String event,
    void Function(web.Event) callback,
  ) {
    final jsCallback = callback.toJS;
    node.addEventListener(event, jsCallback);
    _listeners.add((node, event, jsCallback));
  }

  void _onEvent(String event) {
    if (event == 'webkitbeginfullscreen' || event == 'webkitendfullscreen') {
      _iosFullscreen = event == 'webkitbeginfullscreen';
      _updateFullscreen();
    }
    if (_opened) {
      switch (event) {
        case 'playing':
          hasPlayed = true;
          _buffering = false;
        case 'canplay':
        case 'pause':
          _buffering = false;
        case 'ended':
          _playRequested = false;
          _buffering = false;
        case 'waiting':
        case 'seeking':
          _buffering = !video.paused;
        case 'seeked':
          _startingSeek = false;
          _buffering = video.readyState < 3 && !video.paused;
        case 'error':
          // load() can cancel an old source, but that is not a new error.
          if (video.error case final error?) errorCode = error.code;
          _buffering = false;
      }
      _tryStartSeek();
    }
    notifyListeners();
  }

  void _tryStartSeek() {
    final start = _start;
    if (start == null || video.readyState < 1) return;
    final requested = start.inMilliseconds / 1000;
    // Some HLS timelines expose a duration before any range is yet seekable.
    if (video.seekable.length == 0) return;
    final end = video.seekable.end(video.seekable.length - 1);
    final min = video.seekable.start(0);
    if (!end.isFinite || end < min) return;
    if (requested > end &&
        (!video.duration.isFinite || end + 0.5 < video.duration)) {
      return;
    }
    final target = requested.clamp(min, end).toDouble();
    _start = null;
    if ((video.currentTime - target).abs() > 0.05) {
      _startingSeek = true;
      video.currentTime = target;
    }
  }

  void load(PlaybackSource source, {required bool hls}) {
    unload();
    final url = GatewayCodec.mediaPath(source.url);
    _start = source.startPosition > Duration.zero ? source.startPosition : null;
    final revision = _revision;
    _opened = true;
    try {
      if (!hls ||
          video.canPlayType('application/vnd.apple.mpegurl').isNotEmpty) {
        video.src = url;
        video.load();
      } else if (_hlsConstructor?.isSupported() ?? false) {
        final config = JSObject();
        if (_start case final start?) {
          config.setProperty(
            'startPosition'.toJS,
            (start.inMilliseconds / 1000).toJS,
          );
        }
        final engine = _Hls(config);
        _hls = engine;
        engine.on(
          'hlsError',
          ((JSString _, JSObject data) {
            final fatal = data.getProperty<JSBoolean?>('fatal'.toJS);
            if (!_disposed &&
                _opened &&
                revision == _revision &&
                (fatal?.toDart ?? false)) {
              errorCode = 2;
              _buffering = false;
              notifyListeners();
            }
          }).toJS,
        );
        engine.loadSource(url);
        engine.attachMedia(video);
      } else {
        errorCode = 4;
      }
    } catch (_) {
      unload();
      rethrow;
    }
    notifyListeners();
  }

  void unload() {
    _revision++;
    _opened = false;
    _start = null;
    _startingSeek = false;
    hasPlayed = false;
    _playRequested = false;
    errorCode = null;
    _buffering = false;
    _hls?.destroy();
    _hls = null;
    video.pause();
    _clearSubtitle();
    video.removeAttribute('src');
    video.load();
  }

  void _clearSubtitle() {
    _cancelSubtitle?.call();
    _subtitle?.remove();
    _subtitle = null;
    _positionedCues.clear();
  }

  /// Keep any playing subtitle until its replacement has actually loaded.
  /// A newer selection or source change cancels the pending selection.
  Future<bool> selectSubtitle(
    SubtitleSource? source,
    String fallbackLabel,
  ) async {
    _cancelSubtitle?.call();
    if (source == null) {
      _clearSubtitle();
      return true;
    }
    final url = GatewayCodec.mediaPath(source.url);
    final track = web.HTMLTrackElement()
      ..kind = 'subtitles'
      ..src = url
      ..label = source.title ?? fallbackLabel
      ..srclang = source.language ?? 'und';
    final result = Completer<bool>();
    Timer? timer;
    late final JSFunction loaded;
    late final JSFunction failed;
    void finish({bool success = false, bool cancelled = false}) {
      if (result.isCompleted) return;
      timer?.cancel();
      track.removeEventListener('load', loaded);
      track.removeEventListener('error', failed);
      _cancelSubtitle = null;
      if (success) {
        _subtitle?.remove();
        _subtitle = track;
        _positionedCues.clear();
        _positionCues(track.track);
        track.track.mode = 'showing';
        result.complete(true);
      } else {
        track.remove();
        if (cancelled) {
          result.complete(false);
        } else {
          result.completeError(
            const FormatException('Could not load subtitle'),
          );
        }
      }
    }

    loaded = ((web.Event _) => finish(success: true)).toJS;
    failed = ((web.Event _) => finish()).toJS;
    _cancelSubtitle = () => finish(cancelled: true);
    track.addEventListener('load', loaded);
    track.addEventListener('error', failed);
    video.appendChild(track);
    // Hidden still requests the resource, but does not display it alongside
    // the previous selection while loading.
    track.track.mode = 'hidden';
    timer = Timer(const Duration(seconds: 12), finish);
    return result.future;
  }

  static Duration _seconds(double value) => value.isFinite && value > 0
      ? Duration(milliseconds: (value * 1000).round())
      : Duration.zero;

  @override
  bool get playing => _opened && !video.paused && !video.ended;
  @override
  bool get buffering => _opened && _buffering;
  @override
  double? get downloadBytesPerSecond => null;
  @override
  Duration get position =>
      _opened ? _seconds(video.currentTime) : Duration.zero;
  @override
  Duration get duration => _opened ? _seconds(video.duration) : Duration.zero;
  @override
  Duration get buffer {
    if (!_opened) return Duration.zero;
    final at = video.currentTime;
    final ranges = video.buffered;
    for (var i = 0; i < ranges.length; i++) {
      if (ranges.start(i) <= at && at <= ranges.end(i)) {
        return _seconds(ranges.end(i));
      }
    }
    return position;
  }

  @override
  double get volume => video.muted ? 0 : video.volume * 100;
  @override
  double get rate => video.playbackRate;
  @override
  Future<void> playOrPause() => playing ? pause() : play();
  Future<void> play() async {
    if (!_opened) return;
    _playRequested = true;
    await video.play().toDart;
  }

  Future<void> pause() async {
    _playRequested = false;
    video.pause();
  }

  @override
  Future<void> seek(Duration position) async {
    if (!hasTimeline) return;
    video.currentTime = position.inMilliseconds / 1000;
  }

  @override
  Future<void> setVolume(double volume) async {
    video
      ..muted = volume <= 0
      ..volume = volume.clamp(0, 100) / 100;
  }

  @override
  Future<void> setRate(double rate) async => video.playbackRate = rate;

  Future<void> toggleFullscreen() async {
    if (fullscreen) {
      await exitFullscreen();
    } else if (web.document.fullscreenEnabled) {
      await web.document.documentElement?.requestFullscreen().toDart;
    } else if (video.hasProperty('webkitEnterFullscreen'.toJS).toDart) {
      video.callMethod<JSAny?>('webkitEnterFullscreen'.toJS);
    }
  }

  Future<void> exitFullscreen() async {
    if (web.document.fullscreenElement != null) {
      await web.document.exitFullscreen().toDart;
    } else if (_iosFullscreen &&
        video.hasProperty('webkitExitFullscreen'.toJS).toDart) {
      video.callMethod<JSAny?>('webkitExitFullscreen'.toJS);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    for (final (target, event, callback) in _listeners) {
      target.removeEventListener(event, callback);
    }
    _listeners.clear();
    unload();
    video.remove();
    _captionStylesheet.remove();
    fullscreenState.dispose();
    super.dispose();
  }
}
