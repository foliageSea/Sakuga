import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:web/web.dart' as web;

import 'web_video_controller.dart' show WebSubtitleStyle;

const _pngType = 'image/png';

/// Captures the current frame and subtitles. Returns the PNG for manual use
/// when the browser cannot write it to the clipboard, or null on success.
Future<web.Blob?> copyWebPlayerScreenshot({
  required web.HTMLVideoElement video,
  required RenderRepaintBoundary subtitles,
  required double pixelRatio,
  required String browserSubtitleText,
  required WebSubtitleStyle subtitleStyle,
  bool Function(
    web.CanvasRenderingContext2D context,
    double dx,
    double dy,
    double dw,
    double dh,
  )?
  drawVideoFrame,
  bool Function(
    web.CanvasRenderingContext2D context,
    double dx,
    double dy,
    double dw,
    double dh,
  )?
  drawSubtitleOverlay,
}) async {
  if (video.readyState < web.HTMLMediaElement.HAVE_CURRENT_DATA ||
      video.videoWidth <= 0 ||
      video.videoHeight <= 0 ||
      subtitles.size.isEmpty) {
    throw StateError('No video frame available');
  }

  // Copy the current frame synchronously; playback can advance during encoding.
  final viewport = subtitles.size;
  final canvas = web.HTMLCanvasElement()
    ..width = (viewport.width * pixelRatio).ceil()
    ..height = (viewport.height * pixelRatio).ceil();
  final context = canvas.getContext('2d') as web.CanvasRenderingContext2D;
  final fitted = applyBoxFit(
    BoxFit.contain,
    Size(video.videoWidth.toDouble(), video.videoHeight.toDouble()),
    Size(canvas.width.toDouble(), canvas.height.toDouble()),
  );
  final destination = Alignment.center.inscribe(
    fitted.destination,
    Rect.fromLTWH(0, 0, canvas.width.toDouble(), canvas.height.toDouble()),
  );
  context.fillStyle = '#000'.toJS;
  context.fillRect(0, 0, canvas.width, canvas.height);
  final drewCustomFrame =
      drawVideoFrame?.call(
        context,
        destination.left,
        destination.top,
        destination.width,
        destination.height,
      ) ??
      false;
  if (!drewCustomFrame) {
    context.drawImage(
      video,
      destination.left,
      destination.top,
      destination.width,
      destination.height,
    );
  }

  drawSubtitleOverlay?.call(
    context,
    destination.left,
    destination.top,
    destination.width,
    destination.height,
  );

  if (browserSubtitleText.isNotEmpty) {
    _drawBrowserSubtitle(
      context,
      destination,
      browserSubtitleText,
      subtitleStyle,
      pixelRatio,
    );
  }

  // Call write during the click/keypress, not after the asynchronous Flutter
  // readback. Safari requires transient activation even for image clipboard data.
  final png = _encodePng(canvas, context, subtitles, pixelRatio);
  if (web.window.isSecureContext &&
      web.window.navigator.hasProperty('clipboard'.toJS).toDart &&
      globalContext['ClipboardItem'] != null) {
    final data = png.toJS;
    // A denied write may leave the data promise unconsumed. The original
    // Future still propagates capture errors when awaited below.
    data.toDart.ignore();
    try {
      final item = web.ClipboardItem(JSObject()..[_pngType] = data);
      await web.window.navigator.clipboard.write([item].toJS).toDart;
      return null;
    } catch (_) {
      // Reuse the PNG from the original click, not a later video frame.
    }
  }
  return await png;
}

// The browser does not expose its painted WebVTT layer to the canvas. Preserve
// the active text in the screenshot, but not authored WebVTT placement/markup.
void _drawBrowserSubtitle(
  web.CanvasRenderingContext2D context,
  Rect video,
  String text,
  WebSubtitleStyle style,
  double pixelRatio,
) {
  final fontSize = style.fontSize * pixelRatio;
  final lineHeight = fontSize * 1.4;
  final lines = text.split('\n');
  final width = video.width * .95;
  final y = video.bottom - video.height * .05 - lines.length * lineHeight;
  context.save();
  try {
    context.beginPath();
    context.rect(video.left, video.top, video.width, video.height);
    context.clip();
    context.font = '${fontSize}px sans-serif';
    context.textAlign = 'center';
    context.textBaseline = 'middle';
    for (final (index, line) in lines.indexed) {
      final top = y + index * lineHeight;
      final textWidth = (context.measureText(line).width + fontSize / 2).clamp(
        0.0,
        width,
      );
      context.fillStyle = 'rgba(0,0,0,${style.backgroundOpacity})'.toJS;
      context.fillRect(
        video.center.dx - textWidth / 2,
        top,
        textWidth,
        lineHeight,
      );
      context.fillStyle = '#fff'.toJS;
      context.fillText(line, video.center.dx, top + lineHeight / 2, width);
    }
  } finally {
    context.restore();
  }
}

Future<web.Blob> _encodePng(
  web.HTMLCanvasElement canvas,
  web.CanvasRenderingContext2D context,
  RenderRepaintBoundary subtitles,
  double pixelRatio,
) async {
  final image = await subtitles.toImage(pixelRatio: pixelRatio);
  try {
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    if (png == null) throw StateError('Could not encode subtitle layer');
    final blob = web.Blob(
      [png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes).toJS].toJS,
      web.BlobPropertyBag(type: _pngType),
    );
    final bitmap = await web.window.createImageBitmap(blob).toDart;
    try {
      context.drawImage(bitmap, 0, 0);
    } finally {
      bitmap.close();
    }
    final result = Completer<web.Blob>();
    canvas.toBlob(
      ((web.Blob? blob) {
        if (blob == null) {
          result.completeError(StateError('Could not encode screenshot'));
        } else {
          result.complete(blob);
        }
      }).toJS,
      _pngType,
    );
    return await result.future;
  } finally {
    image.dispose();
  }
}
