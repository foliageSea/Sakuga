import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:sakuga_media/core/app_exception.dart';
import 'package:sakuga_media/data/emby/emby_client.dart';
import 'package:sakuga_media/data/fnmovie/fnmovie_client.dart';
import 'package:sakuga_media/data/jellyfin/jellyfin_client.dart';
import 'package:sakuga_media/data/jellyfin/jellyfin_probe.dart';
import 'package:sakuga_media/data/media_server/media_server_client.dart';
import 'package:sakuga_media/data/media_server/playback_models.dart';
import 'package:sakuga_media/data/media_server/playback_resource.dart';
import 'package:sakuga_media/data/media_server/server_profile.dart';
import 'package:sakuga_media/data/ugreen/ugreen_client.dart';
import 'package:sakuga_media/data/ugreen/ugreen_transport.dart';
import 'package:test/test.dart';

const _server = ServerProfile(
  id: 'server',
  name: 'NAS',
  baseUrl: 'https://media.example',
  accessToken: 'session',
  userId: 'user',
);
const _mp4 = <String, Object>{
  'Id': 'mp4',
  'Container': 'mp4',
  'SupportsDirectPlay': true,
  'MediaStreams': [
    {'Type': 'Video', 'Codec': 'h264'},
    {'Type': 'Audio', 'Codec': 'aac'},
  ],
};
const _incompatible = <String, Object>{
  'Id': 'hevc',
  'Container': 'mp4',
  'SupportsDirectPlay': true,
  'SupportsDirectStream': true,
  'MediaStreams': [
    {'Type': 'Video', 'Codec': 'hevc'},
    {'Type': 'Audio', 'Codec': 'aac'},
  ],
};
const _hls = '/Videos/item/master.m3u8?VideoCodec=h264&AudioCodec=aac';
final _multiAudio = <String, Object>{
  ..._mp4,
  'MediaStreams': [
    {'Type': 'Video', 'Codec': 'h264', 'Index': 0},
    {'Type': 'Audio', 'Codec': 'aac', 'Index': 4, 'Language': 'jpn'},
    {'Type': 'Audio', 'Codec': 'aac', 'Index': 9, 'DisplayTitle': 'English'},
    {'Type': 'Audio', 'Codec': 'aac', 'Index': 9, 'DisplayTitle': 'Duplicate'},
    {'Type': 'Audio', 'Codec': 'aac', 'Index': -1},
    {'Type': 'Audio', 'Codec': 'aac', 'Index': '5'},
  ],
};

void main() {
  for (final type in [MediaServerType.jellyfin, MediaServerType.emby]) {
    group(type.name, () {
      MediaServerClient client(
        Dio dio, {
        bool forceTranscode = false,
        String? sourceId,
        int? audioIndex,
      }) => type == MediaServerType.jellyfin
          ? JellyfinClient(
              server: _server,
              dio: dio,
              browserPlayback: true,
              forceTranscode: forceTranscode,
              browserMediaSourceId: sourceId,
              browserAudioStreamIndex: audioIndex,
            )
          : EmbyClient(
              server: _server,
              dio: dio,
              browserPlayback: true,
              forceTranscode: forceTranscode,
              browserMediaSourceId: sourceId,
              browserAudioStreamIndex: audioIndex,
            );

      test(
        'negotiates MP4 H.264/AAC direct play with a web device profile',
        () async {
          final adapter = _Adapter(
            (_) => {
              'MediaSources': [_incompatible, _mp4],
            },
          );
          final playback = await client(adapter.dio)
              .playbackSource('user', 'item');
          expect(playback.playMethod, PlayMethod.directPlay);
          expect(
            Uri.parse(playback.url).queryParameters['mediaSourceId'],
            'mp4',
          );
          final body = adapter.requests.single.data as Map;
          expect(body['EnableDirectStream'], isFalse);
          expect(body['SubtitleStreamIndex'], -1);
          expect(body.containsKey('MediaSourceId'), isFalse);
          expect(body.containsKey('AudioStreamIndex'), isFalse);
          expect(body['AllowVideoStreamCopy'], isFalse);
          expect(body['AllowAudioStreamCopy'], isFalse);
          final profile = body['DeviceProfile'] as Map;
          expect(profile['DirectPlayProfiles'], [
            {
              'Container': 'mp4',
              'Type': 'Video',
              'VideoCodec': 'h264',
              'AudioCodec': 'aac',
            },
          ]);
          expect(
            (profile['TranscodingProfiles'] as List).single,
            containsPair('Protocol', 'hls'),
          );
          expect(
            (profile['TranscodingProfiles'] as List).single,
            containsPair('AudioCodec', 'aac'),
          );
          expect(profile['SubtitleProfiles'], [
            {'Format': 'vtt', 'Method': 'External'},
            {'Format': 'srt', 'Method': 'External'},
            if (type == MediaServerType.jellyfin) ...[
              {'Format': 'ass', 'Method': 'External'},
              {'Format': 'ssa', 'Method': 'External'},
            ],
          ]);
        },
      );

      test('uses HLS when the upstream marks incompatible originals direct playable', () async {
        final adapter = _Adapter(
          (_) => {
            'MediaSources': [
              {..._incompatible, 'TranscodingUrl': _hls},
            ],
          },
        );
        const resume = Duration(seconds: 24);
        final source = await client(adapter.dio)
            .playbackSource('user', 'item', startPosition: resume);
        expect(source.playMethod, PlayMethod.transcode);
        expect(Uri.parse(source.url).path, endsWith('/master.m3u8'));
        expect(source.startPosition, resume);
        expect(source.positionOffset, Duration.zero);
      });

      test('forceTranscode skips even a compatible original', () async {
        final adapter = _Adapter(
          (_) => {
            'MediaSources': [
              {..._mp4, 'TranscodingUrl': _hls},
            ],
          },
        );
        final source = await client(
          adapter.dio,
          forceTranscode: true,
        ).playbackSource('user', 'item');
        expect(
          (adapter.requests.single.data as Map)['EnableDirectPlay'],
          isFalse,
        );
        expect(source.playMethod, PlayMethod.transcode);
      });

      test(
        'rejects remux and transcode responses that contradict the profile',
        () async {
          final adapter = _Adapter(
            (_) => {
              'MediaSources': [
                _incompatible,
                {'TranscodingUrl': '/Videos/item/stream.mp4'},
                {'TranscodingUrl': '/Videos/item/master.m3u8?VideoCodec=hevc'},
              ],
            },
          );
          await expectLater(
            client(adapter.dio).playbackSource('user', 'item'),
            throwsA(isA<UnsupportedError>()),
          );
        },
      );

      test('reports upstream NoCompatibleStream as unsupported', () async {
        final adapter = _Adapter((_) => {'ErrorCode': 'NoCompatibleStream'});
        await expectLater(
          client(adapter.dio).playbackSource('user', 'item'),
          throwsA(isA<UnsupportedError>()),
        );
      });

      test('forces explicit audio through HLS on the requested source', () async {
        final adapter = _Adapter(
          (_) => {
            'PlaySessionId': 'new',
            'MediaSources': [
              {..._mp4, 'Id': 'alternate', 'TranscodingUrl': _hls},
              {
                ..._multiAudio,
                'DefaultAudioStreamIndex': 4,
                if (type == MediaServerType.jellyfin)
                  'DefaultSubtitleStreamIndex': -1,
                'TranscodingUrl':
                    '$_hls&audIOSTREAMindex=9&MediaSourceId=mp4'
                    '${type == MediaServerType.jellyfin ? '&SubtitleMethod=Encode' : ''}',
              },
            ],
          },
        );
        const position = Duration(milliseconds: 2345);
        final result = await client(adapter.dio, sourceId: 'mp4', audioIndex: 9)
            .playbackSource(
              'user',
              'item',
              startPosition: position,
              maxVideoHeight: 480,
            );
        final request = adapter.requests.single.data as Map;
        expect(request['MediaSourceId'], 'mp4');
        expect(request['AudioStreamIndex'], 9);
        expect(request['StartTimeTicks'], 23450000);
        expect(request['SubtitleStreamIndex'], -1);
        expect(request['EnableDirectPlay'], isFalse);
        expect(request['AllowVideoStreamCopy'], isFalse);
        expect(result.playMethod, PlayMethod.transcode);
        expect(result.startPosition, position);
        expect(result.mediaSourceId, 'mp4');
        expect(result.audioTracks.map((track) => track.index), [4, 9]);
        expect(result.audioTracks.first.language, 'jpn');
        expect(result.audioTracks.last.title, 'English');
        expect(result.activeAudioStreamIndex, 9);
        expect(
          Uri.parse(result.url).queryParameters['SubtitleMethod'],
          type == MediaServerType.jellyfin ? 'Encode' : null,
        );
      });

      test(
        'pins a source without forcing HLS or assuming direct audio',
        () async {
          final adapter = _Adapter(
            (_) => {
              'MediaSources': [
                {..._mp4, 'Id': 'alternate'},
                {..._multiAudio, 'DefaultAudioStreamIndex': 9},
              ],
            },
          );
          final result = await client(
            adapter.dio,
            sourceId: 'mp4',
          ).playbackSource('user', 'item');
          expect((adapter.requests.single.data as Map)['MediaSourceId'], 'mp4');
          expect(result.playMethod, PlayMethod.directPlay);
          expect(result.mediaSourceId, 'mp4');
          expect(result.activeAudioStreamIndex, isNull);
        },
      );

      test(
        'rejects a matching default when URL audio evidence is missing',
        () async {
          final adapter = _Adapter(
            (_) => {
              'PlaySessionId': 'new',
              'MediaSources': [
                {
                  ..._multiAudio,
                  'DefaultAudioStreamIndex': 9,
                  'TranscodingUrl': '$_hls&MediaSourceId=mp4',
                },
              ],
            },
          );
          final pending = client(
            adapter.dio,
            sourceId: 'mp4',
            audioIndex: 9,
          ).playbackSource('user', 'item');
          await expectLater(pending, throwsA(isA<UnsupportedError>()));
          expect(adapter.requests.map((r) => r.method), ['POST', 'DELETE']);
        },
      );

      for (final bad in [
        {'TranscodingUrl': '$_hls&MediaSourceId=mp4&AudioStreamIndex=4'},
        {
          'TranscodingUrl':
              '$_hls&MediaSourceId=mp4&AudioStreamIndex=9&Audiostreamindex=9',
        },
        {'TranscodingUrl': '$_hls&AudioStreamIndex=9'},
        {'TranscodingUrl': '$_hls&AudioStreamIndex=9&MediaSourceId=alternate'},
        {
          'TranscodingUrl':
              '$_hls&AudioStreamIndex=9&MediaSourceId=mp4&mediaSourceId=mp4',
        },
        {
          'TranscodingUrl': '$_hls&AudioStreamIndex=9&MediaSourceId=alternate',
          'Id': 'alternate',
        },
        {'TranscodingUrl': '$_hls&AudioStreamIndex=24&MediaSourceId=mp4'},
        {'TranscodingUrl': '$_hls&AudioStreamIndex=&MediaSourceId=mp4'},
        {'TranscodingUrl': '/Videos/item/stream.mp4?AudioStreamIndex=9'},
      ]) {
        test('rejects and retires unconfirmed browser audio: $bad', () async {
          final adapter = _Adapter(
            (_) => {
              'PlaySessionId': 'new-encoding',
              'MediaSources': [
                {..._multiAudio, 'DefaultAudioStreamIndex': 9, ...bad},
              ],
            },
          );
          await expectLater(
            client(
              adapter.dio,
              sourceId: 'mp4',
              audioIndex: 9,
            ).playbackSource('user', 'item'),
            throwsA(isA<UnsupportedError>()),
          );
          final [_, cleanup] = adapter.requests;
          expect(cleanup.method, 'DELETE');
          expect(cleanup.uri.path, endsWith('/Videos/ActiveEncodings'));
          expect(cleanup.uri.queryParameters['playSessionId'], 'new-encoding');
        });
      }

      test(
        'retries a burned default once with source-bound subtitles off',
        () async {
          final adapter = _Adapter((request) {
            if (request.method == 'DELETE') return {};
            final bound = (request.data as Map)['MediaSourceId'] == 'hevc';
            return {
              'PlaySessionId': bound ? 'clean' : 'first',
              'MediaSources': [
                {
                  ..._incompatible,
                  'DefaultSubtitleStreamIndex': bound ? -1 : 2,
                  'TranscodingUrl': bound
                      ? _hls
                      : '$_hls&SubtitleStreamIndex=2&SubtitleMethod=Encode',
                },
              ],
            };
          });
          final result = await client(adapter.dio)
              .playbackSource('user', 'item');
          expect(result.playMethod, PlayMethod.transcode);
          final [probe, cleanup, bound] = adapter.requests;
          expect((probe.data as Map)['SubtitleStreamIndex'], -1);
          expect(cleanup.uri.queryParameters['playSessionId'], 'first');
          expect((bound.data as Map)['MediaSourceId'], 'hevc');
          expect((bound.data as Map)['SubtitleStreamIndex'], -1);
        },
      );

      test(
        'rejects lingering subtitle burn-in and retires both candidates',
        () async {
          var counter = 0;
          final adapter = _Adapter(
            (request) => request.method == 'DELETE'
                ? {}
                : {
                    'PlaySessionId': 'encoding-${++counter}',
                    'MediaSources': [
                      {
                        ..._incompatible,
                        'TranscodingUrl': '$_hls&SubtitleMethod=Encode',
                      },
                    ],
                  },
          );
          await expectLater(
            client(adapter.dio).playbackSource('user', 'item'),
            throwsA(isA<UnsupportedError>()),
          );
          expect(
            adapter.requests
                .where((r) => r.method == 'DELETE')
                .map((r) => r.uri.queryParameters['playSessionId']),
            ['encoding-1', 'encoding-2'],
          );
        },
      );

      for (final subtitleQuery in [
        'SubtitleMethod=Encode&SubtitleStreamIndex=8',
        'SubtitleMethod=Encode&SubtitleStreamIndex=-1&subtitleStreamIndex=-1',
        'SubtitleMethod=Encode&subtitleMethod=Encode',
        if (type == MediaServerType.emby) 'SubtitleMethod=Encode',
      ]) {
        test('rejects ambiguous or unsafe subtitle off: $subtitleQuery', () async {
          final adapter = _Adapter(
            (_) => {
              'PlaySessionId': 'new',
              'MediaSources': [
                {
                  ..._multiAudio,
                  'DefaultSubtitleStreamIndex': -1,
                  'TranscodingUrl':
                      '$_hls&MediaSourceId=mp4&AudioStreamIndex=9&$subtitleQuery',
                },
              ],
            },
          );
          await expectLater(
            client(
              adapter.dio,
              sourceId: 'mp4',
              audioIndex: 9,
            ).playbackSource('user', 'item'),
            throwsA(isA<UnsupportedError>()),
          );
          expect(adapter.requests.map((r) => r.method), ['POST', 'DELETE']);
        });
      }

      test(
        'returns browser text tracks and requests WebVTT for Jellyfin ASS/SSA',
        () async {
          final adapter = _Adapter(
            (_) => {
              'MediaSources': [
                {
                  ..._mp4,
                  'MediaStreams': [
                    ...(_mp4['MediaStreams'] as List),
                    {
                      'Type': 'Subtitle',
                      'Codec': 'webvtt',
                      'Index': 2,
                      'IsExternal': false,
                      'SupportsExternalStream': true,
                      'DeliveryUrl': '/Videos/item/negotiated.vtt',
                    },
                    {
                      'Type': 'Subtitle',
                      'Codec': type == MediaServerType.jellyfin
                          ? 'subrip'
                          : 'srt',
                      'Index': 3,
                      'IsExternal': false,
                      'SupportsExternalStream': true,
                      'Language': 'eng',
                    },
                    {
                      'Type': 'Subtitle',
                      'Codec': 'srt',
                      'Index': 3,
                      'DeliveryMethod': 'External',
                      'DeliveryUrl': '/Videos/item/duplicate.srt',
                    },
                    {
                      'Type': 'Subtitle',
                      'Codec': 'srt',
                      'Index': 4,
                      'SupportsExternalStream': false,
                    },
                    {
                      'Type': 'Subtitle',
                      'Codec': 'ass',
                      'Index': 5,
                      'IsExternal': true,
                      'DeliveryUrl': '/Videos/item/original.ass',
                    },
                    {
                      'Type': 'Subtitle',
                      'Codec': 'ssa',
                      'Index': 8,
                      'IsExternal': false,
                      'SupportsExternalStream': true,
                      'Language': 'chi',
                      'DisplayTitle': 'Simplified - Chinese - SSA',
                    },
                    {
                      'Type': 'Subtitle',
                      'Codec': 'pgssub',
                      'Index': 9,
                      'SupportsExternalStream': true,
                    },
                    {
                      'Type': 'Subtitle',
                      'Codec': 'ass',
                      'Index': 10,
                      'SupportsExternalStream': false,
                    },
                    {
                      'Type': 'Subtitle',
                      'Codec': 'srt',
                      'Index': 6,
                      'DeliveryMethod': 'Hls',
                      'DeliveryUrl': '/Videos/item/manifest.vtt',
                    },
                    {
                      'Type': 'Subtitle',
                      'Codec': 'srt',
                      'Index': 7,
                      'IsExternal': false,
                      'Path': '/file/system/path.srt',
                    },
                    {
                      'Type': 'Subtitle',
                      'Codec': 'srt',
                      'Index': -1,
                      'DeliveryUrl': '/Videos/item/negative.srt',
                    },
                  ],
                },
              ],
            },
          );
          final playback = await client(adapter.dio)
              .playbackSource('user', 'item');
          final jellyfin = type == MediaServerType.jellyfin;
          expect(playback.subtitles.map((track) => track.index), [
            2,
            3,
            if (jellyfin) ...[5, 8],
          ]);
          final [vtt, srt, ...converted] = playback.subtitles;
          for (final track in converted) {
            final url = Uri.parse(track.url);
            expect(
              url.path,
              endsWith(
                '/Videos/item/mp4/Subtitles/${track.index}/0/Stream.vtt',
              ),
            );
            expect(url.queryParameters['CopyTimestamps'], 'true');
          }
          if (jellyfin) {
            expect(converted.first.embedded, isFalse);
            expect(converted.last.embedded, isTrue);
            expect(converted.last.title, 'Simplified - Chinese - SSA');
            expect(converted.last.language, 'chi');
          }
          expect(
            Uri.parse(vtt.url).path,
            endsWith('/Videos/item/negotiated.vtt'),
          );
          final resource = Uri.parse(srt.url);
          expect(
            resource.path,
            endsWith('/Videos/item/mp4/Subtitles/3/0/Stream.srt'),
          );
          expect(resource.queryParameters['CopyTimestamps'], 'true');
          expect(vtt.index, 2);
          expect(vtt.embedded, isTrue);
          expect(srt.index, 3);
          expect(srt.embedded, isTrue);
          expect(srt.language, 'eng');
        },
      );
    });
  }

  test('native Jellyfin preserves original subtitle and unsupported-source behavior', () async {
    final adapter = _Adapter(
      (request) => request.path.contains('/broken/')
          ? {'ErrorCode': 'NoCompatibleStream'}
          : {
              'MediaSources': [
                {
                  ..._mp4,
                  'MediaStreams': [
                    ...(_mp4['MediaStreams'] as List),
                    {
                      'Type': 'Subtitle',
                      'Codec': 'subrip',
                      'Index': 2,
                      'IsExternal': true,
                    },
                  ],
                },
              ],
            },
    );
    final client = JellyfinClient(server: _server, dio: adapter.dio);
    final source = await client.playbackSource('user', 'item');
    expect(source.subtitles, isEmpty);
    await expectLater(
      client.playbackSource('user', 'broken'),
      throwsA(
        isA<AppException>().having((e) => e.kind, 'kind', FailureKind.server),
      ),
    );
  });

  test(
    'Jellyfin probes over injected Dio without following redirects',
    () async {
      final adapter = _Adapter((_) => {'Id': 'server-id'});
      final probe = JellyfinProbe(dio: adapter.dio);
      final base = '${_server.baseUrl}/jellyfin';
      expect((await probe.probe(base, apiKey: 'key')).id, 'server-id');
      expect((await probe.probe(base)).id, 'server-id');
      final [authenticated, public] = adapter.requests;
      expect(authenticated.uri.path, '/jellyfin/System/Info');
      expect(authenticated.headers['Authorization'], contains('Token="key"'));
      expect(authenticated.followRedirects, isFalse);
      expect(public.uri.path, '/jellyfin/System/Info/Public');
      expect(public.headers['Authorization'], isNull);
    },
  );

  test(
    'fnOS registers the negotiated upstream and closes the gateway resource',
    () async {
      final adapter = _Adapter(
        (request) => {
          'code': 0,
          'data': switch (request.uri.path) {
            '/api/v1/play/info' => {'media_guid': 'media', 'ts': 12},
            '/api/v1/stream' => {
              'direct_link_qualities': [
                {'url': '/api/v1/file.mp4', 'bitrate': 100},
              ],
            },
            _ => throw StateError('Unexpected request'),
          },
        },
      );
      final resource = _Resource();
      final client = FnMovieClient(
        server: _server,
        dio: adapter.dio,
        startPlayback:
            ({
              required base,
              required upstream,
              fallback,
              required token,
            }) async {
              expect(base.host, 'media.example');
              expect(upstream.path, '/api/v1/file.mp4');
              expect(fallback?.path, '/api/v1/media/range/media');
              expect(token, 'session');
              return resource;
            },
      );
      final source = await client.playbackSource('user', 'item');
      expect(source.url, resource.url);
      expect(source.headers, isEmpty);
      expect(source.startPosition, const Duration(seconds: 12));
      await client.stopTranscoding(source.session);
      expect(resource.closed, isTrue);
    },
  );

  test(
    'UGREEN registers its pinned tokenized file upstream with the gateway',
    () async {
      final adapter = _Adapter(
        (_) => {
          'MediaSources': [
            {'DirectStreamUrl': '/emby/Videos/item/stream?opaque=1&opaque=2'},
          ],
        },
      );
      final resource = _Resource();
      final pin = List.filled(64, 'a').join();
      final client = UgreenClient(
        server: _server.copyWith(
          type: MediaServerType.ugreen,
          certificateFingerprint: pin,
        ),
        dio: adapter.dio,
        startPlayback:
            ({
              required baseUrl,
              required fingerprint,
              required upstream,
            }) async {
              expect(baseUrl, 'https://media.example:9443');
              expect(fingerprint, pin);
              expect(upstream.path, '/emby/Videos/item/stream');
              expect(upstream.queryParametersAll['opaque'], ['1', '2']);
              expect(upstream.queryParameters['api_key'], 'session');
              return resource;
            },
      );
      final source = await client.playbackSource('user', 'item');
      expect(source.url, resource.url);
      expect(source.headers, isEmpty);
      await client.stopTranscoding(source.session);
      expect(resource.closed, isTrue);
    },
  );

  test(
    'UGREEN fingerprints consult the resolver before opening any socket',
    () async {
      final blocked = StateError('blocked');
      await expectLater(
        fetchUgreenCertificateFingerprint(
          'guard.example',
          resolveAddress: (uri) async {
            expect(uri, Uri.parse('https://guard.example:9443'));
            throw blocked;
          },
        ),
        throwsA(same(blocked)),
      );
    },
  );

  test(
    'UGREEN API adapter uses the guarded client instead of native dialing',
    () async {
      final blocked = StateError('blocked');
      var called = false;
      final dio = createUgreenDio(
        'guard.example',
        '',
        createHttpClient: () {
          called = true;
          throw blocked;
        },
      );
      addTearDown(dio.close);
      await expectLater(
        dio.get<void>('/emby/System/Info/Public'),
        throwsA(
          isA<DioException>().having(
            (e) => e.error,
            'underlying error',
            same(blocked),
          ),
        ),
      );
      expect(called, isTrue);
    },
  );
}

class _Resource implements PlaybackResource {
  @override
  final url = '/api/stream/opaque';
  bool closed = false;

  @override
  Future<void> close() async => closed = true;
}

class _Adapter implements HttpClientAdapter {
  _Adapter(this.respond);
  final Object Function(RequestOptions) respond;
  final requests = <RequestOptions>[];

  Dio get dio {
    final dio = Dio()..httpClientAdapter = this;
    addTearDown(dio.close);
    return dio;
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return ResponseBody.fromString(
      jsonEncode(respond(options)),
      HttpStatus.ok,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
