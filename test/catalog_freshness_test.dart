import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:manu_anime/data/catalog.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('old saved catalog entries keep their original identity and status', () {
    final saved = Anime.fromJson({
      'id': 31,
      'title': 'Saved series',
      'status': 'airing',
      'nextRelease': '2026-12-20T00:30:00Z',
      'episodeCount': 24,
    });

    expect(saved.id, 31);
    expect(saved.status, AnimeStatus.airing);
    expect(saved.episodeCount, 24);
    expect(Anime.fromJson(saved.toJson()).status, AnimeStatus.airing);
  });

  test('AniList detail keeps exact Kitsu aliases and official links as supplements', () async {
    final client = MockClient((request) async {
      if (request.url.host == 'graphql.anilist.co') {
        return _json({
          'data': {
            'Media': {
              'id': 9001,
              'idMal': 819,
              'title': {
                'english': 'Series: The Journey 3rd Season',
                'romaji': 'Series III: The Journey',
                'native': 'Series III',
              },
              'synonyms': ['Series'],
              'description': 'Synopsis',
              'format': 'TV',
              'status': 'RELEASING',
              'genres': ['Action'],
              'tags': [],
              'siteUrl': 'https://anilist.co/anime/9001',
            },
          },
        });
      }
      expect(request.url.path, '/api/edge/anime/41');
      expect(
        request.url.queryParameters['include'],
        'categories,mappings,streamingLinks',
      );
      return _json({
        'data': {
          'id': '41',
          'type': 'anime',
          'attributes': {
            'canonicalTitle': 'Kitsu catalog title',
            'abbreviatedTitles': ['Series III: The Journey', 'Series'],
          },
          'relationships': {
            'mappings': {
              'data': [
                {'id': '156', 'type': 'mappings'},
              ],
            },
            'streamingLinks': {
              'data': [
                {'id': '701', 'type': 'streamingLinks'},
                {'id': '702', 'type': 'streamingLinks'},
              ],
            },
          },
        },
        'included': [
          {
            'id': '156',
            'type': 'mappings',
            'attributes': {
              'externalSite': 'myanimelist/anime',
              'externalId': '819',
            },
          },
          {
            'id': '701',
            'type': 'streamingLinks',
            'attributes': {'url': 'https://www.crunchyroll.com/series/example'},
          },
          {
            'id': '702',
            'type': 'streamingLinks',
            'attributes': {
              'url': 'https://www.crunchyroll.com.example.org/series/example',
            },
          },
        ],
      });
    });
    addTearDown(client.close);
    final repository = _repository(client, DateTime(2026, 12, 20, 12));
    final anime = await repository.detail(41);
    final restored = Anime.fromJson(anime.toJson());

    expect(anime.id, 0x40000000 + 9001);
    expect(anime.malId, 819);
    expect(anime.anilistId, 9001);
    expect(anime.kitsuId, 41);
    expect(
      anime.alternateTitles,
      containsAll(['Series III: The Journey', 'Series']),
    );
    expect(anime.watchLinks, [
      (
        provider: 'Crunchyroll',
        url: 'https://www.crunchyroll.com/series/example',
      ),
    ]);
    expect(restored.malId, anime.malId);
    expect(restored.watchLinks, anime.watchLinks);
  });

  test(
    'calendar retains earlier and unlinked airings on the selected day',
    () async {
      final now = DateTime(2026, 12, 20, 12);
      var scheduleRequests = 0;
      final catalogIds = <String>[];
      final client = MockClient((request) async {
        if (request.url.host == 'taizen.moe') {
          scheduleRequests++;
          return _json({
            'data': {
              'airingSchedule': {
                'pageInfo': {'hasNextPage': false},
                'items': [
                  _airing(19, DateTime(2026, 12, 21, 11)),
                  _airing(15, DateTime(2026, 12, 20, 18)),
                  _airing(17, DateTime(2026, 12, 20, 11)),
                  _airing(16, DateTime(2026, 12, 20, 16)),
                  _airing(16, DateTime(2026, 12, 20, 17), episode: 2),
                  _airing(20, DateTime(2026, 12, 20, 15), hasKitsu: false),
                  _airing(18, DateTime(2026, 12, 27, 11)),
                ],
              },
            },
          });
        }
        expect(request.url.host, 'kitsu.app');
        final ids = request.url.queryParameters['filter[id]']!;
        catalogIds.add(ids);
        return _json({
          'data': [
            for (final id in ids.split(',').reversed)
              {
                'id': id,
                'attributes': {
                  'canonicalTitle': 'Series $id',
                  'status': 'current',
                  'nextRelease': '2026-09-01T01:00:00Z',
                },
              },
          ],
        });
      });
      addTearDown(client.close);
      final repository = _repository(client, now);

      final sunday = await repository.schedule(day: DateTime(2026, 12, 20));
      final monday = await repository.schedule(day: DateTime(2026, 12, 21));

      expect(sunday.total, 5);
      expect(sunday.items.map((item) => item.anime?.id), [
        17,
        null,
        16,
        16,
        15,
      ]);
      expect(sunday.items[1].airing.title, 'Taizen 20');
      expect(sunday.items[3].airing.episode, 2);
      expect(monday.items.map((item) => item.anime?.id), [19]);
      expect(catalogIds, ['17,16,15', '19']);
      expect(scheduleRequests, 1);

      await repository.schedule(day: DateTime(2026, 12, 21), refresh: true);
      expect(scheduleRequests, 2);
    },
  );

  test('keeps only dated released episodes for every AniZip title', () async {
    final lookups = <int>[];
    final client = MockClient((request) async {
      expect(request.url.host, 'api.ani.zip');
      final id = int.parse(request.url.queryParameters['kitsu_id']!);
      lookups.add(id);
      final lastDatedNumber = id == 32 ? 22 : 3;
      return _json({
        'mappings': {'kitsu_id': id},
        'episodes': {
          for (var number = 1; number <= lastDatedNumber; number++)
            '$number': {'airDate': '2026-12-18'},
          '${lastDatedNumber + 1}': {'airDate': '2026-12-21'},
          '${lastDatedNumber + 2}': {
            'title': {'en': 'Undated placeholder'},
          },
        },
      });
    });
    addTearDown(client.close);
    final repository = _repository(client, DateTime(2026, 12, 20, 12));

    final first = await repository.episodes(32);
    final next = await repository.episodes(32, page: 2);
    final other = await repository.episodes(33);

    expect(first.source, 'AniZip');
    expect(first.items.length, 20);
    expect(first.hasNextPage, isTrue);
    expect(next.items.map((episode) => episode.number), [21, 22]);
    expect(next.hasNextPage, isFalse);
    expect(next.latest?.number, 22);
    expect(other.latest?.number, 3);
    expect(await repository.hasPublishedEpisode(32, 22), isTrue);
    expect(await repository.hasPublishedEpisode(32, 23), isFalse);
    expect(lookups, [32, 33]);

    await repository.episodes(32, refresh: true);
    expect(lookups, [32, 33, 32]);
  });

  test('uses known Kitsu episode dates if AniZip is unavailable', () async {
    final client = MockClient((request) async {
      if (request.url.host == 'api.ani.zip') return http.Response('', 404);
      expect(request.url.path, '/api/edge/anime/38/episodes');
      return _json({
        'data': [
          _episode(1, airdate: '2026-12-18'),
          _episode(2),
          _episode(3, airdate: '2026-12-21'),
        ],
        'links': {'next': 'https://kitsu.app/api/edge/anime/38/episodes'},
      });
    });
    addTearDown(client.close);
    final repository = _repository(client, DateTime(2026, 12, 20, 12));

    final page = await repository.episodes(38);

    expect(page.source, 'Kitsu');
    expect(page.items.map((episode) => episode.number), [1]);
    expect(page.latest, isNull);
    expect(page.hasNextPage, isTrue);
  });
}

class _UnusedPreferences extends Fake implements SharedPreferencesAsync {}

CatalogRepository _repository(http.Client client, DateTime now) =>
    CatalogRepository(
      client: client,
      preferences: _UnusedPreferences(),
      now: () => now,
    );

http.Response _json(Map<String, Object?> value) =>
    http.Response(jsonEncode(value), 200);

Map<String, Object?> _airing(
  int id,
  DateTime date, {
  bool hasKitsu = true,
  int episode = 1,
}) => {
  'airingAt': date.millisecondsSinceEpoch ~/ 1000,
  'episode': {'number': episode},
  'anime': {
    'id': id,
    'isAdult': false,
    'title': {'preferred': 'Taizen $id'},
    'externalIds': {'kitsu': hasKitsu ? id : null},
  },
};

Map<String, Object> _episode(int number, {String? airdate}) => {
  'id': '$number',
  'attributes': {'number': number, 'airdate': airdate},
};
