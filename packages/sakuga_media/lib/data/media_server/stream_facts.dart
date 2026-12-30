/// Container metadata. Audio stream IDs are absolute, not positions in a menu.
class StreamFacts {
  const StreamFacts({
    this.video,
    this.width,
    this.height,
    this.bitrate,
    this.audio = const {},
  });
  final String? video;
  final int? width, height, bitrate;
  final Map<int, String> audio;

  String? get resolution =>
      width == null || height == null ? null : '$width × $height';
  String? codecFor(int? index) =>
      index == null ? audio.values.singleOrNull : audio[index];

  factory StreamFacts.fromStreams(
    Object? streams,
    Object? bitrate, {
    bool ffprobe = false,
  }) {
    int? positive(Object? value) {
      final n = int.tryParse('$value');
      return n != null && n > 0 ? n : null;
    }

    String? video;
    int? width, height;
    final audio = <int, String>{};
    if (streams is List) {
      for (final stream in streams.whereType<Map>()) {
        final kind = stream[ffprobe ? 'codec_type' : 'Type']
            ?.toString()
            .toLowerCase();
        final codec = stream[ffprobe ? 'codec_name' : 'Codec']
            ?.toString()
            .trim()
            .toLowerCase();
        final valid =
            codec != null &&
            RegExp(r'^[a-z0-9_.-]{1,40}$').hasMatch(codec) &&
            codec != 'unknown';
        if (kind == 'video' && video == null && stream['IsExternal'] != true) {
          final flags = stream['disposition'];
          if (flags is Map && flags['attached_pic'] == 1) continue;
          video = valid ? codec : null;
          width = positive(stream[ffprobe ? 'width' : 'Width']);
          height = positive(stream[ffprobe ? 'height' : 'Height']);
        } else if (kind == 'audio' && valid) {
          final id = int.tryParse('${stream[ffprobe ? 'index' : 'Index']}');
          if (id != null && id >= 0) audio[id] = codec;
        }
      }
    }
    return StreamFacts(
      video: video,
      width: width,
      height: height,
      bitrate: positive(bitrate),
      audio: Map.unmodifiable(audio),
    );
  }
}
