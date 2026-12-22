import 'dart:math' as math;

import 'responsive_button.dart';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/app_exception.dart';
import 'app_toast.dart';
import 'localization.dart';
import 'poster_background.dart';

/// The width below which the application switches to its mobile layout.
const mobileBreakpoint = 600.0;

/// Whether the application is currently laid out for mobile.
bool isMobileLayout(BuildContext context) =>
    MediaQuery.sizeOf(context).width < mobileBreakpoint;

/// Full artwork height for the home carousel and detail header.
/// Window chrome overlays this area and does not add to its height.
double headerArtworkHeight(BuildContext context) {
  final screen = MediaQuery.sizeOf(context);
  if (screen.width < mobileBreakpoint) {
    return (screen.width * 0.9).clamp(
      240.0,
      math.max(240.0, screen.height * 0.5),
    );
  }
  return (screen.height * 0.6).clamp(440.0, 600.0);
}

/// The horizontal and vertical padding used by page-level layouts.
double pagePadding(BuildContext context) {
  final width = MediaQuery.sizeOf(context).width;
  return width < mobileBreakpoint
      ? 16.0
      : width < 1024
      ? 24.0
      : 32.0;
}

/// Space reserved at the end of scrollable content for floating bottom chrome.
/// The viewport itself still extends underneath the chrome.
class PageBottomOverlay extends InheritedWidget {
  const PageBottomOverlay({
    required this.inset,
    required super.child,
    super.key,
  });

  final double inset;

  static double insetOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PageBottomOverlay>()?.inset ??
      0;

  @override
  bool updateShouldNotify(PageBottomOverlay oldWidget) =>
      inset != oldWidget.inset;
}

class PageContent extends StatelessWidget {
  const PageContent({
    required this.children,
    this.fill = false,
    this.transparent = false,
    this.extendToBottom = false,
    super.key,
  });
  final List<Widget> children;
  final bool fill;
  final bool transparent;

  /// When [fill] is true and a child manages its own vertical scrolling and
  /// [PageBottomOverlay] padding, set this to true so the child viewport
  /// extends underneath the floating bottom navigation bar instead of being
  /// clipped above it.
  final bool extendToBottom;
  @override
  Widget build(BuildContext context) {
    final padding = pagePadding(context);
    final body = TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
      builder: (context, value, child) => Opacity(
        opacity: value,
        child: Transform.translate(
          offset: Offset(0, 10 * (1 - value)),
          child: child,
        ),
      ),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1440),
          child: fill
              ? Padding(
                  padding: extendToBottom
                      ? EdgeInsets.fromLTRB(padding, padding, padding, 0)
                      : EdgeInsets.all(padding).add(
                          EdgeInsets.only(
                            bottom: PageBottomOverlay.insetOf(context),
                          ),
                        ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: children,
                  ),
                )
              : ListView(
                  padding: EdgeInsets.all(padding).add(
                    EdgeInsets.only(bottom: PageBottomOverlay.insetOf(context)),
                  ),
                  children: children,
                ),
        ),
      ),
    );
    if (transparent || WindowPosterBackgroundScope.hasHost(context)) {
      return body;
    }
    return ColoredBox(color: context.theme.colors.background, child: body);
  }
}

/// A [PageContent] variant that lays its content out as slivers, so long lists
/// can be built lazily.
class PageScrollView extends StatelessWidget {
  const PageScrollView({
    required this.slivers,
    this.header,
    this.headerGap = _defaultHeaderGap,
    this.controller,
    this.animate = true,
    this.transparent = false,
    this.flushTop = false,
    this.scrollbars = true,
    this.maxWidth = 1440,
    super.key,
  });

  final List<Widget> slivers;

  /// Fixed content laid out above the scrolling [slivers], such as a page-level
  /// app bar. It keeps its place while the content scrolls, so actions like a
  /// back button stay reachable.
  final Widget? header;

  /// Vertical gap between a fixed [header] and the top of the scrolling area.
  final double headerGap;

  /// Optional controller attached to the underlying [CustomScrollView].
  final ScrollController? controller;

  /// Whether to play the mount entrance animation. Disable when the enclosing
  /// route drives its own page transition, so [Hero] targets are measured at
  /// their resting position.
  final bool animate;

  /// Whether to omit the opaque page background so an ambient background behind
  /// the page remains visible.
  final bool transparent;

  /// Whether the first sliver starts at the very top, without page padding,
  /// e.g. artwork extending under overlaid window chrome. Only applies
  /// without a [header].
  final bool flushTop;

  /// Whether this page inherits platform scrollbars for its scrollables.
  final bool scrollbars;

  /// Width cap for the scroll viewport; immersive artwork can use all of it.
  final double maxWidth;

  static const _defaultHeaderGap = 16.0;

  @override
  Widget build(BuildContext context) {
    final padding = pagePadding(context);
    final header = this.header;
    final scrollView = CustomScrollView(
      controller: controller,
      slivers: [
        SliverPadding(
          // A fixed header supplies the page's top padding and the gap above
          // the content, so the content itself needs neither.
          padding: EdgeInsets.fromLTRB(
            padding,
            header == null && !flushTop ? padding : 0,
            padding,
            padding + PageBottomOverlay.insetOf(context),
          ),
          sliver: SliverMainAxisGroup(slivers: slivers),
        ),
      ],
    );
    final layout = Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: header == null
            ? scrollView
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      padding,
                      padding,
                      padding,
                      headerGap,
                    ),
                    child: header,
                  ),
                  Expanded(child: scrollView),
                ],
              ),
      ),
    );
    final content = scrollbars
        ? layout
        : ScrollConfiguration(
            behavior: ScrollConfiguration.of(context)
                .copyWith(scrollbars: false),
            child: layout,
          );
    final body = animate
        ? TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: 1),
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutCubic,
            builder: (context, value, child) => Opacity(
              opacity: value,
              child: Transform.translate(
                offset: Offset(0, 10 * (1 - value)),
                child: child,
              ),
            ),
            child: content,
          )
        : content;
    if (transparent || WindowPosterBackgroundScope.hasHost(context)) {
      return body;
    }
    return ColoredBox(color: context.theme.colors.background, child: body);
  }
}

class PageHeading extends StatelessWidget {
  const PageHeading(
    this.title, {
    this.action,
    this.hideTitleOnMobile = false,
    super.key,
  });
  final String title;
  final Widget? action;

  /// Whether the title is omitted on mobile, where the shell's header already
  /// shows the page title. The action, if any, is still rendered.
  final bool hideTitleOnMobile;

  @override
  Widget build(BuildContext context) {
    final mobile = isMobileLayout(context);
    if (hideTitleOnMobile &&
        mobile &&
        WindowPosterBackgroundScope.hasShell(context)) {
      return const SizedBox.shrink();
    }
    final hideTitle = hideTitleOnMobile && mobile && action == null;
    if (hideTitle) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 28),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: context.theme.typography.display.lg.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (action != null) ...[const SizedBox(width: 16), action!],
        ],
      ),
    );
  }
}

class Surface extends StatelessWidget {
  const Surface({
    required this.child,
    this.padding = 24,
    this.expand = false,
    this.translucent = false,
    this.hoverProgress = 0,
    super.key,
  });
  final Widget child;
  final double padding;
  final bool expand;
  final bool translucent;

  /// Animated pointer emphasis, from rest (0) to fully hovered (1).
  final double hoverProgress;
  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final colors = theme.colors;
    final dark = colors.brightness == Brightness.dark;
    final card = FCard(
      style: translucent || hoverProgress > 0
          ? .delta(
              decoration: .shapeDelta(
                color: colors.card.withValues(
                  alpha: translucent
                      ? (dark ? 0.56 : 0.64) + 0.2 * hoverProgress
                      : 1,
                ),
                shape: RoundedSuperellipseBorder(
                  side: BorderSide(
                    color: Color.lerp(
                      dark
                          ? colors.border
                          : colors.foreground.withValues(alpha: 0.09),
                      colors.primary.withValues(alpha: 0.4),
                      hoverProgress,
                    )!,
                    width: theme.style.borderWidth,
                  ),
                  borderRadius: theme.style.borderRadius.lg,
                ),
              ),
            )
          : const .context(),
      child: Padding(padding: EdgeInsets.all(padding), child: child),
    );
    return expand ? SizedBox.expand(child: card) : card;
  }
}

class AdaptiveGrid extends StatelessWidget {
  const AdaptiveGrid({
    required this.children,
    this.minWidth = 280,
    this.maxColumns = 4,
    super.key,
  });
  final List<Widget> children;
  final double minWidth;
  final int maxColumns;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final columns = ((box.maxWidth + 16) / (minWidth + 16)).floor().clamp(
        1,
        maxColumns,
      );
      final width = (box.maxWidth - (columns - 1) * 16) / columns;
      return AnimatedSize(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        alignment: Alignment.topCenter,
        child: Wrap(
          spacing: 16,
          runSpacing: 16,
          children: [
            for (final child in children) SizedBox(width: width, child: child),
          ],
        ),
      );
    },
  );
}

String failureMessage(BuildContext context, Object error) {
  final l = context.l10n;
  return switch (error) {
    AppException(cause: 403) => l.permissionError,
    DioException(response: Response(statusCode: 401)) => l.authError,
    DioException(response: Response(statusCode: 403)) => l.permissionError,
    DioException(
      type: DioExceptionType.connectionTimeout ||
          DioExceptionType.sendTimeout ||
          DioExceptionType.receiveTimeout,
    ) =>
      l.timeoutError,
    DioException(type: DioExceptionType.badResponse) => l.serverError,
    AppException(kind: FailureKind.storage) => l.storageError,
    AppException(kind: FailureKind.timeout) => l.timeoutError,
    AppException(kind: FailureKind.auth) => l.authError,
    AppException(kind: FailureKind.server) => l.serverError,
    AppException(kind: FailureKind.invalidData) => l.invalidDataError,
    AppException(kind: FailureKind.cancelled) => l.cancelledError,
    _ => l.networkError,
  };
}

class ErrorNotice extends StatelessWidget {
  const ErrorNotice(this.error, {this.onRetry, super.key});
  final Object error;
  final VoidCallback? onRetry;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      FAlert(
        variant: .destructive,
        title: Text(context.l10n.errorTitle),
        subtitle: Text(failureMessage(context, error)),
      ),
      if (onRetry != null) ...[
        const SizedBox(height: 12),
        FButton(
          builder: responsiveButtonContent,
          variant: .outline,
          onPress: onRetry,
          child: Text(context.l10n.retry),
        ),
      ],
    ],
  );
}

class LoadingNotice extends StatelessWidget {
  const LoadingNotice({super.key});
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(24),
    child: Column(
      children: [
        const FCircularProgress(),
        const SizedBox(height: 16),
        Text(context.l10n.loading),
      ],
    ),
  );
}

class EmptyNotice extends StatelessWidget {
  const EmptyNotice(this.message, {this.child, super.key});
  final String message;
  final Widget? child;
  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            FLucideIcons.inbox,
            size: 32,
            color: context.theme.colors.mutedForeground,
          ),
          const SizedBox(height: 16),
          Text(message, textAlign: TextAlign.center),
          if (child != null) ...[const SizedBox(height: 16), child!],
        ],
      ),
    ),
  );
}

void notifyUser(BuildContext context, String message) {
  showAppToast(context, message);
}

Future<void> openDocumentation(BuildContext context, String url) async {
  try {
    if (!await launchUrl(
          Uri.parse(url),
          mode: LaunchMode.externalApplication,
        ) &&
        context.mounted) {
      notifyUser(context, context.l10n.linkError);
    }
  } catch (_) {
    if (context.mounted) notifyUser(context, context.l10n.linkError);
  }
}

Future<void> copySource(BuildContext context, String source) async {
  await Clipboard.setData(ClipboardData(text: source));
  if (context.mounted) notifyUser(context, context.l10n.copied);
}

class EscapeDismiss extends StatelessWidget {
  const EscapeDismiss({required this.child, super.key});
  final Widget child;
  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.escape): () =>
          Navigator.of(context).maybePop(),
    },
    child: child,
  );
}
