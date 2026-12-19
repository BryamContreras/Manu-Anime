import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:manu_anime/data/catalog.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('AniList is the primary catalog and supplies stable app IDs', () async {
    final requests = <http.Request>[];
    final client = MockClient((request) async {
      requests.add(request);
      expect(request.url.host, 'graphql.anilist.co');
      expect(request.method, 'POST');
      final payload = jsonDecode(request.body) as Map<String, dynamic>;
      expect(payload['variables']['search'], 'Mushoku Tensei II');
      return _json({
        'data': {
          'Page': {
            'pageInfo': {'hasNextPage': false},
            'media': [_media(id: 51179, malId: 45576)],
          },
        },
      });
    });
    addTearDown(client.close);
    final catalog = CatalogRepository(
      client: client,
      preferences: _UnusedPreferences(),
    );
    addTearDown(catalog.close);

    final result = await catalog.search(query: 'Mushoku Tensei II');

    expect(result.items, hasLength(1));
    final anime = result.items.single;
    expect(anime.id, 0x40000000 + 51179);
    expect(anime.anilistId, 51179);
    expect(anime.malId, 45576);
    expect(anime.title, 'Mushoku Tensei: Jobless Reincarnation Season 2');
    expect(anime.hasAniListAliases, isTrue);
    expect(requests, hasLength(1));
  });

  test('loads Kitsu episode data only after an exact MAL mapping', () async {
    final client = MockClient((request) async {
      if (request.url.host == 'graphql.anilist.co') {
        return _json({
          'data': {'Media': _media(id: 51179, malId: 45576)},
        });
      }
      if (request.url.host == 'api.ani.zip') return http.Response('', 404);
      if (request.url.path == '/api/edge/anime/45950/episodes') {
        return _json({
          'data': [
            {
              'id': '1',
              'attributes': {
                'number': 1,
                'canonicalTitle': 'A new journey',
                'airdate': '2023-07-10',
              },
            },
          ],
        });
      }
      expect(request.url.path, '/api/edge/mappings');
      expect(request.url.queryParameters['filter[externalId]'], '45576');
      return _json({
        'data': [_mapping(malId: 45576, kitsuId: 45950)],
        'included': [],
      });
    });
    addTearDown(client.close);
    final catalog = CatalogRepository(
      client: client,
      preferences: _UnusedPreferences(),
    );
    addTearDown(catalog.close);

    final anime = await catalog.detail(0x40000000 + 51179);
    expect(anime.kitsuId, isNull);
    final episodes = await catalog.episodes(anime.id);
    final reopened = await catalog.detail(anime.id);

    expect(anime.id, 0x40000000 + 51179);
    expect(anime.anilistId, 51179);
    expect(reopened.kitsuId, 45950);
    expect(episodes.source, 'Kitsu');
    expect(episodes.items.first.title, 'A new journey');
  });

  test('does not attach a Kitsu mapping with a different MAL ID', () async {
    final client = MockClient((request) async {
      if (request.url.host == 'graphql.anilist.co') {
        return _json({
          'data': {'Media': _media(id: 51179, malId: 45576)},
        });
      }
      if (request.url.host == 'api.ani.zip') return http.Response('', 404);
      expect(request.url.path, '/api/edge/mappings');
      return _json({
        'data': [_mapping(malId: 46211, kitsuId: 45950)],
        'included': [],
      });
    });
    addTearDown(client.close);
    final catalog = CatalogRepository(
      client: client,
      preferences: _UnusedPreferences(),
    );
    addTearDown(catalog.close);

    final anime = await catalog.detail(0x40000000 + 51179);
    final episodes = await catalog.episodes(anime.id);

    expect(anime.id, 0x40000000 + 51179);
    expect(anime.kitsuId, isNull);
    expect(episodes.source, 'AniList');
  });

  test(
    'an exact edition keeps regular numbering and coalesces requests',
    () async {
      const appId = 0x40000000 + 166873;
      var aniListLookups = 0;
      var aniZipLookups = 0;
      final client = MockClient((request) async {
        if (request.url.host == 'graphql.anilist.co') {
          aniListLookups++;
          return _json({
            'data': {
              'Media': {..._media(id: 166873, malId: 55888), 'episodes': 3},
            },
          });
        }
        expect(request.url.host, 'api.ani.zip');
        expect(request.url.queryParameters['anilist_id'], '166873');
        aniZipLookups++;
        return _json({
          'mappings': {'anilist_id': 166873, 'mal_id': 55888},
          'episodeCount': 2,
          'specialCount': 1,
          'episodes': {
            '1': {
              'episodeNumber': 13,
              'airdate': '2024-04-08',
              'title': {'en': 'First episode'},
              'image': 'https://example.test/episode-1.jpg',
            },
            '2': {
              'episodeNumber': 14,
              'title': {'en': 'Second episode'},
              'image': 'https://example.test/episode-2.jpg',
            },
            'S1': {'airDate': '2024-04-01'},
          },
        });
      });
      addTearDown(client.close);
      final catalog = CatalogRepository(
        client: client,
        preferences: _UnusedPreferences(),
        now: () => DateTime(2026, 12, 17),
      );
      addTearDown(catalog.close);
      final detail = catalog.detail(appId);
      final listing = catalog.episodes(appId);
      final lookup = catalog.episode(appId, 2);

      expect((await detail).malId, 55888);
      final page = await listing;
      expect(page.items.map((episode) => episode.number), [1, 2]);
      expect(page.items.first.airedAt, DateTime(2024, 4, 8));
      expect((await lookup)?.number, 2);
      expect(await catalog.episode(appId, 3), isNull);
      expect(await catalog.isOutsideEdition(appId, 2), isFalse);
      expect(await catalog.isOutsideEdition(appId, 3), isTrue);
      expect(aniListLookups, 1);
      expect(aniZipLookups, 1);
    },
  );

  test(
    'fills missing episode art and names from an exact Kitsu edition',
    () async {
      const aniListId = 300;
      const appId = 0x40000000 + aniListId;
      var kitsuRequests = 0;
      final client = MockClient((request) async {
        if (request.url.host == 'graphql.anilist.co') {
          return _json({
            'data': {
              'Media': {..._media(id: aniListId, malId: 400), 'episodes': 2},
            },
          });
        }
        if (request.url.host == 'api.ani.zip') {
          return _json({
            'mappings': {
              'anilist_id': aniListId,
              'mal_id': 400,
              'kitsu_id': 500,
            },
            'episodes': {
              '1': {'image': 'https://example.test/real-first.jpg'},
              '2': {
                'title': {'es': 'Título de AniZip'},
              },
            },
          });
        }
        expect(request.url.path, '/api/edge/anime/500/episodes');
        kitsuRequests++;
        return _json({
          'data': [
            for (var number = 1; number <= 3; number++)
              {
                'id': '$number',
                'attributes': {
                  'number': number,
                  'titles': {'es_es': 'Título de Kitsu $number'},
                  'airdate': '2024-04-08',
                  'thumbnail': {
                    'large': 'https://example.test/kitsu-$number.jpg',
                  },
                },
              },
          ],
        });
      });
      addTearDown(client.close);
      final catalog = CatalogRepository(
        client: client,
        preferences: _UnusedPreferences(),
        now: () => DateTime(2026, 12, 17),
      );
      addTearDown(catalog.close);

      expect(await catalog.hasPublishedEpisode(appId, 1), isTrue);
      expect(kitsuRequests, 0);
      final page = await catalog.episodes(appId);
      expect(page.items.map((entry) => entry.number), [1, 2]);
      final [first, second] = page.items;
      expect(first.namedTitle, 'Título de Kitsu 1');
      expect(first.thumbnailUrl, 'https://example.test/real-first.jpg');
      expect(second.namedTitle, 'Título de AniZip');
      expect(second.thumbnailUrl, 'https://example.test/kitsu-2.jpg');
      expect(
        (await catalog.episode(appId, 2))?.thumbnailUrl,
        second.thumbnailUrl,
      );
      expect(kitsuRequests, 1);
    },
  );

  test(
    'a hiatus never turns the planned episode count into released episodes',
    () async {
      final client = MockClient((request) async {
        if (request.url.host == 'api.ani.zip') return http.Response('', 404);
        expect(request.url.host, 'graphql.anilist.co');
        return _json({
          'data': {
            'Media': {
              ..._media(id: 200, malId: 200),
              'idMal': null,
              'status': 'HIATUS',
              'episodes': 24,
              'airingSchedule': {
                'nodes': [
                  {
                    'episode': 1,
                    'airingAt':
                        DateTime(2026, 11, 2).millisecondsSinceEpoch ~/ 1000,
                  },
                  {
                    'episode': 2,
                    'airingAt':
                        DateTime(2026, 12, 30).millisecondsSinceEpoch ~/ 1000,
                  },
                ],
              },
            },
          },
        });
      });
      addTearDown(client.close);
      final catalog = CatalogRepository(
        client: client,
        preferences: _UnusedPreferences(),
        now: () => DateTime(2026, 12, 17),
      );
      addTearDown(catalog.close);
      const appId = 0x40000000 + 200;
      expect(
        (await catalog.episodes(appId)).items.map((entry) => entry.number),
        [1],
      );
      expect(await catalog.hasPublishedEpisode(appId, 2), isFalse);
      expect(await catalog.isOutsideEdition(appId, 2), isTrue);
    },
  );

  test('legacy Kitsu detail resolves to the namespaced AniList ID', () async {
    final client = MockClient((request) async {
      if (request.url.host == 'kitsu.app') {
        expect(request.url.path, '/api/edge/anime/45950');
        return _json({
          'data': {
            'id': '45950',
            'type': 'anime',
            'attributes': {
              'canonicalTitle': 'Kitsu title',
              'titles': {'en': 'Kitsu title'},
              'nsfw': false,
            },
            'relationships': {
              'mappings': {
                'data': [
                  {'type': 'mappings', 'id': 'mapping-1'},
                ],
              },
            },
          },
          'included': [
            {
              'type': 'mappings',
              'id': 'mapping-1',
              'attributes': {
                'externalSite': 'myanimelist/anime',
                'externalId': '45576',
              },
            },
          ],
        });
      }
      expect(request.url.host, 'graphql.anilist.co');
      final payload = jsonDecode(request.body) as Map<String, dynamic>;
      expect(payload['variables']['id'], 45576);
      return _json({
        'data': {'Media': _media(id: 51179, malId: 45576)},
      });
    });
    addTearDown(client.close);
    final catalog = CatalogRepository(
      client: client,
      preferences: _UnusedPreferences(),
    );
    addTearDown(catalog.close);

    final anime = await catalog.detail(45950);

    expect(anime.id, 0x40000000 + 51179);
    expect(anime.anilistId, 51179);
    expect(anime.kitsuId, 45950);
  });
}

Map<String, Object?> _media({required int id, required int malId}) => {
  'id': id,
  'idMal': malId,
  'title': {
    'romaji': 'Mushoku Tensei II: Isekai Ittara Honki Dasu',
    'english': 'Mushoku Tensei: Jobless Reincarnation Season 2',
    'native': '無職転生 II',
  },
  'synonyms': ['Mushoku Tensei II'],
  'description': 'Synopsis',
  'coverImage': {'large': 'https://img.example/anime.jpg'},
  'bannerImage': 'https://img.example/banner.jpg',
  'startDate': {'year': 2023, 'month': 7, 'day': 10},
  'episodes': 25,
  'averageScore': 84,
  'format': 'TV',
  'status': 'FINISHED',
  'genres': ['Adventure', 'Drama', 'Fantasy'],
  'tags': [],
  'siteUrl': 'https://anilist.co/anime/$id',
};

Map<String, Object?> _mapping({required int malId, required int kitsuId}) => {
  'id': 'mapping-$malId',
  'type': 'mappings',
  'attributes': {'externalSite': 'myanimelist/anime', 'externalId': '$malId'},
  'relationships': {
    'item': {
      'data': {'type': 'anime', 'id': '$kitsuId'},
    },
  },
};

class _UnusedPreferences extends Fake implements SharedPreferencesAsync {}

http.Response _json(Map<String, Object?> value) => http.Response(
  jsonEncode(value),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);
