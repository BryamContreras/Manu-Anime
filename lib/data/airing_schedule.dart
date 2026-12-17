import 'dart:convert';

import 'package:http/http.dart' as http;

typedef AiringEntry = ({
  int taizenId,
  int? kitsuId,
  int episode,
  String title,
  String? posterUrl,
  DateTime date,
});

class AiringSchedule {
  const AiringSchedule(this._client);

  final http.Client _client;

  Future<List<AiringEntry>> upcoming(DateTime start, DateTime end) async {
    if (!start.isBefore(end)) return const [];
    final from = _unixCeiling(start);
    final to = _unixCeiling(end);
    if (from == to) return const [];

    final entries = <(int, int, int), AiringEntry>{};
    for (var page = 1; ; page++) {
      final uri = Uri.https('taizen.moe', '/api/graphql', {
        'query':
            '''
          {
            airingSchedule(from: $from, to: $to, page: $page, perPage: 100) {
              pageInfo { hasNextPage }
              items {
                airingAt
                episode { number }
                anime {
                  id
                  isAdult
                  title { preferred }
                  coverImage { large }
                  externalIds { kitsu }
                }
              }
            }
          }
        ''',
      });
      final response = await _client
          .get(uri, headers: const {'Accept': 'application/json'})
          .timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) {
        throw http.ClientException(
          'Taizen devolvió el estado ${response.statusCode}.',
          uri,
        );
      }
      final document = jsonDecode(utf8.decode(response.bodyBytes));
      if (document case {'errors': [_, ...]}) {
        throw const FormatException('Taizen devolvió un error de calendario.');
      }
      if (document case {
        'data': {
          'airingSchedule': {
            'pageInfo': {'hasNextPage': final bool hasNextPage},
            'items': final List<dynamic> items,
          },
        },
      }) {
        if (hasNextPage && items.isEmpty) {
          throw const FormatException('Taizen devolvió una página incompleta.');
        }
        for (final item in items) {
          if (item
              case {
                'airingAt': final int unix,
                'episode': {'number': final int episode},
                'anime':
                    {
                      'id': final int taizenId,
                      'isAdult': false,
                      'title': {'preferred': final String title},
                    } &&
                    final Map<String, dynamic> anime,
              }
              when taizenId > 0 &&
                  episode > 0 &&
                  title.trim().isNotEmpty &&
                  unix >= from &&
                  unix < to) {
            final kitsuId = switch (anime['externalIds']) {
              {'kitsu': final int id} when id > 0 => id,
              _ => null,
            };
            final poster = switch (anime['coverImage']) {
              {'large': final String url} => Uri.tryParse(url),
              _ => null,
            };
            entries[(taizenId, episode, unix)] = (
              taizenId: taizenId,
              kitsuId: kitsuId,
              episode: episode,
              title: title.trim(),
              posterUrl:
                  poster?.scheme == 'https' && poster?.host == 'taizen.moe'
                  ? poster.toString()
                  : null,
              date: DateTime.fromMillisecondsSinceEpoch(
                unix * Duration.millisecondsPerSecond,
                isUtc: true,
              ),
            );
          }
        }
        if (!hasNextPage) break;
      } else {
        throw const FormatException('Taizen devolvió un calendario inválido.');
      }
    }
    return entries.values.toList()..sort((a, b) => a.date.compareTo(b.date));
  }

  static int _unixCeiling(DateTime date) =>
      (date.microsecondsSinceEpoch / Duration.microsecondsPerSecond).ceil();
}
