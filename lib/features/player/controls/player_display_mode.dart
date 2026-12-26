import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../../../core/settings/settings.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../../shared/localization.dart';
import '../../../shared/responsive_button.dart';
import 'player_button_style.dart';
import 'player_style.dart';

const _displayModeGroups = [
  [
    PlayerVideoDisplayMode.fit,
    PlayerVideoDisplayMode.cover,
    PlayerVideoDisplayMode.stretch,
  ],
  [
    PlayerVideoDisplayMode.ratio16x9,
    PlayerVideoDisplayMode.ratio4x3,
    PlayerVideoDisplayMode.ratio21x9,
  ],
];

/// Opens a modal dialog to pick the video aspect ratio / scaling mode
/// (used from the narrow overflow menu).
Future<void> showPlayerDisplayModeDialog(
  BuildContext context, {
  required PlayerVideoDisplayMode mode,
  required ValueChanged<PlayerVideoDisplayMode> onChanged,
  bool enabled = true,
}) async {
  final l = context.l10n;
  await showFDialog<void>(
    context: context,
    useRootNavigator: true,
    useSafeArea: true,
    builder: (context, style, animation) => FDialog(
      constraints: const BoxConstraints(maxWidth: 400, maxHeight: 500),
      animation: animation,
      builder: (context, style) {
        final theme = context.theme;
        return Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                l.videoDisplayMode,
                style: theme.typography.body.lg.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 12),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 10,
                    children: [
                      for (final group in _displayModeGroups)
                        FItemGroup(
                          children: [
                            for (final value in group)
                              FItem(
                                key: ValueKey(
                                  'player-display-mode-${value.name}',
                                ),
                                title: Text(value.label(l)),
                                subtitle: switch (value.subtitle(l)) {
                                  final text? => Text(text),
                                  null => null,
                                },
                                selected: mode == value,
                                suffix: mode == value
                                    ? const Icon(FLucideIcons.check, size: 16)
                                    : null,
                                onPress: !enabled
                                    ? null
                                    : () {
                                        Navigator.of(context).pop();
                                        if (mode != value) onChanged(value);
                                      },
                              ),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Align(
                alignment: Alignment.centerRight,
                child: FButton(
                  builder: responsiveButtonContent,
                  mainAxisSize: MainAxisSize.min,
                  variant: .outline,
                  size: .sm,
                  onPress: () => Navigator.of(context).pop(),
                  child: Text(l.cancel),
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}

/// Video scaling and forced aspect-ratio presets shared by native and web
/// players.
enum PlayerVideoDisplayMode {
  fit,
  cover,
  stretch,
  ratio16x9,
  ratio4x3,
  ratio21x9;

  /// Scaling behavior applied to the video surface.
  BoxFit get boxFit => switch (this) {
    PlayerVideoDisplayMode.fit => BoxFit.contain,
    PlayerVideoDisplayMode.cover => BoxFit.cover,
    PlayerVideoDisplayMode.stretch => BoxFit.fill,
    PlayerVideoDisplayMode.ratio16x9 ||
    PlayerVideoDisplayMode.ratio4x3 ||
    PlayerVideoDisplayMode.ratio21x9 => BoxFit.contain,
  };

  /// Forced aspect ratio, or `null` to preserve the video's natural ratio.
  double? get aspectRatio => switch (this) {
    PlayerVideoDisplayMode.fit ||
    PlayerVideoDisplayMode.cover ||
    PlayerVideoDisplayMode.stretch => null,
    PlayerVideoDisplayMode.ratio16x9 => 16 / 9,
    PlayerVideoDisplayMode.ratio4x3 => 4 / 3,
    PlayerVideoDisplayMode.ratio21x9 => 21 / 9,
  };

  /// CSS `object-fit` value for HTML `<video>` and upscaler `<canvas>`.
  String get cssObjectFit => switch (this) {
    PlayerVideoDisplayMode.fit => 'contain',
    PlayerVideoDisplayMode.cover => 'cover',
    PlayerVideoDisplayMode.stretch ||
    PlayerVideoDisplayMode.ratio16x9 ||
    PlayerVideoDisplayMode.ratio4x3 ||
    PlayerVideoDisplayMode.ratio21x9 => 'fill',
  };

  /// Computes the viewport box for the HTML video host inside [available].
  Size viewportSize(Size available) {
    final ratio = aspectRatio;
    if (ratio == null || available.isEmpty) return available;
    return applyBoxFit(BoxFit.contain, Size(ratio, 1), available).destination;
  }

  /// Next mode in cycle order (used by keyboard shortcut `A`).
  PlayerVideoDisplayMode get next {
    final values = PlayerVideoDisplayMode.values;
    return values[(index + 1) % values.length];
  }

  String label(AppLocalizations l) => switch (this) {
    PlayerVideoDisplayMode.fit => l.videoDisplayFit,
    PlayerVideoDisplayMode.cover => l.videoDisplayCover,
    PlayerVideoDisplayMode.stretch => l.videoDisplayStretch,
    PlayerVideoDisplayMode.ratio16x9 => l.videoDisplayRatio16x9,
    PlayerVideoDisplayMode.ratio4x3 => l.videoDisplayRatio4x3,
    PlayerVideoDisplayMode.ratio21x9 => l.videoDisplayRatio21x9,
  };

  String? subtitle(AppLocalizations l) => switch (this) {
    PlayerVideoDisplayMode.fit => l.videoDisplayFitSubtitle,
    PlayerVideoDisplayMode.cover => l.videoDisplayCoverSubtitle,
    PlayerVideoDisplayMode.stretch => l.videoDisplayStretchSubtitle,
    PlayerVideoDisplayMode.ratio16x9 ||
    PlayerVideoDisplayMode.ratio4x3 ||
    PlayerVideoDisplayMode.ratio21x9 => null,
  };
}

class PlayerDisplayModeMenu extends StatelessWidget {
  const PlayerDisplayModeMenu({
    required this.mode,
    required this.onChanged,
    this.enabled = true,
    this.style = PlayerControlStyle.classic,
    super.key,
  });

  final PlayerVideoDisplayMode mode;
  final ValueChanged<PlayerVideoDisplayMode> onChanged;
  final bool enabled;
  final PlayerControlStyle style;

  static const _groups = <List<PlayerVideoDisplayMode>>[
    [
      PlayerVideoDisplayMode.fit,
      PlayerVideoDisplayMode.cover,
      PlayerVideoDisplayMode.stretch,
    ],
    [
      PlayerVideoDisplayMode.ratio16x9,
      PlayerVideoDisplayMode.ratio4x3,
      PlayerVideoDisplayMode.ratio21x9,
    ],
  ];

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final active = mode != PlayerVideoDisplayMode.fit;
    return PlayerPopoverHold(
      builder: (context, control) => FPopoverMenu(
        control: control,
        maxHeight: playerPopoverMenuMaxHeight(context),
      menuAnchor: .bottomRight,
      childAnchor: .topRight,
      menuBuilder: (context, controller, _) => [
        for (final group in _groups)
          FItemGroup(
            children: [
              for (final value in group)
                FItem(
                  key: ValueKey('player-display-mode-${value.name}'),
                  title: Text(value.label(l)),
                  subtitle: switch (value.subtitle(l)) {
                    final text? => Text(text),
                    null => null,
                  },
                  selected: mode == value,
                  suffix: mode == value
                      ? const Icon(FLucideIcons.check, size: 16)
                      : null,
                  onPress: () {
                    controller.hide();
                    if (mode != value) onChanged(value);
                  },
                ),
            ],
          ),
      ],
      builder: (context, controller, _) => FButton.icon(
        key: const ValueKey('player-display-mode-menu'),
        variant: .ghost,
        style: playerOverlayButtonStyleFor(style),
        size: .sm,
        semanticsLabel: '${l.videoDisplayMode} · ${mode.label(l)}',
        onPress: enabled ? controller.toggle : null,
        child: _DisplayModeIcon(
          size: 18,
          color: !enabled
              ? const Color(0x61FFFFFF)
              : active
              ? context.theme.colors.primary
              : const Color(0xFFFFFFFF),
        ),
      ),
    ),
    );
  }
}

/// Custom vector aspect-ratio / screen-scaling glyph drawn on a 24×24 Lucide
/// grid (outer screen frame with opposing inner corner brackets).
class _DisplayModeIcon extends StatelessWidget {
  const _DisplayModeIcon({required this.size, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: CustomPaint(painter: _DisplayModeIconPainter(color)),
  );
}

class _DisplayModeIconPainter extends CustomPainter {
  const _DisplayModeIconPainter(this.color);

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

    // Outer 16:9-proportioned screen frame matching Lucide captions/camera weight.
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(2.5, 4.5, 19, 15),
        const Radius.circular(2.2),
      ),
      paint,
    );

    // Inner opposing corner brackets (top-left and bottom-right).
    final brackets = Path()
      ..moveTo(6.5, 11.2)
      ..lineTo(6.5, 8.5)
      ..lineTo(9.2, 8.5)
      ..moveTo(14.8, 15.5)
      ..lineTo(17.5, 15.5)
      ..lineTo(17.5, 12.8);
    canvas.drawPath(brackets, paint);

    canvas.restore();
  }

  @override
  bool shouldRepaint(_DisplayModeIconPainter oldDelegate) =>
      oldDelegate.color != color;
}
