import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sakuga/features/cast/desktop_ffmpeg_models.dart';
import 'package:sakuga/features/cast/lan_cast_proxy.dart';
import 'package:sakuga_media/data/media_server/playback_models.dart';

void main() {
  group('Desktop FFmpeg models & argument builders', () {
    test('parseFfmpegEncoders and selectPreferredH264Encoder pick platform HW encoder first', () {
      const sample = '''
 Encoders:
 V..... = Video
 ------
 V....D libx264              libx264 H.264 / AVC / MPEG-4 AVC / MPEG-4 part 10
 V....D h264_nvenc           NVIDIA NVENC H.264 encoder
 V....D h264_qsv             H.264 / AVC / MPEG-4 AVC / MPEG-4 part 10 (Intel Quick Sync Video acceleration)
 V....D h264_videotoolbox    VideoToolbox H.264 Encoder
 A....D aac                  AAC (Advanced Audio Coding)
''';
      final encoders = parseFfmpegEncoders(sample);
      expect(encoders, containsAll(['libx264', 'h264_nvenc', 'h264_qsv', 'h264_videotoolbox', 'aac']));

      expect(
        selectPreferredH264Encoder(encoders, operatingSystem: 'windows'),
        'h264_nvenc',
      );
      expect(
        selectPreferredH264Encoder(encoders, operatingSystem: 'macos'),
        'h264_videotoolbox',
      );
      expect(
        selectPreferredH264Encoder({'libx264'}, operatingSystem: 'windows'),
        'libx264',
      );
      expect(
        selectPreferredH264Encoder(
          {'h264_mediacodec', 'libopenh264'},
          operatingSystem: 'android',
        ),
        'h264_mediacodec',
      );
      expect(
        selectPreferredH264Encoder(
          {'libopenh264'},
          operatingSystem: 'android',
        ),
        'libopenh264',
      );
    });

    test('parseFfmpegFilters detects subtitles and overlay filters', () {
      const sample = '''
 Filters:
  ... subtitles         V->V       Render text subtitles onto input video using the libass library.
  TSC overlay           VV->V      Overlay a video source on top of the input.
''';
      final filters = parseFfmpegFilters(sample);
      expect(filters, contains('subtitles'));
      expect(filters, contains('overlay'));
    });

    test('parseFfprobeJson extracts audio tracks, embedded subtitles with ordinals, and duration', () {
      const jsonText = '''
{
  "format": { "duration": "1460.5" },
  "streams": [
    { "index": 0, "codec_type": "video", "codec_name": "hevc" },
    { "index": 1, "codec_type": "audio", "codec_name": "flac", "tags": { "language": "jpn", "title": "日语 FLAC" } },
    { "index": 2, "codec_type": "audio", "codec_name": "aac", "tags": { "language": "chi", "title": "国语配音" } },
    { "index": 3, "codec_type": "subtitle", "codec_name": "ass", "tags": { "language": "chi", "title": "简体中文" } },
    { "index": 4, "codec_type": "subtitle", "codec_name": "hdmv_pgs_subtitle", "tags": { "language": "eng", "title": "English PGS" } }
  ]
}
''';
      final probed = parseFfprobeJson(jsonText);
      expect(probed.duration, const Duration(milliseconds: 1460500));
      expect(probed.audioTracks, hasLength(2));
      expect(probed.audioTracks[0].index, 1);
      expect(probed.audioTracks[0].title, '日语 FLAC');
      expect(probed.audioTracks[1].index, 2);

      expect(probed.subtitles, hasLength(2));
      expect(probed.subtitles[0].index, 3);
      expect(probed.subtitles[0].codec, 'ass');
      expect(probed.subtitles[0].embedded, isTrue);
      expect(probed.subtitles[0].url, isEmpty);
      expect(probed.subtitles[1].index, 4);
      expect(probed.subtitles[1].codec, 'hdmv_pgs_subtitle');
      expect(probed.subtitleOrdinals, {3: 0, 4: 1});
    });

    test('escapeFfmpegFilterPath escapes Windows drive colons, backslashes, quotes and brackets', () {
      expect(
        escapeFfmpegFilterPath(r"C:\Temp\Anime [Sub]\ep'1.ass"),
        r"C\:/Temp/Anime \[Sub\]/ep\'1.ass",
      );
      expect(
        escapeFfmpegFilterPath('http://127.0.0.1:54321/tok/video.mkv'),
        r'http\://127.0.0.1\:54321/tok/video.mkv',
      );
    });

    test('buildDesktopTranscodeArgs generates remux, embedded text burn, external ASS burn, and bitmap overlay args', () {
      final remux = buildDesktopTranscodeArgs(
        inputUrlOrPath: 'http://127.0.0.1:4321/tok/video.mkv',
        outputPlaylistPath: '/tmp/index.m3u8',
        segmentPatternPath: '/tmp/seg_%05d.ts',
        mode: DesktopTranscodeMode.remux,
        videoEncoder: 'copy',
        audioStreamIndex: 2,
      );
      expect(remux, containsAllInOrder(['-map', '0:2', '-sn', '-c:v', 'copy']));

      final compatible = buildDesktopTranscodeArgs(
        inputUrlOrPath: 'video.mkv',
        outputPlaylistPath: 'index.m3u8',
        segmentPatternPath: 'seg_%05d.ts',
        mode: DesktopTranscodeMode.compatible,
        videoEncoder: 'libx264',
        lowBitrate: true,
      );
      expect(
        compatible,
        containsAllInOrder([
          '-vf',
          startsWith('scale='),
          '-c:v',
          'libx264',
          '-maxrate',
          '4M',
          '-c:a',
          'aac',
        ]),
      );
      final burnEmbedded = buildDesktopTranscodeArgs(
        inputUrlOrPath: 'http://127.0.0.1:4321/tok/video.mkv',
        outputPlaylistPath: '/tmp/index.m3u8',
        segmentPatternPath: '/tmp/seg_%05d.ts',
        mode: DesktopTranscodeMode.burnTextSubtitle,
        videoEncoder: 'h264_nvenc',
        audioStreamIndex: 1,
        embeddedSubtitleOrdinal: 0,
        fontsDir: r'C:\Temp\fonts',
        startPosition: const Duration(seconds: 90),
      );
      expect(burnEmbedded, contains('-copyts'));
      expect(burnEmbedded, containsAllInOrder(['-ss', '90.000']));
      final vfIdx = burnEmbedded.indexOf('-vf');
      expect(vfIdx, isNonNegative);
      expect(burnEmbedded[vfIdx + 1], contains('si=0'));
      expect(burnEmbedded[vfIdx + 1], contains(r"fontsdir='C\:/Temp/fonts'"));
      expect(burnEmbedded[vfIdx + 1], endsWith(',setpts=PTS-STARTPTS'));
      expect(burnEmbedded, containsAllInOrder(['-c:v', 'h264_nvenc']));

      final burnExternalAss = buildDesktopTranscodeArgs(
        inputUrlOrPath: 'http://127.0.0.1:4321/tok/video.mkv',
        outputPlaylistPath: '/tmp/index.m3u8',
        segmentPatternPath: '/tmp/seg_%05d.ts',
        mode: DesktopTranscodeMode.burnTextSubtitle,
        videoEncoder: 'libx264',
        externalSubtitlePath: r'C:\Temp\external.ass',
        fontsDir: r'C:\Temp\fonts',
      );
      final extVf = burnExternalAss[burnExternalAss.indexOf('-vf') + 1];
      expect(extVf, contains(r"subtitles='C\:/Temp/external.ass'"));
      expect(extVf, isNot(contains('si=')));

      final burnBitmap = buildDesktopTranscodeArgs(
        inputUrlOrPath: 'http://127.0.0.1:4321/tok/video.mkv',
        outputPlaylistPath: '/tmp/index.m3u8',
        segmentPatternPath: '/tmp/seg_%05d.ts',
        mode: DesktopTranscodeMode.burnBitmapSubtitle,
        videoEncoder: 'libx264',
        embeddedSubtitleStreamIndex: 4,
      );
      expect(
        burnBitmap,
        containsAllInOrder([
          '-filter_complex',
          '[0:v:0][0:4]overlay=eof_action=pass[v]',
          '-map',
          '[v]',
        ]),
      );
    });

    test('isAssLikeSubtitle and isBitmapSubtitleCodec classify codecs accurately', () {
      expect(
        isAssLikeSubtitle(const SubtitleSource(url: 'http://127.0.0.1/sub.ass')),
        isTrue,
      );
      expect(
        isAssLikeSubtitle(const SubtitleSource(url: '', codec: 'ssa')),
        isTrue,
      );
      expect(
        isAssLikeSubtitle(const SubtitleSource(url: 'http://127.0.0.1/sub.srt', codec: 'srt')),
        isFalse,
      );
      expect(isBitmapSubtitleCodec('hdmv_pgs_subtitle'), isTrue);
      expect(isBitmapSubtitleCodec('dvdsub'), isTrue);
      expect(isBitmapSubtitleCodec('ass'), isFalse);
    });
  });

  group('LanCastProxy local HLS directory hosting', () {
    test('serves local index.m3u8 and .ts segments and blocks path traversal', () async {
      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previousOverrides);

      final dir = await Directory.systemTemp.createTemp('sakuga_local_hls_test_');
      addTearDown(() => dir.delete(recursive: true));
      await File('${dir.path}/index.m3u8').writeAsString(
        '#EXTM3U\n#EXT-X-VERSION:3\n#EXTINF:2.0,\nseg_00000.ts\n',
      );
      await File('${dir.path}/seg_00000.ts').writeAsBytes([0x47, 0x40, 0x00, 0x10]);

      final proxy = await LanCastProxy.start(
        bindAddress: '127.0.0.1',
        upstreamHeaders: const {},
        filenameHint: 'index.m3u8',
        mimeType: 'application/vnd.apple.mpegurl',
        localHlsDirectory: dir,
      );
      addTearDown(proxy.close);

      final client = HttpClient();
      addTearDown(() => client.close(force: true));

      final m3u8Resp = await (await client.getUrl(proxy.mediaUri!)).close();
      expect(m3u8Resp.statusCode, HttpStatus.ok);
      expect(m3u8Resp.headers.value(HttpHeaders.cacheControlHeader), 'no-cache');
      final m3u8Body = await m3u8Resp.transform(const SystemEncoding().decoder).join();
      expect(m3u8Body, contains('seg_00000.ts'));

      final segUri = proxy.mediaUri!.resolve('seg_00000.ts');
      final segResp = await (await client.getUrl(segUri)).close();
      expect(segResp.statusCode, HttpStatus.ok);
      final bytes = await segResp.fold<List<int>>([], (acc, c) => acc..addAll(c));
      expect(bytes, [0x47, 0x40, 0x00, 0x10]);

      final traversalUri = proxy.mediaUri!.resolve('..%2Fsecret.txt');
      final travResp = await (await client.getUrl(traversalUri)).close();
      expect(travResp.statusCode, HttpStatus.notFound);
      await travResp.drain<void>();
    });
  });
}
