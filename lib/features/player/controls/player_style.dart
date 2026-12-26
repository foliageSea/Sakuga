import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';

import '../../../core/settings/settings.dart';
import '../../../l10n/generated/app_localizations.dart';
import 'player_window_drag_region.dart';

enum PlayerSeekThumbShape { circle, glowCircle, bar, ringedCircle }

String playerStyleLabel(AppLocalizations l, PlayerControlStyle style) =>
    switch (style) {
      PlayerControlStyle.classic => l.playerStyleClassic,
      PlayerControlStyle.floatingGlass => l.playerStyleFloatingGlass,
      PlayerControlStyle.cinema => l.playerStyleCinema,
      PlayerControlStyle.studio => l.playerStyleStudio,
      PlayerControlStyle.splitIsland => l.playerStyleSplitIsland,
    };

class PlayerStyleSpec {
  const PlayerStyleSpec({
    required this.topOverlayOffset,
    required this.buttonRadius,
    required this.seekTrackHeight,
    required this.seekHoverTrackHeight,
    required this.seekTrackRadius,
    required this.seekThumbShape,
    required this.hideThumbWhenIdle,
  });

  final double topOverlayOffset;
  final double buttonRadius;
  final double seekTrackHeight;
  final double seekHoverTrackHeight;
  final double seekTrackRadius;
  final PlayerSeekThumbShape seekThumbShape;
  final bool hideThumbWhenIdle;

  static PlayerStyleSpec of(PlayerControlStyle style) => switch (style) {
    PlayerControlStyle.classic => const PlayerStyleSpec(
      topOverlayOffset: 56,
      buttonRadius: 4,
      seekTrackHeight: 4,
      seekHoverTrackHeight: 6,
      seekTrackRadius: 4,
      seekThumbShape: PlayerSeekThumbShape.circle,
      hideThumbWhenIdle: false,
    ),
    PlayerControlStyle.floatingGlass => const PlayerStyleSpec(
      topOverlayOffset: 64,
      buttonRadius: 999,
      seekTrackHeight: 5,
      seekHoverTrackHeight: 7,
      seekTrackRadius: 999,
      seekThumbShape: PlayerSeekThumbShape.glowCircle,
      hideThumbWhenIdle: false,
    ),
    PlayerControlStyle.cinema => const PlayerStyleSpec(
      topOverlayOffset: 54,
      buttonRadius: 999,
      seekTrackHeight: 3,
      seekHoverTrackHeight: 5,
      seekTrackRadius: 999,
      seekThumbShape: PlayerSeekThumbShape.circle,
      hideThumbWhenIdle: true,
    ),
    PlayerControlStyle.studio => const PlayerStyleSpec(
      topOverlayOffset: 50,
      buttonRadius: 3,
      seekTrackHeight: 6,
      seekHoverTrackHeight: 6,
      seekTrackRadius: 2,
      seekThumbShape: PlayerSeekThumbShape.bar,
      hideThumbWhenIdle: false,
    ),
    PlayerControlStyle.splitIsland => const PlayerStyleSpec(
      topOverlayOffset: 60,
      buttonRadius: 999,
      seekTrackHeight: 5,
      seekHoverTrackHeight: 7,
      seekTrackRadius: 999,
      seekThumbShape: PlayerSeekThumbShape.ringedCircle,
      hideThumbWhenIdle: false,
    ),
  };
}

/// Translucent glass / island container used by Floating Glass and Split Island
/// player styles. Skips BackdropFilter on Web to keep video frame rates smooth.
class PlayerSurfaceContainer extends StatelessWidget {
  const PlayerSurfaceContainer({
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(16)),
    this.blurSigma = 18,
    this.color = const Color(0x9E101218),
    this.webFallbackColor = const Color(0xCC101218),
    this.borderColor = const Color(0x24FFFFFF),
    this.padding = EdgeInsets.zero,
    this.shadow = true,
    super.key,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final double blurSigma;
  final Color color;
  final Color webFallbackColor;
  final Color borderColor;
  final EdgeInsetsGeometry padding;
  final bool shadow;

  @override
  Widget build(BuildContext context) {
    final decoration = BoxDecoration(
      color: kIsWeb ? webFallbackColor : color,
      borderRadius: borderRadius,
      border: Border.all(color: borderColor),
      boxShadow: shadow
          ? const [
              BoxShadow(
                color: Color(0x5C000000),
                blurRadius: 24,
                offset: Offset(0, 8),
              ),
            ]
          : null,
    );
    final background = kIsWeb || blurSigma <= 0
        ? DecoratedBox(decoration: decoration)
        : DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: borderRadius,
              boxShadow: shadow
                  ? const [
                      BoxShadow(
                        color: Color(0x5C000000),
                        blurRadius: 24,
                        offset: Offset(0, 8),
                      ),
                    ]
                  : null,
            ),
            child: ClipRRect(
              borderRadius: borderRadius,
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: color,
                    borderRadius: borderRadius,
                    border: Border.all(color: borderColor),
                  ),
                ),
              ),
            ),
          );
    // Keep foreground unclipped so seek preview bubbles and slider tooltips
    // can float above the glass container without getting cut off.
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(child: IgnorePointer(child: background)),
        Padding(padding: padding, child: child),
      ],
    );
  }
}

/// Top player header that adapts between a single full-width row (Classic,
/// Cinema, Studio) and split left/right floating islands (Floating Glass,
/// Split Island) while keeping the middle area draggable on desktop.
class PlayerHeaderBar extends ConsumerWidget {
  const PlayerHeaderBar({
    required this.leading,
    required this.actions,
    this.title,
    this.fullscreen = false,
    this.enableWindowDrag = false,
    super.key,
  });

  final Widget leading;
  final Widget? title;
  final List<Widget> actions;
  final bool fullscreen;
  final bool enableWindowDrag;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final style = ref.watch(
      settingsProvider.select((s) => s.playerControlStyle),
    );
    final split =
        style == PlayerControlStyle.floatingGlass ||
        style == PlayerControlStyle.splitIsland;

    Widget maybeDrag(Widget child) => enableWindowDrag
        ? PlayerWindowDragRegion(fullscreen: fullscreen, child: child)
        : child;

    if (!split) {
      return Row(
        children: [
          leading,
          Expanded(
            child: maybeDrag(
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 36),
                child: title == null
                    ? null
                    : Padding(
                        padding: const EdgeInsetsDirectional.only(start: 12),
                        child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          heightFactor: 1,
                          child: title,
                        ),
                      ),
              ),
            ),
          ),
          for (final action in actions) ...[const SizedBox(width: 8), action],
        ],
      );
    }

    final isGlass = style == PlayerControlStyle.floatingGlass;
    final blurSigma = isGlass ? 18.0 : 14.0;
    final color = isGlass ? const Color(0x8F101218) : const Color(0xAD0E0F14);
    final webColor = isGlass
        ? const Color(0xC2101218)
        : const Color(0xCC0E0F14);

    return LayoutBuilder(
      builder: (context, constraints) {
        const islandGap = 12.0;
        final minLeftWidth = title == null ? 52.0 : 88.0;
        final maxRightWidth = constraints.hasBoundedWidth
            ? math.max(0.0, constraints.maxWidth - minLeftWidth - islandGap)
            : double.infinity;

        return Row(
          children: [
            Expanded(
              child: Stack(
                alignment: AlignmentDirectional.centerStart,
                children: [
                  Positioned.fill(child: maybeDrag(const SizedBox(height: 36))),
                  PlayerSurfaceContainer(
                    key: const ValueKey('player-header-left-island'),
                    borderRadius: BorderRadius.circular(999),
                    blurSigma: blurSigma,
                    color: color,
                    webFallbackColor: webColor,
                    padding: EdgeInsetsDirectional.fromSTEB(
                      4,
                      3,
                      title == null ? 4 : 14,
                      3,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        leading,
                        if (title != null)
                          Flexible(
                            child: maybeDrag(
                              Padding(
                                padding: const EdgeInsetsDirectional.only(
                                  start: 6,
                                ),
                                child: title,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (actions.isNotEmpty) ...[
              const SizedBox(width: islandGap),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: maxRightWidth),
                child: PlayerSurfaceContainer(
                  key: const ValueKey('player-header-right-island'),
                  borderRadius: BorderRadius.circular(999),
                  blurSigma: blurSigma,
                  color: color,
                  webFallbackColor: webColor,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 3,
                  ),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 4,
                      children: actions,
                    ),
                  ),
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

/// Returns a dynamic `maxHeight` for player popover menus constrained to the
/// available viewport height (minus safe-area padding and view insets),
/// capped at [maxHeight].
double playerPopoverMenuMaxHeight(
  BuildContext context, {
  double maxHeight = 420,
}) {
  final available =
      MediaQuery.sizeOf(context).height -
      MediaQuery.viewPaddingOf(context).vertical -
      MediaQuery.viewInsetsOf(context).vertical;
  final dynamicMax = math.min(available - 96, available * 0.65);
  return dynamicMax.clamp(math.min(96.0, maxHeight), maxHeight);
}

/// Keeps the enclosing `PlayerControls` overlay visible while any descendant
/// popover menu or modal dialog is open, preventing the 3-second auto-hide
/// timer from interrupting menu interaction.
class PlayerControlsKeepVisibleScope extends InheritedWidget {
  const PlayerControlsKeepVisibleScope({
    required this.onOverlayChanged,
    required super.child,
    super.key,
  });

  final void Function(Object token, bool visible) onOverlayChanged;

  static PlayerControlsKeepVisibleScope? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<PlayerControlsKeepVisibleScope>();

  @override
  bool updateShouldNotify(PlayerControlsKeepVisibleScope oldWidget) => false;
}

/// Supplies an [FPopoverControl] that automatically holds the enclosing
/// `PlayerControls` visible while the popover is open, and releases the hold
/// on close or widget disposal.
class PlayerPopoverHold extends StatefulWidget {
  const PlayerPopoverHold({required this.builder, super.key});

  final Widget Function(BuildContext context, FPopoverControl control) builder;

  @override
  State<PlayerPopoverHold> createState() => _PlayerPopoverHoldState();
}

class _PlayerPopoverHoldState extends State<PlayerPopoverHold> {
  final Object _token = Object();
  PlayerControlsKeepVisibleScope? _scope;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scope = PlayerControlsKeepVisibleScope.maybeOf(context);
  }

  @override
  void dispose() {
    _scope?.onOverlayChanged(_token, false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(
    context,
    FPopoverControl.managed(
      onChange: (shown) => _scope?.onOverlayChanged(_token, shown),
    ),
  );
}
