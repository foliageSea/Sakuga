part of 'settings_page.dart';

mixin _SettingsAppearanceTab on _SettingsPageBase {
  Widget _appearanceSettings(BuildContext context, AppSettings settings) {
    final l = context.l10n;
    final fontPercent =
        (resolveFontScale(
                  settings.fontScale,
                  MediaQuery.devicePixelRatioOf(context),
                ) *
                100)
            .round();
    return Align(
      alignment: AlignmentDirectional.topStart,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1000),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide =
                constraints.maxWidth >=
                760 * MediaQuery.textScalerOf(context).scale(14) / 14;
            final padding = constraints.maxWidth < 480 ? 16.0 : 24.0;
            final themeCard = Surface(
              padding: padding,
              child: ThemeChoices(
                mode: settings.themeMode,
                color: settings.themeColor,
                onModeChange: _saving
                    ? null
                    : (value) => _update((s) => s.copyWith(themeMode: value)),
                onColorChange: _saving
                    ? null
                    : (value) => _update((s) => s.copyWith(themeColor: value)),
              ),
            );
            final playerStyleCard = Surface(
              padding: padding,
              child: PlayerStyleChoices(
                selected: settings.playerControlStyle,
                onChange: _saving
                    ? null
                    : (value) =>
                        _update((s) => s.copyWith(playerControlStyle: value)),
              ),
            );
            final radiusCard = Surface(
              padding: padding,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(l.radiusScale),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final radius in [0.0, 0.5, 1.0, 1.5, 2.0])
                        FButton(
                          key: ValueKey('radius-scale-$radius'),
                          builder: responsiveButtonContent,
                          mainAxisSize: MainAxisSize.min,
                          variant: settings.radiusScale == radius
                              ? .primary
                              : .outline,
                          selected: settings.radiusScale == radius,
                          onPress: _saving
                              ? null
                              : () => _update(
                                  (s) => s.copyWith(radiusScale: radius),
                                ),
                          child: Text(
                            '${radius.toStringAsFixed(radius % 1 == 0 ? 0 : 1)}×',
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            );
            final posterHoverCard = (isDesktop || kIsWeb)
                ? Surface(
                    padding: padding,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(l.posterHoverEffect),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final (effect, label) in [
                              (
                                PosterHoverEffect.none,
                                l.posterHoverEffectNone,
                              ),
                              (
                                PosterHoverEffect.zoom,
                                l.posterHoverEffectZoom,
                              ),
                              (
                                PosterHoverEffect.lift,
                                l.posterHoverEffectLift,
                              ),
                              (
                                PosterHoverEffect.tilt,
                                l.posterHoverEffectTilt,
                              ),
                              (
                                PosterHoverEffect.tiltGloss,
                                l.posterHoverEffectTiltGloss,
                              ),
                              (
                                PosterHoverEffect.glow,
                                l.posterHoverEffectGlow,
                              ),
                            ])
                              FButton(
                                key: ValueKey(
                                  'poster-hover-effect-${effect.name}',
                                ),
                                builder: responsiveButtonContent,
                                mainAxisSize: MainAxisSize.min,
                                variant: settings.posterHoverEffect == effect
                                    ? .primary
                                    : .outline,
                                selected: settings.posterHoverEffect == effect,
                                onPress: _saving
                                    ? null
                                    : () => _update(
                                        (s) => s.copyWith(
                                          posterHoverEffect: effect,
                                        ),
                                      ),
                                child: Text(label),
                              ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        _PosterHoverPreview(
                          effect: settings.posterHoverEffect,
                          hint: l.posterHoverPreviewHint,
                        ),
                      ],
                    ),
                  )
                : null;
            final fontSizeCard = Surface(
              padding: padding,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(l.fontSize),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final (scale, label) in [
                        (0.8, l.fontSizeSmall),
                        (1.0, l.fontSizeStandard),
                        (1.2, l.fontSizeLarge),
                      ])
                        FButton(
                          key: ValueKey('font-scale-$scale'),
                          builder: responsiveButtonContent,
                          mainAxisSize: MainAxisSize.min,
                          variant: settings.fontScale == scale
                              ? .primary
                              : .outline,
                          selected: settings.fontScale == scale,
                          onPress: _saving
                              ? null
                              : () => _update(
                                  (s) => s.copyWith(fontScale: scale),
                                ),
                          child: Text(label),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Container(
                    key: const ValueKey('font-size-preview'),
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: context.theme.colors.muted,
                      borderRadius: context.theme.style.borderRadius.md,
                      border: Border.all(
                        color: context.theme.colors.border,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${l.fontSizePreview} ($fontPercent%)',
                          style: context.theme.typography.body.sm.copyWith(
                            color: context.theme.colors.mutedForeground,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          l.sampleText,
                          style: context.theme.typography.body.md,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
            if (wide) {
              return Row(
                spacing: 16,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      spacing: 12,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [themeCard, radiusCard, fontSizeCard],
                    ),
                  ),
                  Expanded(
                    child: Column(
                      spacing: 12,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [playerStyleCard, ?posterHoverCard],
                    ),
                  ),
                ],
              );
            }
            return Column(
              spacing: 12,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                themeCard,
                playerStyleCard,
                radiusCard,
                ?posterHoverCard,
                fontSizeCard,
              ],
            );
          },
        ),
      ),
    );
  }
}

class _PosterHoverPreview extends StatelessWidget {
  const _PosterHoverPreview({required this.effect, required this.hint});

  final PosterHoverEffect effect;
  final String hint;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final colors = theme.colors;
    final radius = theme.style.borderRadius.md;
    final isDark = colors.brightness == Brightness.dark;
    final topColor = Color.lerp(
      colors.primary,
      colors.background,
      isDark ? 0.55 : 0.35,
    )!;
    final bottomColor = Color.lerp(
      colors.foreground,
      colors.background,
      isDark ? 0.78 : 0.65,
    )!;
    return Container(
      key: const ValueKey('poster-hover-preview'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colors.muted,
        borderRadius: radius,
        border: Border.all(color: colors.border),
      ),
      child: Row(
        spacing: 20,
        children: [
          SizedBox(
            width: 96,
            child: AspectRatio(
              aspectRatio: 2 / 3,
              child: PosterHoverFrame(
                effect: effect,
                borderRadius: radius,
                faceBuilder: (context, poster) => Stack(
                  fit: StackFit.expand,
                  children: [
                    poster,
                    Positioned(
                      left: 6,
                      bottom: 6,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: const Color(0x99000000),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          child: Text(
                            '8.9',
                            style: theme.typography.body.xs.copyWith(
                              color: const Color(0xFFE2BB6A),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [topColor, bottomColor],
                    ),
                  ),
                  child: const Center(
                    child: Icon(
                      FLucideIcons.film,
                      size: 28,
                      color: Color(0xCCFFFFFF),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: Text(
              hint,
              style: theme.typography.body.sm.copyWith(
                color: colors.mutedForeground,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
