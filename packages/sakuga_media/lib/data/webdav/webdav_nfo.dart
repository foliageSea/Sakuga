import 'package:xml/xml.dart';

import '../media_server/media_models.dart';

const webDavNfoMaxBytes = 512 * 1024;

enum WebDavNfoKind { movie, tvShow, episode }

/// Parsed subset of Kodi / Jellyfin / Emby `.nfo` XML metadata.
class WebDavNfoMetadata {
  const WebDavNfoMetadata({
    required this.kind,
    this.title,
    this.showTitle,
    this.plot,
    this.year,
    this.rating,
    this.officialRating,
    this.runtime,
    this.genres = const [],
    this.studios = const [],
    this.people = const [],
    this.season,
    this.episode,
  });

  final WebDavNfoKind kind;
  final String? title;
  final String? showTitle;
  final String? plot;
  final int? year;
  final double? rating;
  final String? officialRating;
  final Duration? runtime;
  final List<String> genres;
  final List<String> studios;
  final List<MediaPerson> people;
  final int? season;
  final int? episode;
}

/// Parses a Kodi/Jellyfin `.nfo` document. Returns `null` if the input is not
/// a recognized or valid NFO XML document.
WebDavNfoMetadata? parseWebDavNfo(String xmlBody) {
  if (xmlBody.trim().isEmpty) return null;
  final XmlDocument document;
  try {
    document = XmlDocument.parse(xmlBody);
  } on XmlException {
    return null;
  }

  final root = document.rootElement;
  final kind = switch (root.name.local.toLowerCase()) {
    'movie' => WebDavNfoKind.movie,
    'tvshow' => WebDavNfoKind.tvShow,
    'episodedetails' => WebDavNfoKind.episode,
    _ => null,
  };
  if (kind == null) return null;

  String? textOf(String tag) {
    for (final child in root.childElements) {
      if (child.name.local.toLowerCase() == tag) {
        final value = child.innerText.trim();
        if (value.isNotEmpty) return value;
      }
    }
    return null;
  }

  List<String> textsOf(String tag) {
    final result = <String>[];
    for (final child in root.childElements) {
      if (child.name.local.toLowerCase() == tag) {
        final value = child.innerText.trim();
        if (value.isNotEmpty && !result.contains(value)) {
          result.add(value);
        }
      }
    }
    return result;
  }

  final title = textOf('title') ?? textOf('originaltitle');
  final showTitle = textOf('showtitle');
  final plot = textOf('plot') ?? textOf('outline');

  int? year = int.tryParse(textOf('year') ?? '');
  if (year == null) {
    final dateText =
        textOf('premiered') ?? textOf('aired') ?? textOf('releasedate');
    if (dateText != null && dateText.length >= 4) {
      year = int.tryParse(dateText.substring(0, 4));
    }
  }

  double? rating = double.tryParse(textOf('rating') ?? '');
  if (rating == null) {
    for (final ratingsEl in root.childElements) {
      if (ratingsEl.name.local.toLowerCase() != 'ratings') continue;
      for (final r in ratingsEl.childElements) {
        if (r.name.local.toLowerCase() != 'rating') continue;
        for (final field in r.childElements) {
          if (field.name.local.toLowerCase() == 'value') {
            rating = double.tryParse(field.innerText.trim());
            if (rating != null) break;
          }
        }
        if (rating != null) break;
      }
      if (rating != null) break;
    }
  }

  final runtimeMinutes = int.tryParse(textOf('runtime') ?? '');
  final runtime = runtimeMinutes != null && runtimeMinutes > 0
      ? Duration(minutes: runtimeMinutes)
      : null;

  final people = <MediaPerson>[];
  var actorIndex = 0;
  for (final child in root.childElements) {
    if (child.name.local.toLowerCase() != 'actor') continue;
    String? name;
    String role = '';
    for (final field in child.childElements) {
      final tag = field.name.local.toLowerCase();
      final text = field.innerText.trim();
      if (tag == 'name' && text.isNotEmpty) name = text;
      if (tag == 'role' && text.isNotEmpty) role = text;
    }
    if (name != null) {
      people.add(
        MediaPerson(
          id: 'actor_${actorIndex++}',
          name: name,
          role: role,
          type: 'Actor',
        ),
      );
    }
  }

  return WebDavNfoMetadata(
    kind: kind,
    title: title,
    showTitle: showTitle,
    plot: plot,
    year: year,
    rating: rating,
    officialRating: textOf('mpaa'),
    runtime: runtime,
    genres: textsOf('genre'),
    studios: textsOf('studio'),
    people: people,
    season: int.tryParse(textOf('season') ?? ''),
    episode: int.tryParse(textOf('episode') ?? ''),
  );
}
