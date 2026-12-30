import 'dart:io';

import 'package:sakuga_media/data/cast/cast_diagnostics.dart';
import 'package:sakuga_media/data/dlna/desktop_ffmpeg_service.dart';
import 'package:sakuga_media/data/media_server/playback_models.dart';
import 'package:test/test.dart';

void main() {
  test('stream facts use absolute audio IDs and ignore attached artwork', () {
    final input = parseFfprobeJson(
      '''{"format":{"bit_rate":"8100000"},"streams":[
    {"index":0,"codec_type":"video","codec_name":"mjpeg","disposition":{"attached_pic":1}},
    {"index":1,"codec_type":"video","codec_name":"hevc","width":1920,"height":1080},
    {"index":2,"codec_type":"audio","codec_name":"aac"},
    {"index":5,"codec_type":"audio","codec_name":"dts"}]}''',
    ).facts;
    expect(input.video, 'hevc');
    expect(input.resolution, '1920 × 1080');
    expect(input.codecFor(5), 'dts');
    expect(input.codecFor(0), isNull);
    expect(input.bitrate, 8100000);
  });

  test('snapshot round trip only includes known stream properties', () {
    final source = StreamFacts.fromStreams([
      {
        'Type': 'Video',
        'Codec': 'HEVC',
        'Width': 3840,
        'Height': 2160,
        'Path': 'secret',
      },
      {'Type': 'Audio', 'Codec': 'AC3', 'Index': 4},
    ], 15000000);
    final stats = CastTranscodeStats()
      ..progress('speed= 2.4x')
      ..bitrate = 4000000
      ..output = const StreamFacts(
        video: 'h264',
        width: 1280,
        height: 720,
        audio: {1: 'aac'},
      );
    final snapshot = CastDiagnostics.snapshot(
      input: source,
      audioIndex: 4,
      transcode: DesktopTranscodeSession(
        hlsDirectoryPath: '/private/path',
        playlistFileName: 'token.m3u8',
        mode: DesktopTranscodeMode.burnTextSubtitle,
        videoEncoder: 'libx264',
        startOffset: Duration.zero,
        close: () async {},
        stats: stats,
      ),
      upstream: false,
      externalSubtitle: false,
      attempts: 1,
    );
    final json = snapshot.toJson();
    expect(json.toString(), isNot(contains('secret')));
    expect(json.toString(), isNot(contains('private')));
    expect(json.toString(), isNot(contains('token')));
    final remote = CastDiagnostics.fromJson(json);
    expect(remote.audio, 'ac3');
    expect(remote.video, 'hevc');
    expect(remote.outputVideo, 'h264');
    expect(remote.outputAudio, 'aac');
    expect(remote.outputResolution, '1280 × 720');
    expect(remote.subtitleMode, 'burn');
    expect(remote.speed, 2.4);
    expect(remote.outputBitrate, 4000000);
    expect(remote.attempts, 1);
    stats.progress('progress=end');
    expect(stats.speed, isNull);
    stats.progress('speed=N/A');
    expect(stats.speed, isNull);
    expect(CastDiagnostics.fromJson(null).bitrate, isNull);
  });

  test('average uses only the latest three complete, local segments', () async {
    final dir = await Directory.systemTemp.createTemp('cast-bitrate');
    addTearDown(() => dir.delete(recursive: true));
    final playlist = File('${dir.path}/index.m3u8');
    await playlist.writeAsString('#EXTM3U\n');
    expect(await measureCastBitrate(playlist), isNull);
    for (var i = 1; i <= 4; i++) {
      await File('${dir.path}/seg_$i.ts')
          .writeAsBytes(List.filled(i * 1000, 0));
      await playlist.writeAsString(
        '#EXTINF:2.0,\nseg_$i.ts\n',
        mode: FileMode.append,
      );
    }
    await playlist.writeAsString(
      '#EXTINF:1,\n../seg_0.ts\n#EXTINF:5,\n',
      mode: FileMode.append,
    );
    expect(await measureCastBitrate(playlist), 12000);
  });
}
