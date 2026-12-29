part of 'servers_section_native.dart';

class _ServerEditor extends ConsumerStatefulWidget {
  const _ServerEditor({this.server});
  final ServerProfile? server;

  @override
  ConsumerState<_ServerEditor> createState() => _ServerEditorState();
}


abstract class _ServerEditorBase extends ConsumerState<_ServerEditor> {
  void _inputsChanged();
  void _selectServerType(MediaServerType selected);
  void _changeAuthentication(bool account);
  Future<void> _fetchFingerprint();
  Future<void> _browseLocalFolder();
  Future<void> _pickDirectories();
  Future<void> _submit({required bool save});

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
  bool _testing = false;
  bool _saving = false;
  bool _sessionRejected = false;
  int _revision = 0;
  String? _error;
  FToasterEntry? _testToast;
  ServerProfile? _authenticated;
}

class _ServerEditorState extends _ServerEditorBase with _ServerEditorNativeForm {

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

  @override
  void _inputsChanged() {
    _testToast?.dismiss();
    setState(() {
      _revision++;
      _authenticated = null;
      _error = null;
    });
  }

  @override
  void _selectServerType(MediaServerType selected) {
    if (_busy || selected == _type) return;
    _type = selected;
    _directoryLibraries = const [];
    _changeAuthentication(true);
  }

  @override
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

  @override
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

  @override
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

  @override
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

  @override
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
      _testing = !save;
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
          _testing = false;
          _saving = false;
        });
      }
    }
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
