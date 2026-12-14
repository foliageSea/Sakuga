import 'dart:js_interop';

import 'package:web/web.dart' as web;

enum WebSuperResolutionMode { off, efficiency, quality }

enum WebUpscalerBackend { none, webgl2, webgpu }

@JS('SakugaUpscaler')
external _SakugaUpscaler? get _upscalerHost;

@JS()
extension type _SakugaUpscaler._(JSObject _) implements JSObject {
  external JSPromise<JSString> detectBackend();
  external JSPromise<_JsUpscalerSession> create(
    web.HTMLVideoElement video,
    web.HTMLCanvasElement canvas,
    String mode,
    JSFunction? onLost,
  );
}

@JS()
extension type _JsUpscalerSession._(JSObject _) implements JSObject {
  external String get backend;
  external void setMode(String mode);
  external bool renderNow();
  external bool captureFrame(
    web.CanvasRenderingContext2D context,
    double dx,
    double dy,
    double dw,
    double dh,
  );
  external void destroy();
}

WebUpscalerBackend _parseBackend(String value) => switch (value) {
  'webgpu' => WebUpscalerBackend.webgpu,
  'webgl2' => WebUpscalerBackend.webgl2,
  _ => WebUpscalerBackend.none,
};

Future<WebUpscalerBackend> detectWebUpscalerBackend() async {
  final host = _upscalerHost;
  if (host == null) return WebUpscalerBackend.none;
  try {
    final result = await host.detectBackend().toDart;
    return _parseBackend(result.toDart);
  } catch (_) {
    return WebUpscalerBackend.none;
  }
}

class WebUpscalerSession {
  WebUpscalerSession._(this._raw) : backend = _parseBackend(_raw.backend);

  final _JsUpscalerSession _raw;
  final WebUpscalerBackend backend;
  bool _destroyed = false;

  void setMode(WebSuperResolutionMode mode) {
    if (_destroyed || mode == WebSuperResolutionMode.off) return;
    _raw.setMode(mode.name);
  }

  void renderNow() {
    if (_destroyed) return;
    _raw.renderNow();
  }

  bool captureFrame(
    web.CanvasRenderingContext2D context,
    double dx,
    double dy,
    double dw,
    double dh,
  ) {
    if (_destroyed) return false;
    return _raw.captureFrame(context, dx, dy, dw, dh);
  }

  void destroy() {
    if (_destroyed) return;
    _destroyed = true;
    _raw.destroy();
  }
}

Future<WebUpscalerSession> createWebUpscalerSession(
  web.HTMLVideoElement video,
  web.HTMLCanvasElement canvas,
  WebSuperResolutionMode mode, {
  void Function(String reason)? onLost,
}) async {
  final host = _upscalerHost;
  if (host == null) {
    throw StateError('SakugaUpscaler is unavailable');
  }
  final jsOnLost = onLost == null
      ? null
      : ((JSString reason) => onLost(reason.toDart)).toJS;
  final raw = await host.create(video, canvas, mode.name, jsOnLost).toDart;
  return WebUpscalerSession._(raw);
}
