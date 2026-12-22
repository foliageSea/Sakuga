import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';

import '../../data/media_server/media_models.dart';
import '../../data/media_server/media_server_client.dart';
import '../../data/media_server/server_profile.dart';
import '../../shared/app_toast.dart';
import '../../shared/localization.dart';
import '../../shared/responsive_button.dart';
import '../../shared/widgets.dart';
import '../home/home_providers.dart';
import '../library/library_providers.dart';
import '../player/playback_progress_repository.dart';
import 'detail_providers.dart';

// Keep the refresh callback alive for the container's lifetime so navigation
// away from the detail route does not leave the home list stale.
final refreshPlayedItemsProvider = Provider((ref) {
  return (MediaServerClient client, String userId) {
    if (!ref.mounted) return;
    final library = ref.read(libraryViewsProvider).value;
    if (ref.read(activeServerProvider) != client.server ||
        library?.client != client ||
        library?.userId != userId) {
      return;
    }
    ref.invalidate(libraryItemProvider);
    ref.invalidate(seriesEpisodesProvider);
    ref.invalidate(seriesSeasonsProvider);
    ref.invalidate(libraryItemsProvider);
    ref.invalidate(resumeItemsProvider);
    ref.invalidate(latestItemsProvider);
    ref.invalidate(localPlaybackProgressEntriesProvider);
    ref.invalidate(localPlaybackProgressTicksProvider);
  };
});

/// Updates watched status for one or more items, routing to the remote server
/// for Jellyfin/Emby (or Web Gateway for all servers) and to local SQLite
/// storage for native local-progress servers (WebDAV, OpenList, UGREEN, fnOS).
Future<void> setMediaItemsPlayed({
  required WidgetRef ref,
  required MediaServerClient client,
  required String userId,
  required List<String> itemIds,
  required bool played,
  List<String> clearLocalIds = const [],
}) async {
  final uniqueIds = itemIds.toSet().toList();
  if (uniqueIds.isEmpty) return;
  final server = client.server;
  final repository = ref.read(playbackProgressRepositoryProvider);
  final refresh = ref.read(refreshPlayedItemsProvider);
  if (server.type.supportsRemotePlayed || kIsWeb) {
    // Capture old checkpoints before the request so a new save made while the
    // request is in flight is preserved by conditional removal.
    final idsToClear = {...uniqueIds, ...clearLocalIds};
    final pending = <String, int>{};
    for (final id in idsToClear) {
      final ticks = await repository.load(
        serverId: server.id,
        userId: userId,
        itemId: id,
      );
      if (ticks != null) pending[id] = ticks;
    }
    for (var i = 0; i < uniqueIds.length; i += 4) {
      final chunk = uniqueIds.skip(i).take(4);
      await Future.wait(
        chunk.map((id) => client.setPlayed(userId, id, played: played)),
      );
    }
    for (final entry in pending.entries) {
      await repository.clearIfMatches(
        serverId: server.id,
        userId: userId,
        itemId: entry.key,
        positionTicks: entry.value,
      );
    }
  } else {
    await repository.setPlayedBatch(
      serverId: server.id,
      userId: userId,
      itemIds: {...uniqueIds, ...clearLocalIds},
      played: played,
    );
  }
  refresh(client, userId);
}

/// Shows a confirmation dialog for manual played/unplayed actions.
Future<bool?> showPlayedConfirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
}) {
  final l = context.l10n;
  return showFDialog<bool>(
    context: context,
    useRootNavigator: true,
    useSafeArea: true,
    builder: (context, style, animation) => FDialog(
      constraints: const BoxConstraints(maxWidth: 400),
      animation: animation,
      builder: (context, style) => SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              title,
              style: context.theme.typography.body.lg.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            Text(message),
            const SizedBox(height: 20),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 8,
              children: [
                FButton(
                  key: const ValueKey('played-status-cancel'),
                  builder: responsiveButtonContent,
                  mainAxisSize: MainAxisSize.min,
                  variant: .ghost,
                  onPress: () => Navigator.of(context).pop(false),
                  child: Text(l.cancel),
                ),
                FButton(
                  key: const ValueKey('played-status-confirm'),
                  builder: responsiveButtonContent,
                  mainAxisSize: MainAxisSize.min,
                  onPress: () => Navigator.of(context).pop(true),
                  child: Text(confirmLabel),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

/// Updates one playable item's status, keeping pending progress and cached lists
/// consistent with the explicit server or local action.
class PlayedStatusButton extends ConsumerStatefulWidget {
  const PlayedStatusButton({
    required this.client,
    required this.userId,
    required this.item,
    this.iconOnly = false,
    super.key,
  });

  final MediaServerClient client;
  final String userId;
  final MediaItem item;
  final bool iconOnly;

  @override
  ConsumerState<PlayedStatusButton> createState() => _PlayedStatusButtonState();
}

class _PlayedStatusButtonState extends ConsumerState<PlayedStatusButton> {
  bool _busy = false;
  bool _confirming = false;
  bool? _played;
  Object? _error;

  @override
  void didUpdateWidget(covariant PlayedStatusButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.client != widget.client ||
        oldWidget.userId != widget.userId ||
        oldWidget.item.id != widget.item.id) {
      _played = null;
      _error = null;
    } else if (oldWidget.item.played != widget.item.played) {
      _played = null;
    }
  }

  Future<void> _toggle() async {
    if (_busy || _confirming) return;
    final client = widget.client;
    final server = client.server;
    final userId = widget.userId;
    final itemId = widget.item.id;
    final played = widget.iconOnly || !(_played ?? widget.item.played);
    if (played) {
      setState(() => _confirming = true);
      bool? confirmed;
      try {
        final l = context.l10n;
        final name = widget.item.displayTitle;
        final episode = widget.item.displaySubtitle;
        confirmed = await showPlayedConfirmDialog(
          context,
          title: l.markAsPlayed,
          message: l.markAsPlayedConfirm(
            episode == null ? name : '$name · $episode',
          ),
          confirmLabel: l.markAsPlayed,
        );
      } finally {
        if (mounted) setState(() => _confirming = false);
      }
      if (confirmed != true ||
          !_matches(client, userId, itemId) ||
          ref.read(activeServerProvider) != server) {
        return;
      }
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await setMediaItemsPlayed(
        ref: ref,
        client: client,
        userId: userId,
        itemIds: [itemId],
        played: played,
      );
      if (_matches(client, userId, itemId)) {
        setState(() => _played = played);
      }
    } catch (error) {
      if (_matches(client, userId, itemId)) {
        setState(() => _error = error);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool _matches(MediaServerClient client, String userId, String itemId) =>
      mounted &&
      widget.client == client &&
      widget.userId == userId &&
      widget.item.id == itemId;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final label = !widget.iconOnly && (_played ?? widget.item.played)
        ? l.markAsUnplayed
        : l.markAsPlayed;
    if (widget.iconOnly) {
      final hint = _error == null
          ? (_busy ? l.saving : label)
          : '${failureMessage(context, _error!)} ${l.retry}';
      return FTooltip(
        tipBuilder: (context, controller) => Text(hint),
        child: Semantics(
          liveRegion: _error != null,
          child: FButton.icon(
            key: ValueKey('played-status-${widget.item.id}'),
            variant: .ghost,
            size: .sm,
            onPress: _busy || _confirming ? null : _toggle,
            semanticsLabel: '${widget.item.name}: $hint',
            builder: (context, _, _, _) {
              if (_busy) {
                return const SizedBox(
                  width: 16,
                  height: 16,
                  child: FCircularProgress(),
                );
              }
              final variants = FButtonData.of(context).variants;
              // Use the Ghost foreground over its hover/press fill, and keep
              // the white, shadowed icon legible over artwork at rest.
              final filled =
                  variants.contains(FTappableVariant.hovered) ||
                  variants.contains(FTappableVariant.pressed);
              return Icon(
                _error != null ? FLucideIcons.circleAlert : FLucideIcons.check,
                color: _error != null
                    ? context.theme.colors.destructive
                    : filled
                    ? null
                    : const Color(0xFFFFFFFF),
                shadows: filled
                    ? null
                    : const [Shadow(color: Color(0xCC000000), blurRadius: 4)],
              );
            },
          ),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        FButton(
          key: ValueKey('played-status-${widget.item.id}'),
          variant: .outline,
          mainAxisSize: MainAxisSize.min,
          builder: responsiveButtonContent,
          onPress: _busy || _confirming ? null : _toggle,
          semanticsLabel: '${widget.item.name}: $label',
          prefix: _busy
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: FCircularProgress(),
                )
              : Icon(
                  (_played ?? widget.item.played)
                      ? FLucideIcons.undo2
                      : FLucideIcons.check,
                ),
          child: Text(
            _busy ? l.saving : label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: 8),
          Semantics(liveRegion: true, child: ErrorNotice(_error!)),
        ],
      ],
    );
  }
}

/// Compact interactive watched-status badge placed at the top-left of an
/// episode preview card. Toggles played/unplayed without a confirmation dialog.
class EpisodePlayedBadge extends ConsumerStatefulWidget {
  const EpisodePlayedBadge({
    required this.client,
    required this.userId,
    required this.item,
    required this.cardHovered,
    this.playedKey,
    super.key,
  });

  final MediaServerClient client;
  final String userId;
  final MediaItem item;
  final bool cardHovered;
  final Key? playedKey;

  @override
  ConsumerState<EpisodePlayedBadge> createState() => _EpisodePlayedBadgeState();
}

class _EpisodePlayedBadgeState extends ConsumerState<EpisodePlayedBadge> {
  bool _busy = false;
  bool? _played;

  @override
  void didUpdateWidget(covariant EpisodePlayedBadge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.client != widget.client ||
        oldWidget.userId != widget.userId ||
        oldWidget.item.id != widget.item.id ||
        oldWidget.item.played != widget.item.played) {
      _played = null;
    }
  }

  Future<void> _toggle() async {
    if (_busy) return;
    final client = widget.client;
    final userId = widget.userId;
    final itemId = widget.item.id;
    final target = !(_played ?? widget.item.played);
    setState(() => _busy = true);
    try {
      await setMediaItemsPlayed(
        ref: ref,
        client: client,
        userId: userId,
        itemIds: [itemId],
        played: target,
      );
      if (mounted &&
          widget.client == client &&
          widget.userId == userId &&
          widget.item.id == itemId) {
        setState(() => _played = target);
      }
    } catch (error) {
      if (mounted) {
        showAppToast(
          context,
          failureMessage(context, error),
          type: AppToastType.error,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final played = _played ?? widget.item.played;
    final mobile = isMobileLayout(context);
    final label = played ? l.markAsUnplayed : l.markAsPlayed;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final duration = reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 150);
    final opacity = played || _busy || widget.cardHovered
        ? 1.0
        : (mobile ? 0.55 : 0.0);

    return AnimatedOpacity(
      opacity: opacity,
      duration: duration,
      child: IgnorePointer(
        ignoring: opacity == 0,
        child: FTooltip(
          tipBuilder: (context, controller) => Text(_busy ? l.saving : label),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _busy ? null : _toggle,
            child: Semantics(
              button: true,
              label: '${widget.item.name}: $label',
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: Container(
                  key: played ? widget.playedKey : null,
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: played
                        ? context.theme.colors.primary
                        : const Color(0x99000000),
                  ),
                  child: Center(
                    child: _busy
                        ? const SizedBox(
                            width: 12,
                            height: 12,
                            child: FCircularProgress(),
                          )
                        : Icon(
                            FLucideIcons.check,
                            size: 14,
                            color: played
                                ? context.theme.colors.primaryForeground
                                : const Color(0xFFFFFFFF),
                          ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
