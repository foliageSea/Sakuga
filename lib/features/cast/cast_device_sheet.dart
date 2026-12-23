import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';
import 'package:sakuga_media/data/dlna/dlna_models.dart';

import '../../data/media_server/media_models.dart';
import '../../shared/app_toast.dart';
import '../../shared/localization.dart';
import '../../shared/responsive_button.dart';
import 'cast_controller.dart';
import 'cast_platform.dart';

const castRoutePath = '/cast';

/// Opens the DLNA device picker dialog and starts casting [itemId] (or
/// switches devices when [switchOnly] is true).
///
/// Returns `true` when casting started or switched successfully.
Future<bool> showCastDevicePicker(
  BuildContext context, {
  String? itemId,
  Duration? startPosition,
  List<MediaItem>? episodesHint,
  bool switchOnly = false,
  bool replaceCurrentRoute = false,
  Future<void> Function()? beforeStartCast,
}) async {
  if (!isDlnaCastSupported) return false;
  final selected = await showFDialog<DlnaDevice>(
    context: context,
    useRootNavigator: true,
    useSafeArea: true,
    builder: (context, style, animation) => FDialog(
      constraints: const BoxConstraints(maxWidth: 440, maxHeight: 540),
      animation: animation,
      builder: (context, style) => _CastDevicePickerBody(
        switchOnly: switchOnly,
      ),
    ),
  );
  if (selected == null || !context.mounted) return false;

  final container = ProviderScope.containerOf(context, listen: false);
  final controller = container.read(castControllerProvider.notifier);

  if (switchOnly) {
    await controller.switchDevice(selected);
    if (context.mounted) {
      showAppToast(
        context,
        context.l10n.castSwitchedDevice(selected.friendlyName),
        type: AppToastType.success,
      );
    }
    return true;
  }

  if (itemId == null || itemId.isEmpty) return false;

  if (beforeStartCast != null) {
    await beforeStartCast();
  }
  if (!context.mounted) return false;

  final ok = await controller.startCast(
    device: selected,
    itemId: itemId,
    startPosition: startPosition,
    episodesHint: episodesHint,
  );
  if (!context.mounted) return ok;

  if (!ok) {
    showAppToast(
      context,
      context.l10n.castFailed(selected.friendlyName),
      type: AppToastType.error,
    );
    return false;
  }

  if (replaceCurrentRoute) {
    context.replace(castRoutePath);
  } else {
    unawaited(context.push(castRoutePath));
  }
  return true;
}

class _CastDevicePickerBody extends ConsumerStatefulWidget {
  const _CastDevicePickerBody({required this.switchOnly});

  final bool switchOnly;

  @override
  ConsumerState<_CastDevicePickerBody> createState() =>
      _CastDevicePickerBodyState();
}

class _CastDevicePickerBodyState extends ConsumerState<_CastDevicePickerBody> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(ref.read(castControllerProvider.notifier).scanDevices());
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = context.theme;
    final colors = theme.colors;
    final castState = ref.watch(castControllerProvider);
    final activeUdn = castState.session?.device.udn;

    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l.castSelectDevice,
                      style: theme.typography.body.lg.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      l.castSelectDeviceSubtitle,
                      style: theme.typography.body.xs.copyWith(
                        color: colors.mutedForeground,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              FButton.icon(
                key: const ValueKey('cast-rescan'),
                variant: .outline,
                size: .sm,
                semanticsLabel: l.refresh,
                onPress: castState.scanning
                    ? null
                    : () => ref
                          .read(castControllerProvider.notifier)
                          .scanDevices(),
                child: castState.scanning
                    ? const SizedBox(
                        width: 15,
                        height: 15,
                        child: FCircularProgress(),
                      )
                    : const Icon(FLucideIcons.refreshCw, size: 15),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Flexible(
            child: castState.devices.isEmpty
                ? _EmptyDevicesView(scanning: castState.scanning)
                : ListView.separated(
                    shrinkWrap: true,
                    itemCount: castState.devices.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final device = castState.devices[index];
                      final connected = device.udn == activeUdn;
                      return _DeviceTile(
                        device: device,
                        connected: connected,
                        onTap: () => Navigator.of(context).pop(device),
                      );
                    },
                  ),
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              FButton(
                key: const ValueKey('cast-picker-close'),
                builder: responsiveButtonContent,
                mainAxisSize: MainAxisSize.min,
                variant: .outline,
                size: .sm,
                onPress: () => Navigator.of(context).pop(),
                child: Text(l.cancel),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _EmptyDevicesView extends StatelessWidget {
  const _EmptyDevicesView({required this.scanning});

  final bool scanning;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = context.theme;
    final colors = theme.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (scanning)
            const FCircularProgress()
          else
            Icon(
              FLucideIcons.cast,
              size: 32,
              color: colors.mutedForeground,
            ),
          const SizedBox(height: 12),
          Text(
            scanning ? l.castScanning : l.castNoDevices,
            textAlign: TextAlign.center,
            style: theme.typography.body.sm.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            l.castNoDevicesHint,
            textAlign: TextAlign.center,
            style: theme.typography.body.xs.copyWith(
              color: colors.mutedForeground,
            ),
          ),
        ],
      ),
    );
  }
}

class _DeviceTile extends StatelessWidget {
  const _DeviceTile({
    required this.device,
    required this.connected,
    required this.onTap,
  });

  final DlnaDevice device;
  final bool connected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = context.theme;
    final colors = theme.colors;
    return GestureDetector(
      key: ValueKey('cast-device-${device.udn}'),
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: connected
              ? colors.primary.withValues(alpha: 0.10)
              : colors.foreground.withValues(alpha: 0.04),
          borderRadius: theme.style.borderRadius.md,
          border: Border.all(
            color: connected ? colors.primary : colors.border,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              Icon(
                FLucideIcons.tv,
                size: 18,
                color: connected ? colors.primary : colors.foreground,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      device.friendlyName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.typography.body.sm.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      device.subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.typography.body.xs.copyWith(
                        color: colors.mutedForeground,
                      ),
                    ),
                  ],
                ),
              ),
              if (connected) ...[
                const SizedBox(width: 8),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.primary.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    child: Text(
                      l.castConnected,
                      style: theme.typography.body.xs.copyWith(
                        color: colors.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
