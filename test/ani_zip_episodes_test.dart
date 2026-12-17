import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:manu_anime/data/ani_zip_episodes.dart';

void main() {
  test(
    'uses absolute episode keys and dates from an exact Kitsu match',
    () async {
      final client = MockClient((request) async {
        expect(request.url.scheme, 'https');
        expect(request.url.host, 'api.ani.zip');
        expect(request.url.path, '/mappings');
        expect(request.url.queryParameters, {'kitsu_id': '54'});
        return _response(54, {
          '20': {
            'episodeNumber': 2,
            'airDateUtc': '2031-05-21T14:00:00Z',
            'airDate': '2031-05-22',
            'title': {'es': 'Un viaje', 'en': 'A journey'},
            'runtime': 24,
            'anidbEid': 534,
            'image': 'https://artworks.thetvdb.com/20.jpg',
            'overview': 'Una descripción.',
          },
          '14': {
            'episodeNumber': 1,
            'airDate': '2025-03-07',
            'title': {'en': 'The first day'},
            'length': '25',
          },
          'S1': {'airDate': '2025-03-07'},
          '0': {'airDate': '2025-03-07'},
          '1.5': {'airDate': '2025-03-07'},
          '25': {'airdate': '2031-05-28'},
          '26': {'airDate': '2031-02-29'},
          '27': {'airDateUtc': '2031-05-28T14:00:00'},
        });
      });
      addTearDown(client.close);

      final episodes = (await AniZipEpisodes(client).find(54))!;

      expect(episodes.map((episode) => episode.number), [14, 20, 25]);
      expect(episodes.first.title, 'The first day');
      expect(episodes.first.airedAt, DateTime(2025, 3, 7));
      expect(episodes.first.lengthMinutes, 25);
      final timestamped = episodes[1];
      expect(timestamped.title, 'Un viaje');
      expect(timestamped.airedAt, DateTime.utc(2031, 5, 21, 14));
      expect(timestamped.thumbnailUrl, 'https://artworks.thetvdb.com/20.jpg');
      expect(timestamped.lengthMinutes, 24);
      expect(timestamped.synopsis, 'Una descripción.');
      expect(timestamped.id, 534);
      expect(episodes.last.airedAt, DateTime(2031, 5, 28));
    },
  );

  test(
    'returns unknown for unverified, unavailable or undated lists',
    () async {
      const aired = {
        '1': {'airDate': '2025-04-22'},
      };
      final client = MockClient((request) async {
        return switch (request.url.queryParameters['kitsu_id']) {
          '12' => _response(104, aired),
          '13' => _response(13, {
            '1': {
              'title': {'en': 'Undated episode'},
            },
          }),
          '14' => http.Response('not JSON', 200),
          _ => http.Response('{}', 404),
        };
      });
      addTearDown(client.close);
      final api = AniZipEpisodes(client);

      for (final id in [12, 13, 14, 15]) {
        expect(await api.find(id), isNull);
      }
    },
  );
}

http.Response _response(int kitsuId, Map<String, dynamic> episodes) =>
    http.Response(
      jsonEncode({
        'mappings': {'kitsu_id': kitsuId},
        'episodes': episodes,
      }),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
