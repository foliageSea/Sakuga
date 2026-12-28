part of 'detail_page.dart';

/// Primary series and season action: plays the episode to watch next.
///
/// Seasons resolve the episode from their already-loaded episode list. Series
/// load the full episode list only when pressed, so opening a series does not
/// fetch every episode up front.
class _PlayButton extends ConsumerStatefulWidget {
  const _PlayButton({
    required this.userId,
    required this.seriesId,
    required this.seasonId,
  });

  final String? userId;
  final String? seriesId;
  final String? seasonId;

  @override
  ConsumerState<_PlayButton> createState() => _PlayButtonState();
}

class _PlayButtonState extends ConsumerState<_PlayButton> {
  bool _busy = false;
  Object? _error;

  EpisodesQuery? get _query {
    final userId = widget.userId;
    final seriesId = widget.seriesId;
    if (userId == null || seriesId == null) return null;
    return (userId: userId, seriesId: seriesId, seasonId: widget.seasonId);
  }

  Future<void> _playSeries(EpisodesQuery query) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final episodes = await ref.read(seriesEpisodesProvider(query).future);
      if (!mounted) return;
      final next = resolveNextEpisode(episodes);
      if (next == null) {
        setState(() => _error = const AppException(FailureKind.invalidData));
        return;
      }
      context.push(playerLocation(next.episode.id));
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _button(String label, VoidCallback? onPress) => FButton(
    key: const ValueKey('detail-play'),
    builder: responsiveButtonContent,
    size: .lg,
    onPress: onPress,
    prefix: _busy
        ? const SizedBox(width: 18, height: 18, child: FCircularProgress())
        : const Icon(FLucideIcons.play),
    child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
  );

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final query = _query;
    if (query == null) return _button(l.playPlayback, null);
    if (query.seasonId == null) {
      final button = _button(
        l.playPlayback,
        _busy ? null : () => _playSeries(query),
      );
      final error = _error;
      if (error == null) return button;
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          button,
          const SizedBox(height: 8),
          Semantics(liveRegion: true, child: ErrorNotice(error)),
        ],
      );
    }
    return ref
        .watch(seriesEpisodesProvider(query))
        .when(
          data: (episodes) {
            final next = resolveNextEpisode(episodes);
            if (next == null) return const SizedBox.shrink();
            final number = next.episode.indexNumber;
            final label = number == null
                ? l.playPlayback
                : next.resume
                ? l.resumeEpisodeNumber(number)
                : l.playEpisodeNumber(number);
            return _button(
              label,
              () => context.push(playerLocation(next.episode.id)),
            );
          },
          loading: () => _button(l.playPlayback, null),
          error: (_, _) => const SizedBox.shrink(),
        );
  }
}


class _DetailPlayedButton extends ConsumerStatefulWidget {
  const _DetailPlayedButton({
    required this.client,
    required this.userId,
    required this.item,
    required this.displayName,
    this.seriesId,
    this.seasonId,
  });

  final MediaServerClient client;
  final String userId;
  final MediaItem item;
  final String displayName;
  final String? seriesId;
  final String? seasonId;

  @override
  ConsumerState<_DetailPlayedButton> createState() =>
      _DetailPlayedButtonState();
}

class _DetailPlayedButtonState extends ConsumerState<_DetailPlayedButton> {
  bool _busy = false;
  bool _confirming = false;
  bool? _playedOverride;

  bool get _isContainer =>
      widget.item.isSeries || widget.item.type == MediaType.season;

  @override
  void didUpdateWidget(covariant _DetailPlayedButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.client != widget.client ||
        oldWidget.userId != widget.userId ||
        oldWidget.item.id != widget.item.id ||
        oldWidget.item.played != widget.item.played) {
      _playedOverride = null;
    }
  }

  bool _resolvePlayed(List<MediaItem>? episodes) {
    if (_playedOverride != null) return _playedOverride!;
    if (_isContainer && episodes != null && episodes.isNotEmpty) {
      return episodes.every((e) => e.played);
    }
    return widget.item.played;
  }

  Future<void> _toggle(bool currentlyPlayed) async {
    if (_busy || _confirming) return;
    final client = widget.client;
    final userId = widget.userId;
    final item = widget.item;
    final target = !currentlyPlayed;
    if (_isContainer) {
      setState(() => _confirming = true);
      bool? confirmed;
      try {
        final l = context.l10n;
        confirmed = await showPlayedConfirmDialog(
          context,
          title: target ? l.markAsPlayed : l.markAsUnplayed,
          message: target
              ? l.markAsPlayedConfirm(widget.displayName)
              : l.markAsUnplayedConfirm(widget.displayName),
          confirmLabel: target ? l.markAsPlayed : l.markAsUnplayed,
        );
      } finally {
        if (mounted) setState(() => _confirming = false);
      }
      if (confirmed != true ||
          !mounted ||
          widget.client != client ||
          widget.userId != userId ||
          widget.item.id != item.id) {
        return;
      }
    }
    setState(() => _busy = true);
    try {
      var episodeIds = const <String>[];
      if (_isContainer && widget.seriesId != null) {
        try {
          final query = (
            userId: userId,
            seriesId: widget.seriesId!,
            seasonId: widget.seasonId,
          );
          final episodes = await ref.read(seriesEpisodesProvider(query).future);
          episodeIds = [for (final ep in episodes) ep.id];
        } catch (_) {
          // Best-effort: still update the container item itself.
        }
      }
      final remote = client.server.type.supportsRemotePlayed;
      await setMediaItemsPlayed(
        ref: ref,
        client: client,
        userId: userId,
        itemIds: remote ? [item.id] : [item.id, ...episodeIds],
        played: target,
        clearLocalIds: remote ? episodeIds : const [],
      );
      if (mounted &&
          widget.client == client &&
          widget.userId == userId &&
          widget.item.id == item.id) {
        setState(() => _playedOverride = target);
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
    final query =
        _isContainer && widget.seriesId != null && widget.seasonId != null
        ? (
            userId: widget.userId,
            seriesId: widget.seriesId!,
            seasonId: widget.seasonId,
          )
        : null;
    if (query != null) {
      ref.listen(seriesEpisodesProvider(query), (_, _) {
        if (_playedOverride != null && mounted) {
          setState(() => _playedOverride = null);
        }
      });
    }
    final episodes = query == null
        ? null
        : ref.watch(seriesEpisodesProvider(query)).value;
    final played = _resolvePlayed(episodes);
    final label = played ? l.markAsUnplayed : l.markAsPlayed;
    return FTooltip(
      tipBuilder: (context, controller) => Text(_busy ? l.saving : label),
      child: FButton.icon(
        key: const ValueKey('detail-played-status'),
        variant: .outline,
        style: detailOutlineButtonStyle(context),
        size: .lg,
        semanticsLabel: label,
        onPress: _busy || _confirming ? null : () => _toggle(played),
        child: _busy
            ? const SizedBox(width: 16, height: 16, child: FCircularProgress())
            : Icon(
                played ? FLucideIcons.checkCheck : FLucideIcons.check,
                color: played ? context.theme.colors.primary : null,
              ),
      ),
    );
  }
}

class _MovieDownloadButton extends ConsumerWidget {
  const _MovieDownloadButton({
    required this.server,
    required this.userId,
    required this.item,
  });

  final ServerProfile server;
  final String userId;
  final MediaItem item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final record = ref.watch(
      downloadManagerProvider.select(
        (s) => s.findByItemId(
          item.id,
          serverId: server.id,
          userId: userId,
        ),
      ),
    );
    final status = record?.status;
    final icon = switch (status) {
      DownloadStatus.completed => const Icon(FLucideIcons.circleCheck),
      DownloadStatus.downloading ||
      DownloadStatus.preparing ||
      DownloadStatus.queued => const SizedBox(
        width: 16,
        height: 16,
        child: FCircularProgress(),
      ),
      DownloadStatus.failed => const Icon(FLucideIcons.circleAlert),
      _ => const Icon(FLucideIcons.download),
    };
    return FButton.icon(
      key: const ValueKey('detail-movie-download'),
      variant: .outline,
      style: detailOutlineButtonStyle(context),
      size: .lg,
      semanticsLabel: status == DownloadStatus.completed
          ? l.downloadCached
          : l.downloadAction,
      onPress: () {
        if (record == null || status == DownloadStatus.failed) {
          showDownloadConfigSheet(
            context: context,
            server: server,
            userId: userId,
            title: item.name,
            items: [item],
          );
        } else if (status == DownloadStatus.completed) {
          context.go('/downloads');
        } else if (status != null && status.isActive) {
          ref.read(downloadManagerProvider.notifier).pauseTask(record.id);
        } else {
          ref.read(downloadManagerProvider.notifier).resumeTask(record.id);
        }
      },
      child: icon,
    );
  }
}

class _SeriesDownloadButton extends ConsumerStatefulWidget {
  const _SeriesDownloadButton({
    required this.server,
    required this.userId,
    required this.seriesId,
    required this.seasonId,
    required this.title,
  });

  final ServerProfile server;
  final String userId;
  final String? seriesId;
  final String? seasonId;
  final String title;

  @override
  ConsumerState<_SeriesDownloadButton> createState() =>
      _SeriesDownloadButtonState();
}

class _SeriesDownloadButtonState extends ConsumerState<_SeriesDownloadButton> {
  bool _loading = false;

  Future<void> _openSheet() async {
    final seriesId = widget.seriesId;
    if (_loading || seriesId == null) return;
    setState(() => _loading = true);
    try {
      final query = (
        userId: widget.userId,
        seriesId: seriesId,
        seasonId: widget.seasonId,
      );
      final episodes = await ref.read(seriesEpisodesProvider(query).future);
      if (!mounted || episodes.isEmpty) return;
      await showDownloadConfigSheet(
        context: context,
        server: widget.server,
        userId: widget.userId,
        title: widget.title,
        items: episodes,
        seriesId: seriesId,
        seasonId: widget.seasonId,
      );
    } catch (_) {
      // Ignore transient load error; episodes section displays error state.
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return FButton.icon(
      key: const ValueKey('detail-series-download'),
      variant: .outline,
      style: detailOutlineButtonStyle(context),
      size: .lg,
      semanticsLabel: context.l10n.downloadSeason,
      onPress: _loading ? null : _openSheet,
      child: _loading
          ? const SizedBox(width: 16, height: 16, child: FCircularProgress())
          : const Icon(FLucideIcons.download),
    );
  }
}


class _WebDavMetadataMatchButton extends ConsumerWidget {
  const _WebDavMetadataMatchButton({
    required this.server,
    required this.item,
    required this.displayName,
    this.seriesId,
  });

  final ServerProfile server;
  final MediaItem item;
  final String? seriesId;
  final String displayName;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final targetId = item.type == MediaType.season
        ? (seriesId ?? item.seriesId ?? item.id)
        : item.id;
    final codec = WebDavPathCodec();
    final path = codec.decode(targetId);
    if (path == null || path == '/') return const SizedBox.shrink();
    final isDir = codec.isFolderId(targetId);
    final mediaKind =
        item.type == MediaType.series || item.type == MediaType.season
        ? MetadataMediaKind.series
        : MetadataMediaKind.movie;

    return FButton.icon(
      key: const ValueKey('detail-webdav-metadata-match'),
      variant: .outline,
      style: detailOutlineButtonStyle(context),
      size: .lg,
      semanticsLabel: l.metadataMatchAction,
      onPress: () async {
        final seasonNumber = item.type == MediaType.season
            ? item.indexNumber
            : null;
        if (kIsWeb || server.isGatewayHostedLocal) {
          final gateway = kIsWeb
              ? ref.read(gatewayMetadataClientProvider)
              : switch (ref.read(nativeSyncGatewayApiProvider)) {
                  final api? => GatewayMetadataClient(api),
                  null => null,
                };
          if (gateway == null) return;
          final targetServerId = server.isGatewayHostedLocal
              ? server.gatewayServerId
              : server.id;
          await showMetadataMatchDialog(
            context,
            serverId: server.id,
            normalizedPath: path,
            isDirectory: isDir,
            mediaKind: mediaKind,
            displayName: displayName,
            seasonNumber: seasonNumber,
            searchOverride: (query, {required kind, provider}) => gateway.search(
              targetServerId,
              query,
              kind: kind,
              provider: provider,
            ),
            applyOverride: (cand) => gateway.setManualBinding(
              targetServerId,
              path,
              cand,
              seasonNumber: seasonNumber,
            ),
            clearOverride: () => gateway.clearBinding(targetServerId, path),
          );
          return;
        }
        await showMetadataMatchDialog(
          context,
          serverId: server.id,
          normalizedPath: path,
          isDirectory: isDir,
          mediaKind: mediaKind,
          displayName: displayName,
          seasonNumber: seasonNumber,
        );
      },
      child: const _MetadataMatchIcon(),
    );
  }
}

/// Custom vector "metadata match / identify" glyph drawn on a 24×24 Lucide grid:
/// a rounded metadata card with two title lines and an inset magnifying glass at
/// the bottom-right corner.
class _MetadataMatchIcon extends StatelessWidget {
  const _MetadataMatchIcon();

  @override
  Widget build(BuildContext context) {
    final iconTheme = IconTheme.of(context);
    final size = iconTheme.size ?? 20;
    final color = iconTheme.color ?? context.theme.colors.foreground;
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(painter: _MetadataMatchIconPainter(color)),
    );
  }
}

class _MetadataMatchIconPainter extends CustomPainter {
  const _MetadataMatchIconPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.shortestSide / 24;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    canvas.save();
    canvas.scale(scale, scale);

    // Rounded metadata card frame, open at the bottom-right for the search lens.
    final card = Path()
      ..moveTo(10.5, 20)
      ..lineTo(5.2, 20)
      ..quadraticBezierTo(3, 20, 3, 17.8)
      ..lineTo(3, 5.2)
      ..quadraticBezierTo(3, 3, 5.2, 3)
      ..lineTo(16.8, 3)
      ..quadraticBezierTo(19, 3, 19, 5.2)
      ..lineTo(19, 10);
    canvas.drawPath(card, paint);

    // Two metadata title / info lines inside the card.
    canvas.drawLine(const Offset(7, 8), const Offset(14.5, 8), paint);
    canvas.drawLine(const Offset(7, 12), const Offset(11, 12), paint);

    // Magnifying glass (search / fix match) at bottom-right.
    canvas.drawCircle(const Offset(16.5, 16.5), 3.5, paint);
    canvas.drawLine(const Offset(19.0, 19.0), const Offset(21.2, 21.2), paint);

    canvas.restore();
  }

  @override
  bool shouldRepaint(_MetadataMatchIconPainter oldDelegate) =>
      oldDelegate.color != color;
}

class _DetailCastButton extends ConsumerStatefulWidget {
  const _DetailCastButton({
    required this.userId,
    required this.item,
    this.seriesId,
    this.seasonId,
  });

  final String userId;
  final MediaItem item;
  final String? seriesId;
  final String? seasonId;

  @override
  ConsumerState<_DetailCastButton> createState() => _DetailCastButtonState();
}

class _DetailCastButtonState extends ConsumerState<_DetailCastButton> {
  bool _loading = false;

  Future<void> _onPress() async {
    if (_loading) return;
    if (widget.item.type == MediaType.movie) {
      await showCastDevicePicker(context, itemId: widget.item.id);
      return;
    }
    final resolvedSeriesId = widget.seriesId;
    if (resolvedSeriesId == null) return;
    setState(() => _loading = true);
    try {
      final episodes = await ref.read(
        seriesEpisodesProvider((
          userId: widget.userId,
          seriesId: resolvedSeriesId,
          seasonId: widget.seasonId,
        )).future,
      );
      if (!mounted || episodes.isEmpty) return;
      final next = resolveNextEpisode(episodes);
      if (next == null) return;
      await showCastDevicePicker(
        context,
        itemId: next.episode.id,
        episodesHint: episodes,
      );
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final isCasting = ref.watch(
      castControllerProvider.select((s) => s.isCasting),
    );
    return FButton.icon(
      key: const ValueKey('detail-dlna-cast'),
      variant: .outline,
      size: .lg,
      semanticsLabel: l.castAction,
      onPress: _loading ? null : _onPress,
      child: _loading
          ? const SizedBox(
              width: 18,
              height: 18,
              child: FCircularProgress(),
            )
          : Icon(
              FLucideIcons.cast,
              color: isCasting ? context.theme.colors.primary : null,
            ),
    );
  }
}
