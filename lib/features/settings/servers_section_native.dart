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

class _ServerEditor extends ConsumerStatefulWidget {
  const _ServerEditor({this.server});
  final ServerProfile? server;

  @override
  ConsumerState<_ServerEditor> createState() => _ServerEditorState();
}

class _ServerEditorState extends ConsumerState<_ServerEditor> {
  late final TextEditingController _name;
  late final TextEditingController _url;
  late final TextEditingController _apiKey;
  late final TextEditingController _username;
  final _password = TextEditingController();
  late final TextEditingController _fingerprint;
  late MediaServerType _type;
  bool get _isUgreen => _type == MediaServerType.ugreen;
  bool get _isWebDav => _type == MediaServerType.webdav;
  bool get _isOpenList => _type == MediaServerType.openlist;
  bool get _isLocal => _type == MediaServerType.local;
  bool get _isGatewayHostedLocal => widget.server?.isGatewayHostedLocal == true;
  bool get _isDirectoryServer => _type.supportsDirectoryMetadata;
  late bool _secure;
  late bool _account;
  late WebDavMetadataMode _webDavMetadataMode;
  late List<DirectoryLibrary> _directoryLibraries;
  bool _identityReset = false;
  bool _busy = false;
  bool _fetchingFingerprint = false;
  bool _pickingDirectories = false;
  bool _saving = false;
  bool _sessionRejected = false;
  int _revision = 0;
  String? _error;
  FToasterEntry? _testToast;
  ServerProfile? _authenticated;

  @override
  void initState() {
    super.initState();
    final server = widget.server;
    _name = TextEditingController(text: server?.name ?? '');
    _url = TextEditingController(
      text: server?.type == MediaServerType.local
          ? (server?.baseUrl ?? '')
          : stripBaseUrlScheme(server?.baseUrl ?? ''),
    );
    _apiKey = TextEditingController(text: server?.apiKey ?? '');
    _username = TextEditingController(text: server?.username ?? '');
    _fingerprint = TextEditingController(
      text: server?.certificateFingerprint ?? '',
    );
    _type = server?.type ?? MediaServerType.jellyfin;
    _account = server?.usesAccount ?? true;
    _secure = isSecureBaseUrl(server?.baseUrl ?? '');
    _webDavMetadataMode = server?.webDavMetadataMode ?? WebDavMetadataMode.off;
    _directoryLibraries = List<DirectoryLibrary>.of(
      server?.directoryLibraries ?? const [],
    );
    for (final controller in [
      _name,
      _url,
      _apiKey,
      _username,
      _password,
      _fingerprint,
    ]) {
      controller.addListener(_inputsChanged);
    }
  }

  void _inputsChanged() {
    _testToast?.dismiss();
    setState(() {
      _revision++;
      _authenticated = null;
      _error = null;
    });
  }

  void _selectServerType(MediaServerType selected) {
    if (_busy || selected == _type) return;
    _type = selected;
    _directoryLibraries = const [];
    _changeAuthentication(true);
  }

  void _changeAuthentication(bool account) {
    _account = account;
    _identityReset = true;
    _apiKey.clear();
    _username.clear();
    _password.clear();
    if (!_isUgreen) _fingerprint.clear();
    _sessionRejected = false;
    _inputsChanged();
  }

  @override
  void dispose() {
    for (final controller in [
      _name,
      _url,
      _apiKey,
      _username,
      _password,
      _fingerprint,
    ]) {
      controller.removeListener(_inputsChanged);
      controller.dispose();
    }
    super.dispose();
  }

  bool _acceptsResponse(int revision) =>
      mounted &&
      revision == _revision &&
      (ModalRoute.of(context)?.isCurrent ?? true);

  Future<void> _fetchFingerprint() async {
    if (_busy || !_isUgreen) return;
    _testToast?.dismiss();
    final l = context.l10n;
    final String baseUrl;
    try {
      baseUrl = normalizeUgreenBaseUrl(_url.text);
    } on FormatException {
      setState(() => _error = l.serverUrlInvalid);
      return;
    }
    final revision = _revision;
    setState(() {
      _busy = _fetchingFingerprint = true;
      _error = null;
    });
    try {
      final observed = await ref.read(ugreenFingerprintProbeProvider)(baseUrl);
      if (!mounted || !_acceptsResponse(revision)) return;
      setState(() => _fetchingFingerprint = false);
      final confirmed = await showFDialog<bool>(
        context: context,
        useRootNavigator: true,
        useSafeArea: true,
        builder: (context, style, animation) => FDialog(
          animation: animation,
          builder: (context, style) =>
              _FingerprintPreview(fingerprint: observed),
        ),
      );
      if (confirmed == true && _acceptsResponse(revision)) {
        _fingerprint.text = observed;
      }
    } catch (_) {
      if (_acceptsResponse(revision)) {
        setState(() => _error = l.ugreenFingerprintFetchError);
      }
    } finally {
      if (mounted) setState(() => _busy = _fetchingFingerprint = false);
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

  Future<void> _browseLocalFolder() async {
    if (_busy || _saving || !_isLocal || _isGatewayHostedLocal) return;
    final selected = await getDirectoryPath(
      initialDirectory: _url.text.trim().isEmpty ? null : _url.text.trim(),
    );
    if (selected == null || selected.trim().isEmpty || !mounted) return;
    final trimmed = selected.trim();
    _url.text = trimmed;
    if (_name.text.trim().isEmpty) {
      _name.text = localMountDefaultName(trimmed);
    }
  }

  Future<void> _pickDirectories() async {
    if (_busy || !_isDirectoryServer || _isGatewayHostedLocal) return;
    _testToast?.dismiss();
    final l = context.l10n;
    final String baseUrl;
    try {
      baseUrl = _isLocal
          ? normalizeLocalMountPath(_url.text)
          : composeBaseUrl(_url.text, secure: _secure);
    } on FormatException {
      setState(() => _error = l.serverUrlInvalid);
      return;
    }
    final old = widget.server;
    final username = _username.text.trim();
    final password = _password.text;
    final account = _account;
    if (_isOpenList && !account && _apiKey.text.trim().isEmpty) {
      setState(() => _error = l.serverLoginRequired);
      return;
    }
    final identityChanged =
        old == null ||
        _identityReset ||
        old.type != _type ||
        old.usesAccount != account ||
        old.baseUrl != baseUrl ||
        (account && old.username != username);
    final needsLogin = _isWebDav
        ? (identityChanged || _sessionRejected || password.isNotEmpty)
        : (account &&
              (identityChanged ||
                  _sessionRejected ||
                  password.isNotEmpty ||
                  (username.isNotEmpty && old.accessToken.isEmpty) ||
                  old.userId.isEmpty));

    final revision = _revision;
    setState(() {
      _busy = true;
      _pickingDirectories = true;
      _error = null;
    });
    try {
      var profile = ServerProfile(
        id: identityChanged
            ? DateTime.now().microsecondsSinceEpoch.toString()
            : old.id,
        name: _name.text.trim(),
        baseUrl: baseUrl,
        type: _type,
        apiKey: account ? '' : _apiKey.text.trim(),
        accessToken: _isLocal
            ? ''
            : _isWebDav
            ? (password.isNotEmpty
                  ? password
                  : (!identityChanged ? old.accessToken : ''))
            : (account && !identityChanged ? old.accessToken : ''),
        userId: _isLocal
            ? 'local'
            : _isWebDav
            ? 'webdav'
            : (account && !identityChanged ? old.userId : ''),
        username: account ? username : '',
        deviceId: account && !identityChanged ? old.deviceId : '',
        remoteServerId: account && !identityChanged ? old.remoteServerId : '',
        webDavMetadataMode: _webDavMetadataMode,
        directoryLibraries: _directoryLibraries,
      );
      if (needsLogin) {
        if (_authenticated != null) {
          profile = _authenticated!.copyWith(
            name: profile.name,
            webDavMetadataMode: _webDavMetadataMode,
            directoryLibraries: _directoryLibraries,
          );
        } else if (_isOpenList) {
          final result = await ref
              .read(openListAuthProvider)
              .authenticate(
                baseUrl: baseUrl,
                username: username,
                password: password,
              );
          if (!_acceptsResponse(revision)) return;
          profile = profile.copyWith(
            accessToken: result.accessToken,
            userId: result.userId,
            username: result.username,
            remoteServerId: result.remoteServerId,
          );
          _authenticated = profile;
        }
      }
      final client = ref.read(mediaServerFactoryProvider).createClient(profile);
      if (client is! DirectoryMediaClient) return;
      if (!mounted) return;
      setState(() => _pickingDirectories = false);
      final selected = await showDirectoryPickerDialog(
        context,
        initialSelection: _directoryLibraries,
        listDirectory: (path) async {
          final entries = await client.listDirectory(path);
          return [
            for (final entry in entries)
              if (entry.isDirectory)
                (name: entry.name, path: entry.relativePath),
          ];
        },
      );
      if (selected != null && mounted && _acceptsResponse(revision)) {
        setState(() {
          _directoryLibraries = selected;
          _error = null;
        });
      }
    } catch (error) {
      if (mounted && _acceptsResponse(revision)) {
        setState(() => _error = failureMessage(context, error));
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
    final l = context.l10n;
    void reportFailure(String message) {
      setState(() => _error = save ? message : null);
      if (!save) _showTestToast(message, failed: true);
    }

    if (save && _name.text.trim().isEmpty) {
      reportFailure(l.serverNameRequired);
      return;
    }
    if (_isGatewayHostedLocal) {
      final old = widget.server!;
      if (save) {
        final updated = old.copyWith(name: _name.text.trim());
        await ref
            .read(serversProvider.notifier)
            .upsert(updated, replacingId: old.id);
        if (mounted) Navigator.of(context).pop();
        return;
      }
      setState(() {
        _busy = true;
        _saving = false;
        _error = null;
      });
      try {
        await ref.read(mediaServerFactoryProvider).createClient(old).users();
        if (mounted) _showTestToast(l.connectedServer);
      } catch (error) {
        if (mounted) reportFailure(failureMessage(context, error));
      } finally {
        if (mounted) setState(() => _busy = false);
      }
      return;
    }
    String baseUrl;
    var fingerprint = '';
    if (_isUgreen) {
      try {
        fingerprint = normalizeUgreenFingerprint(_fingerprint.text);
      } on FormatException {
        reportFailure(l.ugreenFingerprintInvalid);
        return;
      }
    }
    try {
      baseUrl = _isLocal
          ? normalizeLocalMountPath(_url.text)
          : _isUgreen
          ? normalizeUgreenBaseUrl(_url.text)
          : composeBaseUrl(_url.text, secure: _secure);
    } on FormatException {
      reportFailure(l.serverUrlInvalid);
      return;
    }
    final revision = _revision;
    final old = widget.server;
    final username = _isLocal ? '' : _username.text.trim();
    final password = _isLocal ? '' : _password.text;
    final account = _isLocal ? true : _account;
    final identityChanged =
        old == null ||
        _identityReset ||
        old.type != _type ||
        old.usesAccount != account ||
        old.baseUrl != baseUrl ||
        (_isUgreen && old.certificateFingerprint != fingerprint) ||
        (account && old.username != username);
    final needsLogin = _isLocal
        ? (identityChanged || _sessionRejected)
        : _isWebDav
        ? (identityChanged || _sessionRejected || password.isNotEmpty)
        : _isOpenList
        ? (account &&
              (identityChanged ||
                  _sessionRejected ||
                  password.isNotEmpty ||
                  (username.isNotEmpty && old.accessToken.isEmpty) ||
                  old.userId.isEmpty))
        : (account &&
              (identityChanged ||
                  _sessionRejected ||
                  password.isNotEmpty ||
                  old.accessToken.isEmpty ||
                  old.userId.isEmpty));
    if (needsLogin && !_type.allowsAnonymousAccount && username.isEmpty) {
      reportFailure(l.serverUsernameRequired);
      return;
    }
    if (_isOpenList && !account && _apiKey.text.trim().isEmpty) {
      reportFailure(l.serverLoginRequired);
      return;
    }
    setState(() {
      _busy = true;
      _saving = save;
      _error = null;
    });
    String? testedServer;
    try {
      var profile = ServerProfile(
        id: identityChanged
            ? DateTime.now().microsecondsSinceEpoch.toString()
            : old.id,
        name: _name.text.trim(),
        baseUrl: baseUrl,
        type: _type,
        apiKey: account ? '' : _apiKey.text.trim(),
        accessToken: _isLocal
            ? ''
            : _isWebDav
            ? (password.isNotEmpty
                  ? password
                  : (!identityChanged ? old.accessToken : ''))
            : (account && !identityChanged ? old.accessToken : ''),
        userId: _isLocal
            ? 'local'
            : _isWebDav
            ? 'webdav'
            : (account && !identityChanged ? old.userId : ''),
        username: account ? username : '',
        deviceId: account && !identityChanged ? old.deviceId : '',
        remoteServerId: account && !identityChanged ? old.remoteServerId : '',
        certificateFingerprint: fingerprint,
        webDavMetadataMode: _isDirectoryServer
            ? _webDavMetadataMode
            : WebDavMetadataMode.off,
        directoryLibraries: _isDirectoryServer
            ? _directoryLibraries
            : const [],
      );
      if (needsLogin) {
        if (_authenticated != null) {
          profile = _authenticated!.copyWith(
            name: profile.name,
            webDavMetadataMode: profile.webDavMetadataMode,
            directoryLibraries: profile.directoryLibraries,
          );
        } else if (_isWebDav || _isLocal) {
          await ref
              .read(mediaServerFactoryProvider)
              .createClient(profile)
              .users();
          if (!_acceptsResponse(revision)) return;
          _authenticated = profile;
        } else if (_isOpenList) {
          final result = await ref
              .read(openListAuthProvider)
              .authenticate(
                baseUrl: baseUrl,
                username: username,
                password: password,
              );
          if (!_acceptsResponse(revision)) return;
          profile = profile.copyWith(
            accessToken: result.accessToken,
            userId: result.userId,
            username: result.username,
            remoteServerId: result.remoteServerId,
          );
          testedServer = result.version.isEmpty
              ? result.serverName
              : '${result.serverName} ${result.version}';
          _authenticated = profile;
        } else if (_isUgreen) {
          final deviceId = await ref.read(ugreenDeviceIdProvider.future);
          if (!_acceptsResponse(revision)) return;
          final result = await ref
              .read(ugreenAuthProvider)
              .authenticate(
                baseUrl: baseUrl,
                username: username,
                password: password,
                deviceId: deviceId,
                fingerprint: fingerprint,
              );
          if (!_acceptsResponse(revision)) return;
          profile = profile.copyWith(
            id:
                !identityChanged &&
                    (old.userId != result.userId ||
                        old.remoteServerId != result.remoteServerId)
                ? DateTime.now().microsecondsSinceEpoch.toString()
                : profile.id,
            accessToken: result.accessToken,
            userId: result.userId,
            username: result.username,
            deviceId: deviceId,
            remoteServerId: result.remoteServerId,
          );
          await ref
              .read(mediaServerFactoryProvider)
              .createClient(profile)
              .users();
          if (!_acceptsResponse(revision)) return;
          _authenticated = profile;
        } else if (_type == MediaServerType.fnmovie) {
          final result = await ref
              .read(fnMovieAuthProvider)
              .authenticate(
                baseUrl: baseUrl,
                username: username,
                password: password,
              );
          if (!_acceptsResponse(revision)) return;
          profile = profile.copyWith(
            baseUrl: result.baseUrl,
            accessToken: result.accessToken,
            // fnOS Media login returns a token, not a distinct account GUID.
            userId: profile.id,
          );
          _authenticated = profile;
        } else {
          final emby = _type == MediaServerType.emby;
          final deviceId = await ref.read(
            emby
                ? embyDeviceIdProvider.future
                : jellyfinDeviceIdProvider.future,
          );
          if (!_acceptsResponse(revision)) return;
          final result = await (emby
              ? ref
                    .read(embyAuthProvider)
                    .authenticate(
                      baseUrl: baseUrl,
                      username: username,
                      password: password,
                      deviceId: deviceId,
                    )
              : ref
                    .read(jellyfinAuthProvider)
                    .authenticate(
                      baseUrl: baseUrl,
                      username: username,
                      password: password,
                      deviceId: deviceId,
                    ));
          if (!_acceptsResponse(revision)) return;
          // The authenticated user ID is authoritative if a server renamed an account.
          final accountChanged =
              old != null &&
              (old.userId != result.userId ||
                  old.remoteServerId != result.remoteServerId);
          profile = ServerProfile(
            id: accountChanged && !identityChanged
                ? DateTime.now().microsecondsSinceEpoch.toString()
                : profile.id,
            name: profile.name,
            baseUrl: baseUrl,
            type: _type,
            accessToken: result.accessToken,
            userId: result.userId,
            username: result.username,
            deviceId: deviceId,
            remoteServerId: result.remoteServerId,
          );
          _authenticated = profile;
        }
      } else if (!save && account) {
        // Public server information does not validate a saved user session.
        await ref
            .read(mediaServerFactoryProvider)
            .createClient(profile)
            .users();
      } else if (!save) {
        final result = await ref
            .read(serverProbeProvider(_type))
            .probe(baseUrl, apiKey: profile.apiKey);
        if (!_acceptsResponse(revision)) return;
        testedServer = result.version.isEmpty
            ? result.name
            : '${result.name} ${result.version}';
      }
      if (!_acceptsResponse(revision)) return;
      if (save) {
        final notifier = ref.read(serversProvider.notifier);
        if (old == null) {
          await notifier.add(profile);
        } else {
          await notifier.upsert(profile, replacingId: old.id);
        }
        if (mounted) Navigator.of(context).pop();
      } else {
        final server = testedServer ?? profile.username;
        _showTestToast(
          server.isEmpty ? l.connectedServer : '${l.connectedServer} · $server',
        );
      }
    } catch (error) {
      if (mounted && _acceptsResponse(revision)) {
        final rejected =
            account &&
            (error is AppException &&
                    error.kind == FailureKind.auth &&
                    error.cause != 403 ||
                error is DioException && error.response?.statusCode == 401);
        if (rejected) {
          _sessionRejected = true;
          _authenticated = null;
        }
        reportFailure(
          rejected
              ? l.serverLoginRequired
              : _isUgreen &&
                    (error is TlsException ||
                        (error is DioException &&
                            error.error is TlsException) ||
                        (error is AppException && error.cause is TlsException))
              ? l.ugreenCertificateError
              : failureMessage(context, error),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _saving = false;
        });
      }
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
                  widget.server == null ? l.addServer : l.editServer,
                  style: context.theme.typography.body.lg.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Flexible(
                child: FButton(
                  key: const ValueKey('server-test'),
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
              children: [
                ServerTypeField(
                  value: _type,
                  allowLocalMount: isDesktopLocalMountSupported,
                  onChanged: _busy || _isGatewayHostedLocal
                      ? null
                      : _selectServerType,
                ),
                if (_type.supportsApiKeyAuth) ...[
                  const SizedBox(height: 12),
                  FSelect<bool>.rich(
                    key: const ValueKey('server-auth-method'),
                    label: Text(l.serverAuthMethod),
                    enabled: !_saving,
                    format: (value) => value
                        ? l.serverAccountPassword
                        : (_isOpenList ? l.openlistToken : l.apiKey),
                    control: .lifted(
                      value: _account,
                      onChange: (value) {
                        if (value == null || value == _account) return;
                        _changeAuthentication(value);
                      },
                    ),
                    children: [
                      FSelectItem(
                        title: Text(l.serverAccountPassword),
                        value: true,
                      ),
                      FSelectItem(
                        title: Text(_isOpenList ? l.openlistToken : l.apiKey),
                        value: false,
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 12),
                FTextField(
                  key: const ValueKey('server-name'),
                  enabled: !_saving,
                  control: .managed(controller: _name),
                  label: Text(l.serverName),
                ),
                const SizedBox(height: 12),
                if (_isLocal) ...[
                  FTextField(
                    key: const ValueKey('server-url'),
                    enabled: !_saving && !_isGatewayHostedLocal,
                    control: .managed(controller: _url),
                    label: Text(l.serverLocalPathLabel),
                    hint: l.serverLocalPathHint,
                  ),
                  if (!_isGatewayHostedLocal) ...[
                    const SizedBox(height: 8),
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: FButton(
                        key: const ValueKey('server-local-browse'),
                        builder: responsiveButtonContent,
                        mainAxisSize: MainAxisSize.min,
                        variant: .outline,
                        size: .sm,
                        prefix: const Icon(FLucideIcons.folderOpen, size: 15),
                        onPress: _busy || _saving ? null : _browseLocalFolder,
                        child: Text(l.serverLocalBrowseFolder),
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  Text(
                    _isGatewayHostedLocal
                        ? l.serverLocalGatewayReadOnlyHint
                        : l.serverLocalNativeOnlyHint,
                    style: context.theme.typography.body.xs.copyWith(
                      color: context.theme.colors.mutedForeground,
                    ),
                  ),
                ] else ...[
                  FTextField(
                    key: const ValueKey('server-url'),
                    enabled: !_saving,
                    control: .managed(controller: _url),
                    label: Text(l.serverUrl),
                    hint: switch (_type) {
                      MediaServerType.ugreen => '192.168.1.2:9443',
                      MediaServerType.fnmovie => '192.168.1.2',
                      MediaServerType.webdav => '192.168.1.2:5244/dav',
                      MediaServerType.openlist => '192.168.1.2:5244',
                      _ => '192.168.1.2:8096',
                    },
                    keyboardType: TextInputType.url,
                  ),
                  const SizedBox(height: 12),
                  if (_account) ...[
                    FTextField(
                      key: const ValueKey('server-username'),
                      enabled: !_saving,
                      control: .managed(controller: _username),
                      label: Text(l.serverUsername),
                    ),
                    const SizedBox(height: 12),
                    FTextField.password(
                      style: serverSecretFieldStyle,
                      suffixBuilder: buildServerSecretToggle,
                      key: const ValueKey('server-password'),
                      enabled: !_saving,
                      control: .managed(controller: _password),
                      label: Text(l.serverPassword),
                    ),
                  ] else ...[
                    FTextField.password(
                      style: serverSecretFieldStyle,
                      suffixBuilder: buildServerSecretToggle,
                      key: const ValueKey('server-api-key'),
                      enabled: !_saving,
                      control: .managed(controller: _apiKey),
                      label: Text(_isOpenList ? l.openlistToken : l.apiKey),
                    ),
                  ],
                ],
                if (_isDirectoryServer && !_isGatewayHostedLocal) ...[
                  const SizedBox(height: 12),
                  DirectoryLibrariesSection(
                    libraries: _directoryLibraries,
                    enabled: !_saving,
                    loading: _pickingDirectories,
                    onSelectDirectories: _busy ? null : _pickDirectories,
                    onChanged: (updated) =>
                        setState(() => _directoryLibraries = updated),
                  ),
                  const SizedBox(height: 12),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    excludeFromSemantics: true,
                    onTap: _saving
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
                            enabled: !_saving,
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
                  if (_webDavMetadataMode != WebDavMetadataMode.off) ...[
                    const SizedBox(height: 12),
                    FSelect<WebDavMetadataMode>.rich(
                      key: const ValueKey('webdav-metadata-source-select'),
                      label: Text(l.metadataSourceMode),
                      enabled: !_saving,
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
                  ],
                  if (widget.server case final existing?
                      when existing.type.supportsDirectoryMetadata) ...[
                    const SizedBox(height: 12),
                    Builder(
                      builder: (context) {
                        ref.watch(metadataCacheRevisionProvider);
                        final store = ref.watch(metadataStoreProvider);
                        final serverStats =
                            store?.statsForServer(existing.id);
                        final count = serverStats?.bindings ?? 0;
                        return Row(
                          spacing: 12,
                          children: [
                            Expanded(
                              child: Text(
                                l.metadataCacheSummary(
                                  serverStats?.entities ?? 0,
                                  count,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: context.theme.typography.body.sm
                                    .copyWith(
                                      color: context
                                          .theme
                                          .colors
                                          .mutedForeground,
                                    ),
                              ),
                            ),
                            FButton(
                              key: const ValueKey(
                                'webdav-server-clear-metadata-cache',
                              ),
                              builder: responsiveButtonContent,
                              size: .sm,
                              variant: .outline,
                              mainAxisSize: MainAxisSize.min,
                              onPress: _saving || count == 0
                                  ? null
                                  : () {
                                      store?.clearServer(existing.id);
                                      ref
                                          .read(metadataScrapeQueueProvider)
                                          .resetCompletedForServer(existing.id);
                                      ref
                                          .read(
                                            metadataCacheRevisionProvider
                                                .notifier,
                                          )
                                          .bump();
                                      refreshHome(ref);
                                    },
                              child: Text(l.metadataClearCache),
                            ),
                          ],
                        );
                      },
                    ),
                  ],
                ],
                const SizedBox(height: 8),
                if (_isUgreen) ...[
                  FTextField(
                    key: const ValueKey('ugreen-fingerprint'),
                    enabled: !_saving,
                    control: .managed(controller: _fingerprint),
                    label: Text(l.ugreenFingerprint),
                  ),
                  const SizedBox(height: 8),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: FButton(
                      key: const ValueKey('ugreen-fetch-fingerprint'),
                      mainAxisSize: MainAxisSize.min,
                      variant: .outline,
                      onPress: _busy ? null : _fetchFingerprint,
                      child: Text(
                        _fetchingFingerprint
                            ? l.ugreenFingerprintFetching
                            : l.ugreenFingerprintFetch,
                      ),
                    ),
                  ),
                  if (widget.server?.type == MediaServerType.ugreen) ...[
                    const SizedBox(height: 12),
                    FButton(
                      key: const ValueKey('ugreen-relogin'),
                      variant: .ghost,
                      onPress: _busy
                          ? null
                          : () {
                              _sessionRejected = true;
                              _inputsChanged();
                              _submit(save: false);
                            },
                      child: Text(l.ugreenRelogin),
                    ),
                  ],
                ] else if (!_isLocal)
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    excludeFromSemantics: true,
                    onTap: _saving
                        ? null
                        : () {
                            _secure = !_secure;
                            _inputsChanged();
                          },
                    child: Row(
                      spacing: 12,
                      children: [
                        Expanded(
                          child: ExcludeSemantics(
                            child: Text(
                              l.secureConnection,
                              style: context.theme.typography.body.sm,
                            ),
                          ),
                        ),
                        Transform.scale(
                          scale: 0.75,
                          alignment: AlignmentDirectional.centerEnd,
                          child: FSwitch(
                            key: const ValueKey('server-secure'),
                            semanticsLabel: l.secureConnection,
                            value: _secure,
                            enabled: !_saving,
                            onChange: (value) {
                              _secure = value;
                              _inputsChanged();
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_error != null) ...[
                Text(
                  _error!,
                  style: context.theme.typography.body.sm.copyWith(
                    color: context.theme.colors.error,
                  ),
                ),
                const SizedBox(height: 12),
              ],
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 8,
                children: [
                  FButton(
                    builder: responsiveButtonContent,
                    mainAxisSize: MainAxisSize.min,
                    variant: .ghost,
                    onPress: _saving ? null : () => Navigator.of(context).pop(),
                    child: Text(l.cancel),
                  ),
                  FButton(
                    key: const ValueKey('server-save'),
                    builder: responsiveButtonContent,
                    mainAxisSize: MainAxisSize.min,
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

class _FingerprintPreview extends StatefulWidget {
  const _FingerprintPreview({required this.fingerprint});

  final String fingerprint;

  @override
  State<_FingerprintPreview> createState() => _FingerprintPreviewState();
}

class _FingerprintPreviewState extends State<_FingerprintPreview> {
  bool? _copied;

  Future<void> _copy() async {
    var copied = false;
    try {
      await Clipboard.setData(ClipboardData(text: widget.fingerprint));
      copied = true;
    } catch (_) {
      // Keep the preview open even if the platform clipboard is unavailable.
    }
    if (mounted) setState(() => _copied = copied);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = context.theme;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l.ugreenFingerprintTitle,
            style: theme.typography.body.lg.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          Text(l.ugreenFingerprintUnverified),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(child: Text(widget.fingerprint)),
              const SizedBox(width: 8),
              FTooltip(
                tipBuilder: (context, controller) =>
                    Text(l.ugreenFingerprintCopy),
                child: FButton.icon(
                  key: const ValueKey('ugreen-copy-fingerprint'),
                  variant: .outline,
                  semanticsLabel: l.ugreenFingerprintCopy,
                  onPress: _copy,
                  child: const Icon(FLucideIcons.copy),
                ),
              ),
            ],
          ),
          if (_copied case final copied?) ...[
            const SizedBox(height: 8),
            Semantics(
              liveRegion: true,
              child: Text(copied ? l.copied : l.ugreenFingerprintCopyError),
            ),
          ],
          const SizedBox(height: 20),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            runSpacing: 8,
            children: [
              FButton(
                key: const ValueKey('ugreen-close-fingerprint'),
                mainAxisSize: MainAxisSize.min,
                variant: .ghost,
                onPress: () => Navigator.of(context).pop(false),
                child: Text(l.close),
              ),
              FButton(
                key: const ValueKey('ugreen-use-fingerprint'),
                mainAxisSize: MainAxisSize.min,
                onPress: () => Navigator.of(context).pop(true),
                child: Text(l.ugreenFingerprintUse),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
