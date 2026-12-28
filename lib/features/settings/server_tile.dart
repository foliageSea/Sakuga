import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../../data/media_server/server_probe.dart';
import '../../data/media_server/server_profile.dart';
import '../../shared/localization.dart';
import '../../shared/responsive_button.dart';
import '../../shared/server_brand.dart';

Future<bool> confirmSwitchServer(
  BuildContext context,
  ServerProfile server,
) async {
  final l = context.l10n;
  final confirmed = await showFDialog<bool>(
    context: context,
    useRootNavigator: true,
    useSafeArea: true,
    builder: (context, style, animation) => FDialog(
      animation: animation,
      builder: (context, style) => Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              l.switchServerTitle,
              style: context.theme.typography.body.lg.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            Text(l.switchServerBody(server.name)),
            const SizedBox(height: 20),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 8,
              children: [
                FButton(
                  builder: responsiveButtonContent,
                  mainAxisSize: MainAxisSize.min,
                  variant: .ghost,
                  onPress: () => Navigator.of(context).pop(false),
                  child: Text(l.cancel),
                ),
                FButton(
                  key: const ValueKey('confirm-switch-server'),
                  builder: responsiveButtonContent,
                  mainAxisSize: MainAxisSize.min,
                  onPress: () => Navigator.of(context).pop(true),
                  child: Text(l.switchServer),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
  return confirmed == true;
}

/// Responsive card grid for [ServerTile] items: 1 column on narrow viewports
/// and 2–3 columns on wide screens.
class ServerTileList extends StatelessWidget {
  const ServerTileList({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
  });

  final int itemCount;
  final Widget Function(BuildContext context, int index) itemBuilder;

  static int columnCountForWidth(double width) {
    if (width >= 920) return 3;
    if (width >= 560) return 2;
    return 1;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final columns = columnCountForWidth(constraints.maxWidth);
      const spacing = 12.0;
      if (columns == 1) {
        return Column(
          spacing: spacing,
          children: [
            for (var i = 0; i < itemCount; i++) itemBuilder(context, i),
          ],
        );
      }
      final rows = (itemCount + columns - 1) ~/ columns;
      return Column(
        spacing: spacing,
        children: [
          for (var row = 0; row < rows; row++)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: spacing,
              children: [
                for (var col = 0; col < columns; col++)
                  Expanded(
                    child: row * columns + col < itemCount
                        ? itemBuilder(context, row * columns + col)
                        : const SizedBox.shrink(),
                  ),
              ],
            ),
        ],
      );
    },
  );
}

class ServerTile extends StatelessWidget {
  const ServerTile({
    super.key,
    required this.server,
    required this.active,
    required this.switching,
    required this.onSwitch,
    required this.onEdit,
    required this.onDelete,
    this.showAuthorizeOrigin = false,
    this.onAuthorizeOrigin,
  });

  final ServerProfile server;
  final bool active;
  final bool switching;
  final VoidCallback? onSwitch;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;
  final bool showAuthorizeOrigin;
  final VoidCallback? onAuthorizeOrigin;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final colors = theme.colors;
    final radius = theme.style.borderRadius.lg;
    final l = context.l10n;
    final typeLabel = serverTypeLabel(context, server.type);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: active
            ? colors.primary.withValues(alpha: 0.08)
            : colors.foreground.withValues(alpha: 0.025),
        border: Border.all(color: active ? colors.primary : colors.border),
        borderRadius: radius,
      ),
      child: FTappable.static(
        key: ValueKey('switch-server-${server.id}'),
        behavior: HitTestBehavior.opaque,
        selected: active,
        semanticsHint: active ? l.currentServer : l.switchServer,
        onPress: active ? null : onSwitch,
        focusedOutlineStyle: .delta(borderRadius: radius, spacing: -1),
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
        },
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(14, 12, 10, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Semantics(
                    label: typeLabel,
                    child: Container(
                      width: 34,
                      height: 34,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: active
                            ? colors.primary.withValues(alpha: 0.14)
                            : colors.secondary.withValues(alpha: 0.65),
                        borderRadius: theme.style.borderRadius.md,
                      ),
                      child: ServerTypeIcon(type: server.type, size: 20),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      server.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.typography.body.md.copyWith(
                        fontWeight: FontWeight.w600,
                        color: active ? colors.primary : null,
                      ),
                    ),
                  ),
                  if (switching) ...[
                    const SizedBox(width: 6),
                    const FCircularProgress.loader(),
                  ],
                  if (showAuthorizeOrigin)
                    FTooltip(
                      tipBuilder: (context, controller) =>
                          Text(l.webAuthorizeOriginAllow),
                      child: FButton.icon(
                        key: ValueKey('authorize-server-origin-${server.id}'),
                        variant: .ghost,
                        size: .sm,
                        onPress: onAuthorizeOrigin,
                        semanticsLabel: l.webAuthorizeOriginAllow,
                        child: Icon(
                          FLucideIcons.triangleAlert,
                          size: 15,
                          color: onAuthorizeOrigin == null
                              ? null
                              : colors.brightness == Brightness.dark
                              ? const Color(0xFFFACC15)
                              : const Color(0xFFD97706),
                        ),
                      ),
                    ),
                  FTooltip(
                    tipBuilder: (context, controller) => Text(l.editServer),
                    child: FButton.icon(
                      key: ValueKey('edit-server-${server.id}'),
                      variant: .ghost,
                      size: .sm,
                      onPress: onEdit,
                      semanticsLabel: l.editServer,
                      child: const Icon(FLucideIcons.pencil, size: 15),
                    ),
                  ),
                  FTooltip(
                    tipBuilder: (context, controller) => Text(l.delete),
                    child: FButton.icon(
                      key: ValueKey('delete-server-${server.id}'),
                      variant: .ghost,
                      size: .sm,
                      onPress: onDelete,
                      semanticsLabel: l.delete,
                      child: Icon(
                        FLucideIcons.trash2,
                        size: 15,
                        color: onDelete == null ? null : colors.destructive,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 4),
                child: Row(
                  spacing: 8,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    FBadge(
                      variant: .secondary,
                      child: Text(
                        typeLabel,
                        maxLines: 1,
                        softWrap: false,
                      ),
                    ),
                    if (server.isGatewayHostedLocal)
                      FBadge(
                        variant: .outline,
                        child: Text(
                          l.serverLocalGatewayBadge,
                          maxLines: 1,
                          softWrap: false,
                        ),
                      ),
                    Expanded(
                      child: Text(
                        stripBaseUrlScheme(server.baseUrl),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.typography.body.xs.copyWith(
                          color: colors.mutedForeground,
                        ),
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
}
