import 'dart:io';

import 'package:sakuga_media/core/app_exception.dart';
import 'package:sakuga_media/data/local/local_media_client.dart';
import 'package:sakuga_media/data/local/local_media_paths.dart';
import 'package:sakuga_media/data/media_server/media_models.dart';
import 'package:sakuga_media/data/media_server/server_profile.dart';
import 'package:sakuga_media/data/sync/sync_models.dart';
import 'package:test/test.dart';

void main() {
  group('local_media_paths', () {
    test('normalizes POSIX and Windows paths and rejects relative/traversal', () {
      expect(normalizeLocalMountPath('/media/anime/'), '/media/anime');
      expect(normalizeLocalMountPath('/'), '/');
      expect(normalizeLocalMountPath(r'd:/Anime/Movies/'), r'D:\Anime\Movies');
      expect(normalizeLocalMountPath(r'D:\'), r'D:\');
      expect(normalizeLocalMountPath(r'\\nas\media\anime\'), r'\\nas\media\anime');
      expect(canonicalLocalSyncPath(r'D:\Anime\'), 'D:/Anime');
      expect(canonicalLocalSyncPath('/media/anime/'), '/media/anime');
      expect(localMountDefaultName('/media/anime'), 'anime');
      expect(localMountDefaultName(r'D:\Anime'), 'Anime');

      expect(() => normalizeLocalMountPath('relative/path'), throwsFormatException);
      expect(() => normalizeLocalMountPath('/media/../etc'), throwsFormatException);
      expect(() => normalizeLocalMountPath(''), throwsFormatException);
    });
  });

  group('LocalMediaServerClient & LocalMediaAccessPolicy', () {
    late Directory tempRoot;
    late Directory mediaRoot;
    late Directory outsideDir;

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp('sakuga_local_test_');
      mediaRoot = await Directory('${tempRoot.path}${Platform.pathSeparator}media').create();
      outsideDir = await Directory('${tempRoot.path}${Platform.pathSeparator}outside').create();

      final animeDir = await Directory('${mediaRoot.path}${Platform.pathSeparator}Anime').create();
      final showDir = await Directory('${animeDir.path}${Platform.pathSeparator}Frieren').create();
      await File('${showDir.path}${Platform.pathSeparator}Frieren S01E01.mkv')
          .writeAsBytes([0, 1, 2, 3]);
      await File('${showDir.path}${Platform.pathSeparator}Frieren S01E01.zh.srt')
          .writeAsString('1\n00:00:00,000 --> 00:00:02,000\nHello\n');
      await File('${showDir.path}${Platform.pathSeparator}poster.jpg')
          .writeAsBytes([0xFF, 0xD8, 0xFF, 0xD9]);
      await File('${showDir.path}${Platform.pathSeparator}tvshow.nfo').writeAsString(
        '<tvshow><title>葬送的芙莉莲</title><year>2023</year></tvshow>',
      );
      await File('${outsideDir.path}${Platform.pathSeparator}secret.mkv')
          .writeAsBytes([9, 9, 9]);
    });

    tearDown(() async {
      if (await tempRoot.exists()) {
        await tempRoot.delete(recursive: true);
      }
    });

    test('lists directories, parses NFO, matches poster and sibling subtitles', () async {
      final server = ServerProfile(
        id: 'local-1',
        name: 'Local Test',
        baseUrl: mediaRoot.path,
        type: MediaServerType.local,
        directoryLibraries: const [DirectoryLibrary(path: '/Anime', name: '番剧')],
      );
      final client = LocalMediaServerClient(
        server: server,
        policy: LocalMediaAccessPolicy(allowedRoots: [mediaRoot.path]),
      );

      final users = await client.users();
      expect(users, hasLength(1));
      expect(users.single.id, 'local');

      final views = await client.views('local');
      expect(views, hasLength(1));
      expect(views.single.name, '番剧');

      final page = await client.items('local', views.single.id);
      expect(page.items, hasLength(1));
      final show = page.items.single;
      expect(show.name, '葬送的芙莉莲');
      expect(show.type, MediaType.series);
      expect(show.poster?.urlTemplate, startsWith('file://'));

      final seasons = await client.seasons('local', show.id);
      expect(seasons, isNotEmpty);
      final episodes = await client.episodes(
        'local',
        show.id,
        seasonId: seasons.first.id,
      );
      expect(episodes, hasLength(1));

      final playback = await client.playbackSource('local', episodes.single.id);
      expect(File(playback.url).existsSync(), isTrue);
      expect(playback.subtitles, hasLength(1));
      expect(File(playback.subtitles.single.url).existsSync(), isTrue);
    });

    test('rejects paths outside allowedRoots', () async {
      final policy = LocalMediaAccessPolicy(allowedRoots: [mediaRoot.path]);
      expect(
        () => policy.resolveMountRoot(outsideDir.path),
        throwsA(isA<AppException>().having((e) => e.kind, 'kind', FailureKind.auth)),
      );

      final probe = LocalMediaProbe(policy: policy);
      await expectLater(
        probe.probe(outsideDir.path),
        throwsA(isA<AppException>().having((e) => e.kind, 'kind', FailureKind.auth)),
      );

      final ok = await probe.probe(mediaRoot.path);
      expect(ok.id, 'local');
    });

    test('sync payload preserves gatewayServerId and matches syncKey', () {
      final gatewayLocal = ServerProfile(
        id: 'gw-srv-1',
        name: 'NAS Media',
        baseUrl: '/media/anime',
        type: MediaServerType.local,
        directoryLibraries: const [DirectoryLibrary(path: '/2026', name: '2026')],
      );
      final payload = SyncServerPayload.fromProfile(
        gatewayLocal,
        includeCredentials: false,
        overrideGatewayServerId: gatewayLocal.id,
        overrideGatewayInstanceId: 'inst-abc',
      );
      final roundTrip = SyncServerPayload.fromJson(
        payload.toJson(includeCredentials: false),
      );
      final nativeProfile = roundTrip.toServerProfile(
        id: 'native-uuid',
        applyCredentials: false,
      );
      expect(nativeProfile.isGatewayHostedLocal, isTrue);
      expect(nativeProfile.gatewayServerId, 'gw-srv-1');
      expect(nativeProfile.gatewayInstanceId, 'inst-abc');
      expect(
        computeServerSyncKey(gatewayLocal),
        computeServerSyncKey(nativeProfile),
      );
    });
  });
}
