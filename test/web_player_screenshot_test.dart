@TestOn('browser')
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sakuga/features/player/web/web_player_screenshot.dart';
import 'package:web/web.dart' as web;

@JS('Promise.reject')
external JSPromise<JSAny?> _reject(JSAny reason);

const _style = (
  fontSize: 20.0,
  backgroundOpacity: .8,
  verticalPosition: .9,
  shadowStrength: .5,
);

void main() {
  testWidgets('writes a PNG with the video, black bars and Flutter overlay', (
    tester,
  ) async {
    final boundary = GlobalKey();
    await tester.pumpWidget(
      Center(
        child: RepaintBoundary(
          key: boundary,
          child: const SizedBox(
            width: 80,
            height: 80,
            child: Align(
              alignment: Alignment.bottomCenter,
              child: ColoredBox(
                color: Color(0xff00ff00),
                child: SizedBox(width: 20, height: 12),
              ),
            ),
          ),
        ),
      ),
    );

    final clipboard = web.window.navigator.clipboard;
    final originalWrite = clipboard['write'];
    addTearDown(() => clipboard['write'] = originalWrite);
    var writes = 0;
    late web.Blob png;
    clipboard['write'] = ((JSArray<web.ClipboardItem> items) {
      writes++;
      return items.toDart.single.getType('image/png').toDart.then<JSAny?>((
        blob,
      ) {
        png = blob;
        return null;
      }).toJS;
    }).toJS;

    await tester.runAsync(() async {
      final source = web.HTMLCanvasElement()
        ..width = 80
        ..height = 40;
      final sourceContext =
          source.getContext('2d') as web.CanvasRenderingContext2D;
      sourceContext.fillStyle = '#f00'.toJS;
      sourceContext.fillRect(0, 0, 80, 40);
      final stream = source.captureStream(30);
      final video = web.HTMLVideoElement()
        ..muted = true
        ..srcObject = stream;
      try {
        await video.play().toDart.timeout(const Duration(seconds: 5));
        Future<web.Blob?> capture({bool withAssOverlay = false}) =>
            copyWebPlayerScreenshot(
              video: video,
              subtitles:
                  boundary.currentContext!.findRenderObject()!
                      as RenderRepaintBoundary,
              pixelRatio: 1,
              browserSubtitleText: '',
              subtitleStyle: _style,
              drawSubtitleOverlay: withAssOverlay
                  ? (ctx, dx, dy, dw, dh) {
                      ctx.fillStyle = '#00f'.toJS;
                      ctx.fillRect(dx + 4, dy + 4, 12, 12);
                      return true;
                    }
                  : null,
            );
        final pending = capture(withAssOverlay: true);
        expect(writes, 1, reason: 'write must start before encoding completes');
        expect(await pending.timeout(const Duration(seconds: 5)), isNull);
        expect(png.type, 'image/png');
        final bitmap = await web.window.createImageBitmap(png).toDart;
        try {
          expect([bitmap.width, bitmap.height], [80, 80]);
          final result = web.HTMLCanvasElement()
            ..width = 80
            ..height = 80;
          final context =
              result.getContext('2d') as web.CanvasRenderingContext2D;
          context.drawImage(bitmap, 0, 0);
          List<int> pixel(int x, int y) =>
              context.getImageData(x, y, 1, 1).data.toDart;
          expect(pixel(40, 4), [0, 0, 0, 255]);
          expect(pixel(40, 40).first, greaterThan(240));
          expect(pixel(8, 28), [0, 0, 255, 255]);
          expect(pixel(40, 74), [0, 255, 0, 255]);
        } finally {
          bitmap.close();
        }

        clipboard['write'] = ((JSArray<web.ClipboardItem> _) {
          writes++;
          return _reject(
            web.DOMException('Clipboard denied', 'NotAllowedError'),
          );
        }).toJS;
        final denied = await capture().timeout(const Duration(seconds: 5));
        expect(denied?.type, 'image/png');
        expect(writes, 2);

        final originalClipboardItem = globalContext['ClipboardItem'];
        try {
          globalContext['ClipboardItem'] = null;
          final unavailable = await capture().timeout(
            const Duration(seconds: 5),
          );
          expect(unavailable?.type, 'image/png');
          expect(
            writes,
            2,
            reason: 'skip write when ClipboardItem is unavailable',
          );
        } finally {
          globalContext['ClipboardItem'] = originalClipboardItem;
        }
      } finally {
        video.pause();
        video.srcObject = null;
        for (final track in stream.getTracks().toDart) {
          track.stop();
        }
      }
    });
  });
}
