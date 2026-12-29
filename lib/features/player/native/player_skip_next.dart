part of 'player_page.dart';

mixin _PlayerSkipNext on _PlayerPageBase {
  void _initSkipNext() {
    _skipNext = PlayerSkipNextController(
      onSeek: (target) => _player.seek(target),
      onPlayNext: _selectEpisode,
    );
    _syncSkipNextPreferences(ref.read(settingsProvider));
  }

  void _syncSkipNextPreferences(AppSettings settings) {
    _skipNext.updatePreferences(
      skipIntro: settings.skipIntroBehavior,
      skipOutro: settings.skipOutroBehavior,
      autoPlayNext: settings.autoPlayNextEpisode,
    );
  }

  Duration? _currentTotalDuration() {
    final playerDuration = _player.state.duration;
    if (playerDuration > Duration.zero) return playerDuration;
    final runtime = _runtimeTicks;
    if (runtime != null && runtime > 0) {
      return Duration(microseconds: runtime ~/ 10);
    }
    return null;
  }

  void _recomputeSkipSegments() {
    final chapters = _itemChapters.isNotEmpty
        ? _itemChapters
        : _embeddedChapters;
    final resolved = resolveMediaSegments(
      serverSegments: _serverSegments,
      chapters: chapters,
      manualRule: _manualSkipRule,
      totalDuration: _currentTotalDuration(),
    );
    _skipNext.updateSegments(resolved);
  }

  void _feedSkipNextProgress() {
    if (_loading || _exiting || _error != null) return;
    final duration = _currentTotalDuration() ?? Duration.zero;
    final position = _position + _positionOffset;
    _skipNext.onProgress(
      position: position,
      duration: duration,
      playing: _playing,
      completed: _completed,
    );
  }

  void _prepareSkipNextForItem({
    required int generation,
    required String itemId,
    required bool isEpisode,
    required List<MediaChapter> itemChapters,
    required MediaServerClient? client,
    required String? serverId,
    required String? userId,
    required String? seriesId,
    required String? seriesTitle,
    required Duration initialResumePosition,
    required Duration? knownDuration,
  }) {
    _itemChapters = itemChapters;
    _embeddedChapters = const [];
    _serverSegments = const [];
    _manualSkipRule = null;
    _seriesTitle = seriesTitle;

    final initialSegments = resolveMediaSegments(
      chapters: itemChapters,
      totalDuration: knownDuration,
    );
    _skipNext.resetForMedia(
      itemId: itemId,
      isEpisode: isEpisode,
      segments: initialSegments,
      initialResumePosition: initialResumePosition,
      knownDuration: knownDuration,
    );

    if (client is MediaSegmentsClient && userId != null) {
      unawaited(
        (client as MediaSegmentsClient)
            .mediaSegments(userId, itemId)
            .then((segments) {
              if (!mounted || generation != _openGeneration || _exiting) return;
              _serverSegments = segments;
              _recomputeSkipSegments();
            })
            .catchError((_) {}),
      );
    }

    if (serverId != null &&
        serverId.isNotEmpty &&
        seriesId != null &&
        seriesId.isNotEmpty) {
      unawaited(
        _reloadManualSkipRule(
          generation: generation,
          serverId: serverId,
          seriesId: seriesId,
        ),
      );
    }

    if (seriesId != null && seriesId.isNotEmpty) {
      unawaited(
        _resolveNextEpisodeForCurrent(
          generation: generation,
          itemId: itemId,
          userId: userId,
          seriesId: seriesId,
        ),
      );
    }
  }

  Future<void> _reloadManualSkipRule({
    required int generation,
    required String serverId,
    required String seriesId,
  }) async {
    try {
      final rule = await ref
          .read(skipRuleRepositoryProvider)
          .load(serverId: serverId, seriesId: seriesId);
      if (!mounted || generation != _openGeneration || _exiting) return;
      _manualSkipRule = rule;
      _recomputeSkipSegments();
    } catch (_) {}
  }

  Future<void> _resolveNextEpisodeForCurrent({
    required int generation,
    required String itemId,
    required String? userId,
    required String seriesId,
  }) async {
    List<MediaItem> episodes = const [];
    if (!_offlinePlayback && userId != null && userId.isNotEmpty) {
      try {
        episodes = await ref.read(
          seriesEpisodesProvider((
            userId: userId,
            seriesId: seriesId,
            seasonId: null,
          )).future,
        );
      } catch (_) {}
    }
    if (episodes.isEmpty && isOfflineDownloadsSupported) {
      final records = ref
          .read(downloadManagerProvider)
          .completedRecords
          .where((r) => (r.seriesId ?? r.snapshot.seriesId) == seriesId)
          .toList()
        ..sort((a, b) {
          final sa = a.snapshot.parentIndexNumber ?? 1;
          final sb = b.snapshot.parentIndexNumber ?? 1;
          if (sa != sb) return sa.compareTo(sb);
          return (a.snapshot.indexNumber ?? 0).compareTo(
            b.snapshot.indexNumber ?? 0,
          );
        });
      episodes = [for (final r in records) r.snapshot.toMediaItem()];
    }
    if (!mounted || generation != _openGeneration || _exiting) return;
    _skipNext.updateNextEpisode(resolveNextUpEpisode(episodes, itemId));
  }

  Future<void> _loadEmbeddedMkvChapters(int generation) async {
    try {
      final raw = await _nativePlayer.getProperty('chapter-list');
      if (!mounted || generation != _openGeneration || _exiting) return;
      if (raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! List || decoded.isEmpty) return;
      final parsed = <MediaChapter>[];
      for (final entry in decoded) {
        if (entry is! Map) continue;
        final time = entry['time'];
        if (time is! num || !time.isFinite || time < 0) continue;
        final title = (entry['title'] as String? ?? '').trim();
        parsed.add(
          MediaChapter(
            startPosition: Duration(milliseconds: (time * 1000).round()),
            name: title,
          ),
        );
      }
      if (parsed.isEmpty) return;
      parsed.sort((a, b) => a.startPosition.compareTo(b.startPosition));
      _embeddedChapters = parsed;
      _recomputeSkipSegments();
      if (mounted && _itemChapters.isEmpty) setState(() {});
    } catch (_) {
      // Optional container chapter inspection; ignore when unavailable.
    }
  }

  @override
  Future<void> _openSkipRuleDialog() async {
    final serverId = _serverId;
    final seriesId = _seriesId;
    if (serverId == null ||
        serverId.isEmpty ||
        seriesId == null ||
        seriesId.isEmpty ||
        _exiting ||
        !mounted) {
      return;
    }
    final generation = _openGeneration;
    final repo = ref.read(skipRuleRepositoryProvider);
    await showSeriesSkipRuleDialog(
      context,
      seriesTitle: _seriesTitle,
      initialRule: _manualSkipRule,
      currentPosition: _position + _positionOffset,
      totalDuration: _currentTotalDuration() ?? Duration.zero,
      onSave: (introSeconds, outroSeconds) async {
        final saved = await repo.save(
          serverId: serverId,
          seriesId: seriesId,
          introSeconds: introSeconds,
          outroSeconds: outroSeconds,
        );
        if (!mounted || generation != _openGeneration || _exiting) return;
        _manualSkipRule = saved;
        _recomputeSkipSegments();
        notifyUser(context, context.l10n.seriesSkipSaved);
      },
      onClear: () async {
        await repo.delete(serverId: serverId, seriesId: seriesId);
        if (!mounted || generation != _openGeneration || _exiting) return;
        _manualSkipRule = null;
        _recomputeSkipSegments();
      },
    );
  }
}
