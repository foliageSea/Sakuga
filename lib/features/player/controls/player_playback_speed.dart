import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../../../core/settings/settings.dart';
import '../../../shared/localization.dart';
import 'player_button_style.dart';
import 'player_style.dart';

/// Standard playback speed presets offered in the player speed menu and
/// keyboard stepping (`[` / `]`).
const playbackSpeedPresets = <double>[
  0.5,
  0.75,
  1.0,
  1.25,
  1.5,
  1.75,
  2.0,
  3.0,
];

/// Formats a playback rate concisely, e.g. `1×`, `1.25×`, `1.5×`, `2×`, `3×`.
String formatPlaybackRate(double rate) {
  final rounded = (rate * 100).round() / 100;
  if (rounded == rounded.roundToDouble()) {
    return '${rounded.round()}×';
  }
  final twoDecimals = rounded.toStringAsFixed(2);
  final trimmed = twoDecimals.endsWith('0')
      ? twoDecimals.substring(0, twoDecimals.length - 1)
      : twoDecimals;
  return '$trimmed×';
}

/// Returns the next or previous preset rate relative to [current].
double stepPlaybackSpeed(double current, {required bool faster}) {
  const epsilon = 0.001;
  if (faster) {
    for (final preset in playbackSpeedPresets) {
      if (preset > current + epsilon) return preset;
    }
    return playbackSpeedPresets.last;
  }
  for (final preset in playbackSpeedPresets.reversed) {
    if (preset < current - epsilon) return preset;
  }
  return playbackSpeedPresets.first;
}

bool _rateMatches(double a, double b) => (a - b).abs() < 0.001;

class PlayerSpeedMenu extends StatelessWidget {
  const PlayerSpeedMenu({
    required this.rate,
    required this.onChanged,
    this.enabled = true,
    this.style = PlayerControlStyle.classic,
    this.longPressSpeed,
    this.onLongPressSpeedChanged,
    super.key,
  });

  final double rate;
  final Future<void> Function(double rate) onChanged;
  final bool enabled;
  final PlayerControlStyle style;

  /// When provided alongside [onLongPressSpeedChanged] on mobile platforms,
  /// shows a quick 2× / 3× selector for the long-press temporary boost rate.
  final double? longPressSpeed;
  final Future<void> Function(double rate)? onLongPressSpeedChanged;

  bool get _showLongPressSection =>
      longPressSpeed != null &&
      onLongPressSpeedChanged != null &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final active = !_rateMatches(rate, 1.0);
    return PlayerPopoverHold(
      builder: (context, control) => FPopoverMenu(
        control: control,
        maxHeight: playerPopoverMenuMaxHeight(context),
      menuAnchor: .bottomRight,
      childAnchor: .topRight,
      menuBuilder: (context, controller, _) => [
        FItemGroup(
          children: [
            for (final preset in playbackSpeedPresets)
              FItem(
                key: ValueKey('player-speed-$preset'),
                title: Text(formatPlaybackRate(preset)),
                subtitle: _rateMatches(preset, 1.0)
                    ? Text(l.playbackSpeedNormal)
                    : null,
                selected: _rateMatches(rate, preset),
                suffix: _rateMatches(rate, preset)
                    ? const Icon(FLucideIcons.check, size: 16)
                    : null,
                onPress: () {
                  controller.hide();
                  if (!_rateMatches(rate, preset)) {
                    unawaited(onChanged(preset));
                  }
                },
              ),
          ],
        ),
        if (_showLongPressSection)
          FItemGroup(
            children: [
              for (final preset in longPressSpeedPresets)
                FItem(
                  key: ValueKey('player-long-press-speed-${preset.round()}'),
                  prefix: const Icon(FLucideIcons.fastForward, size: 16),
                  title: Text(
                    '${l.longPressSpeed} · ${formatPlaybackRate(preset)}',
                  ),
                  selected: _rateMatches(longPressSpeed!, preset),
                  suffix: _rateMatches(longPressSpeed!, preset)
                      ? const Icon(FLucideIcons.check, size: 16)
                      : null,
                  onPress: () {
                    controller.hide();
                    if (!_rateMatches(longPressSpeed!, preset)) {
                      unawaited(onLongPressSpeedChanged!(preset));
                    }
                  },
                ),
            ],
          ),
      ],
      builder: (context, controller, _) {
        final label = formatPlaybackRate(rate);
        final color = !enabled
            ? const Color(0x61FFFFFF)
            : active
            ? context.theme.colors.primary
            : const Color(0xFFFFFFFF);
        return FButton.icon(
          key: const ValueKey('player-speed-menu'),
          variant: .ghost,
          style: playerOverlayButtonStyleFor(style),
          size: .sm,
          semanticsLabel: '${l.playbackSpeed} $label',
          onPress: enabled ? controller.toggle : null,
          child: SizedBox(
            height: 18,
            child: Center(
              widthFactor: 1,
              child: Text(
                label,
                style: context.theme.typography.body.md.copyWith(
                  fontSize: label.length <= 2 ? 17 : 15,
                  height: 1.0,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.3,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: color,
                ),
              ),
            ),
          ),
        );
      },
    ),
    );
  }
}
