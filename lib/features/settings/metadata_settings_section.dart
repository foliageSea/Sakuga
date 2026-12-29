import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sakuga_media/data/metadata/metadata_http.dart';
import 'package:sakuga_media/data/metadata/metadata_models.dart';
import 'package:sakuga_media/data/metadata/metadata_probe.dart';
import 'package:sakuga_media/data/metadata/metadata_proxy.dart';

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

    final hasTmdb = kIsWeb
        ? (webSettings?.hasTmdbToken ?? false)
        : settings.tmdbReadAccessToken.trim().isNotEmpty;
    final stats = kIsWeb
        ? (webSettings?.stats ?? MetadataCacheStats.empty)
        : ref.watch(metadataCacheStatsProvider);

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
                                metadataProxyUrl: webSettings?.proxyUrl ?? '',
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
                          ref
                              .read(metadataScrapeQueueProvider)
                              .resetCompleted();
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
        String proxyUrl,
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
            proxyUrl: result.proxyUrl,
          );
      return;
    }
    await onUpdate(
      (s) => s.copyWith(
        tmdbReadAccessToken: result.tmdbToken,
        tmdbApiBaseUrl: result.tmdbApiBaseUrl,
        tmdbImageBaseUrl: result.tmdbImageBaseUrl,
        bangumiAccessToken: result.bangumiToken,
        metadataProxyUrl: result.proxyUrl,
      ),
    );
  }
}

class _MetadataTokensDialog extends ConsumerStatefulWidget {
  const _MetadataTokensDialog({required this.initial});

  final AppSettings initial;

  @override
  ConsumerState<_MetadataTokensDialog> createState() =>
      _MetadataTokensDialogState();
}

class _MetadataTokensDialogState extends ConsumerState<_MetadataTokensDialog> {
  late final TextEditingController _tmdbToken;
  late final TextEditingController _tmdbApiBase;
  late final TextEditingController _tmdbImageBase;
  late final TextEditingController _bangumiToken;
  late final TextEditingController _proxyUrl;
  String? _proxyError;
  bool _testing = false;
  MetadataConnectionTestResult? _testResult;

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
    _proxyUrl = TextEditingController(text: widget.initial.metadataProxyUrl);
    for (final c in [_tmdbToken, _tmdbApiBase, _bangumiToken, _proxyUrl]) {
      c.addListener(() {
        if (_proxyError != null || _testResult != null) {
          setState(() {
            _proxyError = null;
            _testResult = null;
          });
        }
      });
    }
  }

  @override
  void dispose() {
    _tmdbToken.dispose();
    _tmdbApiBase.dispose();
    _tmdbImageBase.dispose();
    _bangumiToken.dispose();
    _proxyUrl.dispose();
    super.dispose();
  }

  String? _parseProxyOrReport() {
    final rawProxy = _proxyUrl.text.trim();
    if (rawProxy.isEmpty) return '';
    try {
      return parseMetadataProxyUrl(rawProxy)!.normalizedUrl;
    } on FormatException {
      setState(() {
        _proxyError = context.l10n.metadataProxyUrlInvalid;
        _testResult = null;
      });
      return null;
    }
  }

  Future<void> _testConnection() async {
    if (_testing) return;
    final normalizedProxy = _parseProxyOrReport();
    if (normalizedProxy == null) return;
    setState(() {
      _testing = true;
      _proxyError = null;
      _testResult = null;
    });
    try {
      final MetadataConnectionTestResult result;
      if (kIsWeb) {
        result = await ref
            .read(gatewayMetadataClientProvider)
            .testConnection(
              tmdbReadAccessToken: _tmdbToken.text.trim().isEmpty
                  ? null
                  : _tmdbToken.text.trim(),
              tmdbApiBaseUrl: _tmdbApiBase.text.trim(),
              bangumiAccessToken: _bangumiToken.text.trim().isEmpty
                  ? null
                  : _bangumiToken.text.trim(),
              proxyUrl: normalizedProxy,
            );
      } else {
        final dio = createMetadataDio(proxyUrl: normalizedProxy);
        try {
          result = await probeMetadataConnection(
            bangumiDio: dio,
            bangumiAccessToken: _bangumiToken.text.trim(),
            tmdbReadAccessToken: _tmdbToken.text.trim(),
            tmdbApiBaseUrl: _tmdbApiBase.text.trim(),
          );
        } finally {
          dio.close(force: true);
        }
      }
      if (!mounted) return;
      setState(() => _testResult = result);
    } catch (_) {
      if (!mounted) return;
      setState(
        () => _testResult = const MetadataConnectionTestResult(
          bangumiOk: false,
          latencyMs: 0,
        ),
      );
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  void _save() {
    final normalizedProxy = _parseProxyOrReport();
    if (normalizedProxy == null) return;
    Navigator.of(context).pop((
      tmdbToken: _tmdbToken.text.trim(),
      tmdbApiBaseUrl: _tmdbApiBase.text.trim(),
      tmdbImageBaseUrl: _tmdbImageBase.text.trim(),
      bangumiToken: _bangumiToken.text.trim(),
      proxyUrl: normalizedProxy,
    ));
  }

  String _formatTestResult(BuildContext context, MetadataConnectionTestResult r) {
    final l = context.l10n;
    final prefix = r.ok ? l.metadataTestSuccess : l.metadataTestFailed;
    final parts = <String>[
      'Bangumi ${r.bangumiOk ? '✓' : '✗'}',
      if (r.tmdbOk != null) 'TMDB ${r.tmdbOk! ? '✓' : '✗'}',
      if (r.latencyMs > 0) '${r.latencyMs} ms',
    ];
    return '$prefix · ${parts.join(' · ')}';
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
          const SizedBox(height: 12),
          FTextField(
            key: const ValueKey('metadata-proxy-url-field'),
            control: .managed(controller: _proxyUrl),
            label: Text(l.metadataProxyUrl),
            hint: 'http://127.0.0.1:7890',
            description: Text(l.metadataProxyUrlHint),
          ),
          if (_proxyError != null) ...[
            const SizedBox(height: 6),
            Text(
              _proxyError!,
              style: context.theme.typography.body.xs.copyWith(
                color: context.theme.colors.destructive,
              ),
            ),
          ],
          if (_testResult case final res?) ...[
            const SizedBox(height: 8),
            Text(
              _formatTestResult(context, res),
              key: const ValueKey('metadata-test-result'),
              style: context.theme.typography.body.xs.copyWith(
                color: res.ok
                    ? const Color(0xFF22C55E)
                    : context.theme.colors.destructive,
              ),
            ),
          ],
          const SizedBox(height: 20),
          Row(
            spacing: 8,
            children: [
              LoadingButton(
                key: const ValueKey('metadata-test-connection-button'),
                loading: _testing,
                variant: .outline,
                onPress: _testConnection,
                child: Text(l.testConnection),
              ),
              const Spacer(),
              FButton(
                builder: responsiveButtonContent,
                variant: .outline,
                mainAxisSize: MainAxisSize.min,
                onPress: _testing ? null : () => Navigator.of(context).pop(),
                child: Text(l.cancel),
              ),
              FButton(
                key: const ValueKey('metadata-tokens-save-button'),
                builder: responsiveButtonContent,
                mainAxisSize: MainAxisSize.min,
                onPress: _testing ? null : _save,
                child: Text(l.save),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
