import 'dart:async';

import 'package:sakuga_backend/src/features/cast/cast_service.dart';
import 'package:sakuga_backend/src/features/media/resources.dart';
import 'package:sakuga_backend/src/features/playback/progress_store.dart';
import 'package:sakuga_backend/src/features/servers/server_directory.dart';
import 'package:sakuga_media/data/dlna/dlna_models.dart';
import 'package:sakuga_media/data/dlna/lan_cast_types.dart';
import 'package:sakuga_media/data/media_server/media_models.dart';
import 'package:sakuga_media/data/media_server/media_server_client.dart';
import 'package:sakuga_media/data/media_server/playback_models.dart';
import 'package:sakuga_media/data/media_server/server_profile.dart';
import 'package:test/test.dart';

const _url = 'http://192.168.1.3/movie.mp4';
const _duration = Duration(seconds: 1000);
const _items = [
  MediaItem(
    id: 'one',
    name: 'One',
    type: MediaType.episode,
    seriesId: 'series',
    runtime: _duration,
  ),
  MediaItem(
    id: 'two',
    name: 'Two',
    type: MediaType.episode,
    seriesId: 'series',
    runtime: _duration,
  ),
];

abstract class _Fake {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError(invocation.memberName.toString());
}

class _Session implements PlaybackSession {}

class _Client extends _Fake implements MediaServerClient {
  @override
  Future<MediaItem> item(String userId, String itemId) async =>
      _items.firstWhere((i) => i.id == itemId);
  @override
  Future<List<MediaItem>> episodes(
    String userId,
    String seriesId, {
    String? seasonId,
  }) async => _items;
  @override
  Future<PlaybackSource> playbackSource(
    String userId,
    String itemId, {
    Duration? startPosition,
    int? maxStreamingBitrate,
    int? maxVideoHeight,
  }) async => PlaybackSource(
    url: _url,
    headers: const {},
    session: _Session(),
    facts: const StreamFacts(
      video: 'hevc',
      width: 1920,
      height: 1080,
      bitrate: 8200000,
      audio: {5: 'dts'},
    ),
    activeAudioStreamIndex: 5,
  );
  @override
  Future<void> stopTranscoding(PlaybackSession session) async {}
}

class _Directory extends _Fake implements ServerDirectory {
  @override
  AdapterScope browser(BoundServer server) => AdapterScope(_Client());
}

class _Resources extends _Fake implements ResourceService {}

class _Progress extends _Fake implements ProgressStore {
  final writes = <ProgressEntry>[];
  @override
  Future<void> save(
    BoundServer server,
    String itemId,
    ProgressEntry entry, {
    bool notifySync = true,
  }) async {
    writes.add(entry);
  }
}

class _Tv extends _Fake implements DlnaTransportGateway {
  int samples = 0, stops = 0, pushes = 0;
  String uri = _url;
  final seen = Completer<void>();
  @override
  Future<void> setAvTransportUri(
    DlnaDevice device,
    Uri mediaUri, {
    DlnaMetadata? metadata,
  }) async {
    pushes++;
  }

  @override
  Future<void> play(DlnaDevice device) async {}
  @override
  Future<void> stop(DlnaDevice device) async {
    stops++;
  }

  @override
  Future<DlnaTransportState> getTransportInfo(DlnaDevice device) async =>
      samples >= 2 ? DlnaTransportState.stopped : DlnaTransportState.playing;
  @override
  Future<DlnaPositionInfo> getPositionInfo(DlnaDevice device) async {
    if (!seen.isCompleted) seen.complete();
    samples++;
    return DlnaPositionInfo(
      position: Duration(seconds: samples <= 2 ? 990 + samples : 0),
      duration: _duration,
      trackUri: uri,
    );
  }

  @override
  void close() {}
}

void main() {
  final device = DlnaDevice(
    udn: 'tv',
    friendlyName: 'TV',
    location: Uri.parse('http://192.168.1.2/device'),
    avTransportControlUrl: Uri.parse('http://192.168.1.2/av'),
  );
  const server = BoundServer(
    ServerProfile(
      id: 'nas',
      name: 'NAS',
      type: MediaServerType.webdav,
      baseUrl: 'http://192.168.1.3',
    ),
    'user',
    0,
    'progress',
    'user',
  );
  late _Tv tv;
  late _Progress progress;
  late GatewayCastService service;
  Future<Map?> snapshot() async =>
      (await service.sessionSnapshot(owner: 'user'))['session'] as Map?;
  setUp(() async {
    tv = _Tv();
    progress = _Progress();
    service = GatewayCastService(
      directory: _Directory(),
      resources: _Resources(),
      progress: progress,
      transportOverride: tv,
      discoverOverride: ({Duration timeout = Duration.zero}) async => [device],
      ffmpegDetectOverride: () async => null,
    );
    addTearDown(service.close);
    await service.discover();
    await service.startSession(
      owner: 'user',
      server: server,
      itemId: 'one',
      deviceUdn: 'tv',
      autoNext: false,
    );
  });
  test('gateway confirms playback, honors disabled autoplay and commits completion once', () async {
    final initial = await snapshot();
    expect(initial?['phase'], 'buffering');
    final diag = initial?['diagnostics'] as Map;
    expect(diag['resolution'], '1920 × 1080');
    expect(diag['audio'], 'dts');
    expect(diag['bitrate'], 8200000);
    expect(diag.containsKey('speed'), isFalse);
    expect(diag.toString(), isNot(contains(_url)));
    await tv.seen.future;
    await Future<void>.delayed(Duration.zero);
    expect((await snapshot())?['phase'], 'playing');
    for (var i = 0; i < 60 && await snapshot() != null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect(await snapshot(), isNull);
    expect(tv.pushes, 1);
    expect(progress.writes.single.completed, isTrue);
    expect(progress.writes.single.position, Duration.zero);
    expect(tv.stops, 0);
  });
  test('gateway detaches on unrelated media without sending stop', () async {
    tv.uri = 'http://192.168.1.3/other.mp4';
    await tv.seen.future;
    await Future<void>.delayed(Duration.zero);
    expect((await snapshot())?['failure'], 'otherMedia');
    await service.stopSession();
    expect(tv.stops, 0);
    expect(progress.writes, isEmpty);
  });
}
