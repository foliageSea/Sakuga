import 'dart:async';
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../../../core/images/artwork_cache.dart';
import '../../../data/media_server/media_models.dart';

typedef TrickplayImageProviderBuilder =
    ImageProvider Function(MediaImageResource tile);

ImageProvider defaultTrickplayImageProvider(MediaImageResource tile) {
  final url = tile.url();
  if (kIsWeb) {
    return NetworkImage(url, headers: tile.headers.isEmpty ? null : tile.headers);
  }
  return CachedNetworkImageProvider(
    url,
    cacheKey: artworkCacheKey(url, tile.headers) ?? tile.cacheKey,
    cacheManager: ArtworkCacheManager.instance,
    headers: tile.headers.isEmpty ? null : tile.headers,
  );
}

/// Floating preview bubble rendered above [PlayerSeekBar] while hovering or
/// dragging. Shows a cropped Trickplay thumbnail when available, the active
/// chapter title when present, and the target timestamp.
class PlayerSeekPreviewBubble extends StatefulWidget {
  const PlayerSeekPreviewBubble({
    required this.position,
    required this.formattedTime,
    this.trickplay,
    this.chapter,
    this.previewWidth = 160,
    this.imageProviderBuilder,
    super.key,
  });

  final Duration position;
  final String formattedTime;
  final MediaTrickplayInfo? trickplay;
  final MediaChapter? chapter;
  final double previewWidth;
  final TrickplayImageProviderBuilder? imageProviderBuilder;

  @override
  State<PlayerSeekPreviewBubble> createState() =>
      _PlayerSeekPreviewBubbleState();
}

class _PlayerSeekPreviewBubbleState extends State<PlayerSeekPreviewBubble> {
  final Set<String> _failedTileUrls = <String>{};
  final Set<String> _prefetchedTileUrls = <String>{};

  ImageStream? _imageStream;
  ImageStreamListener? _imageListener;
  String? _activeTileUrl;
  ImageInfo? _imageInfo;

  ImageProvider _providerFor(MediaImageResource tile) =>
      (widget.imageProviderBuilder ?? defaultTrickplayImageProvider)(tile);

  TrickplayFrame? get _frame => widget.trickplay?.frameAt(widget.position);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncTileImage();
  }

  @override
  void didUpdateWidget(PlayerSeekPreviewBubble oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.trickplay != widget.trickplay) {
      _failedTileUrls.clear();
      _prefetchedTileUrls.clear();
      _clearStream();
      _disposeImageInfo();
      _activeTileUrl = null;
    }
    _syncTileImage();
  }

  void _syncTileImage() {
    final frame = _frame;
    if (frame == null) {
      _clearStream();
      _disposeImageInfo();
      _activeTileUrl = null;
      return;
    }

    final tileUrl = frame.tile.url();
    if (_failedTileUrls.contains(tileUrl)) {
      _clearStream();
      _disposeImageInfo();
      _activeTileUrl = tileUrl;
      return;
    }

    if (_activeTileUrl != tileUrl) {
      _clearStream();
      _disposeImageInfo();
      _activeTileUrl = tileUrl;
      final provider = _providerFor(frame.tile);
      final stream = provider.resolve(createLocalImageConfiguration(context));
      final listener = ImageStreamListener(
        (info, _) {
          if (!mounted || _activeTileUrl != tileUrl) {
            info.dispose();
            return;
          }
          setState(() {
            _disposeImageInfo();
            _imageInfo = info;
          });
        },
        onError: (_, _) {
          if (!mounted) return;
          setState(() {
            _failedTileUrls.add(tileUrl);
            if (_activeTileUrl == tileUrl) {
              _disposeImageInfo();
            }
          });
        },
      );
      _imageStream = stream;
      _imageListener = listener;
      stream.addListener(listener);
    }

    _prefetchAdjacent(frame.tileIndex);
  }

  void _prefetchAdjacent(int tileIndex) {
    final trickplay = widget.trickplay;
    if (trickplay == null) return;
    for (final adjacent in trickplay.adjacentTiles(tileIndex)) {
      final url = adjacent.url();
      if (_prefetchedTileUrls.contains(url) || _failedTileUrls.contains(url)) {
        continue;
      }
      _prefetchedTileUrls.add(url);
      unawaited(
        precacheImage(
          _providerFor(adjacent),
          context,
          onError: (_, _) => _failedTileUrls.add(url),
        ),
      );
    }
  }

  void _clearStream() {
    if (_imageStream != null && _imageListener != null) {
      _imageStream!.removeListener(_imageListener!);
    }
    _imageStream = null;
    _imageListener = null;
  }

  void _disposeImageInfo() {
    _imageInfo?.dispose();
    _imageInfo = null;
  }

  @override
  void dispose() {
    _clearStream();
    _disposeImageInfo();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final frame = _frame;
    final tileUrl = frame?.tile.url();
    final showThumbnail =
        frame != null &&
        tileUrl != null &&
        !_failedTileUrls.contains(tileUrl);
    final chapterName = widget.chapter?.name.trim() ?? '';

    if (!showThumbnail) {
      return DecoratedBox(
        key: const ValueKey('player-seek-preview'),
        decoration: BoxDecoration(
          color: const Color(0xE6000000),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (chapterName.isNotEmpty)
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 200),
                  child: Text(
                    chapterName,
                    key: const ValueKey('player-seek-preview-chapter'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: theme.typography.body.xs.copyWith(
                      color: const Color(0xD9FFFFFF),
                    ),
                  ),
                ),
              Text(
                widget.formattedTime,
                textDirection: TextDirection.ltr,
                maxLines: 1,
                style: theme.typography.body.xs.copyWith(
                  color: const Color(0xFFFFFFFF),
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      );
    }

    final aspectRatio = widget.trickplay?.aspectRatio ?? (16 / 9);
    final thumbWidth = widget.previewWidth;
    final thumbHeight = thumbWidth / aspectRatio;
    final image = _imageInfo?.image;

    return DecoratedBox(
      key: const ValueKey('player-seek-preview'),
      decoration: BoxDecoration(
        color: const Color(0xEB0C0E14),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0x38FFFFFF)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x80000000),
            blurRadius: 16,
            offset: Offset(0, 6),
          ),
        ],
      ),
      child: SizedBox(
        width: thumbWidth,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRRect(
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(7),
              ),
              child: SizedBox(
                key: const ValueKey('player-trickplay-thumbnail'),
                width: thumbWidth,
                height: thumbHeight,
                child: image == null
                    ? const ColoredBox(color: Color(0xFF151821))
                    : CustomPaint(
                        painter: _TrickplaySpritePainter(
                          image: image,
                          col: frame.col,
                          row: frame.row,
                          tileWidth: frame.tileWidth,
                          tileHeight: frame.tileHeight,
                        ),
                      ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (chapterName.isNotEmpty)
                    Text(
                      chapterName,
                      key: const ValueKey('player-seek-preview-chapter'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: theme.typography.body.xs.copyWith(
                        color: const Color(0xD9FFFFFF),
                      ),
                    ),
                  Text(
                    widget.formattedTime,
                    textDirection: TextDirection.ltr,
                    maxLines: 1,
                    style: theme.typography.body.xs.copyWith(
                      color: const Color(0xFFFFFFFF),
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TrickplaySpritePainter extends CustomPainter {
  const _TrickplaySpritePainter({
    required this.image,
    required this.col,
    required this.row,
    required this.tileWidth,
    required this.tileHeight,
  });

  final ui.Image image;
  final int col;
  final int row;
  final int tileWidth;
  final int tileHeight;

  @override
  void paint(Canvas canvas, Size size) {
    final cellWidth = image.width / tileWidth;
    final cellHeight = image.height / tileHeight;
    final src = Rect.fromLTWH(
      col * cellWidth,
      row * cellHeight,
      cellWidth,
      cellHeight,
    );
    final dst = Offset.zero & size;
    canvas.drawImageRect(
      image,
      src,
      dst,
      Paint()..filterQuality = FilterQuality.medium,
    );
  }

  @override
  bool shouldRepaint(_TrickplaySpritePainter oldDelegate) =>
      image != oldDelegate.image ||
      col != oldDelegate.col ||
      row != oldDelegate.row ||
      tileWidth != oldDelegate.tileWidth ||
      tileHeight != oldDelegate.tileHeight;
}
