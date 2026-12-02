import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';

import '../../core/app_exception.dart';
import '../../data/emby/emby_auth.dart';
import '../../data/fnmovie/fnmovie_auth.dart';
import '../../data/jellyfin/jellyfin_auth.dart';
import '../../data/media_server/media_server_factory.dart';
import '../../data/media_server/server_config.dart';
import '../../data/media_server/server_probe.dart';
import '../../data/media_server/server_profile.dart';
import '../../data/media_server/server_repository.dart';
import '../../data/ugreen/ugreen_auth.dart';
import '../../data/ugreen/ugreen_transport.dart';
import '../../shared/app_toast.dart';
import '../../shared/localization.dart';
import '../../shared/responsive_button.dart';
import '../../shared/server_brand.dart';
import '../../shared/widgets.dart';
import 'server_config_dialogs.dart';
import 'server_config_files.dart';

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

  Future<void> _switchServer(String id) async {
    if (_busy) return;
    setState(() {
      _switchingServerId = id;
      _switchError = null;
    });
    try {
      await ref.read(serversProvider.notifier).setActive(id);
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
                : Column(
                    children: [
                      for (final server in items) ...[
                        _ServerTile(
                          key: ValueKey(server.id),
                          server: server,
                          active: server.id == items.first.id,
                          switching: server.id == _switchingServerId,
                          onSwitch: _busy
                              ? null
                              : () => _switchServer(server.id),
                          onEdit: _busy
                              ? null
                              : () => _showEditor(context, ref, server: server),
                          onDelete: _busy
                              ? null
                              : () => _confirmDelete(context, ref, server),
                        ),
                        if (server != items.last) const SizedBox(height: 8),
                      ],
                    ],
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
  late bool _secure;
  late bool _account;
  bool _identityReset = false;
  bool _busy = false;
  bool _fetchingFingerprint = false;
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
      text: stripBaseUrlScheme(server?.baseUrl ?? ''),
    );
    _apiKey = TextEditingController(text: server?.apiKey ?? '');
    _username = TextEditingController(text: server?.username ?? '');
    _fingerprint = TextEditingController(
      text: server?.certificateFingerprint ?? '',
    );
    _type = server?.type ?? MediaServerType.jellyfin;
    _account = server?.usesAccount ?? true;
    _secure = isSecureBaseUrl(server?.baseUrl ?? '');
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

  Future<void> _selectServerType() async {
    if (_busy) return;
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
        builder: (context, style) => _ServerTypePicker(selected: _type),
      ),
    );
    if (!mounted || selected == null || selected == _type) return;
    _type = selected;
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
      baseUrl = _isUgreen
          ? normalizeUgreenBaseUrl(_url.text)
          : composeBaseUrl(_url.text, secure: _secure);
    } on FormatException {
      reportFailure(l.serverUrlInvalid);
      return;
    }
    final revision = _revision;
    final old = widget.server;
    final username = _username.text.trim();
    final password = _password.text;
    final account = _account;
    final identityChanged =
        old == null ||
        _identityReset ||
        old.type != _type ||
        old.usesAccount != account ||
        old.baseUrl != baseUrl ||
        (_isUgreen && old.certificateFingerprint != fingerprint) ||
        (account && old.username != username);
    final needsLogin =
        account &&
        (identityChanged ||
            _sessionRejected ||
            password.isNotEmpty ||
            old.accessToken.isEmpty ||
            old.userId.isEmpty);
    if (needsLogin && username.isEmpty) {
      reportFailure(l.serverUsernameRequired);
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
        accessToken: account && !identityChanged ? old.accessToken : '',
        userId: account && !identityChanged ? old.userId : '',
        username: account ? username : '',
        deviceId: account && !identityChanged ? old.deviceId : '',
        remoteServerId: account && !identityChanged ? old.remoteServerId : '',
        certificateFingerprint: fingerprint,
      );
      if (needsLogin) {
        if (_authenticated != null) {
          profile = _authenticated!;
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
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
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
          const SizedBox(height: 16),
          Text(l.serverType, style: context.theme.typography.body.sm),
          const SizedBox(height: 4),
          FButton(
            key: const ValueKey('server-type'),
            variant: .outline,
            mainAxisAlignment: MainAxisAlignment.start,
            onPress: _busy ? null : _selectServerType,
            semanticsLabel:
                '${l.serverType}: ${serverTypeLabel(context, _type)}',
            prefix: ServerTypeIcon(type: _type, size: 20),
            suffix: const Icon(FLucideIcons.chevronRight),
            builder: responsiveButtonContent,
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: Text(serverTypeLabel(context, _type)),
            ),
          ),
          if (_type == MediaServerType.jellyfin) ...[
            const SizedBox(height: 12),
            FSelect<bool>.rich(
              key: const ValueKey('server-auth-method'),
              label: Text(l.serverAuthMethod),
              enabled: !_saving,
              format: (value) => value ? l.serverAccountPassword : l.apiKey,
              control: .lifted(
                value: _account,
                onChange: (value) {
                  if (value == null || value == _account) return;
                  _changeAuthentication(value);
                },
              ),
              children: [
                FSelectItem(title: Text(l.serverAccountPassword), value: true),
                FSelectItem(title: Text(l.apiKey), value: false),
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
          FTextField(
            key: const ValueKey('server-url'),
            enabled: !_saving,
            control: .managed(controller: _url),
            label: Text(l.serverUrl),
            hint: switch (_type) {
              MediaServerType.ugreen => '192.168.1.2:9443',
              MediaServerType.fnmovie => '192.168.1.2',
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
              key: const ValueKey('server-password'),
              enabled: !_saving,
              control: .managed(controller: _password),
              label: Text(l.serverPassword),
            ),
            const SizedBox(height: 8),
            Text(
              _isUgreen ? l.ugreenAccountHelp : l.serverPasswordHelp,
              style: context.theme.typography.body.sm,
            ),
          ] else
            FTextField.password(
              key: const ValueKey('server-api-key'),
              enabled: !_saving,
              control: .managed(controller: _apiKey),
              label: Text(l.apiKey),
            ),
          const SizedBox(height: 8),
          if (_isUgreen) ...[
            FTextField(
              key: const ValueKey('ugreen-fingerprint'),
              enabled: !_saving,
              control: .managed(controller: _fingerprint),
              label: Text(l.ugreenFingerprint),
            ),
            const SizedBox(height: 8),
            Text(
              l.ugreenFingerprintHelp,
              style: context.theme.typography.body.sm,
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
          ] else
            FSwitch(
              key: const ValueKey('server-secure'),
              value: _secure,
              label: Text(l.secureConnection),
              onChange: _saving
                  ? null
                  : (value) {
                      _secure = value;
                      _inputsChanged();
                    },
            ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(
              _error!,
              style: context.theme.typography.body.sm.copyWith(
                color: context.theme.colors.error,
              ),
            ),
          ],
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
    );
  }
}

class _ServerTypePicker extends StatelessWidget {
  const _ServerTypePicker({required this.selected});

  final MediaServerType selected;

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
            l.serverType,
            style: theme.typography.body.lg.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 16),
          for (final type in MediaServerType.values) ...[
            if (type != MediaServerType.values.first) const SizedBox(height: 8),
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

class _ServerTile extends StatelessWidget {
  const _ServerTile({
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
                      ServerTypeIcon(type: server.type, size: 20),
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
                            Text(
                              '${serverTypeLabel(context, server.type)}'
                              '${server.usesAccount ? ' · ${server.username}' : ''}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.theme.typography.body.sm,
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
