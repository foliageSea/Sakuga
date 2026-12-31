import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:sakuga_media/gateway_codec.dart';
import 'package:web/web.dart' as web;

import '../../../data/media_server/playback_models.dart';
import '../controls/player_controls_controller.dart';
import '../controls/player_display_mode.dart';
import 'web_ass_renderer.dart';
import 'web_super_resolution.dart';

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
  WebVideoController({WebAssRendererFactory? assRendererFactory})
    : _assRendererFactory = assRendererFactory ?? createWebAssRendererSession {
    video
      ..playsInline = true
      ..preload = 'auto'
      ..controls = false
      ..setAttribute('aria-hidden', 'true');
    video.style
      ..position = 'absolute'
      ..top = '0'
      ..left = '0'
      ..width = '100%'
      ..height = '100%'
      ..backgroundColor = 'black'
      ..objectFit = _objectFit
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

  static bool isAssSubtitleSource(SubtitleSource source) {
    final codec = source.codec?.trim().toLowerCase();
    if (codec == 'ass' || codec == 'ssa') return true;
    final path = Uri.tryParse(source.url)?.path.toLowerCase() ?? '';
    return path.endsWith('.ass') || path.endsWith('.ssa');
  }

  final WebAssRendererFactory _assRendererFactory;
  final video = web.HTMLVideoElement();
  web.HTMLElement? _host;
  web.HTMLCanvasElement? _upscalerCanvas;
  WebUpscalerSession? _upscaler;
  web.HTMLCanvasElement? _assCanvas;
  WebAssRenderer? _assRenderer;
  final usingAssSubtitle = ValueNotifier(false);
  WebSuperResolutionMode _superResolutionMode = WebSuperResolutionMode.off;
  WebUpscalerBackend _superResolutionBackend = WebUpscalerBackend.none;
  Future<WebUpscalerBackend>? _backendDetection;
  int _upscalerGeneration = 0;
  void Function()? onSuperResolutionLost;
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
  String _objectFit = 'contain';
  double _preferredRate = 1.0;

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

  /// Returns current video frame metrics from the `<video>` element.
  ({int? width, int? height, int? droppedFrames, int? totalFrames})
  readVideoMetrics() {
    final width = video.videoWidth > 0 ? video.videoWidth : null;
    final height = video.videoHeight > 0 ? video.videoHeight : null;
    int? dropped;
    int? total;
    try {
      if (video.hasProperty('getVideoPlaybackQuality'.toJS).toDart) {
        final quality = video.getVideoPlaybackQuality();
        dropped = quality.droppedVideoFrames;
        total = quality.totalVideoFrames;
      }
    } catch (_) {
      // Some browser environments omit VideoPlaybackQuality.
    }
    return (
      width: width,
      height: height,
      droppedFrames: dropped,
      totalFrames: total,
    );
  }

  void _updateFullscreen() {
    fullscreenState.value =
        web.document.fullscreenElement != null || _iosFullscreen;
    _syncSubtitleMode();
  }

  bool get supportsFullscreen =>
      web.document.fullscreenEnabled ||
      video.hasProperty('webkitEnterFullscreen'.toJS).toDart;

  void attach(web.HTMLElement host) {
    _host = host;
    host.style
      ..position = 'relative'
      ..width = '100%'
      ..height = '100%'
      ..overflow = 'hidden'
      ..pointerEvents = 'none';
    host.appendChild(video);
    if (_upscalerCanvas case final canvas?) host.appendChild(canvas);
    if (_assCanvas case final canvas?) host.appendChild(canvas);
    host.appendChild(_captionStylesheet);
    _syncUpscalerVisibility();
    _assRenderer?.resize();
  }

  void setDisplayMode(PlayerVideoDisplayMode mode) {
    final nextFit = mode.cssObjectFit;
    if (_objectFit == nextFit) return;
    _objectFit = nextFit;
    video.style.objectFit = nextFit;
    _upscalerCanvas?.style.objectFit = nextFit;
    _assRenderer?.setObjectFit(nextFit);
  }

  WebSuperResolutionMode get superResolutionMode => _superResolutionMode;
  WebUpscalerBackend get superResolutionBackend => _superResolutionBackend;

  Future<WebUpscalerBackend> detectSuperResolutionBackend() =>
      _backendDetection ??= detectWebUpscalerBackend();

  Future<WebUpscalerBackend> setSuperResolution(
    WebSuperResolutionMode mode,
  ) async {
    final generation = ++_upscalerGeneration;
    if (mode == WebSuperResolutionMode.off) {
      _clearUpscaler();
      return WebUpscalerBackend.none;
    }
    final existing = _upscaler;
    if (existing != null) {
      _superResolutionMode = mode;
      existing.setMode(mode);
      _syncUpscalerVisibility();
      return _superResolutionBackend;
    }

    final canvas = web.HTMLCanvasElement();
    canvas.style
      ..position = 'absolute'
      ..top = '0'
      ..left = '0'
      ..width = '100%'
      ..height = '100%'
      ..backgroundColor = 'black'
      ..objectFit = _objectFit
      ..pointerEvents = 'none'
      ..display = 'none';
    final host = _host;
    if (host != null) {
      if (_assCanvas case final assCanvas? when assCanvas.parentNode == host) {
        host.insertBefore(canvas, assCanvas);
      } else {
        host.appendChild(canvas);
      }
    }

    try {
      final session = await createWebUpscalerSession(
        video,
        canvas,
        mode,
        onLost: (_) => _handleUpscalerLost(generation),
      );
      if (_disposed || generation != _upscalerGeneration) {
        session.destroy();
        canvas.remove();
        return _superResolutionBackend;
      }
      _upscaler = session;
      _upscalerCanvas = canvas;
      _superResolutionMode = mode;
      _superResolutionBackend = session.backend;
      _syncUpscalerVisibility();
      return session.backend;
    } catch (_) {
      canvas.remove();
      if (!_disposed && generation == _upscalerGeneration) {
        _syncUpscalerVisibility();
      }
      rethrow;
    }
  }

  void _handleUpscalerLost(int generation) {
    if (_disposed || generation != _upscalerGeneration) return;
    _upscalerGeneration++;
    _clearUpscaler();
    onSuperResolutionLost?.call();
  }

  void _clearUpscaler() {
    _upscaler?.destroy();
    _upscaler = null;
    _upscalerCanvas?.remove();
    _upscalerCanvas = null;
    _superResolutionMode = WebSuperResolutionMode.off;
    _superResolutionBackend = WebUpscalerBackend.none;
    _syncUpscalerVisibility();
  }

  void _syncUpscalerVisibility() {
    final canvas = _upscalerCanvas;
    final active =
        canvas != null &&
        _upscaler != null &&
        _superResolutionMode != WebSuperResolutionMode.off &&
        !_browserSubtitleVisible;
    if (canvas != null) {
      canvas.style.display = active ? 'block' : 'none';
    }
    video.style.opacity = active ? '0' : '1';
  }

  bool drawUpscaledFrame(
    web.CanvasRenderingContext2D context,
    double dx,
    double dy,
    double dw,
    double dh,
  ) {
    final session = _upscaler;
    if (session == null ||
        _superResolutionMode == WebSuperResolutionMode.off ||
        _browserSubtitleVisible) {
      return false;
    }
    return session.captureFrame(context, dx, dy, dw, dh);
  }

  bool drawAssSubtitleFrame(
    web.CanvasRenderingContext2D context,
    double dx,
    double dy,
    double dw,
    double dh,
  ) {
    final renderer = _assRenderer;
    if (renderer == null ||
        _iosFullscreen ||
        web.document.fullscreenElement == video) {
      return false;
    }
    return renderer.captureFrame(context, dx, dy, dw, dh);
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
    if (_assRenderer case final renderer?) {
      final assVisible =
          !_iosFullscreen && web.document.fullscreenElement != video;
      renderer.setVisible(assVisible);
    }
    _syncUpscalerVisibility();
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
        case 'loadedmetadata':
          if ((video.playbackRate - _preferredRate).abs() > 0.001) {
            video.playbackRate = _preferredRate;
          }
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
      if ((video.playbackRate - _preferredRate).abs() > 0.001) {
        video.playbackRate = _preferredRate;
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

  void _removeVttSubtitle() {
    if (_subtitle case final element?) {
      element.track.removeEventListener('cuechange', _cueChanged);
      element.remove();
    }
    _subtitle = null;
    _cueChanged = null;
    _subtitleNeedsBrowser = false;
    subtitleText.value = '';
  }

  void _removeAssSubtitle() {
    _assRenderer?.destroy();
    _assRenderer = null;
    _assCanvas?.remove();
    _assCanvas = null;
    usingAssSubtitle.value = false;
  }

  void _removeSubtitle() {
    _removeVttSubtitle();
    _removeAssSubtitle();
  }

  Future<bool> _selectAssSubtitle(String url) async {
    var cancelled = false;
    _cancelSubtitle = () => cancelled = true;
    final existing = _assRenderer;
    if (existing != null) {
      try {
        await existing.setTrackByUrl(url);
        if (cancelled || _disposed || !identical(_assRenderer, existing)) {
          return false;
        }
        _cancelSubtitle = null;
        _syncSubtitleMode();
        return true;
      } catch (error) {
        if (cancelled || _disposed) return false;
        _cancelSubtitle = null;
        rethrow;
      }
    }

    final canvas = web.HTMLCanvasElement();
    canvas.style
      ..position = 'absolute'
      ..top = '0'
      ..left = '0'
      ..pointerEvents = 'none'
      ..display = 'none';
    final host = _host;
    if (host != null) {
      if (_captionStylesheet.parentNode == host) {
        host.insertBefore(canvas, _captionStylesheet);
      } else {
        host.appendChild(canvas);
      }
    }

    WebAssRenderer? created;
    try {
      created = await _assRendererFactory(
        video,
        canvas,
        url,
        objectFit: _objectFit,
        onError: (_) {},
      );
      if (cancelled || _disposed) {
        created.destroy();
        canvas.remove();
        return false;
      }
      _cancelSubtitle = null;
      _removeSubtitle();
      _assRenderer = created;
      _assCanvas = canvas;
      usingAssSubtitle.value = true;
      _syncSubtitleMode();
      return true;
    } catch (error) {
      created?.destroy();
      canvas.remove();
      if (cancelled || _disposed) return false;
      _cancelSubtitle = null;
      rethrow;
    }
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
      _syncSubtitleMode();
      return true;
    }
    final url = GatewayCodec.mediaPath(source.url);
    if (isAssSubtitleSource(source)) {
      return _selectAssSubtitle(url);
    }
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
  Future<void> setRate(double rate) async {
    _preferredRate = rate;
    video.playbackRate = rate;
  }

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
    _upscalerGeneration++;
    onSuperResolutionLost = null;
    _clearUpscaler();
    _host = null;
    for (final (target, event, callback) in _listeners) {
      target.removeEventListener(event, callback);
    }
    _listeners.clear();
    unload();
    video.remove();
    _captionStylesheet.remove();
    fullscreenState.dispose();
    subtitleText.dispose();
    usingAssSubtitle.dispose();
    super.dispose();
  }
}
