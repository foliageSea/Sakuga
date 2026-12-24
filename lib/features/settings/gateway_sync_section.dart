import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sakuga_media/data/sync/sync_models.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../shared/localization.dart';
import '../../shared/responsive_button.dart';
import '../../shared/widgets.dart';
import '../sync/gateway_sync_client.dart';
import '../sync/gateway_sync_service.dart';
import '../sync/sync_config.dart';
import 'server_secret_field.dart';

String _syncErrorMessage(AppLocalizations l, GatewaySyncErrorKind kind) =>
    switch (kind) {
      GatewaySyncErrorKind.invalidUrl => l.syncErrorInvalidUrl,
      GatewaySyncErrorKind.insecureHttp => l.syncErrorInsecureHttp,
      GatewaySyncErrorKind.auth => l.syncErrorAuth,
      GatewaySyncErrorKind.rateLimited => l.syncErrorRateLimited,
      GatewaySyncErrorKind.network => l.syncErrorNetwork,
      GatewaySyncErrorKind.timeout => l.syncErrorTimeout,
      GatewaySyncErrorKind.invalidData ||
      GatewaySyncErrorKind.server => l.syncErrorGeneric,
    };

String _formatSyncTime(BuildContext context, int ms) {
  final dt = DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).toLocal();
  final locale = Localizations.localeOf(context).toLanguageTag();
  return DateFormat.Md(locale).add_Hm().format(dt);
}

class GatewaySyncSection extends ConsumerWidget {
  const GatewaySyncSection({
    required this.padding,
    required this.disabled,
    super.key,
  });

  final double padding;
  final bool disabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (kIsWeb) {
      return _WebSyncDevicesCard(padding: padding);
    }
    return _NativeGatewaySyncCard(padding: padding, disabled: disabled);
  }
}

class _NativeGatewaySyncCard extends ConsumerWidget {
  const _NativeGatewaySyncCard({required this.padding, required this.disabled});

  final double padding;
  final bool disabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final theme = context.theme;
    final colors = theme.colors;
    final syncState = ref.watch(gatewaySyncProvider);
    final config = syncState.config;
    final busy = disabled || syncState.syncing || syncState.pairing;

    return Surface(
      key: const ValueKey('gateway-sync-section'),
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            spacing: 8,
            children: [
              Expanded(
                child: Text(
                  l.syncSectionTitle,
                  style: theme.typography.body.md.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Text(
                syncState.syncing
                    ? l.syncStatusSyncing
                    : syncState.isConnected
                    ? l.syncStatusConnected
                    : l.syncStatusDisconnected,
                key: const ValueKey('gateway-sync-status'),
                style: theme.typography.body.xs.copyWith(
                  color: syncState.isConnected
                      ? colors.primary
                      : colors.mutedForeground,
                ),
              ),
            ],
          ),
          const Divider(height: 20),
          if (!syncState.isConnected)
            Wrap(
              spacing: 12,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  l.syncStatusDisconnected,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.typography.body.sm.copyWith(
                    color: colors.mutedForeground,
                  ),
                ),
                FButton(
                  key: const ValueKey('gateway-sync-connect-button'),
                  builder: responsiveButtonContent,
                  size: .sm,
                  variant: .primary,
                  mainAxisSize: MainAxisSize.min,
                  onPress: busy ? null : () => _showConnectDialog(context, ref),
                  child: Text(l.syncConnectAction),
                ),
              ],
            )
          else ...[
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                Text(
                  config.gatewayUrl,
                  key: const ValueKey('gateway-sync-url'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.typography.body.sm.copyWith(
                    fontWeight: FontWeight.w500,
                  ),
                ),
                Text(
                  config.lastSyncedAtMs != null
                      ? l.syncLastSyncedAt(
                          _formatSyncTime(context, config.lastSyncedAtMs!),
                        )
                      : l.syncNeverSynced,
                  style: theme.typography.body.xs.copyWith(
                    color: colors.mutedForeground,
                  ),
                ),
              ],
            ),
            if (syncState.error != null) ...[
              const SizedBox(height: 12),
              FAlert(
                key: const ValueKey('gateway-sync-error'),
                variant: .destructive,
                title: Text(_syncErrorMessage(l, syncState.error!)),
              ),
            ],
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FButton(
                  key: const ValueKey('gateway-sync-now-button'),
                  builder: responsiveButtonContent,
                  size: .sm,
                  variant: .primary,
                  mainAxisSize: MainAxisSize.min,
                  prefix: const Icon(FLucideIcons.refreshCw),
                  onPress: busy
                      ? null
                      : () async {
                          try {
                            await ref
                                .read(gatewaySyncProvider.notifier)
                                .syncNow(manual: true);
                          } catch (_) {}
                        },
                  child: Text(l.syncNowAction),
                ),
                FButton(
                  key: const ValueKey('gateway-sync-devices-button'),
                  builder: responsiveButtonContent,
                  size: .sm,
                  variant: .outline,
                  mainAxisSize: MainAxisSize.min,
                  onPress: busy ? null : () => _showDevicesDialog(context, ref),
                  child: Text(l.syncDevicesAction),
                ),
                FButton(
                  key: const ValueKey('gateway-sync-disconnect-button'),
                  builder: responsiveButtonContent,
                  size: .sm,
                  variant: .outline,
                  mainAxisSize: MainAxisSize.min,
                  onPress: busy
                      ? null
                      : () => _confirmDisconnect(context, ref),
                  child: Text(l.syncDisconnectAction),
                ),
              ],
            ),
            const Divider(height: 24),
            _SyncToggleRow(
              switchKey: const ValueKey('sync-servers-switch'),
              label: l.syncServersToggle,
              value: config.syncServers,
              enabled: !busy,
              onChange: (value) => ref
                  .read(gatewaySyncProvider.notifier)
                  .updatePreferences(syncServers: value),
            ),
            if (config.syncServers) ...[
              const SizedBox(height: 12),
              _SyncToggleRow(
                switchKey: const ValueKey('sync-credentials-switch'),
                label: l.syncCredentialsToggle,
                value: config.syncCredentials,
                enabled: !busy,
                onChange: (value) => ref
                    .read(gatewaySyncProvider.notifier)
                    .updatePreferences(syncCredentials: value),
              ),
            ],
            const SizedBox(height: 12),
            _SyncToggleRow(
              switchKey: const ValueKey('sync-progress-switch'),
              label: l.syncProgressToggle,
              value: config.syncProgress,
              enabled: !busy,
              onChange: (value) => ref
                  .read(gatewaySyncProvider.notifier)
                  .updatePreferences(syncProgress: value),
            ),
            const SizedBox(height: 12),
            _SyncToggleRow(
              switchKey: const ValueKey('sync-bindings-switch'),
              label: l.syncMetadataBindingsToggle,
              value: config.syncMetadataBindings,
              enabled: !busy,
              onChange: (value) => ref
                  .read(gatewaySyncProvider.notifier)
                  .updatePreferences(syncMetadataBindings: value),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _showConnectDialog(BuildContext context, WidgetRef ref) =>
      showFDialog<void>(
        context: context,
        useRootNavigator: true,
        useSafeArea: true,
        builder: (context, style, animation) => FDialog(
          animation: animation,
          builder: (context, style) => _ConnectGatewayDialog(ref: ref),
        ),
      );

  Future<void> _showDevicesDialog(BuildContext context, WidgetRef ref) =>
      showFDialog<void>(
        context: context,
        useRootNavigator: true,
        useSafeArea: true,
        builder: (context, style, animation) => FDialog(
          animation: animation,
          builder: (context, style) => _NativeSyncDevicesDialog(ref: ref),
        ),
      );

  Future<void> _confirmDisconnect(BuildContext context, WidgetRef ref) async {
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
                l.syncDisconnectTitle,
                style: context.theme.typography.body.lg.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                spacing: 8,
                children: [
                  FButton(
                    builder: responsiveButtonContent,
                    variant: .outline,
                    mainAxisSize: MainAxisSize.min,
                    onPress: () => Navigator.of(context).pop(false),
                    child: Text(l.cancel),
                  ),
                  FButton(
                    key: const ValueKey('gateway-sync-disconnect-confirm'),
                    builder: responsiveButtonContent,
                    variant: .destructive,
                    mainAxisSize: MainAxisSize.min,
                    onPress: () => Navigator.of(context).pop(true),
                    child: Text(l.syncDisconnectConfirm),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (confirmed == true) {
      await ref.read(gatewaySyncProvider.notifier).disconnect();
    }
  }
}

class _SyncToggleRow extends StatelessWidget {
  const _SyncToggleRow({
    required this.switchKey,
    required this.label,
    required this.value,
    required this.enabled,
    required this.onChange,
  });

  final Key switchKey;
  final String label;
  final bool value;
  final bool enabled;
  final ValueChanged<bool> onChange;

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    excludeFromSemantics: true,
    onTap: enabled ? () => onChange(!value) : null,
    child: Row(
      spacing: 12,
      children: [
        Expanded(
          child: ExcludeSemantics(
            child: Text(label, style: context.theme.typography.body.sm),
          ),
        ),
        Transform.scale(
          scale: 0.75,
          alignment: AlignmentDirectional.centerEnd,
          child: FSwitch(
            key: switchKey,
            semanticsLabel: label,
            value: value,
            enabled: enabled,
            onChange: onChange,
          ),
        ),
      ],
    ),
  );
}

class _ConnectGatewayDialog extends StatefulWidget {
  const _ConnectGatewayDialog({required this.ref});

  final WidgetRef ref;

  @override
  State<_ConnectGatewayDialog> createState() => _ConnectGatewayDialogState();
}

class _ConnectGatewayDialogState extends State<_ConnectGatewayDialog> {
  final _urlController = TextEditingController();
  final _passwordController = TextEditingController();
  late final TextEditingController _deviceController;
  bool _submitting = false;
  GatewaySyncErrorKind? _error;

  @override
  void initState() {
    super.initState();
    _deviceController = TextEditingController(text: defaultSyncDeviceName());
  }

  @override
  void dispose() {
    _urlController.dispose();
    _passwordController.dispose();
    _deviceController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) return;
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      await widget.ref.read(gatewaySyncProvider.notifier).pair(
        rawGatewayUrl: _urlController.text,
        password: _passwordController.text,
        deviceName: _deviceController.text,
      );
      if (mounted) Navigator.of(context).pop();
    } on GatewaySyncException catch (e) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _error = e.kind;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _error = GatewaySyncErrorKind.server;
        });
      }
    }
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
            l.syncConnectDialogTitle,
            style: theme.typography.body.lg.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 16),
          FTextField(
            key: const ValueKey('sync-gateway-url-field'),
            label: Text(l.syncGatewayUrlLabel),
            hint: l.syncGatewayUrlPlaceholder,
            enabled: !_submitting,
            control: .managed(controller: _urlController),
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.next,
          ),
          const SizedBox(height: 12),
          FTextField.password(
            key: const ValueKey('sync-site-password-field'),
            label: Text(l.syncSitePasswordLabel),
            enabled: !_submitting,
            style: serverSecretFieldStyle,
            suffixBuilder: buildServerSecretToggle,
            control: .managed(controller: _passwordController),
            textInputAction: TextInputAction.next,
          ),
          const SizedBox(height: 12),
          FTextField(
            key: const ValueKey('sync-device-name-field'),
            label: Text(l.syncDeviceNameLabel),
            enabled: !_submitting,
            control: .managed(controller: _deviceController),
            textInputAction: TextInputAction.done,
            onSubmit: (_) => _submit(),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            FAlert(
              key: const ValueKey('sync-connect-error'),
              variant: .destructive,
              title: Text(_syncErrorMessage(l, _error!)),
            ),
          ],
          const SizedBox(height: 20),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            spacing: 8,
            children: [
              FButton(
                builder: responsiveButtonContent,
                variant: .outline,
                mainAxisSize: MainAxisSize.min,
                onPress: _submitting ? null : () => Navigator.of(context).pop(),
                child: Text(l.cancel),
              ),
              FButton(
                key: const ValueKey('sync-connect-submit'),
                builder: responsiveButtonContent,
                variant: .primary,
                mainAxisSize: MainAxisSize.min,
                onPress: _submitting ? null : _submit,
                child: Text(_submitting ? l.syncConnecting : l.syncConnectSubmit),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _NativeSyncDevicesDialog extends StatefulWidget {
  const _NativeSyncDevicesDialog({required this.ref});

  final WidgetRef ref;

  @override
  State<_NativeSyncDevicesDialog> createState() =>
      _NativeSyncDevicesDialogState();
}

class _NativeSyncDevicesDialogState extends State<_NativeSyncDevicesDialog> {
  List<SyncDeviceTokenInfo>? _devices;
  GatewaySyncErrorKind? _error;
  bool _loading = true;
  String? _revokingId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await widget.ref
          .read(gatewaySyncProvider.notifier)
          .listDevices();
      if (!mounted) return;
      setState(() {
        _devices = list;
        _loading = false;
      });
    } on GatewaySyncException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.kind;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = GatewaySyncErrorKind.server;
        _loading = false;
      });
    }
  }

  Future<void> _revoke(SyncDeviceTokenInfo device) async {
    if (_revokingId != null) return;
    setState(() => _revokingId = device.id);
    try {
      await widget.ref
          .read(gatewaySyncProvider.notifier)
          .revokeDevice(device.id);
      if (!mounted) return;
      if (device.current) {
        Navigator.of(context).pop();
        return;
      }
      setState(() {
        _devices = _devices?.where((d) => d.id != device.id).toList();
        _revokingId = null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _revokingId = null;
        _error = GatewaySyncErrorKind.server;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = context.theme;
    final colors = theme.colors;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l.syncDevicesTitle,
            style: theme.typography.body.lg.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 16),
          if (_loading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Center(child: FCircularProgress()),
            )
          else if (_error != null)
            FAlert(
              variant: .destructive,
              title: Text(_syncErrorMessage(l, _error!)),
            )
          else if (_devices == null || _devices!.isEmpty)
            Text(
              l.syncDevicesEmpty,
              style: theme.typography.body.sm.copyWith(
                color: colors.mutedForeground,
              ),
            )
          else
            Column(
              spacing: 8,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final device in _devices!)
                  _DeviceRow(
                    device: device,
                    revoking: _revokingId == device.id,
                    onRevoke: () => _revoke(device),
                  ),
              ],
            ),
          const SizedBox(height: 20),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              FButton(
                builder: responsiveButtonContent,
                variant: .outline,
                mainAxisSize: MainAxisSize.min,
                onPress: () => Navigator.of(context).pop(),
                child: Text(l.close),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _WebSyncDevicesCard extends ConsumerStatefulWidget {
  const _WebSyncDevicesCard({required this.padding});

  final double padding;

  @override
  ConsumerState<_WebSyncDevicesCard> createState() =>
      _WebSyncDevicesCardState();
}

class _WebSyncDevicesCardState extends ConsumerState<_WebSyncDevicesCard> {
  String? _revokingId;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = context.theme;
    final colors = theme.colors;
    final devicesAsync = ref.watch(webSyncDevicesProvider);
    final devices = devicesAsync.value ?? const <SyncDeviceTokenInfo>[];

    return Surface(
      key: const ValueKey('web-sync-devices-section'),
      padding: widget.padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            spacing: 8,
            children: [
              Expanded(
                child: Text(
                  l.syncWebDevicesTitle,
                  style: theme.typography.body.md.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              FButton.icon(
                key: const ValueKey('web-sync-devices-refresh'),
                variant: .ghost,
                size: .sm,
                onPress: devicesAsync.isLoading
                    ? null
                    : () => ref.read(webSyncDevicesProvider.notifier).refresh(),
                child: const Icon(FLucideIcons.refreshCw, size: 15),
              ),
            ],
          ),
          const Divider(height: 20),
          if (devicesAsync.isLoading && devices.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Center(child: FCircularProgress()),
            )
          else if (devices.isEmpty)
            Text(
              l.syncDevicesEmpty,
              style: theme.typography.body.sm.copyWith(
                color: colors.mutedForeground,
              ),
            )
          else
            Column(
              spacing: 8,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final device in devices)
                  _DeviceRow(
                    device: device,
                    revoking: _revokingId == device.id,
                    onRevoke: () async {
                      setState(() => _revokingId = device.id);
                      try {
                        await ref
                            .read(webSyncDevicesProvider.notifier)
                            .revoke(device.id);
                      } finally {
                        if (mounted) setState(() => _revokingId = null);
                      }
                    },
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

class _DeviceRow extends StatelessWidget {
  const _DeviceRow({
    required this.device,
    required this.revoking,
    required this.onRevoke,
  });

  final SyncDeviceTokenInfo device;
  final bool revoking;
  final VoidCallback onRevoke;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = context.theme;
    final colors = theme.colors;
    return Row(
      spacing: 12,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 2,
            children: [
              Row(
                spacing: 6,
                children: [
                  Flexible(
                    child: Text(
                      device.deviceName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.typography.body.sm.copyWith(
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  if (device.current)
                    Text(
                      l.syncDeviceCurrent,
                      style: theme.typography.body.xs.copyWith(
                        color: colors.primary,
                      ),
                    ),
                ],
              ),
              Text(
                _formatSyncTime(context, device.lastUsedAtMs),
                style: theme.typography.body.xs.copyWith(
                  color: colors.mutedForeground,
                ),
              ),
            ],
          ),
        ),
        FButton(
          key: ValueKey('sync-revoke-${device.id}'),
          builder: responsiveButtonContent,
          size: .sm,
          variant: .outline,
          mainAxisSize: MainAxisSize.min,
          onPress: revoking ? null : onRevoke,
          child: Text(l.syncDeviceRevoke),
        ),
      ],
    );
  }
}
