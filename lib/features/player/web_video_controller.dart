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
  final subtitleText = ValueNotifier('');
  JSFunction? _cueChanged;
  bool _subtitleNeedsBrowser = false;
  void Function()? _cancelSubtitle;
  int _revision = 0;
  bool _opened = false;
  bool _buffering = false;
  bool _pendingHlsFailure = false;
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
  double? get videoAspectRatio => video.videoWidth > 0 && video.videoHeight > 0
      ? video.videoWidth / video.videoHeight
      : null;

  void _updateFullscreen() {
    fullscreenState.value =
        web.document.fullscreenElement != null || _iosFullscreen;
    _syncSubtitleMode();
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
  }

  bool _needsBrowser(web.TextTrack track) {
    final cues = track.cues;
    if (cues == null) return true;
    for (var i = 0; i < cues.length; i++) {
      final cue = cues.getProperty<web.VTTCue>(i.toJS);
      final line = cue.line;
      final position = cue.position;
      // Some browsers do not expose these optional WebVTT attributes.
      final lineAlign = cue.getProperty<JSString?>('lineAlign'.toJS)?.toDart;
      final positionAlign = cue
          .getProperty<JSString?>('positionAlign'.toJS)
          ?.toDart;
      // Keep the whole track in the browser when it contains authored
      // positioning or markup, so concurrent cues are laid out together.
      if (cue.vertical.isNotEmpty ||
          cue.region != null ||
          !cue.snapToLines ||
          !(line.isA<JSString>() && (line as JSString).toDart == 'auto') ||
          !(position.isA<JSString>() &&
              (position as JSString).toDart == 'auto') ||
          (lineAlign != null && lineAlign != 'start') ||
          (positionAlign != null && positionAlign != 'auto') ||
          cue.align != 'center' ||
          cue.size != 100 ||
          cue.text.contains('<')) {
        return true;
      }
    }
    return false;
  }

  bool get _browserSubtitleVisible =>
      _subtitleNeedsBrowser ||
      _iosFullscreen ||
      web.document.fullscreenElement == video;

  void _syncSubtitleMode() {
    if (_subtitle case final element?) {
      final track = element.track;
      final mode = _browserSubtitleVisible ? 'showing' : 'hidden';
      if (track.mode != mode) track.mode = mode;
    }
    _updateSubtitleText();
  }

  /// Cues painted by the browser are excluded from drawImage(video).
  String get browserSubtitleText =>
      _browserSubtitleVisible ? _activeCueText : '';

  void _updateSubtitleText() {
    subtitleText.value = _browserSubtitleVisible ? '' : _activeCueText;
  }

  String get _activeCueText {
    final cues = _subtitle?.track.activeCues;
    final text = <String>[];
    if (cues != null) {
      for (var i = 0; i < cues.length; i++) {
        final cue = cues.getProperty<web.VTTCue>(i.toJS);
        // Read decoded text without inserting cue content into the page.
        final lines = (cue.getCueAsHTML().textContent ?? '').split('\n');
        text.addAll(
          lines.map((line) => line.trim()).where((line) => line.isNotEmpty),
        );
      }
    }
    return text.join('\n');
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
      _checkHlsFailure();
    }
    notifyListeners();
  }

  void _checkHlsFailure() {
    if (!_pendingHlsFailure) return;
    if (video.ended || errorCode != null) {
      _pendingHlsFailure = false;
    } else if (video.readyState < web.HTMLMediaElement.HAVE_FUTURE_DATA) {
      _pendingHlsFailure = false;
      errorCode = 2;
      _buffering = false;
    }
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
              // A fatal loader error stops HLS fetching, not necessarily
              // playback. Let the browser consume any playable buffered data
              // before reporting the error, and don't fail a completed video.
              _pendingHlsFailure = true;
              _checkHlsFailure();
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
    _pendingHlsFailure = false;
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
    _removeSubtitle();
  }

  void _removeSubtitle() {
    if (_subtitle case final element?) {
      element.track.removeEventListener('cuechange', _cueChanged);
      element.remove();
    }
    _subtitle = null;
    _cueChanged = null;
    _subtitleNeedsBrowser = false;
    subtitleText.value = '';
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
        _removeSubtitle();
        _subtitle = track;
        _subtitleNeedsBrowser = _needsBrowser(track.track);
        _cueChanged = ((web.Event _) => _updateSubtitleText()).toJS;
        track.track.addEventListener('cuechange', _cueChanged);
        _syncSubtitleMode();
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
  bool get seeking => _opened && video.seeking;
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
    subtitleText.dispose();
    super.dispose();
  }
}
