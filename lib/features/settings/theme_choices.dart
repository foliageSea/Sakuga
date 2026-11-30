import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart' show ThemeMode;

import '../../app/theme.dart';
import '../../core/settings/settings.dart';
import '../../shared/localization.dart';

class ThemeChoices extends StatelessWidget {
  const ThemeChoices({
    required this.mode,
    required this.color,
    required this.onModeChange,
    required this.onColorChange,
    super.key,
  });

  final ThemeMode mode;
  final AppThemeColor color;
  final ValueChanged<ThemeMode>? onModeChange;
  final ValueChanged<AppThemeColor>? onColorChange;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = context.theme;
    final colors = theme.colors;
    final touch =
        defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
    final labelStyle = theme.typography.body.sm;
    final modes = [
      (ThemeMode.system, l.system),
      (ThemeMode.light, l.light),
      (ThemeMode.dark, l.dark),
    ];
    final palette = [
      (AppThemeColor.neutral, l.colorNeutral),
      (AppThemeColor.blue, l.colorBlue),
      (AppThemeColor.green, l.colorGreen),
      (AppThemeColor.violet, l.colorViolet),
      (AppThemeColor.orange, l.colorOrange),
      (AppThemeColor.rose, l.colorRose),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(l.theme),
        const SizedBox(height: 12),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 288),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: colors.foreground.withValues(alpha: 0.045),
              border: Border.all(color: colors.border),
              borderRadius: theme.style.borderRadius.lg,
            ),
            child: Padding(
              padding: const EdgeInsets.all(3),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final textSize = MediaQuery.textScalerOf(context)
                      .scale(labelStyle.fontSize!);
                  // At large text sizes give the label the whole segment width.
                  final stackCheck =
                      (constraints.maxWidth - 4) / 3 < textSize * 4 + 29;
                  return _choiceRow(2, [
                    for (final (value, label) in modes)
                      _Choice(
                        key: ValueKey('theme-mode-${value.name}'),
                        label: label,
                        selected: value == mode,
                        fillSelected: true,
                        minHeight: touch ? 44 : 36,
                        onPress: onModeChange == null
                            ? null
                            : () => onModeChange!(value),
                        child: _ModeLabel(
                          label: label,
                          selected: value == mode,
                          stacked: stackCheck,
                        ),
                      ),
                  ]);
                },
              ),
            ),
          ),
        ),
        const SizedBox(height: 28),
        Text(l.themeColor),
        const SizedBox(height: 8),
        LayoutBuilder(
          builder: (context, constraints) {
            const gap = 4.0;
            const minSwatchWidth = 62.0;
            final count = palette.length;
            final allFit =
                constraints.maxWidth >=
                count * minSwatchWidth + (count - 1) * gap;
            final columns = allFit ? count : 3;
            return SizedBox(
              width: math.min(constraints.maxWidth, allFit ? 400.0 : 270.0),
              child: Column(
                spacing: gap,
                children: [
                  for (var start = 0; start < count; start += columns)
                    _choiceRow(gap, [
                      for (final (value, label)
                          in palette.skip(start).take(columns))
                        _Choice(
                          key: ValueKey('theme-color-${value.name}'),
                          label: label,
                          selected: value == color,
                          onPress: onColorChange == null
                              ? null
                              : () => onColorChange!(value),
                          child: _SwatchLabel(
                            label: label,
                            color: value.primary(colors.brightness),
                            selected: value == color,
                          ),
                        ),
                    ]),
                ],
              ),
            );
          },
        ),
      ],
    );
  }
}

Widget _choiceRow(double gap, List<Widget> choices) => IntrinsicHeight(
  child: Row(
    spacing: gap,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [for (final choice in choices) Expanded(child: choice)],
  ),
);

class _ModeLabel extends StatelessWidget {
  const _ModeLabel({
    required this.label,
    required this.selected,
    required this.stacked,
  });

  final String label;
  final bool selected;
  final bool stacked;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final colors = theme.colors;
    final text = Text(
      label,
      textAlign: TextAlign.center,
      style: theme.typography.body.sm.copyWith(
        color: selected ? colors.foreground : colors.mutedForeground,
      ),
    );
    final check = Icon(FLucideIcons.check, size: 13, color: colors.foreground);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      child: stacked
          ? Column(
              spacing: 2,
              children: [
                selected ? check : const SizedBox(height: 13),
                Expanded(child: Center(child: text)),
              ],
            )
          : Row(
              mainAxisAlignment: MainAxisAlignment.center,
              spacing: 4,
              children: [
                if (selected) check,
                Flexible(child: text),
              ],
            ),
    );
  }
}

class _Choice extends StatelessWidget {
  const _Choice({
    required this.label,
    required this.selected,
    required this.onPress,
    required this.child,
    this.fillSelected = false,
    this.minHeight = 44,
    super.key,
  });

  final String label;
  final bool selected;
  final VoidCallback? onPress;
  final Widget child;
  final bool fillSelected;
  final double minHeight;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final foreground = theme.colors.foreground;
    final radius = theme.style.borderRadius.md;
    return FTappable.static(
      behavior: HitTestBehavior.opaque,
      semanticsLabel: label,
      semanticsInMutuallyExclusiveGroup: true,
      excludeSemantics: true,
      selected: selected,
      onPress: onPress,
      focusedOutlineStyle: .delta(borderRadius: radius, spacing: -1),
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
      },
      builder: (context, variants, child) => DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: radius,
          color: foreground.withValues(
            alpha: fillSelected && selected
                ? 0.15
                : variants.contains(FTappableVariant.pressed)
                ? 0.11
                : variants.contains(FTappableVariant.hovered)
                ? 0.07
                : 0,
          ),
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: minHeight),
          child: child,
        ),
      ),
      child: child,
    );
  }
}

class _SwatchLabel extends StatelessWidget {
  const _SwatchLabel({
    required this.label,
    required this.color,
    required this.selected,
  });

  final String label;

  final Color color;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final colors = theme.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 5),
      child: Column(
        spacing: 4,
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: ShapeDecoration(
              shape: CircleBorder(
                side: selected
                    ? BorderSide(color: colors.foreground, width: 1.5)
                    : BorderSide.none,
              ),
            ),
            alignment: Alignment.center,
            child: Container(
              width: 26,
              height: 26,
              decoration: BoxDecoration(shape: BoxShape.circle, color: color),
              alignment: Alignment.center,
              child: selected
                  ? Icon(
                      FLucideIcons.check,
                      size: 15,
                      color: colors.primaryForeground,
                    )
                  : null,
            ),
          ),
          Text(
            label,
            textAlign: TextAlign.center,
            style: theme.typography.body.sm.copyWith(
              color: colors.foreground,
              fontWeight: selected ? FontWeight.w600 : null,
            ),
          ),
        ],
      ),
    );
  }
}
