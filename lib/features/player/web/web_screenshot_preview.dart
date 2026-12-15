import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:web/web.dart' as web;

import '../../../shared/localization.dart';

Future<void> showWebScreenshotPreview(BuildContext context, web.Blob png) =>
    showFDialog<void>(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      routeStyle: .delta(barrierFilter: () => null),
      builder: (context, style, animation) => FDialog(
        constraints: const BoxConstraints.tightFor(width: 720),
        animation: animation,
        builder: (context, style) => _ScreenshotPreview(png: png),
      ),
    );

class _ScreenshotPreview extends StatefulWidget {
  const _ScreenshotPreview({required this.png});

  final web.Blob png;

  @override
  State<_ScreenshotPreview> createState() => _ScreenshotPreviewState();
}

class _ScreenshotPreviewState extends State<_ScreenshotPreview> {
  late final String _url;

  @override
  void initState() {
    super.initState();
    _url = web.URL.createObjectURL(widget.png);
  }

  @override
  void dispose() {
    web.URL.revokeObjectURL(_url);
    super.dispose();
  }

  void _download() {
    final link = web.HTMLAnchorElement()
      ..href = _url
      ..download = 'sakuga-screenshot.png';
    web.document.body!.appendChild(link);
    try {
      link.click();
    } finally {
      link.remove();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l.screenshotPreview,
            style: context.theme.dialogStyle.titleTextStyle,
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: math.min(400, MediaQuery.sizeOf(context).height * .45),
            child: HtmlElementView.fromTagName(
              key: const ValueKey('web-screenshot-preview-image'),
              tagName: 'img',
              onElementCreated: (element) {
                // A real <img> exposes the browser's Copy Image context menu.
                final image = element as web.HTMLImageElement;
                image
                  ..src = _url
                  ..alt = l.screenshotPreview
                  ..draggable = false;
                image.style
                  ..objectFit = 'contain'
                  ..setProperty('-webkit-touch-callout', 'default');
              },
            ),
          ),
          const SizedBox(height: 12),
          Text(l.screenshotPreviewHint),
          const SizedBox(height: 16),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FButton(
                  variant: .outline,
                  onPress: () => Navigator.of(context).pop(),
                  child: Text(l.close),
                ),
                FButton(onPress: _download, child: Text(l.downloadScreenshot)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
