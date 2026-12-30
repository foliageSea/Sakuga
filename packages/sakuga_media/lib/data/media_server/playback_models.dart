import 'stream_facts.dart';

export 'stream_facts.dart';

/// Adapter-owned state passed back to the client that created it.
abstract interface class PlaybackSession {}

enum PlayMethod { directPlay, directStream, transcode }

/// Upper bound used when the user has not limited playback quality.
const defaultMaxStreamingBitrate = 120000000;

class PlaybackSource {
  const PlaybackSource({
    this.facts = const StreamFacts(),
    required this.url,
    required this.headers,
    required this.session,
    this.startPosition = Duration.zero,
    Duration? initialPosition,
    this.positionOffset = Duration.zero,
    this.subtitles = const [],
    this.castSubtitles = const [],
    this.playMethod = PlayMethod.directPlay,
    this.mediaSourceId,
    this.audioTracks = const [],
    this.activeAudioStreamIndex,
  }) : initialPosition = initialPosition ?? startPosition;
  final StreamFacts facts;
  final String url;
  final PlayMethod playMethod;
  final Map<String, String> headers;
  final PlaybackSession session;
  final Duration initialPosition;
  final Duration positionOffset;
  final Duration startPosition;
  final List<SubtitleSource> subtitles;

  /// Full list of subtitle tracks available for DLNA casting, including
  /// embedded text/bitmap tracks (e.g. PGS, DVDSub, mov_text) that the server
  /// can burn in even when they cannot be extracted as external subtitle URLs.
  final List<SubtitleSource> castSubtitles;

  /// Upstream identity. Audio and subtitle stream indexes are scoped to it.
  final String? mediaSourceId;
  final List<PlaybackAudioTrack> audioTracks;
  final int? activeAudioStreamIndex;
}

class PlaybackAudioTrack {
  const PlaybackAudioTrack({required this.index, this.title, this.language});

  final int index;
  final String? title;
  final String? language;
}

class SubtitleSource {
  const SubtitleSource({
    required this.url,
    this.title,
    this.language,
    this.index,
    this.embedded,
    this.codec,
  });
  final String url;
  final String? title;
  final String? language;
  final int? index;
  final bool? embedded;
  final String? codec;
}
