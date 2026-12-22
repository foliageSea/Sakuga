import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/settings/settings.dart';
import '../../shared/localization.dart';
import '../../shared/responsive_button.dart';
import '../../shared/widgets.dart';
import '../metadata/metadata_providers.dart';

class MetadataSettingsSection extends ConsumerWidget {
  const MetadataSettingsSection({
    required this.settings,
    required this.padding,
    required this.saving,
    required this.onUpdate,
    super.key,
  });

  final AppSettings settings;
  final double padding;
  final bool saving;
  final Future<void> Function(AppSettings Function(AppSettings) transform)
  onUpdate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final stats = ref.watch(metadataCacheStatsProvider);

    String sourceLabel(String mode) => switch (mode) {
      'bangumi' => l.metadataSourceBangumi,
      'tmdb' => l.metadataSourceTmdb,
      _ => l.metadataSourceAuto,
    };

    return Surface(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l.metadataSettingsTitle,
            style: context.theme.typography.body.md.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 12),
          FSwitch(
            key: const ValueKey('metadata-scraping-enable-switch'),
            label: Text(l.metadataScrapingEnable),
            description: Text(l.metadataScrapingEnableHelp),
            enabled: !saving,
            value: settings.metadataScrapingEnabled,
            onChange: (value) =>
                onUpdate((s) => s.copyWith(metadataScrapingEnabled: value)),
          ),
          const Divider(height: 24),
          FSelect<String>.rich(
            key: const ValueKey('metadata-source-mode-select'),
            label: Text(l.metadataSourceMode),
            enabled: !saving,
            format: sourceLabel,
            control: .lifted(
              value: settings.metadataSourceMode,
              onChange: (value) {
                if (value != null && value != settings.metadataSourceMode) {
                  onUpdate((s) => s.copyWith(metadataSourceMode: value));
                }
              },
            ),
            children: [
              for (final mode in const ['auto', 'bangumi', 'tmdb'])
                FSelectItem(
                  key: ValueKey('metadata-source-$mode'),
                  title: Text(sourceLabel(mode)),
                  value: mode,
                ),
            ],
          ),
          if (!kIsWeb) ...[
            const Divider(height: 24),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  l.metadataCacheSummary(stats.entities, stats.bindings),
                  style: context.theme.typography.body.sm.copyWith(
                    color: context.theme.colors.mutedForeground,
                  ),
                ),
                FButton(
                  key: const ValueKey('metadata-clear-cache-button'),
                  builder: responsiveButtonContent,
                  size: .sm,
                  variant: .outline,
                  mainAxisSize: MainAxisSize.min,
                  onPress: stats.totalRecords == 0
                      ? null
                      : () async {
                          final store = ref.read(metadataStoreProvider);
                          if (store == null) return;
                          store.clearAll();
                          ref
                              .read(metadataCacheRevisionProvider.notifier)
                              .bump();
                        },
                  child: Text(l.metadataClearCache),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
