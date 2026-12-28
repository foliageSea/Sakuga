import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';
import 'package:sakuga_media/data/local/local_media_paths.dart';

import '../../data/gateway/gateway_api.dart';
import '../../data/gateway/gateway_metadata.dart';
import '../../data/gateway/gateway_servers.dart';
import '../../data/media_server/media_models.dart';
import '../../data/media_server/server_config.dart';
import '../../data/media_server/server_profile.dart';
import '../../data/media_server/server_repository.dart';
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

part 'server_editor_web.dart';
part 'server_editor_web_form.dart';

Future<bool> _authorizeServerOrigin(
  BuildContext context,
  GatewayServerDirectory directory, {
  required String baseUrl,
  required MediaServerType type,
  bool Function()? isActive,
}) async {
  final origin = await directory.authorize(baseUrl: baseUrl, type: type);
  if (!context.mounted || (isActive != null && !isActive())) return false;
  if (origin == null) return true;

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
          mainAxisSize: .min,
          crossAxisAlignment: .stretch,
          spacing: 12,
          children: [
            Text(
              l.webAuthorizeOriginTitle,
              style: context.theme.typography.body.lg.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            Text(l.webAuthorizeOriginBody),
            Text(
              origin,
              textDirection: TextDirection.ltr,
              style: const TextStyle(fontFamily: 'monospace'),
            ),
            Wrap(
              alignment: .end,
              spacing: 8,
              runSpacing: 8,
              children: [
                FButton(
                  key: const ValueKey('cancel-server-origin'),
                  variant: .ghost,
                  mainAxisSize: .min,
                  builder: responsiveButtonContent,
                  onPress: () => Navigator.of(context).pop(false),
                  child: Text(l.cancel),
                ),
                FButton(
                  key: const ValueKey('confirm-server-origin'),
                  mainAxisSize: .min,
                  builder: responsiveButtonContent,
                  onPress: () => Navigator.of(context).pop(true),
                  child: Text(l.webAuthorizeOriginAllow),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
  if (confirmed != true ||
      !context.mounted ||
      (isActive != null && !isActive())) {
    return false;
  }
  await directory.authorize(
    baseUrl: baseUrl,
    type: type,
    confirmedOrigin: origin,
  );
  return true;
}

class ServersSection extends ConsumerStatefulWidget {
  const ServersSection({super.key});

  @override
  ConsumerState<ServersSection> createState() => _ServersSectionState();
}

class _ServersSectionState extends ConsumerState<ServersSection> {
  bool _busy = false;
  Object? _error;

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (error) {
      if (mounted) {
        if (error is GatewayFailure && error.code == 'conflict') {
          ref.invalidate(serversProvider);
        }
        setState(() => _error = error);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _importConfig() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final bytes = await ref.read(serverConfigFilesProvider).pick();
      if (!mounted || bytes == null) return;
      final incoming = ServerConfig.decode(bytes);
      final current = await ref.read(serversProvider.future);
      if (!mounted) return;
      final directory = ref.read(gatewayServerDirectoryProvider);
      final preview = directory.previewImport(current, incoming);
      final confirmed = await confirmServerConfigImport(context, preview);
      if (!mounted || !confirmed) return;
      final seenOrigins = <String>{};
      for (final server in preview.added) {
        final uri = Uri.parse(server.baseUrl);
        final key = '${uri.scheme}://${uri.host}:${uri.port}';
        if (!seenOrigins.add(key)) continue;
        final authorized = await _authorizeServerOrigin(
          context,
          directory,
          baseUrl: server.baseUrl,
          type: server.type,
        );
        if (!mounted || !authorized) return;
      }
      final result = await directory.importConfig(bytes);
      if (!mounted) return;
      ref.invalidate(serversProvider);
      notifyUser(
        context,
        context.l10n.serverImportDone(result.added, result.skipped),
      );
    } on FormatException {
      if (mounted) notifyUser(context, context.l10n.serverImportInvalid);
    } on GatewayFailure catch (error) {
      if (!mounted) return;
      final l = context.l10n;
      notifyUser(
        context,
        switch (error.code) {
          'forbidden' => l.webConnectionNotAllowed,
          'rateLimited' => l.webSignInRateLimited,
          'invalidData' => l.serverImportInvalid,
          _ => l.serverImportError,
        },
      );
    } catch (_) {
      if (mounted) notifyUser(context, context.l10n.serverImportError);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _exportConfig() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final includeCredentials = await chooseServerConfigExport(context);
      if (!mounted || includeCredentials == null) return;
      final servers = await ref.read(serversProvider.future);
      if (!mounted || servers.isEmpty) return;
      final bytes = await ref
          .read(gatewayServerDirectoryProvider)
          .exportConfig(includeCredentials: includeCredentials);
      if (!mounted) return;
      final result = await ref.read(serverConfigFilesProvider).export(bytes);
      if (mounted && result == ServerConfigExportResult.saved) {
        notifyUser(context, context.l10n.serverExportSaved);
      }
    } catch (_) {
      if (mounted) notifyUser(context, context.l10n.serverExportError);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  GatewayServerRecord _recordFor(ServerProfile server) =>
      ref.read(gatewayServerDirectoryProvider).recordFor(server.id) ??
      (throw const GatewayFailure('conflict'));

  Future<void> _editor([ServerProfile? server]) => _run(() async {
    final original = server == null ? null : _recordFor(server);
    final saved = await showFDialog<bool>(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      builder: (context, style, animation) => FDialog(
        animation: animation,
        builder: (_, _) => _GatewayEditor(existing: original),
      ),
    );
    if (mounted && saved == true) ref.invalidate(serversProvider);
  });

  Future<void> _authorizeOrigin(ServerProfile server) => _run(() async {
    final authorized = await _authorizeServerOrigin(
      context,
      ref.read(gatewayServerDirectoryProvider),
      baseUrl: server.baseUrl,
      type: server.type,
    );
    if (authorized && mounted) {
      ref.invalidate(serversProvider);
    }
  });

  Future<void> _switch(ServerProfile server) async {
    if (_busy) return;
    final confirmed = await confirmSwitchServer(context, server);
    if (!mounted || !confirmed) return;
    await _run(() async {
      await ref.read(serversProvider.notifier).setActive(server.id);
      if (mounted) context.go('/library');
    });
  }

  Future<void> _remove(ServerProfile server) => _run(() async {
    final record = _recordFor(server);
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
                    variant: .ghost,
                    mainAxisSize: .min,
                    builder: responsiveButtonContent,
                    onPress: () => Navigator.of(context).pop(false),
                    child: Text(l.cancel),
                  ),
                  FButton(
                    variant: .destructive,
                    mainAxisSize: .min,
                    builder: responsiveButtonContent,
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
    if (confirmed != true || !mounted) return;
    await ref.read(gatewayServerDirectoryProvider).remove(record);
    if (mounted) ref.invalidate(serversProvider);
  });

  String _failure(BuildContext context, Object error) => switch (error) {
    GatewayFailure(code: 'conflict') => context.l10n.webServerConflict,
    _ => failureMessage(context, error),
  };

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
              FTooltip(
                tipBuilder: (_, _) => Text(l.addServer),
                child: FButton.icon(
                  key: const ValueKey('add-server'),
                  variant: .ghost,
                  onPress: _busy ? null : () => _editor(),
                  semanticsLabel: l.addServer,
                  child: const Icon(FLucideIcons.plus),
                ),
              ),
              FPopoverMenu(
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
                          _exportConfig();
                        },
                      ),
                    ],
                  ),
                ],
                builder: (context, controller, _) => FTooltip(
                  tipBuilder: (_, _) => Text(l.serverConfigMenu),
                  child: FButton.icon(
                    key: const ValueKey('server-config-menu'),
                    variant: .ghost,
                    onPress: _busy ? null : controller.toggle,
                    semanticsLabel: l.serverConfigMenu,
                    child: const Icon(FLucideIcons.ellipsis),
                  ),
                ),
              ),
            ],
          ),
          if (_error case final error?) ...[
            const SizedBox(height: 12),
            Text(
              _failure(context, error),
              style: TextStyle(color: context.theme.colors.error),
            ),
          ],
          const SizedBox(height: 16),
          servers.when(
            loading: () => const LoadingNotice(),
            error: (error, _) => ErrorNotice(
              error,
              onRetry: () => ref.invalidate(serversProvider),
            ),
            data: (items) => items.isEmpty
                ? EmptyNotice(
                    l.noServers,
                    child: FButton(
                      mainAxisSize: .min,
                      builder: responsiveButtonContent,
                      onPress: _busy ? null : () => _editor(),
                      child: Text(l.addServer),
                    ),
                  )
                : ServerTileList(
                    itemCount: items.length,
                    itemBuilder: (context, index) {
                      final server = items[index];
                      final needsOriginAuth =
                          ref
                              .read(gatewayServerDirectoryProvider)
                              .recordFor(server.id)
                              ?.needsOriginAuthorization ==
                          true;
                      return ServerTile(
                        key: ValueKey(server.id),
                        server: server,
                        active: server.id == items.first.id,
                        switching: false,
                        showAuthorizeOrigin: needsOriginAuth,
                        onAuthorizeOrigin: _busy
                            ? null
                            : () => _authorizeOrigin(server),
                        onSwitch: _busy ? null : () => _switch(server),
                        onEdit: _busy ? null : () => _editor(server),
                        onDelete: _busy ? null : () => _remove(server),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
