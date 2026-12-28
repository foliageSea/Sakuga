import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../../data/media_server/server_profile.dart';
import '../../shared/localization.dart';
import '../../shared/responsive_button.dart';
import '../../shared/server_brand.dart';

/// Whether creating a new device-local `MediaServerType.local` server is
/// supported on the current native platform (Windows, macOS, Linux).
bool get isDesktopLocalMountSupported =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.macOS ||
        defaultTargetPlatform == TargetPlatform.linux);

class ServerTypeField extends StatelessWidget {
  const ServerTypeField({
    super.key,
    required this.value,
    this.onChanged,
    this.allowLocalMount = true,
  });

  final MediaServerType value;
  final ValueChanged<MediaServerType>? onChanged;
  final bool allowLocalMount;

  Future<void> _pick(BuildContext context) async {
    FocusScope.of(context).unfocus();
    final selected = await showFDialog<MediaServerType>(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      builder: (context, style, animation) => FDialog(
        key: const ValueKey('server-type-dialog'),
        animation: animation,
        semanticsLabel: context.l10n.serverType,
        constraints: const BoxConstraints(minWidth: 280, maxWidth: 420),
        builder: (context, style) => _ServerTypePicker(
          selected: value,
          allowLocalMount: allowLocalMount,
        ),
      ),
    );
    if (!context.mounted || selected == null || selected == value) return;
    onChanged?.call(selected);
  }

  @override
  Widget build(BuildContext context) {
    final label = context.l10n.serverType;
    final name = serverTypeLabel(context, value);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, style: context.theme.typography.body.sm),
        const SizedBox(height: 4),
        FButton(
          key: const ValueKey('server-type'),
          variant: .outline,
          mainAxisAlignment: MainAxisAlignment.start,
          onPress: onChanged == null ? null : () => _pick(context),
          semanticsLabel: '$label: $name',
          prefix: ServerTypeIcon(type: value, size: 20),
          suffix: const Icon(FLucideIcons.chevronRight),
          builder: responsiveButtonContent,
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: Text(name),
          ),
        ),
      ],
    );
  }
}

class _ServerTypePicker extends StatelessWidget {
  const _ServerTypePicker({
    required this.selected,
    required this.allowLocalMount,
  });

  final MediaServerType selected;
  final bool allowLocalMount;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = context.theme;
    final availableTypes = [
      for (final type in MediaServerType.values)
        if (type != MediaServerType.local ||
            allowLocalMount ||
            type == selected)
          type,
    ];
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l.serverType,
            style: theme.typography.body.lg.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 16),
          for (final type in availableTypes) ...[
            if (type != availableTypes.first) const SizedBox(height: 8),
            FButton(
              key: ValueKey('pick-server-type-${type.name}'),
              variant: type == selected ? .secondary : .outline,
              size: .lg,
              selected: type == selected,
              mainAxisAlignment: MainAxisAlignment.start,
              onPress: () => Navigator.of(context).pop(type),
              prefix: ServerTypeIcon(type: type, size: 24),
              suffix: type == selected
                  ? Icon(FLucideIcons.check, color: theme.colors.primary)
                  : null,
              builder: responsiveButtonContent,
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: Text(serverTypeLabel(context, type)),
              ),
            ),
          ],
          const SizedBox(height: 16),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: FButton(
              key: const ValueKey('cancel-server-type'),
              variant: .ghost,
              mainAxisSize: MainAxisSize.min,
              builder: responsiveButtonContent,
              onPress: () => Navigator.of(context).pop(),
              child: Text(l.cancel),
            ),
          ),
        ],
      ),
    );
  }
}
