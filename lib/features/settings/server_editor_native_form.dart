part of 'servers_section_native.dart';

mixin _ServerEditorNativeForm on _ServerEditorBase {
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
