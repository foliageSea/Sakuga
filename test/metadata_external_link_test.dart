import 'package:flutter_test/flutter_test.dart';
import 'package:sakuga_media/data/media_server/media_models.dart';
import 'package:sakuga_media/data/metadata/metadata_models.dart';
import 'package:sakuga_media/gateway_codec.dart';

void main() {
  group('ResolvedMetadata.externalLink', () {
    final now = DateTime.utc(2026, 1, 1);

    ResolvedMetadata makeResolved({
      required MetadataProviderKind provider,
      required String externalId,
      required MetadataMediaKind mediaKind,
    }) => ResolvedMetadata(
      binding: MetadataBinding(
        serverId: 'srv-1',
        normalizedPath: '/Movies/Test',
        mediaKind: mediaKind,
        matchSource: MetadataMatchSource.auto,
        provider: provider,
        externalId: externalId,
        updatedAt: now,
      ),
      entity: ScrapedEntity(
        provider: provider,
        externalId: externalId,
        language: 'zh-CN',
        title: 'Test',
        fetchedAt: now,
        expiresAt: now.add(const Duration(days: 30)),
      ),
    );

    test('builds TMDB movie and TV URLs', () {
      final movie = makeResolved(
        provider: MetadataProviderKind.tmdb,
        externalId: 'movie:693134',
        mediaKind: MetadataMediaKind.movie,
      );
      expect(
        movie.externalLink,
        const MediaExternalLink(
          source: MediaExternalLinkSource.tmdb,
          url: 'https://www.themoviedb.org/movie/693134',
        ),
      );

      final tv = makeResolved(
        provider: MetadataProviderKind.tmdb,
        externalId: 'tv:209867',
        mediaKind: MetadataMediaKind.series,
      );
      expect(
        tv.externalLink,
        const MediaExternalLink(
          source: MediaExternalLinkSource.tmdb,
          url: 'https://www.themoviedb.org/tv/209867',
        ),
      );

      final bareSeries = makeResolved(
        provider: MetadataProviderKind.tmdb,
        externalId: '209867',
        mediaKind: MetadataMediaKind.series,
      );
      expect(
        bareSeries.externalLink,
        const MediaExternalLink(
          source: MediaExternalLinkSource.tmdb,
          url: 'https://www.themoviedb.org/tv/209867',
        ),
      );
    });

    test('builds Bangumi subject URL and rejects non-numeric IDs', () {
      final bgm = makeResolved(
        provider: MetadataProviderKind.bangumi,
        externalId: '400602',
        mediaKind: MetadataMediaKind.series,
      );
      expect(
        bgm.externalLink,
        const MediaExternalLink(
          source: MediaExternalLinkSource.bangumi,
          url: 'https://bgm.tv/subject/400602',
        ),
      );

      final invalid = makeResolved(
        provider: MetadataProviderKind.bangumi,
        externalId: '../bad',
        mediaKind: MetadataMediaKind.series,
      );
      expect(invalid.externalLink, isNull);
    });
  });

  group('GatewayCodec externalLinks', () {
    test('round-trips valid HTTPS externalLinks and drops invalid ones', () {
      const item = MediaItem(
        id: 'm1',
        name: 'Dune: Part Two',
        type: MediaType.movie,
        externalLinks: [
          MediaExternalLink(
            source: MediaExternalLinkSource.tmdb,
            url: 'https://www.themoviedb.org/movie/693134',
          ),
          MediaExternalLink(
            source: MediaExternalLinkSource.bangumi,
            url: 'https://bgm.tv/subject/400602',
          ),
        ],
      );

      final encoded = GatewayCodec.encodeItem(item, artworkUrl: (_) => null);
      final decoded = GatewayCodec.decodeItem(encoded);
      expect(decoded.externalLinks, item.externalLinks);

      // Malformed / non-https entries are ignored during decode.
      encoded['externalLinks'] = [
        {'source': 'tmdb', 'url': 'http://insecure.example/1'},
        {'source': 'unknown', 'url': 'https://example.com/2'},
        {'source': 'bangumi', 'url': 'https://bgm.tv/subject/123'},
      ];
      final sanitized = GatewayCodec.decodeItem(encoded);
      expect(sanitized.externalLinks, const [
        MediaExternalLink(
          source: MediaExternalLinkSource.bangumi,
          url: 'https://bgm.tv/subject/123',
        ),
      ]);
    });
  });
}
