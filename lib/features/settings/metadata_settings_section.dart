import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sakuga_media/data/metadata/metadata_models.dart';

import '../../core/settings/settings.dart';
import '../../data/gateway/gateway_metadata.dart';
import '../../shared/localization.dart';
import '../../shared/responsive_button.dart';
import '../../shared/widgets.dart';
import '../home/home_providers.dart';
import '../metadata/metadata_providers.dart';
import 'server_secret_field.dart';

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
    final webState = kIsWeb ? ref.watch(gatewayMetadataSettingsProvider) : null;
    final webSettings = webState?.value;
    final busy = saving || (kIsWeb && (webState?.isLoading ?? false));

    final enabled = kIsWeb
        ? (webSettings?.enabled ?? false)
        : settings.metadataScrapingEnabled;
    final sourceMode = kIsWeb
        ? (webSettings?.sourceMode ?? 'auto')
        : settings.metadataSourceMode;
    final hasTmdb = kIsWeb
        ? (webSettings?.hasTmdbToken ?? false)
        : settings.tmdbReadAccessToken.trim().isNotEmpty;
    final stats = kIsWeb
        ? (webSettings?.stats ?? MetadataCacheStats.empty)
        : ref.watch(metadataCacheStatsProvider);

    String sourceLabel(String mode) => switch (mode) {
      'bangumi' => l.metadataSourceBangumi,
      'tmdb' => l.metadataSourceTmdb,
      _ => l.metadataSourceAuto,
    };

    Future<void> toggleEnabled(bool value) async {
      if (kIsWeb) {
        await ref
            .read(gatewayMetadataSettingsProvider.notifier)
            .updateSettings(enabled: value);
      } else {
        await onUpdate((s) => s.copyWith(metadataScrapingEnabled: value));
      }
    }

    return Surface(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            onTap: busy ? null : () => toggleEnabled(!enabled),
            child: Row(
              spacing: 12,
              children: [
                Expanded(
                  child: ExcludeSemantics(
                    child: Text(
                      l.metadataSettingsTitle,
                      style: context.theme.typography.body.md.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                Transform.scale(
                  scale: 0.75,
                  alignment: AlignmentDirectional.centerEnd,
                  child: FSwitch(
                    key: const ValueKey('metadata-scraping-enable-switch'),
                    semanticsLabel: l.metadataSettingsTitle,
                    enabled: !busy,
                    value: enabled,
                    onChange: toggleEnabled,
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 20),
          FSelect<String>.rich(
            key: const ValueKey('metadata-source-mode-select'),
            label: Text(l.metadataSourceMode),
            enabled: !busy,
            format: sourceLabel,
            control: .lifted(
              value: sourceMode,
              onChange: (value) async {
                if (value == null || value == sourceMode) return;
                if (kIsWeb) {
                  await ref
                      .read(gatewayMetadataSettingsProvider.notifier)
                      .updateSettings(sourceMode: value);
                } else {
                  await onUpdate((s) => s.copyWith(metadataSourceMode: value));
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
          const Divider(height: 20),
          Row(
            spacing: 12,
            children: [
              Expanded(
                child: Text(
                  hasTmdb ? 'Bangumi + TMDB' : 'Bangumi',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.theme.typography.body.sm.copyWith(
                    color: context.theme.colors.mutedForeground,
                  ),
                ),
              ),
              FButton(
                key: const ValueKey('metadata-configure-tokens-button'),
                builder: responsiveButtonContent,
                size: .sm,
                variant: .outline,
                mainAxisSize: MainAxisSize.min,
                onPress: busy
                    ? null
                    : () => _showTokensDialog(
                        context,
                        ref,
                        kIsWeb
                            ? settings.copyWith(
                                tmdbReadAccessToken: '',
                                bangumiAccessToken: '',
                                tmdbApiBaseUrl:
                                    webSettings?.tmdbApiBaseUrl ?? '',
                                tmdbImageBaseUrl:
                                    webSettings?.tmdbImageBaseUrl ?? '',
                              )
                            : settings,
                      ),
                child: Text(l.metadataConfigureSources),
              ),
            ],
          ),
          const Divider(height: 20),
          Row(
            spacing: 12,
            children: [
              Expanded(
                child: Text(
                  l.metadataCacheSummary(stats.entities, stats.bindings),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.theme.typography.body.sm.copyWith(
                    color: context.theme.colors.mutedForeground,
                  ),
                ),
              ),
              FButton(
                key: const ValueKey('metadata-clear-cache-button'),
                builder: responsiveButtonContent,
                size: .sm,
                variant: .outline,
                mainAxisSize: MainAxisSize.min,
                onPress: busy || stats.totalRecords == 0
                    ? null
                    : () async {
                        if (kIsWeb) {
                          await ref
                              .read(gatewayMetadataSettingsProvider.notifier)
                              .clearCache();
                        } else {
                          final store = ref.read(metadataStoreProvider);
                          if (store == null) return;
                          store.clearAll();
                          ref.read(metadataScrapeQueueProvider).resetCompleted();
                        }
                        ref
                            .read(metadataCacheRevisionProvider.notifier)
                            .bump();
                        refreshHome(ref);
                      },
                child: Text(l.metadataClearCache),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _showTokensDialog(
    BuildContext context,
    WidgetRef ref,
    AppSettings current,
  ) async {
    final result = await showFDialog<
      ({
        String tmdbToken,
        String tmdbApiBaseUrl,
        String tmdbImageBaseUrl,
        String bangumiToken,
      })
    >(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      builder: (context, style, animation) => FDialog(
        constraints: const BoxConstraints(maxWidth: 480),
        animation: animation,
        builder: (context, style) => _MetadataTokensDialog(initial: current),
      ),
    );
    if (result == null) return;
    if (kIsWeb) {
      await ref
          .read(gatewayMetadataSettingsProvider.notifier)
          .updateSettings(
            tmdbReadAccessToken: result.tmdbToken.isEmpty
                ? null
                : result.tmdbToken,
            tmdbApiBaseUrl: result.tmdbApiBaseUrl,
            tmdbImageBaseUrl: result.tmdbImageBaseUrl,
            bangumiAccessToken: result.bangumiToken.isEmpty
                ? null
                : result.bangumiToken,
          );
      return;
    }
    await onUpdate(
      (s) => s.copyWith(
        tmdbReadAccessToken: result.tmdbToken,
        tmdbApiBaseUrl: result.tmdbApiBaseUrl,
        tmdbImageBaseUrl: result.tmdbImageBaseUrl,
        bangumiAccessToken: result.bangumiToken,
      ),
    );
  }
}

class _MetadataTokensDialog extends StatefulWidget {
  const _MetadataTokensDialog({required this.initial});

  final AppSettings initial;

  @override
  State<_MetadataTokensDialog> createState() => _MetadataTokensDialogState();
}

class _MetadataTokensDialogState extends State<_MetadataTokensDialog> {
  late final TextEditingController _tmdbToken;
  late final TextEditingController _tmdbApiBase;
  late final TextEditingController _tmdbImageBase;
  late final TextEditingController _bangumiToken;

  @override
  void initState() {
    super.initState();
    _tmdbToken = TextEditingController(
      text: widget.initial.tmdbReadAccessToken,
    );
    _tmdbApiBase = TextEditingController(text: widget.initial.tmdbApiBaseUrl);
    _tmdbImageBase = TextEditingController(
      text: widget.initial.tmdbImageBaseUrl,
    );
    _bangumiToken = TextEditingController(
      text: widget.initial.bangumiAccessToken,
    );
  }

  @override
  void dispose() {
    _tmdbToken.dispose();
    _tmdbApiBase.dispose();
    _tmdbImageBase.dispose();
    _bangumiToken.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l.metadataSettingsTitle,
            style: context.theme.typography.body.lg.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 16),
          FTextField.password(
            key: const ValueKey('metadata-tmdb-token-field'),
            style: serverSecretFieldStyle,
            suffixBuilder: buildServerSecretToggle,
            control: .managed(controller: _tmdbToken),
            label: Text(l.metadataTmdbToken),
            hint: l.metadataTmdbTokenPlaceholder,
          ),
          const SizedBox(height: 12),
          FTextField(
            key: const ValueKey('metadata-tmdb-api-base-field'),
            control: .managed(controller: _tmdbApiBase),
            label: Text(l.metadataTmdbApiBaseUrl),
            hint: 'https://api.themoviedb.org/3',
          ),
          const SizedBox(height: 12),
          FTextField(
            key: const ValueKey('metadata-tmdb-image-base-field'),
            control: .managed(controller: _tmdbImageBase),
            label: Text(l.metadataTmdbImageBaseUrl),
            hint: 'https://image.tmdb.org/t/p',
          ),
          const SizedBox(height: 12),
          FTextField.password(
            key: const ValueKey('metadata-bangumi-token-field'),
            style: serverSecretFieldStyle,
            suffixBuilder: buildServerSecretToggle,
            control: .managed(controller: _bangumiToken),
            label: Text(l.metadataBangumiToken),
          ),
          const SizedBox(height: 20),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            spacing: 8,
            children: [
              FButton(
                builder: responsiveButtonContent,
                variant: .outline,
                mainAxisSize: MainAxisSize.min,
                onPress: () => Navigator.of(context).pop(),
                child: Text(l.cancel),
              ),
              FButton(
                key: const ValueKey('metadata-tokens-save-button'),
                builder: responsiveButtonContent,
                mainAxisSize: MainAxisSize.min,
                onPress: () => Navigator.of(context).pop((
                  tmdbToken: _tmdbToken.text.trim(),
                  tmdbApiBaseUrl: _tmdbApiBase.text.trim(),
                  tmdbImageBaseUrl: _tmdbImageBase.text.trim(),
                  bangumiToken: _bangumiToken.text.trim(),
                )),
                child: Text(l.save),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
