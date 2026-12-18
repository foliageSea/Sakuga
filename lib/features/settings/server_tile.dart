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
        color: active ? colors.primary.withValues(alpha: 0.08) : null,
        border: Border.all(color: active ? colors.primary : colors.border),
        borderRadius: radius,
      ),
      child: Padding(
        padding: const EdgeInsetsDirectional.only(end: 4),
        child: Row(
          children: [
            Expanded(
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
                              style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: active ? colors.primary : null,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              stripBaseUrlScheme(server.baseUrl),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.typography.body.sm.copyWith(
                                color: colors.mutedForeground,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (switching) const FCircularProgress.loader(),
                    ],
                  ),
                ),
              ),
            ),
            FTooltip(
              tipBuilder: (context, controller) => Text(l.editServer),
              child: FButton.icon(
                key: ValueKey('edit-server-${server.id}'),
                variant: .ghost,
                onPress: onEdit,
                semanticsLabel: l.editServer,
                child: const Icon(FLucideIcons.pencil),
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
