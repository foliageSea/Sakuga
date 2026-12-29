part of 'servers_section_web.dart';

class _GatewayEditor extends ConsumerStatefulWidget {
  const _GatewayEditor({this.existing});

  final GatewayServerRecord? existing;

  @override
  ConsumerState<_GatewayEditor> createState() => _GatewayEditorState();
}


abstract class _GatewayEditorBase extends ConsumerState<_GatewayEditor> {
  void _clearTest({bool users = false});
  Future<void> _loadLocalRoots();
  Future<void> _pickDirectories();
  Future<void> _submit({required bool save});
  Future<void> _readFingerprint();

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
  bool _testing = false;
  bool _saving = false;
  bool _fetchingFingerprint = false;
  bool _pickingDirectories = false;
  bool _relogin = false;
  bool _localRootsLoaded = false;
  bool _localRootsEnabled = false;
  List<String> _localRoots = const [];
  String? _error;
  FToasterEntry? _testToast;

  bool get _isLocal => _type == MediaServerType.local;
}

class _GatewayEditorState extends _GatewayEditorBase with _GatewayEditorForm {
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

  @override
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

  @override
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

  @override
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

  @override
  Future<void> _submit({required bool save}) async {
    if (_busy) return;
    _testToast?.dismiss();
    final draft = _draft(save: save);
    if (draft == null) return;
    final directory = ref.read(gatewayServerDirectoryProvider);
    setState(() {
      _busy = true;
      _testing = !save;
      _saving = save;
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
      if (mounted) {
        setState(() {
          _busy = false;
          _testing = false;
          _saving = false;
        });
      }
    }
  }

  @override
  Future<void> _readFingerprint() async {
    final baseUrl = _url.text.trim();
    final type = _type;
    if (_busy || type != MediaServerType.ugreen || baseUrl.isEmpty) return;
    final directory = ref.read(gatewayServerDirectoryProvider);
    setState(() {
      _busy = true;
      _fetchingFingerprint = true;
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
      if (mounted) {
        setState(() {
          _busy = false;
          _fetchingFingerprint = false;
        });
      }
    }
  }

}
