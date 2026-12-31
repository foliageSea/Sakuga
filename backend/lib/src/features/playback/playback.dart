import 'dart:async';

import 'package:sakuga_media/data/media_server/playback_models.dart';
import 'package:sakuga_media/data/media_server/server_profile.dart';

import '../../core/http/api_error.dart';
import '../media/resources.dart';
import '../servers/server_directory.dart';
import 'progress_store.dart';

class PlaybackManager {
  PlaybackManager({
    required ServerDirectory directory,
    required ProgressStore progress,
    required ResourceService resources,
    required bool Function(String) ownerIsActive,
    required Duration leaseTtl,
    required Duration sweepInterval,
    required DateTime Function() now,
  }) : _directory = directory,
       _progress = progress,
       _resources = resources,
       _ownerIsActive = ownerIsActive,
       _leaseTtl = leaseTtl,
       _now = now {
    _timer = Timer.periodic(sweepInterval, (_) => _sweep());
  }

  final ServerDirectory _directory;
  final ProgressStore _progress;
  final ResourceService _resources;
  final bool Function(String) _ownerIsActive;
  final Duration _leaseTtl;
  final DateTime Function() _now;
  final _leases = <String, _Lease>{};
  final _retired = <_Lease, Future<void>>{};
  final _discarding = <Future<void>>{};
  final _inFlightByItem = <(String, String), _ItemActivity>{};
  var _preparing = 0;
  Future<void>? _retry;
  int _retryCursor = 0;
  late final Timer _timer;

  bool _expired(_Lease lease) =>
      !lease.expiresAt.isAfter(_now()) || !_ownerIsActive(lease.owner);

  Future<T> withItem<T>(
    BoundServer server,
    String itemId,
    Future<T> Function() run,
  ) async {
    final key = (server.progressId, itemId);
    final activity = _retainItem(key);
    try {
      return await activity.queue.run(run);
    } finally {
      _releaseItem(key, activity);
    }
  }

  _ItemActivity _retainItem((String, String) key) {
    final activity = _inFlightByItem.putIfAbsent(key, _ItemActivity.new);
    activity.references++;
    return activity;
  }

  void _releaseItem((String, String) key, _ItemActivity activity) {
    if (--activity.references == 0) _inFlightByItem.remove(key);
  }

  Future<JsonObject> create(
    BoundServer server,
    String owner,
    String itemId,
    JsonObject input,
  ) async {
    // Bound upstream renderer allocations, including negotiations in flight.
    if (_leases.length + _preparing + _discarding.length >= 256) {
      throw const ApiError(429, 'rateLimited');
    }
    final start = number(input, 'startPositionMs', max: 0x7fffffff);
    final bitrate = number(
      input,
      'maxStreamingBitrate',
      min: 1,
      max: 0x7fffffff,
    );
    final height = number(input, 'maxVideoHeight', min: 1, max: 8192);
    final transcode = flag(input, 'forceTranscode') ?? false;
    final mediaSourceId = str(input, 'mediaSourceId', max: 128);
    final audioStreamIndex = number(input, 'audioStreamIndex', max: 0x7fffffff);
    if (mediaSourceId == null
        ? audioStreamIndex != null
        : !_isSourceId(mediaSourceId)) {
      throw ApiError.invalid;
    }
    final supportsTracks = switch (server.profile.type) {
      MediaServerType.jellyfin || MediaServerType.emby => true,
      _ => false,
    };
    if (!supportsTracks && (mediaSourceId != null || transcode)) {
      throw ApiError.unsupported;
    }
    bool stillActive() => _ownerIsActive(owner) && _directory.current(server);
    final key = (server.progressId, itemId);
    final activity = _retainItem(key);
    final sequence = ++activity.nextCreate;
    _preparing++;
    AdapterScope? adapter;
    PlaybackSource? source;
    RegisteredPlayback? registered;
    try {
      final pending = start == null
          ? await _progress.entry(server, itemId)
          : null;
      if (!stillActive()) throw ApiError.conflict;
      final player = adapter = _directory.player(
        server,
        owner,
        forceTranscode: transcode,
        mediaSourceId: mediaSourceId,
        audioStreamIndex: audioStreamIndex,
      );
      final prepared = source = await player.client.playbackSource(
        server.userId,
        itemId,
        startPosition: start == null
            ? (pending == null
                  ? null
                  : pending.completed
                  ? Duration.zero
                  : pending.position)
            : Duration(milliseconds: start),
        maxStreamingBitrate: bitrate,
        maxVideoHeight: height,
      );
      // Upstream negotiation does not occupy the item queue. Only a validated,
      // registered replacement can take over progress from an earlier lease.
      return await activity.queue.run(() async {
        if (!stillActive() || sequence < activity.lastSuccessfulCreate) {
          throw ApiError.conflict;
        }
        final profile = server.profile;
        final returnedId = prepared.mediaSourceId;
        final sourceId =
            returnedId != null &&
                _isSourceId(returnedId) &&
                !_containsCredential(returnedId, profile)
            ? returnedId
            : null;
        final audioTracks = sourceId == null
            ? const <PlaybackAudioTrack>[]
            : prepared.audioTracks;
        final activeAudio =
            audioTracks.any(
              (track) => track.index == prepared.activeAudioStreamIndex,
            )
            ? prepared.activeAudioStreamIndex
            : null;
        if ((mediaSourceId != null && mediaSourceId != sourceId) ||
            (audioStreamIndex != null &&
                (audioStreamIndex != activeAudio ||
                    prepared.playMethod != PlayMethod.transcode))) {
          throw ApiError.unsupported;
        }
        final local = registered = _resources.registerPlayback(
          owner: owner,
          profile: profile,
          source: prepared,
        );
        if (audioStreamIndex != null && local.format != 'hls') {
          throw ApiError.unsupported;
        }
        final sid = newToken();
        final lease = _Lease(
          server: server,
          id: sid,
          owner: owner,
          itemId: itemId,
          adapter: player,
          source: prepared,
          resources: local,
          expiresAt: _now().add(_leaseTtl),
        );
        final reply = <String, dynamic>{
          'sessionId': sid,
          'url': local.url,
          'format': local.format,
          'playMethod': prepared.playMethod.name,
          'startPositionMs': prepared.startPosition.inMilliseconds,
          'initialPositionMs': prepared.initialPosition.inMilliseconds,
          'positionOffsetMs': prepared.positionOffset.inMilliseconds,
          'subtitles': [
            for (final subtitle in local.subtitles)
              {
                'url': subtitle.url,
                ..._trackLabels(subtitle.title, subtitle.language, profile),
                if (subtitle.index != null) 'index': subtitle.index,
                if (subtitle.embedded != null) 'embedded': subtitle.embedded,
                if (subtitle.codec != null && subtitle.codec!.isNotEmpty)
                  'codec': subtitle.codec,
              },
          ],
          if (sourceId != null) 'mediaSourceId': sourceId,
          'audioTracks': [
            for (final track in audioTracks)
              {
                'index': track.index,
                ..._trackLabels(track.title, track.language, profile),
              },
          ],
          if (activeAudio != null) 'activeAudioStreamIndex': activeAudio,
        };
        // A DELETE or expiry can remove a lease from lookup before its final
        // upstream report has reached the item queue. Fence it as well.
        for (final prior in _leases.values.followedBy(_retired.keys)) {
          if (prior.server.progressId == server.progressId &&
              prior.itemId == itemId) {
            prior.writesProgress = false;
          }
        }
        _leases[sid] = lease;
        activity.lastSuccessfulCreate = sequence;
        return reply;
      });
    } catch (_) {
      final player = adapter;
      final prepared = source;
      if (player != null && prepared != null) {
        // Do not delay the failed response or hold the item queue while a
        // discarded upstream allocation stops. It still counts against the cap.
        final cleanup = _discard(player, prepared, registered);
        _discarding.add(cleanup);
        unawaited(cleanup.whenComplete(() => _discarding.remove(cleanup)));
      } else {
        player?.close();
      }
      rethrow;
    } finally {
      _preparing--;
      _releaseItem(key, activity);
    }
  }

  static final _sourceIdPattern = RegExp(r'[A-Za-z0-9_-]{1,128}');
  static bool _isSourceId(String value) =>
      _sourceIdPattern.matchAsPrefix(value)?.end == value.length;

  static final _privateLabel = RegExp(
    r'[/\\]|[\x00-\x1f\x7f]|(?:api[_-]?key|access[_-]?token|token)\s*=|^(?:https?|file|smb|nfs|ftp|data|rtsp):',
    caseSensitive: false,
  );

  static bool _containsCredential(String value, ServerProfile profile) => [
    profile.accessToken,
    profile.apiKey,
  ].any((credential) => credential.isNotEmpty && value.contains(credential));

  static JsonObject _trackLabels(
    String? title,
    String? language,
    ServerProfile profile,
  ) {
    bool displayable(String? value) =>
        value != null &&
        value.length <= 512 &&
        !_privateLabel.hasMatch(value) &&
        !_containsCredential(value, profile);
    return {
      if (displayable(title)) 'title': title,
      if (displayable(language)) 'language': language,
    };
  }

  Future<void> _discard(
    AdapterScope adapter,
    PlaybackSource source,
    RegisteredPlayback? registered,
  ) => _bestEffort(() async {
    try {
      if (registered != null) await _bestEffort(registered.close);
      await adapter.client
          .stopTranscoding(source.session)
          .timeout(const Duration(seconds: 3));
    } finally {
      adapter.close();
    }
  });

  Future<void> event(String sid, String owner, JsonObject payload) async {
    final event = _PlaybackEvent.parse(payload);
    final lease = _leases[sid];
    if (lease == null || lease.owner != owner) {
      // A retry after stop is idempotent and reveals no existence information.
      if (event.kind == _EventKind.stopped) return;
      throw ApiError.notFound;
    }
    if (_expired(lease)) {
      _retire(lease);
      throw ApiError.notFound;
    }
    await lease.queue.run(
      () => withItem(lease.server, lease.itemId, () async {
        if (lease.closed || event.seq <= lease.sequence) return;
        if (!_directory.current(lease.server) || !_ownerIsActive(owner))
          throw ApiError.conflict;
        if (event.kind == _EventKind.started && lease.started ||
            !lease.started &&
                event.kind != _EventKind.started &&
                event.kind != _EventKind.stopped) {
          throw ApiError.conflict;
        }
        final shouldPersist =
            lease.writesProgress &&
            (lease.started || event.kind == _EventKind.started) &&
            (!event.failed ||
                event.position > Duration.zero ||
                event.completed);
        final record = shouldPersist
            ? ProgressEntry(event.position, event.completed, _now())
            : null;
        try {
          if (record != null)
            await _progress.save(lease.server, lease.itemId, record);
        } catch (_) {
          // A terminal event must release its stream even if SQLite fails.
          if (event.kind == _EventKind.stopped) {
            _leases.remove(sid);
            await _closeLease(lease, stopEvent: event);
          }
          rethrow;
        }
        lease.sequence = event.seq;
        lease.position = event.position;
        lease.volume = event.volume;
        lease.expiresAt = _now().add(_leaseTtl);
        if (event.kind == _EventKind.stopped) {
          _leases.remove(sid);
          await _closeLease(lease, stopEvent: event, record: record);
          return;
        }
        if (!_directory.current(lease.server) || !_ownerIsActive(owner)) return;
        final client = lease.adapter.client;
        final session = lease.source.session;
        if (event.kind == _EventKind.started) {
          lease.started = true;
          if (lease.writesProgress) {
            await _bestEffort(
              () => client.reportPlaybackStarted(
                session,
                position: event.position,
                isPaused: event.paused,
                volume: event.volume,
              ),
            );
          }
        } else if (lease.writesProgress) {
          await _bestEffort(
            () => client.reportPlaybackProgress(
              session,
              position: event.position,
              isPaused: event.kind == _EventKind.paused || event.paused,
              volume: event.volume,
            ),
          );
        }
        if (record != null) await _syncPosition(lease, record);
      }),
    );
  }

  Future<void> _syncPosition(_Lease lease, ProgressEntry record) async {
    if (!_directory.current(lease.server) ||
        !lease.writesProgress ||
        !lease.server.profile.type.syncsPlaybackProgress)
      return;
    final position = record.completed ? Duration.zero : record.position;
    await _bestEffort(() async {
      await lease.adapter.client.updatePlaybackPosition(
        lease.server.userId,
        lease.itemId,
        position: position,
        played: record.completed ? true : null,
        session: lease.source.session,
      );
      if (_directory.current(lease.server) && lease.writesProgress) {
        await _progress.remove(lease.server, lease.itemId);
      }
    });
  }

  Future<void> _closeLease(
    _Lease lease, {
    _PlaybackEvent? stopEvent,
    ProgressEntry? record,
  }) async {
    if (lease.closed) return;
    lease.closed = true;
    final client = lease.adapter.client;
    final session = lease.source.session;
    try {
      await _bestEffort(lease.resources.close);
      // Jellyfin/Emby may persist the reported stop position. Once fenced by
      // a replacement, this lease can clean up but must not write upstream.
      if (lease.started && lease.writesProgress) {
        await _bestEffort(
          () => client.reportPlaybackStopped(
            session,
            position: stopEvent?.position ?? lease.position,
            failed: stopEvent?.failed ?? false,
            volume: stopEvent?.volume ?? lease.volume,
          ),
        );
      }
      if (record != null) await _syncPosition(lease, record);
    } finally {
      await _bestEffort(() => client.stopTranscoding(session));
      lease.adapter.close();
    }
  }

  Future<void> remove(String sid, String owner) async {
    final lease = _leases[sid];
    if (lease != null && lease.owner == owner) await _retire(lease);
  }

  Future<void> _retire(_Lease lease) {
    _leases.remove(lease.id);
    // Revoke the local capability now, even if an upstream progress report is
    // occupying the session queue. The later close is deliberately idempotent.
    unawaited(_bestEffort(lease.resources.close));
    final closed = lease.queue.run(
      () => withItem(lease.server, lease.itemId, () async {
        await _closeLease(lease);
      }),
    );
    _retired[lease] = closed;
    unawaited(closed.whenComplete(() => _retired.remove(lease)));
    return closed;
  }

  void revokeOwner(String owner) {
    for (final lease
        in _leases.values.where((lease) => lease.owner == owner).toList()) {
      _retire(lease);
    }
    _resources.revokeOwner(owner);
  }

  void revokeServer(BoundServer server) {
    for (final lease
        in _leases.values
            .where((lease) => identical(lease.server, server))
            .toList()) {
      _retire(lease);
    }
    _resources.revokeProfile(server.id);
  }

  void _sweep() {
    for (final lease in _leases.values.where(_expired).toList()) {
      _retire(lease);
      if (!_ownerIsActive(lease.owner)) _resources.revokeOwner(lease.owner);
    }
    if (_retry == null) {
      _retry = _bestEffort(_retryPending).whenComplete(() => _retry = null);
    }
  }

  /// Flush a few persisted snapshots per sweep, including after a restart.
  /// Re-read under the same per-item queue used by events and watched mutations.
  /// Local-only UGREEN progress never goes upstream.
  Future<void> _retryPending() async {
    final candidates = <(BoundServer, String)>[];
    final servers = _directory.servers
        .where((s) => s.profile.type.syncsPlaybackProgress)
        .toList();
    for (final server in servers) {
      if (!_directory.current(server)) continue;
      final entries = await _progress.entries(server);
      candidates.addAll(entries.keys.map((id) => (server, id)));
    }
    if (candidates.isEmpty) return;
    _retryCursor %= candidates.length;
    const maximum = 6;
    final count = candidates.length < maximum ? candidates.length : maximum;
    for (var i = 0; i < count; i++) {
      final (server, id) = candidates[_retryCursor];
      _retryCursor = (_retryCursor + 1) % candidates.length;
      await _bestEffort(
        () => withItem(server, id, () async {
          if (!_directory.current(server)) return;
          final record = await _progress.entry(server, id);
          if (record == null || !_directory.current(server)) return;
          // Skip active playbacks; the next progress/stop retains their adapter
          // session metadata and will retry the newer position.
          if (_leases.values.any(
            (l) => identical(l.server, server) && l.itemId == id,
          ))
            return;
          final client = _directory.browser(server).client;
          await client.updatePlaybackPosition(
            server.userId,
            id,
            position: record.completed ? Duration.zero : record.position,
            played: record.completed ? true : null,
          );
          if (_directory.current(server)) await _progress.remove(server, id);
        }),
      );
    }
  }

  Future<void> close() async {
    _timer.cancel();
    await _retry;
    for (final lease in _leases.values.toList()) {
      _retire(lease);
    }
    await Future.wait([..._retired.values, ..._discarding]);
  }

  static Future<void> _bestEffort(Future<void> Function() action) async {
    try {
      await action();
    } catch (_) {
      // Keep pending SQLite progress and release local resources even when an
      // upstream adapter is disconnected. Never log transport arguments.
    }
  }
}

class _ItemActivity {
  final queue = SerialQueue();
  int references = 0;
  int nextCreate = 0;
  int lastSuccessfulCreate = 0;
}

class _Lease {
  _Lease({
    required this.server,
    required this.id,
    required this.owner,
    required this.itemId,
    required this.adapter,
    required this.source,
    required this.resources,
    required this.expiresAt,
  }) : position = source.initialPosition;

  final BoundServer server;
  final String id;
  final String owner;
  final String itemId;
  final AdapterScope adapter;
  final PlaybackSource source;
  final RegisteredPlayback resources;
  final queue = SerialQueue();
  DateTime expiresAt;
  Duration position;
  double volume = 100;
  int sequence = -1;
  bool started = false;
  bool closed = false;
  bool writesProgress = true;
}

enum _EventKind { started, progress, paused, stopped }

class _PlaybackEvent {
  const _PlaybackEvent(
    this.kind,
    this.seq,
    this.position,
    this.paused,
    this.completed,
    this.failed,
    this.volume,
  );

  final _EventKind kind;
  final int seq;
  final Duration position;
  final bool paused;
  final bool completed;
  final bool failed;
  final double volume;

  factory _PlaybackEvent.parse(JsonObject body) {
    final kindName = str(body, 'event');
    final kind = _EventKind.values
        .where((value) => value.name == kindName)
        .firstOrNull;
    final seq = number(body, 'seq', max: 0x7fffffff);
    final position = number(body, 'positionMs', max: 0x7fffffff);
    final volume = body['volume'] ?? 100;
    if (kind == null ||
        seq == null ||
        position == null ||
        volume is! num ||
        !volume.isFinite ||
        volume < 0 ||
        volume > 100)
      throw ApiError.invalid;
    return _PlaybackEvent(
      kind,
      seq,
      Duration(milliseconds: position),
      flag(body, 'paused') ?? false,
      flag(body, 'completed') ?? false,
      flag(body, 'failed') ?? false,
      volume.toDouble(),
    );
  }
}
