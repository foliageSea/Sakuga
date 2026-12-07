import 'dart:async';

import 'package:sakuga_media/data/media_server/playback_models.dart';
import 'package:sakuga_media/data/media_server/server_profile.dart';

import 'api_error.dart';
import 'progress_store.dart';
import 'resources.dart';
import 'server_directory.dart';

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
  final _retired = <Future<void>>{};
  final _inFlightByItem =
      <(String, String), ({SerialQueue queue, int count})>{};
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
    final pending = _inFlightByItem[key] ?? (queue: SerialQueue(), count: 0);
    _inFlightByItem[key] = (queue: pending.queue, count: pending.count + 1);
    try {
      return await pending.queue.run(run);
    } finally {
      final current = _inFlightByItem[key]!;
      if (current.count == 1) {
        _inFlightByItem.remove(key);
      } else {
        _inFlightByItem[key] = (queue: current.queue, count: current.count - 1);
      }
    }
  }

  Future<JsonObject> create(
    BoundServer server,
    String owner,
    String itemId,
    JsonObject input,
  ) async {
    // Bound upstream renderer allocations, including negotiations in flight.
    if (_leases.length + _preparing >= 256) {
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
    if (transcode && !server.profile.type.supportsPlaybackQuality)
      throw ApiError.unsupported;
    bool stillActive() => _ownerIsActive(owner) && _directory.current(server);
    _preparing++;
    AdapterScope? adapter;
    PlaybackSource? source;
    RegisteredPlayback? registered;
    try {
      final pending = start == null
          ? await _progress.entry(server, itemId)
          : null;
      if (!stillActive()) throw ApiError.conflict;
      adapter = _directory.player(server, owner, forceTranscode: transcode);
      source = await adapter.client.playbackSource(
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
      if (!stillActive()) throw ApiError.conflict;
      registered = _resources.registerPlayback(
        owner: owner,
        profile: server.profile,
        source: source,
      );
      final sid = newToken();
      for (final prior in _leases.values) {
        if (prior.server.progressId == server.progressId &&
            prior.itemId == itemId) {
          prior.writesProgress = false;
        }
      }
      _leases[sid] = _Lease(
        server: server,
        id: sid,
        owner: owner,
        itemId: itemId,
        adapter: adapter,
        source: source,
        resources: registered,
        expiresAt: _now().add(_leaseTtl),
      );
      return {
        'sessionId': sid,
        'url': registered.url,
        'format': registered.format,
        'playMethod': source.playMethod.name,
        'startPositionMs': source.startPosition.inMilliseconds,
        'initialPositionMs': source.initialPosition.inMilliseconds,
        'positionOffsetMs': source.positionOffset.inMilliseconds,
        'subtitles': [
          for (final subtitle in registered.subtitles)
            {
              'url': subtitle.url,
              if (subtitle.title != null) 'title': subtitle.title,
              if (subtitle.language != null) 'language': subtitle.language,
            },
        ],
      };
    } catch (_) {
      if (source != null && adapter != null) {
        final active = source;
        await _bestEffort(
          () => adapter!.client.stopTranscoding(active.session),
        );
      }
      if (registered != null) await _bestEffort(registered.close);
      adapter?.close();
      rethrow;
    } finally {
      _preparing--;
    }
  }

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
          await _bestEffort(
            () => client.reportPlaybackStarted(
              session,
              position: event.position,
              isPaused: event.paused,
              volume: event.volume,
            ),
          );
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
      if (lease.started) {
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
    _retired.add(closed);
    unawaited(closed.whenComplete(() => _retired.remove(closed)));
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
    await Future.wait(_retired.toList());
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
