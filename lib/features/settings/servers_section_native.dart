import 'dart:io';

import 'package:dio/dio.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';

import 'package:sakuga_media/data/directory_media/directory_media_client.dart';
import 'package:sakuga_media/data/local/local_media_paths.dart';

import '../../core/app_exception.dart';
import '../../data/emby/emby_auth.dart';
import '../../data/fnmovie/fnmovie_auth.dart';
import '../../data/jellyfin/jellyfin_auth.dart';
import '../../data/media_server/media_server_factory.dart';
import '../../data/media_server/server_config.dart';
import '../../data/media_server/server_probe.dart';
import '../../data/media_server/server_profile.dart';
import '../../data/media_server/server_repository.dart';
import '../../data/openlist/openlist_auth.dart';
import '../../data/ugreen/ugreen_auth.dart';
import '../../data/ugreen/ugreen_transport.dart';
import '../../shared/app_toast.dart';
import '../../shared/localization.dart';
import '../../shared/responsive_button.dart';
import '../../shared/widgets.dart';
import '../home/home_providers.dart';
import '../metadata/metadata_providers.dart';
import 'directory_library_widgets.dart';
import 'server_config_dialogs.dart';
import 'server_config_files.dart';
import 'server_secret_field.dart';
import 'server_tile.dart';
import 'server_type_field.dart';

part 'server_editor_native.dart';
part 'server_editor_native_form.dart';

final ugreenFingerprintProbeProvider =
    Provider<Future<String> Function(String)>(
      (ref) => fetchUgreenCertificateFingerprint,
    );

class ServersSection extends ConsumerStatefulWidget {
  const ServersSection({super.key});

  @override
  ConsumerState<ServersSection> createState() => _ServersSectionState();
}

class _ServersSectionState extends ConsumerState<ServersSection> {
  String? _switchingServerId;
  Object? _switchError;
  bool _transferring = false;

  bool get _busy => _switchingServerId != null || _transferring;

  Future<void> _importConfig() async {
    if (_busy) return;
    setState(() => _transferring = true);
    try {
      final bytes = await ref.read(serverConfigFilesProvider).pick();
      if (!mounted || bytes == null) return;
      final incoming = ServerConfig.decode(bytes);
      final current = await ref.read(serversProvider.future);
      if (!mounted) return;
      final preview = previewServerConfigMerge(current, incoming);
      final confirmed = await confirmServerConfigImport(context, preview);
      if (!mounted || !confirmed) return;
      final result = await ref
          .read(serversProvider.notifier)
          .importConfig(incoming);
      if (mounted) {
        notifyUser(
          context,
          context.l10n.serverImportDone(
            result.added.length,
            result.skipped.length,
          ),
        );
      }
    } on FormatException {
      if (mounted) notifyUser(context, context.l10n.serverImportInvalid);
    } catch (_) {
      if (mounted) notifyUser(context, context.l10n.serverImportError);
    } finally {
      if (mounted) setState(() => _transferring = false);
    }
  }

  Future<void> _exportConfig(BuildContext buttonContext) async {
    if (_busy) return;
    final box = buttonContext.findRenderObject() as RenderBox?;
    final origin = box == null
        ? null
        : box.localToGlobal(Offset.zero) & box.size;
    setState(() => _transferring = true);
    try {
      final includeCredentials = await chooseServerConfigExport(context);
      if (!mounted || includeCredentials == null) return;
      final servers = await ref.read(serversProvider.future);
      if (!mounted || servers.isEmpty) return;
      final bytes = ServerConfig.encode(
        servers,
        includeCredentials: includeCredentials,
      );
      final result = await ref
          .read(serverConfigFilesProvider)
          .export(bytes, sharePositionOrigin: origin);
      if (mounted && result == ServerConfigExportResult.saved) {
        notifyUser(context, context.l10n.serverExportSaved);
      }
    } catch (_) {
      if (mounted) notifyUser(context, context.l10n.serverExportError);
    } finally {
      if (mounted) setState(() => _transferring = false);
    }
  }

  Future<void> _switchServer(ServerProfile server) async {
    if (_busy) return;
    final confirmed = await confirmSwitchServer(context, server);
    if (!mounted || !confirmed || _busy) return;
    setState(() {
      _switchingServerId = server.id;
      _switchError = null;
    });
    try {
      await ref.read(serversProvider.notifier).setActive(server.id);
      if (mounted) context.go('/library');
    } catch (error) {
      if (mounted) setState(() => _switchError = error);
    } finally {
      if (mounted) setState(() => _switchingServerId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final servers = ref.watch(serversProvider);
    return Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  l.servers,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.theme.typography.body.lg.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              _headerAction(
                'add-server',
                l.addServer,
                FLucideIcons.plus,
                _busy ? null : () => _showEditor(context, ref),
              ),
              Builder(
                builder: (buttonContext) => FPopoverMenu(
                  menuAnchor: .topRight,
                  childAnchor: .bottomRight,
                  menuBuilder: (context, controller, _) => [
                    FItemGroup(
                      children: [
                        FItem(
                          key: const ValueKey('import-servers'),
                          title: Text(l.serverImport),
                          prefix: const Icon(FLucideIcons.fileUp),
                          enabled: !_busy && servers.hasValue,
                          onPress: () {
                            controller.hide();
                            _importConfig();
                          },
                        ),
                        FItem(
                          key: const ValueKey('export-servers'),
                          title: Text(l.serverExport),
                          prefix: const Icon(FLucideIcons.fileDown),
                          enabled:
                              !_busy && (servers.value?.isNotEmpty ?? false),
                          onPress: () {
                            controller.hide();
                            _exportConfig(buttonContext);
                          },
                        ),
                      ],
                    ),
                  ],
                  builder: (context, controller, _) => _headerAction(
                    'server-config-menu',
                    l.serverConfigMenu,
                    FLucideIcons.ellipsis,
                    _busy ? null : controller.toggle,
                  ),
                ),
              ),
            ],
          ),
          if (_switchError != null) ...[
            const SizedBox(height: 16),
            ErrorNotice(_switchError!),
          ],
          const SizedBox(height: 16),
          servers.when(
            data: (items) => items.isEmpty
                ? EmptyNotice(
                    l.noServers,
                    child: FButton(
                      builder: responsiveButtonContent,
                      mainAxisSize: MainAxisSize.min,
                      onPress: _busy ? null : () => _showEditor(context, ref),
                      child: Text(l.addServer),
                    ),
                  )
                : ServerTileList(
                    itemCount: items.length,
                    itemBuilder: (context, index) {
                      final server = items[index];
                      return ServerTile(
                        key: ValueKey(server.id),
                        server: server,
                        active: server.id == items.first.id,
                        switching: server.id == _switchingServerId,
                        onSwitch: _busy ? null : () => _switchServer(server),
                        onEdit: _busy
                            ? null
                            : () => _showEditor(context, ref, server: server),
                        onDelete: _busy
                            ? null
                            : () => _confirmDelete(context, ref, server),
                      );
                    },
                  ),
            loading: () => const LoadingNotice(),
            error: (error, _) => ErrorNotice(
              error,
              onRetry: () => ref.invalidate(serversProvider),
            ),
          ),
        ],
      ),
    );
  }

  Widget _headerAction(
    String key,
    String label,
    IconData icon,
    VoidCallback? onPress,
  ) => FTooltip(
    tipBuilder: (context, controller) => Text(label),
    child: FButton.icon(
      key: ValueKey(key),
      variant: .ghost,
      onPress: onPress,
      semanticsLabel: label,
      child: Icon(icon),
    ),
  );

  Future<void> _showEditor(
    BuildContext context,
    WidgetRef ref, {
    ServerProfile? server,
  }) => showFDialog<void>(
    context: context,
    useRootNavigator: true,
    useSafeArea: true,
    builder: (context, style, animation) => FDialog(
      animation: animation,
      builder: (context, style) => _ServerEditor(server: server),
    ),
  );

  Future<void> _confirmDelete(
    BuildContext context,
    WidgetRef ref,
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
                l.deleteServer,
                style: context.theme.typography.body.lg.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              Text(l.deleteServerBody),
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
                    builder: responsiveButtonContent,
                    mainAxisSize: MainAxisSize.min,
                    variant: .destructive,
                    onPress: () => Navigator.of(context).pop(true),
                    child: Text(l.delete),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (confirmed == true) {
      await ref.read(serversProvider.notifier).remove(server.id);
      if (server.type.supportsDirectoryMetadata) {
        ref.read(metadataStoreProvider)?.clearServer(server.id);
        ref
            .read(metadataScrapeQueueProvider)
            .resetCompletedForServer(server.id);
        ref.read(metadataCacheRevisionProvider.notifier).bump();
      }
    }
  }
}
