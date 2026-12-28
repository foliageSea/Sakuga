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

class _GatewayEditor extends ConsumerStatefulWidget {
  const _GatewayEditor({this.existing});

  final GatewayServerRecord? existing;

  @override
  ConsumerState<_GatewayEditor> createState() => _GatewayEditorState();
}

class _GatewayEditorState extends ConsumerState<_GatewayEditor> {
  late final _name = TextEditingController(text: widget.existing?.profile.name);
  late final _url = TextEditingController(
    text: widget.existing?.profile.baseUrl,
  );
  late final _username = TextEditingController(
    text: widget.existing?.profile.username,
  );
  late final _fingerprint = TextEditingController(
    text: widget.existing?.profile.certificateFingerprint,
  );
  final _password = TextEditingController();
  final _apiKey = TextEditingController();
  late MediaServerType _type =
      widget.existing?.profile.type ?? MediaServerType.jellyfin;
  late bool _account = widget.existing?.accountMode ?? true;
  late WebDavMetadataMode _webDavMetadataMode =
      widget.existing?.profile.webDavMetadataMode ?? WebDavMetadataMode.off;
  late List<DirectoryLibrary> _directoryLibraries = List<DirectoryLibrary>.of(
    widget.existing?.profile.directoryLibraries ?? const [],
  );
  late List<MediaUser> _users = <MediaUser>[
    if (widget.existing
        case GatewayServerRecord(accountMode: false, :final profile)
        when profile.userId.isNotEmpty)
      MediaUser(
        id: profile.userId,
        name: profile.username.isEmpty ? profile.userId : profile.username,
      ),
  ];
  late String? _userId = _users.firstOrNull?.id;
  bool _busy = false;
  bool _pickingDirectories = false;
  bool _relogin = false;
  bool _localRootsLoaded = false;
  bool _localRootsEnabled = false;
  List<String> _localRoots = const [];
  String? _error;
  FToasterEntry? _testToast;

  bool get _isLocal => _type == MediaServerType.local;

  @override
  void dispose() {
    for (final controller in [
      _name,
      _url,
      _username,
      _password,
      _apiKey,
      _fingerprint,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  void _clearTest({bool users = false}) {
    _testToast?.dismiss();
    _error = null;
    if (users) {
      _users = [];
      _userId = null;
    }
  }

  void _showTestToast(String message, {bool failed = false}) {
    _testToast = showAppToast(
      context,
      message,
      type: failed ? .error : .success,
      messageKey: ValueKey(failed ? 'server-test-error' : 'server-test-result'),
    );
  }

  void _reportFailure(String message, {required bool save}) {
    setState(() => _error = save ? message : null);
    if (!save) _showTestToast(message, failed: true);
  }

  @override
  void initState() {
    super.initState();
    for (final controller in [
      _url,
      _username,
      _password,
      _apiKey,
      _fingerprint,
    ]) {
      var lastText = controller.text;
      controller.addListener(() {
        if (controller.text == lastText) return;
        lastText = controller.text;
        setState(() => _clearTest(users: true));
      });
    }
    if (_isLocal) {
      _loadLocalRoots();
    }
  }

  Future<void> _loadLocalRoots() async {
    if (_localRootsLoaded) return;
    try {
      final info = await ref
          .read(gatewayServerDirectoryProvider)
          .fetchLocalRoots();
      if (!mounted) return;
      setState(() {
        _localRootsLoaded = true;
        _localRootsEnabled = info.enabled;
        _localRoots = info.roots;
        if (_isLocal && _url.text.trim().isEmpty && info.roots.isNotEmpty) {
          _url.text = info.roots.first;
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _localRootsLoaded = true;
        _localRootsEnabled = false;
      });
    }
  }

  String _failure(Object error) {
    final l = context.l10n;
    return switch (error) {
      GatewayFailure(code: 'forbidden') => l.webConnectionNotAllowed,
      GatewayFailure(code: 'certificate') => l.ugreenCertificateError,
      GatewayFailure(code: 'conflict') => l.webServerConflict,
      GatewayFailure(code: 'auth') => l.serverLoginRequired,
      GatewayFailure(code: 'rateLimited') => l.webSignInRateLimited,
      _ => failureMessage(context, error),
    };
  }

  GatewayServerDraft? _draft({required bool save}) {
    final l = context.l10n;
    final original = widget.existing;
    final name = _name.text.trim();
    final address = _url.text.trim();
    final username = _isLocal ? '' : (_account ? _username.text.trim() : '');
    final fingerprint = _type == MediaServerType.ugreen
        ? _fingerprint.text.trim()
        : null;
    String? error;
    if (_isLocal && _localRootsLoaded && !_localRootsEnabled) {
      error = l.serverLocalGatewayDisabled;
    } else if (save && name.isEmpty) {
      error = l.serverNameRequired;
    } else if (address.isEmpty) {
      error = l.serverUrlInvalid;
    } else if (!_isLocal &&
        _account &&
        !_type.allowsAnonymousAccount &&
        username.isEmpty) {
      error = l.serverUsernameRequired;
    } else if (save &&
        !_account &&
        _type == MediaServerType.jellyfin &&
        _userId == null) {
      error = l.webTestForUsers;
    } else if (!_account &&
        _type == MediaServerType.openlist &&
        _apiKey.text.trim().isEmpty &&
        (original == null ||
            original.profile.type != MediaServerType.openlist ||
            original.accountMode)) {
      error = l.serverLoginRequired;
    }
    if (error != null) {
      _reportFailure(error, save: save);
      return null;
    }
    final sameIdentity =
        original != null &&
        original.profile.type == _type &&
        original.accountMode == _account &&
        original.profile.baseUrl == address &&
        (!_account || original.profile.username == username) &&
        (fingerprint == null ||
            original.profile.certificateFingerprint == fingerprint);
    return GatewayServerDraft(
      name: name,
      baseUrl: address,
      username: username,
      type: _type,
      accountMode: _account,
      fingerprint: fingerprint,
      webDavMetadataMode: _type.supportsDirectoryMetadata
          ? _webDavMetadataMode
          : WebDavMetadataMode.off,
      directoryLibraries: _type.supportsDirectoryBrowsing
          ? _directoryLibraries
          : const [],
      password: !_isLocal &&
              _account &&
              (!sameIdentity || _relogin || _password.text.isNotEmpty)
          ? _password.text
          : null,
      apiKey: !_account && _apiKey.text.trim().isNotEmpty
          ? _apiKey.text.trim()
          : null,
      userId: _account ? null : _userId,
    );
  }

  // Mounted alone is not enough: a dismissed editor can stay mounted during
  // its exit animation. Do not advance the handshake from that route.
  bool get _editorIsCurrent => ModalRoute.of(context)?.isCurrent == true;

  Future<bool> _authorize(
    GatewayServerDirectory directory, {
    required String baseUrl,
    required MediaServerType type,
  }) => type == MediaServerType.local
      ? Future.value(true)
      : _authorizeServerOrigin(
          context,
          directory,
          baseUrl: baseUrl,
          type: type,
          isActive: () => _editorIsCurrent,
        );

  Future<void> _pickDirectories() async {
    if (_busy || !_type.supportsDirectoryBrowsing) return;
    _testToast?.dismiss();
    final draft = _draft(save: false);
    if (draft == null) return;
    final directory = ref.read(gatewayServerDirectoryProvider);
    setState(() {
      _busy = true;
      _pickingDirectories = true;
      _clearTest();
    });
    try {
      final authorized = await _authorize(
        directory,
        baseUrl: draft.baseUrl,
        type: draft.type,
      );
      if (!mounted || !authorized || !_editorIsCurrent) return;
      setState(() => _pickingDirectories = false);
      final selected = await showDirectoryPickerDialog(
        context,
        initialSelection: _directoryLibraries,
        listDirectory: (path) => directory.listDraftDirectories(
          draft,
          path: path,
          existing: widget.existing,
        ),
      );
      if (selected != null && mounted && _editorIsCurrent) {
        setState(() {
          _directoryLibraries = selected;
          _error = null;
        });
      }
    } catch (error) {
      if (mounted) {
        if (error is GatewayFailure && error.code == 'conflict') {
          ref.invalidate(serversProvider);
        }
        setState(() => _error = _failure(error));
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _pickingDirectories = false;
        });
      }
    }
  }

  Future<void> _submit({required bool save}) async {
    if (_busy) return;
    _testToast?.dismiss();
    final draft = _draft(save: save);
    if (draft == null) return;
    final directory = ref.read(gatewayServerDirectoryProvider);
    setState(() {
      _busy = true;
      _clearTest();
    });
    try {
      final authorized = await _authorize(
        directory,
        baseUrl: draft.baseUrl,
        type: draft.type,
      );
      if (!mounted || !authorized || !_editorIsCurrent) return;
      if (save) {
        await directory.save(draft, existing: widget.existing);
        if (mounted && _editorIsCurrent) Navigator.of(context).pop(true);
      } else {
        final users = await directory.test(draft, existing: widget.existing);
        if (!mounted || !_editorIsCurrent) return;
        setState(() {
          if (!draft.accountMode && draft.type == MediaServerType.jellyfin) {
            _users = users;
            // Never silently bind a powerful API key to the first (often
            // administrator) account returned by Jellyfin.
            if (!users.any((user) => user.id == _userId)) _userId = null;
          }
        });
        _showTestToast(context.l10n.connectedServer);
      }
    } catch (error) {
      if (mounted) {
        if (error is GatewayFailure && error.code == 'conflict') {
          ref.invalidate(serversProvider);
        }
        if (!save && !_editorIsCurrent) return;
        _reportFailure(_failure(error), save: save);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _readFingerprint() async {
    final baseUrl = _url.text.trim();
    final type = _type;
    if (_busy || type != MediaServerType.ugreen || baseUrl.isEmpty) return;
    final directory = ref.read(gatewayServerDirectoryProvider);
    setState(() {
      _busy = true;
      _clearTest();
    });
    try {
      final authorized = await _authorize(
        directory,
        baseUrl: baseUrl,
        type: type,
      );
      if (!mounted || !authorized || !_editorIsCurrent) return;
      final fingerprint = await directory.fingerprint(baseUrl);
      if (!mounted || !_editorIsCurrent) return;
      final l = context.l10n;
      final verified = await showFDialog<bool>(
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
              spacing: 12,
              children: [
                Text(
                  l.ugreenFingerprintTitle,
                  style: context.theme.typography.body.lg.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(l.ugreenFingerprintUnverified),
                Text(
                  fingerprint,
                  style: const TextStyle(fontFamily: 'monospace'),
                ),
                Wrap(
                  alignment: .end,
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
                      mainAxisSize: .min,
                      builder: responsiveButtonContent,
                      onPress: () => Navigator.of(context).pop(true),
                      child: Text(l.ugreenFingerprintUse),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
      if (mounted && verified == true) _fingerprint.text = fingerprint;
    } catch (error) {
      if (mounted) setState(() => _error = _failure(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                flex: 2,
                child: Text(
                  widget.existing == null ? l.addServer : l.editServer,
                  style: context.theme.typography.body.lg.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Flexible(
                child: FButton(
                  key: const ValueKey('test-server'),
                  builder: responsiveButtonContent,
                  mainAxisSize: MainAxisSize.min,
                  variant: .outline,
                  onPress: _busy ? null : () => _submit(save: false),
                  child: Text(l.testConnection),
                ),
              ),
            ],
          ),
        ),
        Flexible(
          child: SingleChildScrollView(
            key: const ValueKey('server-editor-scroll'),
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 12,
              children: [
                ServerTypeField(
                  value: _type,
                  onChanged: _busy
                      ? null
                      : (type) {
                          if (_busy || type == _type) return;
                          _password.clear();
                          _apiKey.clear();
                          _fingerprint.clear();
                          setState(() {
                            _type = type;
                            _account = true;
                            _directoryLibraries = const [];
                            if (type == MediaServerType.local) {
                              if (!_localRootsLoaded) {
                                _loadLocalRoots();
                              } else if (_url.text.trim().isEmpty &&
                                  _localRoots.isNotEmpty) {
                                _url.text = _localRoots.first;
                              }
                            }
                            _clearTest(users: true);
                          });
                        },
                ),
                if (_type.supportsApiKeyAuth)
                  FSelect<bool>.rich(
                    key: const ValueKey('server-auth-method'),
                    label: Text(l.serverAuthMethod),
                    enabled: !_busy,
                    format: (account) => account
                        ? l.serverAccountPassword
                        : (_type == MediaServerType.openlist
                              ? l.openlistToken
                              : l.apiKey),
                    control: .lifted(
                      value: _account,
                      onChange: (value) {
                        if (value == null || value == _account) return;
                        _password.clear();
                        _apiKey.clear();
                        setState(() {
                          _account = value;
                          _clearTest(users: true);
                        });
                      },
                    ),
                    children: [
                      FSelectItem(
                        title: Text(l.serverAccountPassword),
                        value: true,
                      ),
                      FSelectItem(
                        title: Text(
                          _type == MediaServerType.openlist
                              ? l.openlistToken
                              : l.apiKey,
                        ),
                        value: false,
                      ),
                    ],
                  ),
                FTextField(
                  key: const ValueKey('server-name'),
                  enabled: !_busy,
                  control: .managed(controller: _name),
                  label: Text(l.serverName),
                ),
                if (_isLocal) ...[
                  if (_localRootsLoaded && !_localRootsEnabled)
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0x22F59E0B),
                        border: Border.all(
                          color: const Color(0x66F59E0B),
                        ),
                        borderRadius: context.theme.style.borderRadius.md,
                      ),
                      child: Text(
                        l.serverLocalGatewayDisabled,
                        style: context.theme.typography.body.sm,
                      ),
                    )
                  else ...[
                    FTextField(
                      key: const ValueKey('server-url'),
                      enabled: !_busy,
                      control: .managed(controller: _url),
                      label: Text(l.serverLocalPathLabel),
                      hint: _localRoots.isNotEmpty
                          ? _localRoots.first
                          : l.serverLocalPathHint,
                    ),
                    if (_localRoots.isNotEmpty) ...[
                      Text(
                        l.serverLocalGatewayRootsLabel,
                        style: context.theme.typography.body.xs.copyWith(
                          color: context.theme.colors.mutedForeground,
                        ),
                      ),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final root in _localRoots)
                            FButton(
                              variant: _url.text.trim() == root
                                  ? .secondary
                                  : .outline,
                              size: .sm,
                              mainAxisSize: MainAxisSize.min,
                              onPress: _busy
                                  ? null
                                  : () {
                                      setState(() {
                                        _url.text = root;
                                        if (_name.text.trim().isEmpty) {
                                          _name.text =
                                              localMountDefaultName(root);
                                        }
                                        _clearTest();
                                      });
                                    },
                              child: Text(root),
                            ),
                        ],
                      ),
                    ],
                    Text(
                      l.serverLocalGatewayHint,
                      style: context.theme.typography.body.xs.copyWith(
                        color: context.theme.colors.mutedForeground,
                      ),
                    ),
                  ],
                ] else ...[
                  FTextField(
                    key: const ValueKey('server-url'),
                    enabled: !_busy,
                    control: .managed(controller: _url),
                    label: Text(l.serverUrl),
                    keyboardType: TextInputType.url,
                    hint: switch (_type) {
                      MediaServerType.ugreen => 'https://nas:9443',
                      MediaServerType.webdav => 'http://nas:5244/dav',
                      MediaServerType.openlist => 'http://nas:5244',
                      _ => 'http://nas:8096',
                    },
                  ),
                  if (_account) ...[
                    FTextField(
                      key: const ValueKey('server-username'),
                      enabled: !_busy,
                      control: .managed(controller: _username),
                      label: Text(l.serverUsername),
                    ),
                    FTextField.password(
                      style: serverSecretFieldStyle,
                      suffixBuilder: buildServerSecretToggle,
                      key: const ValueKey('server-password'),
                      enabled: !_busy,
                      control: .managed(controller: _password),
                      label: Text(l.serverPassword),
                    ),
                    if (widget.existing != null)
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        excludeFromSemantics: true,
                        onTap: _busy
                            ? null
                            : () => setState(() {
                                _relogin = !_relogin;
                                _clearTest();
                              }),
                        child: Row(
                          spacing: 12,
                          children: [
                            Expanded(
                              child: ExcludeSemantics(
                                child: Text(
                                  l.ugreenRelogin,
                                  style: context.theme.typography.body.sm,
                                ),
                              ),
                            ),
                            Transform.scale(
                              scale: 0.75,
                              alignment: AlignmentDirectional.centerEnd,
                              child: FSwitch(
                                semanticsLabel: l.ugreenRelogin,
                                value: _relogin,
                                enabled: !_busy,
                                onChange: (value) => setState(() {
                                  _relogin = value;
                                  _clearTest();
                                }),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ] else ...[
                    FTextField.password(
                      style: serverSecretFieldStyle,
                      suffixBuilder: buildServerSecretToggle,
                      key: const ValueKey('server-api-key'),
                      enabled: !_busy,
                      control: .managed(controller: _apiKey),
                      label: Text(
                        _type == MediaServerType.openlist
                            ? l.openlistToken
                            : l.apiKey,
                      ),
                    ),
                    if (_type != MediaServerType.openlist && _users.isNotEmpty)
                      FSelect<String>.rich(
                        key: const ValueKey('gateway-media-user'),
                        label: Text(l.webSelectMediaUser),
                        enabled: !_busy,
                        format: (id) => _users
                            .firstWhere(
                              (user) => user.id == id,
                              orElse: () => MediaUser(id: id, name: id),
                            )
                            .name,
                        control: .lifted(
                          value: _userId,
                          onChange: (id) {
                            if (id != null) setState(() => _userId = id);
                          },
                        ),
                        children: [
                          for (final user in _users)
                            FSelectItem(title: Text(user.name), value: user.id),
                        ],
                      ),
                  ],
                ],
                if (_type.supportsDirectoryMetadata) ...[
                  DirectoryLibrariesSection(
                    libraries: _directoryLibraries,
                    enabled: !_busy,
                    loading: _pickingDirectories,
                    onSelectDirectories: _busy ? null : _pickDirectories,
                    onChanged: (updated) =>
                        setState(() => _directoryLibraries = updated),
                  ),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    excludeFromSemantics: true,
                    onTap: _busy
                        ? null
                        : () => setState(() {
                            _webDavMetadataMode =
                                _webDavMetadataMode == WebDavMetadataMode.off
                                ? WebDavMetadataMode.auto
                                : WebDavMetadataMode.off;
                          }),
                    child: Row(
                      spacing: 12,
                      children: [
                        Expanded(
                          child: ExcludeSemantics(
                            child: Text(
                              l.metadataScrapingEnable,
                              style: context.theme.typography.body.sm,
                            ),
                          ),
                        ),
                        Transform.scale(
                          scale: 0.75,
                          alignment: AlignmentDirectional.centerEnd,
                          child: FSwitch(
                            key: const ValueKey('webdav-metadata-switch'),
                            semanticsLabel: l.metadataScrapingEnable,
                            enabled: !_busy,
                            value:
                                _webDavMetadataMode != WebDavMetadataMode.off,
                            onChange: (value) => setState(() {
                              _webDavMetadataMode = value
                                  ? WebDavMetadataMode.auto
                                  : WebDavMetadataMode.off;
                            }),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_webDavMetadataMode != WebDavMetadataMode.off)
                    FSelect<WebDavMetadataMode>.rich(
                      key: const ValueKey('webdav-metadata-source-select'),
                      label: Text(l.metadataSourceMode),
                      enabled: !_busy,
                      format: (mode) => switch (mode) {
                        WebDavMetadataMode.bangumi => l.metadataSourceBangumi,
                        WebDavMetadataMode.tmdb => l.metadataSourceTmdb,
                        _ => l.metadataSourceAuto,
                      },
                      control: .lifted(
                        value: _webDavMetadataMode,
                        onChange: (value) {
                          if (value != null) {
                            setState(() => _webDavMetadataMode = value);
                          }
                        },
                      ),
                      children: [
                        for (final mode in const [
                          WebDavMetadataMode.auto,
                          WebDavMetadataMode.bangumi,
                          WebDavMetadataMode.tmdb,
                        ])
                          FSelectItem(
                            key: ValueKey('webdav-metadata-${mode.name}'),
                            title: Text(switch (mode) {
                              WebDavMetadataMode.bangumi =>
                                l.metadataSourceBangumi,
                              WebDavMetadataMode.tmdb => l.metadataSourceTmdb,
                              _ => l.metadataSourceAuto,
                            }),
                            value: mode,
                          ),
                      ],
                    ),
                  if (widget.existing case final existing?
                      when existing.profile.type.supportsDirectoryMetadata)
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: FButton(
                        key: const ValueKey(
                          'webdav-server-clear-metadata-cache',
                        ),
                        builder: responsiveButtonContent,
                        size: .sm,
                        variant: .outline,
                        mainAxisSize: MainAxisSize.min,
                        onPress: _busy
                            ? null
                            : () async {
                                await ref
                                    .read(gatewayMetadataClientProvider)
                                    .clearServerCache(existing.profile.id);
                                ref.invalidate(
                                  gatewayMetadataSettingsProvider,
                                );
                                ref
                                    .read(
                                      metadataCacheRevisionProvider.notifier,
                                    )
                                    .bump();
                                refreshHome(ref);
                              },
                        child: Text(l.metadataClearCache),
                      ),
                    ),
                ],
                if (_type == MediaServerType.ugreen) ...[
                  FTextField(
                    key: const ValueKey('ugreen-fingerprint'),
                    enabled: !_busy,
                    control: .managed(controller: _fingerprint),
                    label: Text(l.ugreenFingerprint),
                  ),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: FButton(
                      key: const ValueKey('ugreen-fetch-fingerprint'),
                      variant: .outline,
                      mainAxisSize: .min,
                      builder: responsiveButtonContent,
                      onPress: _busy ? null : _readFingerprint,
                      child: Text(l.ugreenFingerprintFetch),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              if (_error case final error?)
                Text(
                  error,
                  style: context.theme.typography.body.sm.copyWith(
                    color: context.theme.colors.error,
                  ),
                ),
              Wrap(
                alignment: .end,
                spacing: 8,
                runSpacing: 8,
                children: [
                  FButton(
                    variant: .ghost,
                    mainAxisSize: .min,
                    builder: responsiveButtonContent,
                    onPress: _busy ? null : () => Navigator.of(context).pop(),
                    child: Text(l.cancel),
                  ),
                  FButton(
                    key: const ValueKey('save-server'),
                    mainAxisSize: .min,
                    builder: responsiveButtonContent,
                    onPress: _busy ? null : () => _submit(save: true),
                    child: Text(l.save),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
