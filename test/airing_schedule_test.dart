import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:manu_anime/data/airing_schedule.dart';

void main() {
  test('retains Taizen events with optional Kitsu IDs across pages', () async {
    final start = DateTime.utc(2026, 12, 15, 6);
    final end = start.add(const Duration(days: 7));
    final first = start.add(const Duration(hours: 3));
    final second = start.add(const Duration(days: 1));
    var page = 0;
    final client = MockClient((request) async {
      page++;
      expect(request.url.host, 'taizen.moe');
      expect(request.url.path, '/api/graphql');
      final query = request.url.queryParameters['query'];
      expect(query, contains('from: ${_time(start)}'));
      expect(query, contains('to: ${_time(end)}'));
      expect(query, contains('page: $page'));
      expect(query, contains('externalIds { kitsu }'));
      return http.Response(
        jsonEncode({
          'data': {
            'airingSchedule': {
              'pageInfo': {'hasNextPage': page == 1},
              'items': [
                if (page == 1) ...[
                  _entry(50764, second),
                  _entry(51012, first, isAdult: true),
                  _entry(null, first, taizenId: 1),
                  _entry(50964, start.subtract(const Duration(seconds: 1))),
                  _entry(50964, end),
                ] else ...[
                  _entry(50764, second),
                  _entry(50964, first),
                ],
              ],
            },
          },
        }),
        200,
      );
    });
    addTearDown(client.close);

    final entries = await AiringSchedule(client).upcoming(start, end);
    expect(entries.map((entry) => (entry.kitsuId, entry.date)), [
      (null, first),
      (50964, first),
      (50764, second),
    ]);
    expect(entries.first.title, 'Taizen 1');
    expect(entries.first.episode, 5);
    expect(page, 2);
  });

  test(
    'reports a failed schedule query instead of returning an empty week',
    () async {
      final client = MockClient(
        (_) async =>
            http.Response('{"errors":[{"message":"Unavailable"}]}', 200),
      );
      addTearDown(client.close);
      final start = DateTime.utc(2026, 12, 15);
      await expectLater(
        AiringSchedule(client)
            .upcoming(start, start.add(const Duration(days: 7))),
        throwsFormatException,
      );
    },
  );
}

int _time(DateTime date) =>
    date.millisecondsSinceEpoch ~/ Duration.millisecondsPerSecond;

Map<String, Object> _entry(
  int? kitsu,
  DateTime date, {
  bool isAdult = false,
  int? taizenId,
}) => {
  'airingAt': _time(date),
  'episode': {'number': 5},
  'anime': {
    'id': taizenId ?? kitsu!,
    'isAdult': isAdult,
    'title': {'preferred': 'Taizen ${taizenId ?? kitsu}'},
    'externalIds': {'kitsu': kitsu},
  },
};
