import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../../../core/settings/settings.dart';
import '../../../data/media_server/playback_models.dart';
import '../../../shared/localization.dart';
import 'player_button_style.dart';

/// Immutable snapshot of real-time playback diagnostics ("Stats for Nerds").
class PlayerStatsSnapshot {
  const PlayerStatsSnapshot({
    this.playMethod,
    this.streamFormat,
    this.videoCodec,
    this.videoWidth,
    this.videoHeight,
    this.outputWidth,
    this.outputHeight,
    this.videoFps,
    this.videoBitrateBps,
    this.audioCodec,
    this.audioChannels,
    this.audioBitrateBps,
    this.hwdec,
    this.vo,
    this.droppedFrames,
    this.dropRatePercent,
    this.cacheDurationSeconds,
    this.cacheSpeedBytesPerSec,
    this.shaderChain = const [],
    this.shaderSummary,
  });

  final PlayMethod? playMethod;
  final String? streamFormat;
  final String? videoCodec;
  final int? videoWidth;
  final int? videoHeight;
  final int? outputWidth;
  final int? outputHeight;
  final double? videoFps;
  final double? videoBitrateBps;
  final String? audioCodec;
  final int? audioChannels;
  final double? audioBitrateBps;

  /// Hardware decoder name reported by mpv (e.g. `videotoolbox`, `mediacodec`,
  /// `d3d11va`, `vaapi`), `'no'` when software decoding, or `null` when the
  /// backend does not expose decoder state (e.g. Web `<video>`).
  final String? hwdec;
  final String? vo;
  final int? droppedFrames;
  final double? dropRatePercent;
  final double? cacheDurationSeconds;
  final double? cacheSpeedBytesPerSec;
  final List<String> shaderChain;
  final String? shaderSummary;
}

/// Extracts shader basenames from mpv's `glsl-shaders` property value.
///
/// mpv may return a JSON array, a comma-separated list, or a platform
/// path-list (`:` on POSIX, `;` on Windows).
List<String> parseMpvShaderChain(String? raw) {
  if (raw == null) return const [];
  final trimmed = raw.trim();
  if (trimmed.isEmpty || trimmed == '[]') return const [];

  List<String> entries;
  if (trimmed.startsWith('[')) {
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is List) {
        entries = decoded.whereType<String>().toList();
      } else {
        entries = const [];
      }
    } catch (_) {
      entries = const [];
    }
  } else if (trimmed.contains(';')) {
    entries = trimmed.split(';');
  } else if (trimmed.contains(',')) {
    entries = trimmed.split(',');
  } else {
    // Split on POSIX `:` while preserving Windows drive letters like `C:\...`.
    entries = trimmed.split(RegExp(r'(?<!^[A-Za-z]):'));
  }

  final names = <String>[];
  for (final entry in entries) {
    final cleaned = entry.trim();
    if (cleaned.isEmpty) continue;
    final slash = cleaned.lastIndexOf('/');
    final backslash = cleaned.lastIndexOf(r'\');
    final separator = slash > backslash ? slash : backslash;
    final name = separator >= 0 ? cleaned.substring(separator + 1) : cleaned;
    if (name.isNotEmpty) names.add(name);
  }
  return names;
}

String formatStatsBitrate(double bps) {
  if (bps >= 1000 * 1000) {
    return '${(bps / (1000 * 1000)).toStringAsFixed(1)} Mbps';
  }
  if (bps >= 1000) {
    return '${(bps / 1000).round()} kbps';
  }
  return '${bps.round()} bps';
}

String formatStatsSpeed(double bytesPerSecond) {
  const k = 1024.0;
  const m = k * k;
  if (bytesPerSecond >= m) {
    return '${(bytesPerSecond / m).toStringAsFixed(1)} MB/s';
  }
  if (bytesPerSecond >= k) {
    return '${(bytesPerSecond / k).round()} KB/s';
  }
  return '${bytesPerSecond.round()} B/s';
}

String formatDroppedFrames(int dropped, double? ratePercent) {
  if (ratePercent == null || !ratePercent.isFinite) return '$dropped';
  final clamped = ratePercent.clamp(0.0, 100.0);
  return '$dropped (${clamped.toStringAsFixed(1)}%)';
}

/// Real-time diagnostics HUD overlay ("Stats for Nerds").
class PlayerStatsOverlay extends StatefulWidget {
  const PlayerStatsOverlay({
    required this.readStats,
    this.pollInterval = const Duration(seconds: 1),
    super.key,
  });

  final Future<PlayerStatsSnapshot> Function() readStats;
  final Duration pollInterval;

  @override
  State<PlayerStatsOverlay> createState() => _PlayerStatsOverlayState();
}

class _PlayerStatsOverlayState extends State<PlayerStatsOverlay>
    with WidgetsBindingObserver {
  Timer? _timer;
  PlayerStatsSnapshot? _snapshot;
  bool _reading = false;
  bool _appActive = true;
  bool _tickerEnabled = true;

  bool get _shouldPoll => _appActive && _tickerEnabled;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final enabled = TickerMode.valuesOf(context).enabled;
    if (_timer == null && _shouldPoll && enabled) {
      _tickerEnabled = enabled;
      _syncPolling();
      return;
    }
    if (enabled != _tickerEnabled) {
      _tickerEnabled = enabled;
      _syncPolling();
    }
  }

  @override
  void didUpdateWidget(PlayerStatsOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pollInterval != widget.pollInterval ||
        oldWidget.readStats != widget.readStats) {
      _syncPolling(restart: true);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final active = state == AppLifecycleState.resumed;
    if (active != _appActive) {
      _appActive = active;
      _syncPolling();
    }
  }

  void _syncPolling({bool restart = false}) {
    if (!_shouldPoll) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    if (_timer != null && !restart) return;
    _timer?.cancel();
    unawaited(_poll());
    _timer = Timer.periodic(widget.pollInterval, (_) => unawaited(_poll()));
  }

  Future<void> _poll() async {
    if (_reading || !_shouldPoll) return;
    _reading = true;
    PlayerStatsSnapshot? next;
    try {
      next = await widget.readStats();
    } catch (_) {
      // Diagnostics are best-effort and must never interrupt playback.
    } finally {
      _reading = false;
    }
    if (mounted && next != null) {
      setState(() => _snapshot = next);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = _snapshot;
    if (snapshot == null) return const SizedBox.shrink();
    final l = context.l10n;
    final rows = <(String, String)>[];

    if (_formatPlayMethod(context, snapshot) case final value?) {
      rows.add((l.playerStatsPlayMethod, value));
    }
    if (_formatVideo(snapshot) case final value?) {
      rows.add((l.playerStatsVideo, value));
    }
    if (_formatAudio(snapshot) case final value?) {
      rows.add((l.playerStatsAudio, value));
    }
    if (_formatDecoder(context, snapshot) case final value?) {
      rows.add((l.playerStatsDecoder, value));
    }
    if (snapshot.droppedFrames case final dropped?) {
      rows.add((
        l.playerStatsDroppedFrames,
        formatDroppedFrames(dropped, snapshot.dropRatePercent),
      ));
    }
    if (_formatNetwork(snapshot) case final value?) {
      rows.add((l.playerStatsNetwork, value));
    }

    final shaderLines = snapshot.shaderChain;
    final shaderHeader = snapshot.shaderSummary;

    final labelStyle = context.theme.typography.body.xs.copyWith(
      color: const Color(0xA6FFFFFF),
      fontSize: 11,
      height: 1.35,
    );
    final valueStyle = context.theme.typography.body.xs.copyWith(
      color: const Color(0xF2FFFFFF),
      fontSize: 11,
      height: 1.35,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 340),
      child: DecoratedBox(
        key: const ValueKey('player-stats-overlay'),
        decoration: BoxDecoration(
          color: const Color(0xB80A0C10),
          border: Border.all(color: const Color(0x2EFFFFFF)),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final (label, value) in rows)
                Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 68,
                        child: Text(label, style: labelStyle),
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          value,
                          style: valueStyle,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 68,
                      child: Text(l.playerStatsShaders, style: labelStyle),
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (shaderLines.isEmpty && shaderHeader == null)
                            Text(l.playerStatsShadersNone, style: valueStyle)
                          else ...[
                            if (shaderHeader != null)
                              Text(
                                shaderHeader,
                                style: valueStyle.copyWith(
                                  color: context.theme.colors.primary,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            for (final shader in shaderLines)
                              Text(
                                shader,
                                style: valueStyle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static String? _formatPlayMethod(
    BuildContext context,
    PlayerStatsSnapshot snapshot,
  ) {
    final l = context.l10n;
    final method = switch (snapshot.playMethod) {
      PlayMethod.directPlay => l.playerStatsDirectPlay,
      PlayMethod.directStream => l.playerStatsDirectStream,
      PlayMethod.transcode => l.playerStatsTranscode,
      null => null,
    };
    final format = snapshot.streamFormat?.trim();
    if (method == null && (format == null || format.isEmpty)) return null;
    if (method == null) return format;
    if (format == null || format.isEmpty) return method;
    return '$method · $format';
  }

  static String? _formatVideo(PlayerStatsSnapshot snapshot) {
    final parts = <String>[];
    final codec = snapshot.videoCodec?.trim();
    if (codec != null && codec.isNotEmpty) {
      parts.add(codec.toUpperCase());
    }
    if (snapshot.videoWidth case final w? when w > 0) {
      if (snapshot.videoHeight case final h? when h > 0) {
        final outW = snapshot.outputWidth;
        final outH = snapshot.outputHeight;
        if (outW != null &&
            outH != null &&
            outW > 0 &&
            outH > 0 &&
            (outW != w || outH != h)) {
          parts.add('$w×$h → $outW×$outH');
        } else {
          parts.add('$w×$h');
        }
      }
    }
    if (snapshot.videoFps case final fps? when fps.isFinite && fps > 0) {
      final rounded = fps.roundToDouble();
      final fpsText = (fps - rounded).abs() < 0.01
          ? '${rounded.toInt()} fps'
          : '${fps.toStringAsFixed(2)} fps';
      parts.add(fpsText);
    }
    if (snapshot.videoBitrateBps case final bps? when bps.isFinite && bps > 0) {
      parts.add(formatStatsBitrate(bps));
    }
    return parts.isEmpty ? null : parts.join(' · ');
  }

  static String? _formatAudio(PlayerStatsSnapshot snapshot) {
    final parts = <String>[];
    final codec = snapshot.audioCodec?.trim();
    if (codec != null && codec.isNotEmpty) {
      parts.add(codec.toUpperCase());
    }
    if (snapshot.audioChannels case final ch? when ch > 0) {
      parts.add('${ch}ch');
    }
    if (snapshot.audioBitrateBps case final bps? when bps.isFinite && bps > 0) {
      parts.add(formatStatsBitrate(bps));
    }
    return parts.isEmpty ? null : parts.join(' · ');
  }

  static String? _formatDecoder(
    BuildContext context,
    PlayerStatsSnapshot snapshot,
  ) {
    final parts = <String>[];
    final hwdec = snapshot.hwdec?.trim();
    if (hwdec != null) {
      parts.add(
        hwdec.isEmpty || hwdec == 'no'
            ? context.l10n.playerStatsSoftwareDecode
            : hwdec,
      );
    }
    final vo = snapshot.vo?.trim();
    if (vo != null && vo.isNotEmpty) {
      parts.add('vo=$vo');
    }
    return parts.isEmpty ? null : parts.join(' · ');
  }

  static String? _formatNetwork(PlayerStatsSnapshot snapshot) {
    final parts = <String>[];
    if (snapshot.cacheDurationSeconds case final sec?
        when sec.isFinite && sec >= 0) {
      parts.add('${sec.toStringAsFixed(1)}s');
    }
    if (snapshot.cacheSpeedBytesPerSec case final speed?
        when speed.isFinite && speed > 0) {
      parts.add(formatStatsSpeed(speed));
    }
    return parts.isEmpty ? null : parts.join(' · ');
  }
}

/// Header toggle button for the playback diagnostics overlay.
class PlayerStatsButton extends StatelessWidget {
  const PlayerStatsButton({
    required this.active,
    required this.onPressed,
    this.style = PlayerControlStyle.classic,
    super.key,
  });

  final bool active;
  final VoidCallback onPressed;
  final PlayerControlStyle style;

  @override
  Widget build(BuildContext context) => FButton.icon(
    key: const ValueKey('player-stats-toggle'),
    variant: .ghost,
    size: .sm,
    style: playerOverlayButtonStyleFor(style),
    semanticsLabel: context.l10n.playerStats,
    onPress: onPressed,
    child: _PlayerStatsIcon(
      size: 18,
      color: active ? context.theme.colors.primary : const Color(0xFFFFFFFF),
    ),
  );
}

/// Custom vector playback-stats / diagnostics monitor glyph drawn on a 24×24
/// Lucide grid: a rounded monitor frame containing three telemetry bars.
class _PlayerStatsIcon extends StatelessWidget {
  const _PlayerStatsIcon({required this.size, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: CustomPaint(painter: _PlayerStatsIconPainter(color)),
  );
}

class _PlayerStatsIconPainter extends CustomPainter {
  const _PlayerStatsIconPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.shortestSide / 24;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    canvas.save();
    canvas.scale(scale, scale);

    // Outer telemetry frame matching Lucide keyboard / display-mode weight.
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(3, 4.5, 18, 15),
        const Radius.circular(2.4),
      ),
      paint,
    );

    // Three vertical telemetry metric bars inside the panel.
    canvas.drawLine(const Offset(7.5, 15.5), const Offset(7.5, 12.2), paint);
    canvas.drawLine(const Offset(12, 15.5), const Offset(12, 8.5), paint);
    canvas.drawLine(const Offset(16.5, 15.5), const Offset(16.5, 10.8), paint);

    canvas.restore();
  }

  @override
  bool shouldRepaint(_PlayerStatsIconPainter oldDelegate) =>
      oldDelegate.color != color;
}
