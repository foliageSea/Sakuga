part of 'shell.dart';

class _BottomNavigationOverlay extends StatelessWidget {
  const _BottomNavigationOverlay({
    required this.bar,
    required this.child,
    this.miniCastBar,
  });

  final GlassTabBar? bar;
  final Widget? miniCastBar;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    final visibleBar = keyboardOpen ? null : bar;
    final visibleCast = keyboardOpen ? null : miniCastBar;
    final navHeight = visibleBar?.preferredSize.height ?? 0;
    final castInset = visibleCast == null
        ? 0.0
        : (visibleBar != null
              ? MiniCastBar.reservedHeight
              : MiniCastBar.reservedHeight + 8);
    return Stack(
      fit: StackFit.expand,
      children: [
        PageBottomOverlay(
          inset: navHeight + castInset,
          child: child,
        ),
        if (visibleCast != null)
          Positioned(
            bottom: visibleBar != null ? navHeight + 8 : 16,
            left: 12,
            right: 12,
            child: Align(
              alignment: Alignment.bottomCenter,
              heightFactor: 1,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: visibleBar != null ? 440 : 560,
                ),
                child: visibleCast,
              ),
            ),
          ),
        if (visibleBar != null)
          Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            child: Align(
              alignment: Alignment.bottomCenter,
              heightFactor: 1,
              child: SizedBox(
                width: 440,
                child: GlassTheme(
                  data: GlassThemeData(
                    brightness: context.theme.colors.brightness,
                  ),
                  child: visibleBar,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Wraps the routed pages so artwork can extend under the
/// window chrome, and tracks whether it has scrolled away from under it.
Widget _immersiveContent(
  WidgetRef ref, {
  required String? route,
  required double titleBarInset,
  required bool keepImmersiveLayout,
  required Widget? header,
  required Widget child,
}) {
  final tracked = NotificationListener<ScrollUpdateNotification>(
    onNotification: (notification) {
      if (route != null &&
          notification.depth == 0 &&
          notification.metrics.axis == Axis.vertical) {
        ref
            .read(immersiveScrolledProvider(route).notifier)
            .set(notification.metrics.pixels > 4);
      }
      return false;
    },
    child: child,
  );
  // Keep the routed subtree in the same position even when chrome changes;
  // replacing it mid-transition would interrupt a poster Hero flight.
  return _OverlaidHeader(
    active: route != null || keepImmersiveLayout,
    header: header,
    top: titleBarInset,
    child: tracked,
  );
}

/// Lays the page header over the artwork and reserves the combined height
/// of the header and any custom window title bar.
class _OverlaidHeader extends StatefulWidget {
  const _OverlaidHeader({
    required this.active,
    required this.header,
    required this.top,
    required this.child,
  });

  final bool active;
  final Widget? header;
  final double top;
  final Widget child;

  @override
  State<_OverlaidHeader> createState() => _OverlaidHeaderState();
}

class _OverlaidHeaderState extends State<_OverlaidHeader> {
  final _headerKey = GlobalKey();
  double _height = 0;

  @override
  void initState() {
    super.initState();
    _scheduleMeasure();
  }

  @override
  void didUpdateWidget(covariant _OverlaidHeader oldWidget) {
    super.didUpdateWidget(oldWidget);
    _scheduleMeasure();
  }

  void _scheduleMeasure() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final height = _headerKey.currentContext?.size?.height;
      if (height != null && height != _height) {
        setState(() => _height = height);
      }
    });
  }

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      Positioned.fill(
        child: ImmersiveScope(
          active: widget.active,
          topInset: widget.top + (widget.header == null ? 0 : _height),
          child: widget.child,
        ),
      ),
      if (widget.header case final header?)
        Positioned(
          top: widget.top,
          left: 0,
          right: 0,
          child: NotificationListener<SizeChangedLayoutNotification>(
            onNotification: (_) {
              _scheduleMeasure();
              return true;
            },
            child: SizeChangedLayoutNotifier(
              child: KeyedSubtree(key: _headerKey, child: header),
            ),
          ),
        ),
    ],
  );
}

/// Fades the mobile header title between the branch labels, matching the
/// transition of the page below it instead of swapping the text abruptly.
class _HeaderTitle extends StatelessWidget {
  const _HeaderTitle(this.label);
  final String label;
  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: const Duration(milliseconds: 180),
    // The header stretches the title to the full width of an Expanded. The
    // default switcher layout centres its children, which would centre the
    // title, so keep the incoming and outgoing labels start aligned.
    layoutBuilder: (current, previous) => Stack(
      alignment: AlignmentDirectional.centerStart,
      children: [...previous, ?current],
    ),
    child: Text(
      label,
      key: ValueKey(label),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    ),
  );
}

class _TabDotBadgeIcon extends StatelessWidget {
  const _TabDotBadgeIcon({
    required this.icon,
    required this.color,
    this.semanticLabel,
  });

  final IconData icon;
  final Color color;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) => Stack(
    key: const ValueKey('settings-update-dot'),
    clipBehavior: Clip.none,
    children: [
      Icon(icon, semanticLabel: semanticLabel),
      Positioned(
        top: -2,
        right: -3,
        child: Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
          ),
        ),
      ),
    ],
  );
}

class _TabBadgeIcon extends StatelessWidget {
  const _TabBadgeIcon({
    required this.icon,
    required this.count,
    required this.color,
    required this.foreground,
  });

  final IconData icon;
  final int count;
  final Color color;
  final Color foreground;

  @override
  Widget build(BuildContext context) => Stack(
    clipBehavior: Clip.none,
    children: [
      Icon(icon),
      Positioned(
        top: -4,
        right: -8,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
          constraints: const BoxConstraints(minWidth: 16, minHeight: 16),
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(8),
          ),
          alignment: Alignment.center,
          child: Text(
            count > 99 ? '99+' : '$count',
            style: TextStyle(
              color: foreground,
              fontSize: 9,
              fontWeight: FontWeight.w700,
              height: 1.1,
            ),
          ),
        ),
      ),
    ],
  );
}

class _OfflineStatusBanner extends StatelessWidget {
  const _OfflineStatusBanner({required this.onGoDownloads});

  final VoidCallback onGoDownloads;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = context.theme;
    final colors = theme.colors;
    return Container(
      key: const ValueKey('offline-status-banner'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: colors.card.withValues(alpha: 0.94),
        borderRadius: theme.style.borderRadius.md,
        border: Border.all(color: colors.border),
      ),
      child: Row(
        children: [
          Icon(FLucideIcons.wifiOff, size: 15, color: colors.mutedForeground),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              l.downloadOfflineBanner,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.typography.body.xs,
            ),
          ),
          const SizedBox(width: 8),
          FButton(
            size: .sm,
            variant: .outline,
            mainAxisSize: MainAxisSize.min,
            onPress: onGoDownloads,
            child: Text(l.downloadGoToDownloads),
          ),
        ],
      ),
    );
  }
}
