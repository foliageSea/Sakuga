part of 'servers_section_web.dart';

mixin _GatewayEditorForm on _GatewayEditorBase {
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
