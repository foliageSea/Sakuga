import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

@JS('SakugaAssRenderer')
external _SakugaAssRenderer? get _assRendererHost;

@JS()
extension type _SakugaAssRenderer._(JSObject _) implements JSObject {
  external bool isSupported();
  external JSPromise<_JsAssRendererSession> create(
    web.HTMLVideoElement video,
    web.HTMLCanvasElement canvas,
    String subUrl,
    JSObject options,
  );
}

@JS()
extension type _JsAssRendererSession._(JSObject _) implements JSObject {
  external JSPromise<JSAny?> setTrackByUrl(String url);
  external void setObjectFit(String fit);
  external void setVisible(bool visible);
  external void resize();
  external bool captureFrame(
    web.CanvasRenderingContext2D context,
    double dx,
    double dy,
    double dw,
    double dh,
  );
  external void destroy();
}

bool isWebAssRendererSupported() {
  final host = _assRendererHost;
  if (host == null) return false;
  try {
    return host.isSupported();
  } catch (_) {
    return false;
  }
}

abstract interface class WebAssRenderer {
  Future<void> setTrackByUrl(String url);
  void setObjectFit(String fit);
  void setVisible(bool visible);
  void resize();
  bool captureFrame(
    web.CanvasRenderingContext2D context,
    double dx,
    double dy,
    double dw,
    double dh,
  );
  void destroy();
}

typedef WebAssRendererFactory =
    Future<WebAssRenderer> Function(
      web.HTMLVideoElement video,
      web.HTMLCanvasElement canvas,
      String subUrl, {
      String objectFit,
      double timeOffset,
      void Function(String reason)? onError,
    });

class WebAssRendererSession implements WebAssRenderer {
  WebAssRendererSession._(this._raw);

  final _JsAssRendererSession _raw;
  bool _destroyed = false;

  @override
  Future<void> setTrackByUrl(String url) async {
    if (_destroyed) return;
    await _raw.setTrackByUrl(url).toDart;
  }

  @override
  void setObjectFit(String fit) {
    if (_destroyed) return;
    _raw.setObjectFit(fit);
  }

  @override
  void setVisible(bool visible) {
    if (_destroyed) return;
    _raw.setVisible(visible);
  }

  @override
  void resize() {
    if (_destroyed) return;
    _raw.resize();
  }

  @override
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

  @override
  void destroy() {
    if (_destroyed) return;
    _destroyed = true;
    _raw.destroy();
  }
}

Future<WebAssRenderer> createWebAssRendererSession(
  web.HTMLVideoElement video,
  web.HTMLCanvasElement canvas,
  String subUrl, {
  String objectFit = 'contain',
  double timeOffset = 0,
  void Function(String reason)? onError,
}) async {
  final host = _assRendererHost;
  if (host == null) {
    throw StateError('SakugaAssRenderer is unavailable');
  }
  final options = JSObject()
    ..['objectFit'] = objectFit.toJS
    ..['timeOffset'] = timeOffset.toJS;
  if (onError != null) {
    options['onError'] = ((JSString reason) => onError(reason.toDart)).toJS;
  }
  final raw = await host.create(video, canvas, subUrl, options).toDart;
  return WebAssRendererSession._(raw);
}
