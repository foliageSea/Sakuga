import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../../data/media_server/server_probe.dart';
import '../../data/media_server/server_profile.dart';
import '../../shared/localization.dart';
import '../../shared/server_brand.dart';

class ServerTile extends StatelessWidget {
  const ServerTile({
    super.key,
    required this.server,
    required this.active,
    required this.switching,
    required this.onSwitch,
    required this.onEdit,
    required this.onDelete,
  });

  final ServerProfile server;
  final bool active;
  final bool switching;
  final VoidCallback? onSwitch;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final colors = theme.colors;
    final radius = theme.style.borderRadius.md;
    final l = context.l10n;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border.all(color: colors.border),
        borderRadius: radius,
      ),
      child: Padding(
        padding: const EdgeInsetsDirectional.only(end: 4),
        child: Row(
          children: [
            Expanded(
              child: FTappable.static(
                key: ValueKey('edit-server-row-${server.id}'),
                behavior: HitTestBehavior.opaque,
                semanticsHint: l.editServer,
                onPress: onEdit,
                focusedOutlineStyle: .delta(borderRadius: radius, spacing: -1),
                shortcuts: const {
                  SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
                  SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
                },
                // Inset the feedback without shrinking the row's hit area.
                builder: (context, variants, child) => Stack(
                  fit: StackFit.passthrough,
                  children: [
                    Positioned.fill(
                      left: 4,
                      top: 4,
                      right: 4,
                      bottom: 4,
                      child: DecoratedBox(
                        key: const ValueKey('server-row-feedback'),
                        decoration: BoxDecoration(
                          borderRadius: radius * 0.75,
                          color: colors.foreground.withValues(
                            alpha: variants.contains(FTappableVariant.pressed)
                                ? 0.11
                                : variants.contains(FTappableVariant.hovered)
                                ? 0.07
                                : 0,
                          ),
                        ),
                      ),
                    ),
                    child!,
                  ],
                ),
                child: Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(18, 8, 8, 8),
                  child: Row(
                    spacing: 18,
                    children: [
                      Semantics(
                        label: serverTypeLabel(context, server.type),
                        child: ServerTypeIcon(type: server.type, size: 20),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              server.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              stripBaseUrlScheme(server.baseUrl),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.theme.typography.body.sm.copyWith(
                                color: context.theme.colors.mutedForeground,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            FTooltip(
              tipBuilder: (context, controller) => Text(
                active ? context.l10n.currentServer : context.l10n.switchServer,
              ),
              child: FButton.icon(
                key: ValueKey('switch-server-${server.id}'),
                variant: .ghost,
                onPress: active ? null : onSwitch,
                semanticsLabel: active
                    ? context.l10n.currentServer
                    : context.l10n.switchServer,
                child: switching
                    ? const FCircularProgress.loader()
                    : Icon(
                        active
                            ? FLucideIcons.check
                            : FLucideIcons.arrowRightLeft,
                      ),
              ),
            ),
            FTooltip(
              tipBuilder: (context, controller) => Text(l.delete),
              child: FButton.icon(
                key: ValueKey('delete-server-${server.id}'),
                variant: .ghost,
                onPress: onDelete,
                semanticsLabel: l.delete,
                child: Icon(
                  FLucideIcons.trash2,
                  color: onDelete == null ? null : colors.destructive,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
