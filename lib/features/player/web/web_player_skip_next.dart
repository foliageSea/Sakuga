part of 'web_player_page.dart';

mixin _WebPlayerSkipNext on _WebPlayerPageBase {
  @override
  void _initSkipNext() {
    _skipNext = PlayerSkipNextController(
      onSeek: (target) => _controller.seek(target),
      onPlayNext: _playNextEpisodeAuto,
    );
    final settings = ref.read(settingsProvider);
    _skipNext.updatePreferences(
      skipIntro: settings.skipIntroBehavior,
      skipOutro: settings.skipOutroBehavior,
      autoPlayNext: settings.autoPlayNextEpisode,
    );
  }

  Future<void> _playNextEpisodeAuto(MediaItem episode) async {
    if (_exiting || _switching.value || episode.id == _itemId.value) return;
    final opening = _open(
      itemId: episode.id,
      changeItem: true,
      autoPlay: true,
    );
    context.replace(playerLocation(episode.id));
    await opening;
  }

  Duration? _currentTotalDuration() {
    if (_controller.duration > Duration.zero) return _controller.duration;
    return _active?.item.runtime;
  }

  void _recomputeSkipSegments() {
    final chapters = _active?.item.chapters ?? const <MediaChapter>[];
    final resolved = resolveMediaSegments(
      serverSegments: _serverSegments,
      chapters: chapters,
      manualRule: _manualSkipRule,
      totalDuration: _currentTotalDuration(),
    );
    _skipNext.updateSegments(resolved);
  }

  @override
  void _prepareSkipNextForActive(_ActivePlayback active, int generation) {
    _serverSegments = const [];
    _manualSkipRule = null;
    final item = active.item;
    final seriesId = item.seriesId;
    final knownDuration = _currentTotalDuration();

    _skipNext.resetForMedia(
      itemId: item.id,
      isEpisode: item.isEpisode || (seriesId != null && seriesId.isNotEmpty),
      segments: resolveMediaSegments(
        chapters: item.chapters,
        totalDuration: knownDuration,
      ),
      initialResumePosition: active.source.initialPosition,
      knownDuration: knownDuration,
    );

    unawaited(
      active.client
          .mediaSegments(active.userId, item.id)
          .then((segments) {
            if (!mounted || _exiting || generation != _generation) return;
            _serverSegments = segments;
            _recomputeSkipSegments();
          })
          .catchError((_) {}),
    );

    if (seriesId != null && seriesId.isNotEmpty) {
      unawaited(
        ref
            .read(skipRuleRepositoryProvider)
            .load(serverId: active.client.server.id, seriesId: seriesId)
            .then((rule) {
              if (!mounted || _exiting || generation != _generation) return;
              _manualSkipRule = rule;
              _recomputeSkipSegments();
            })
            .catchError((_) {}),
      );

      unawaited(
        ref
            .read(
              seriesEpisodesProvider((
                userId: active.userId,
                seriesId: seriesId,
                seasonId: null,
              )).future,
            )
            .then((episodes) {
              if (!mounted || _exiting || generation != _generation) return;
              _skipNext.updateNextEpisode(
                resolveNextUpEpisode(episodes, item.id),
              );
            })
            .catchError((_) {}),
      );
    }
  }

  @override
  void _feedSkipNextProgress(_ActivePlayback active) {
    if (_loading || _failed || _exiting || active.closed) return;
    final duration = _currentTotalDuration() ?? Duration.zero;
    if (duration > Duration.zero && _manualSkipRule != null) {
      _recomputeSkipSegments();
    }
    _skipNext.onProgress(
      position: _controller.position + active.source.positionOffset,
      duration: duration,
      playing: _controller.playing,
      completed: _controller.ended,
    );
  }

  Future<void> _openSkipRuleDialog() async {
    final active = _active;
    final seriesId = active?.item.seriesId;
    if (active == null ||
        seriesId == null ||
        seriesId.isEmpty ||
        _exiting ||
        !mounted) {
      return;
    }
    final generation = _generation;
    final serverId = active.client.server.id;
    final repo = ref.read(skipRuleRepositoryProvider);
    await showSeriesSkipRuleDialog(
      context,
      seriesTitle: active.item.seriesName ?? active.item.name,
      initialRule: _manualSkipRule,
      currentPosition: _controller.position + active.source.positionOffset,
      totalDuration: _currentTotalDuration() ?? Duration.zero,
      onSave: (introSeconds, outroSeconds) async {
        final saved = await repo.save(
          serverId: serverId,
          seriesId: seriesId,
          introSeconds: introSeconds,
          outroSeconds: outroSeconds,
        );
        if (!mounted || _exiting || generation != _generation) return;
        _manualSkipRule = saved;
        _recomputeSkipSegments();
        _notify(context.l10n.seriesSkipSaved);
      },
      onClear: () async {
        await repo.delete(serverId: serverId, seriesId: seriesId);
        if (!mounted || _exiting || generation != _generation) return;
        _manualSkipRule = null;
        _recomputeSkipSegments();
      },
    );
  }
}
